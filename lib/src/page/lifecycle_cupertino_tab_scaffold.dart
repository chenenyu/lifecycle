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
  LifecycleCupertinoTabScaffold({
    super.key,
    required this.tabBar,
    required this.tabBuilder,
    this.controller,
    this.onTabTransition,
    this.backgroundColor,
    this.resizeToAvoidBottomInset = true,
    this.restorationId,
  }) : assert(
         controller == null || controller.index < tabBar.items.length,
         "The CupertinoTabController's current index ${controller.index} is "
         'out of bounds for the tab bar with ${tabBar.items.length} tabs',
       );

  /// Optional tab controller; when null, an internal restorable controller is
  /// managed automatically. When supplied, the caller owns and disposes it.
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
    _clampControllerIndex();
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
  Widget build(BuildContext context) => CupertinoTabScaffold(
    controller: _effectiveController,
    tabBar: widget.tabBar,
    backgroundColor: widget.backgroundColor,
    resizeToAvoidBottomInset: widget.resizeToAvoidBottomInset,
    tabBuilder: (context, index) => buildIndexedBoundary(
      index: index,
      selectedIndex: _effectiveController.index,
      onTransition: widget.onTabTransition,
      child: Builder(builder: (inner) => widget.tabBuilder(inner, index)),
    ),
  );

  @override
  void dispose() {
    _internalController?.dispose();
    super.dispose();
  }
}
