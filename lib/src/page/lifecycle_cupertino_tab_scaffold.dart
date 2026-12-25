/*
 * CupertinoTabScaffold 在选中项变化时重新调用已访问页的 tabBuilder。
 * 直接读取当前生效的控制器，避免重复监听或维护第二份选中状态；
 * 未传入外部 controller 时按原生约定托管 RestorableCupertinoTabController。
 */
import 'package:cupertino_ui/cupertino_ui.dart';

import 'indexed_lifecycle_scope.dart';

/// A Cupertino tab scaffold with a lifecycle boundary per visited tab.
class LifecycleCupertinoTabScaffold extends StatefulWidget {
  /// Creates a lifecycle-aware [CupertinoTabScaffold].
  const LifecycleCupertinoTabScaffold({
    super.key,
    required this.tabBar,
    required this.tabBuilder,
    this.controller,
    this.onTabTransition,
    this.backgroundColor,
    this.resizeToAvoidBottomInset = true,
    this.restorationId,
  });

  /// Optional tab controller; when null, an internal restorable controller is
  /// managed automatically. When supplied, the caller owns and disposes it.
  /// An out-of-range index displays the last tab immediately and is written
  /// back to the external controller after the frame.
  final CupertinoTabController? controller;

  /// Bottom navigation bar rendered by the underlying [CupertinoTabScaffold].
  final CupertinoTabBar tabBar;

  /// Builder invoked lazily for each visited tab.
  final IndexedWidgetBuilder tabBuilder;

  /// Called for lifecycle transitions emitted by visited tabs.
  final IndexedLifecycleTransitionCallback? onTabTransition;

  /// Background color forwarded to [CupertinoTabScaffold].
  final Color? backgroundColor;

  /// Whether the body resizes to avoid bottom view insets.
  final bool resizeToAvoidBottomInset;

  /// Restoration ID used when [controller] is null.
  final String? restorationId;

  @override
  State<LifecycleCupertinoTabScaffold> createState() =>
      _LifecycleCupertinoTabScaffoldState();
}

class _LifecycleCupertinoTabScaffoldState
    extends State<LifecycleCupertinoTabScaffold>
    with RestorationMixin {
  RestorableCupertinoTabController? _internalController;

  CupertinoTabController get _effectiveController =>
      widget.controller ?? _internalController!.value;

  @override
  String? get restorationId => widget.restorationId;

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    if (_internalController != null) {
      registerForRestoration(_internalController!, 'controller');
      // 持久化的索引可能来自 Tab 数量更多的旧配置。
      _clampControllerIndex();
    }
  }

  @override
  void initState() {
    super.initState();
    _syncController();
  }

  @override
  void didUpdateWidget(LifecycleCupertinoTabScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      _syncController();
    }
    // 在内部 Scaffold 校验 controller 之前处理列表缩减。
    if (_internalController != null) _clampControllerIndex();
  }

  void _clampControllerIndex() {
    final controller = _effectiveController;
    if (controller.index >= widget.tabBar.items.length) {
      controller.index = widget.tabBar.items.length - 1;
    }
  }

  // 与原生 CupertinoTabScaffold 一致：由外层统一托管状态恢复，避免传给内层后重复注册或读不到同一索引。
  void _syncController() {
    if (widget.controller == null && _internalController == null) {
      _internalController = RestorableCupertinoTabController(
        initialIndex: widget.tabBar.currentIndex,
      );
      if (!restorePending) {
        registerForRestoration(_internalController!, 'controller');
      }
    } else if (widget.controller != null && _internalController != null) {
      unregisterFromRestoration(_internalController!);
      _internalController!.dispose();
      _internalController = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _effectiveController;
    final lastIndex = widget.tabBar.items.length - 1;
    final correcting = controller.index > lastIndex;
    if (correcting) {
      // 外部控制器可能由祖先 ListenableBuilder 监听。此帧让原生 Scaffold
      // 临时托管有效索引，构建结束后再写回，不能覆盖期间发生的有效选择。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(widget.controller, controller)) return;
        _clampControllerIndex();
        if (mounted) setState(() {});
      });
    }
    return CupertinoTabScaffold(
      controller: correcting ? null : controller,
      tabBar: correcting
          ? widget.tabBar.copyWith(currentIndex: lastIndex)
          : widget.tabBar,
      backgroundColor: widget.backgroundColor,
      resizeToAvoidBottomInset: widget.resizeToAvoidBottomInset,
      tabBuilder: (context, index) => buildIndexedBoundary(
        index: index,
        selectedIndex: correcting ? lastIndex : controller.index,
        onTransition: widget.onTabTransition,
        child: Builder(builder: (inner) => widget.tabBuilder(inner, index)),
      ),
    );
  }

  @override
  void dispose() {
    _internalController?.dispose();
    super.dispose();
  }
}
