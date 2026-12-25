/*
 * 为 IndexedStack 提供离散选择约束。
 * 复用 Boundary 传播状态，避免把仍挂载的非选中页误判为活跃。
 */
import 'package:flutter/widgets.dart';

import 'indexed_lifecycle_scope.dart';

/// An IndexedStack that hides unselected children from lifecycle consumers.
class LifecycleIndexedStack extends StatefulWidget {
  /// Creates a lifecycle-aware [IndexedStack].
  const LifecycleIndexedStack({
    super.key,
    this.index = 0,
    this.children = const [],
    this.alignment = AlignmentDirectional.topStart,
    this.textDirection,
    this.clipBehavior = Clip.hardEdge,
    this.sizing = StackFit.loose,
    this.onIndexTransition,
  });

  /// Index allowed to become active, or null to hide every child without
  /// disposing it.
  final int? index;

  /// Child pages kept mounted inside the underlying [IndexedStack].
  /// Non-null keys must be unique and preserve node identity across reorders.
  final List<Widget> children;

  /// How to align the non-positioned and partially-positioned children.
  final AlignmentGeometry alignment;

  /// The text direction with which to resolve [alignment].
  final TextDirection? textDirection;

  /// How to clip overflowing children.
  final Clip clipBehavior;

  /// How to size the non-positioned children in the stack.
  final StackFit sizing;

  /// Called for lifecycle transitions emitted by child boundaries.
  final IndexedLifecycleTransitionCallback? onIndexTransition;

  @override
  State<LifecycleIndexedStack> createState() => _LifecycleIndexedStackState();
}

class _LifecycleIndexedStackState extends State<LifecycleIndexedStack> {
  // IndexedStack 为每个位置插入自己的包装层。跨包装层移动时需要 GlobalKey。
  final _keys = <Key, GlobalKey>{};

  GlobalKey? _boundaryKeyFor(Key? key) {
    if (key == null) return null;
    return _keys.putIfAbsent(
      key,
      () => GlobalKey(debugLabel: 'LifecycleIndexedStack($key)'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final children = widget.children;
    // 无 key 场景占大多数，仅在已有缓存时才扫描清理，避免每次 build 分配 Set。
    if (_keys.isNotEmpty) {
      final activeKeys = children
          .map((child) => child.key)
          .whereType<Key>()
          .toSet();
      _keys.removeWhere((key, _) => !activeKeys.contains(key));
    }
    return IndexedStack(
      index: widget.index,
      alignment: widget.alignment,
      textDirection: widget.textDirection,
      clipBehavior: widget.clipBehavior,
      sizing: widget.sizing,
      children: [
        for (var i = 0; i < children.length; i++)
          buildIndexedBoundary(
            index: i,
            selectedIndex: widget.index,
            key: _boundaryKeyFor(children[i].key),
            onTransition: widget.onIndexTransition,
            child: children[i],
          ),
      ],
    );
  }
}
