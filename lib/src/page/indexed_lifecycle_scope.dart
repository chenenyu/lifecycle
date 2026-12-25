/*
 * PageView、TabBarView 与离散选择容器共用的索引节点工具。
 *
 * Registry 只保存已实例化页面，每批从容器读取一次浮点位置和可激活索引；
 * 页面 State 保持自己的 Controller 身份，重排或懒加载时不会因 rebuild 丢失生命周期。
 * 集中同步还能避免多个分页组件分别维护相同的 host 列表，buildIndexedBoundary 则供
 * IndexedStack 与 CupertinoTabScaffold 复用统一的离散选中/隐藏边界。
 */
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/lifecycle_constraint.dart';
import '../core/lifecycle_event.dart';
import '../core/lifecycle_node_binding.dart';
import '../core/lifecycle_transition.dart';
import '../widgets/lifecycle_boundary.dart';

/// Receives a lifecycle transition for a page or tab at [index].
typedef IndexedLifecycleTransitionCallback =
    void Function(int index, LifecycleTransition transition);

/// 浮点位置用于插值，滚动期间没有可激活的索引。
typedef IndexedPosition = ({double page, int? activeIndex});

/// 已实例化索引节点的轻量注册表；不会主动创建离屏页面。
class IndexedLifecycleRegistry {
  IndexedLifecycleRegistry(this._readPosition);

  final IndexedPosition Function() _readPosition;
  final Set<IndexedLifecycleScopeState> _hosts = {};
  List<IndexedLifecycleScopeState>? _snapshot;
  IndexedPosition? _lastPosition;
  int _batch = 0;

  void register(IndexedLifecycleScopeState host) {
    if (_hosts.add(host)) _snapshot = null;
    syncHost(host);
  }

  void unregister(IndexedLifecycleScopeState host) {
    if (_hosts.remove(host)) _snapshot = null;
  }

  void syncHost(IndexedLifecycleScopeState host) {
    // 挂载或重排可能发生在布局期间，不能沿用上一次动画通知的位置。
    _lastPosition = null;
    _apply(host, _readPosition());
  }

  void syncAll() {
    final position = _readPosition();
    if (_lastPosition == position) return;
    // 先阻止同位置递归同步；只有当前批次中断时才撤销它的缓存。
    final batch = ++_batch;
    _lastPosition = position;
    try {
      final hosts = _snapshot ??= _hosts.toList(growable: false);
      for (final host in hosts) {
        // 内层批次接管后，即使位置再次相同也不能继续旧遍历。
        if (batch != _batch) return;
        if (_snapshot != hosts && !_hosts.contains(host)) continue;
        _apply(host, position);
      }
    } catch (_) {
      if (batch == _batch) _lastPosition = null;
      rethrow;
    }
  }

  void _apply(IndexedLifecycleScopeState host, IndexedPosition position) {
    final index = host.widget.index;
    final fraction = math.max(0.0, 1 - (position.page - index).abs());
    host.applyConstraint(
      fraction <= 0
          ? const LifecycleConstraint.hidden()
          : index == position.activeIndex
          ? LifecycleConstraint.active(visibleFraction: fraction)
          : LifecycleConstraint.visible(visibleFraction: fraction),
    );
  }
}

/// 为单个 index 安装稳定生命周期节点。
class IndexedLifecycleScope extends StatefulWidget {
  const IndexedLifecycleScope({
    super.key,
    required this.index,
    required this.registry,
    required this.cause,
    this.onTransition,
    required this.child,
  });

  final int index;
  final IndexedLifecycleRegistry registry;
  final LifecycleCause cause;
  final IndexedLifecycleTransitionCallback? onTransition;
  final Widget child;

  @override
  State<IndexedLifecycleScope> createState() => IndexedLifecycleScopeState();
}

/// 在 registry 变化或 index 重排时迁移注册关系，并保留 Controller 身份。
class IndexedLifecycleScopeState extends State<IndexedLifecycleScope> {
  late final LifecycleNodeBinding _node;

  @override
  void initState() {
    super.initState();
    _node = LifecycleNodeBinding(
      constraint: const LifecycleConstraint.hidden(),
      debugLabel: 'IndexedLifecycleScope(${widget.index})',
      onChanged: _handleChanged,
    );
    widget.registry.register(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _node.syncParent(context);
  }

  @override
  void didUpdateWidget(IndexedLifecycleScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry) {
      oldWidget.registry.unregister(this);
      widget.registry.register(this);
    } else if (oldWidget.index != widget.index) {
      widget.registry.syncHost(this);
    }
  }

  void applyConstraint(LifecycleConstraint constraint) {
    _node.update(constraint: constraint, cause: widget.cause);
  }

  void _handleChanged() {
    final transition = _node.lastTransition;
    if (transition == null) return;
    widget.onTransition?.call(widget.index, transition);
  }

  @override
  Widget build(BuildContext context) {
    return _node.buildScope(child: widget.child);
  }

  @override
  void dispose() {
    widget.registry.unregister(this);
    _node.dispose();
    super.dispose();
  }
}

/// 为离散选择容器的单个索引项包装生命周期边界，避免非选中页仍被误判为活跃。
Widget buildIndexedBoundary({
  Key? key,
  required int index,
  required int? selectedIndex,
  required Widget child,
  IndexedLifecycleTransitionCallback? onTransition,
}) {
  return LifecycleBoundary(
    key: key,
    constraint: index == selectedIndex
        ? const LifecycleConstraint.active()
        : const LifecycleConstraint.hidden(),
    cause: LifecycleCause.page,
    onTransition: onTransition == null
        ? null
        : (change) => onTransition(index, change),
    child: child,
  );
}
