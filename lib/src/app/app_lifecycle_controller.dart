/*
 * 将 Flutter 的 AppLifecycleState 转换为生命周期树的根约束。
 *
 * Controller 通过 WidgetsBindingObserver 接收平台状态，再原子更新 appState 与
 * LifecycleConstraint：resumed 为 active，inactive 为 visible，其余状态为 hidden。
 * 这种单一映射入口可避免应用状态与可见/活跃状态分别更新造成短暂矛盾。
 */
import 'package:flutter/widgets.dart';

import '../core/lifecycle_constraint.dart';
import '../core/lifecycle_controller.dart';
import '../core/lifecycle_event.dart';

/// Root controller that maps [AppLifecycleState] into lifecycle snapshots.
class AppLifecycleController extends LifecycleController
    with WidgetsBindingObserver {
  /// Creates and registers an application lifecycle observer.
  AppLifecycleController({String? debugLabel})
    : this._(
        WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed,
        debugLabel,
      );

  AppLifecycleController._(AppLifecycleState state, String? debugLabel)
    : super(
        constraint: _constraintFor(state),
        appState: state,
        debugLabel: debugLabel ?? 'AppLifecycleController',
      ) {
    WidgetsBinding.instance.addObserver(this);
    attach(cause: LifecycleCause.app);
  }

  /// The most recent application lifecycle state.
  AppLifecycleState get appState => value.appState ?? AppLifecycleState.resumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Binding 可能仍在遍历注销前复制的观察者列表。
    if (isDisposed) return;
    updateLocal(
      constraint: _constraintFor(state),
      appState: state,
      cause: LifecycleCause.app,
    );
  }

  static LifecycleConstraint _constraintFor(AppLifecycleState state) {
    return switch (state) {
      AppLifecycleState.resumed => const LifecycleConstraint.active(),
      AppLifecycleState.inactive => const LifecycleConstraint.visible(),
      AppLifecycleState.hidden ||
      AppLifecycleState.paused ||
      AppLifecycleState.detached => const LifecycleConstraint.hidden(),
    };
  }

  @override
  void dispose() {
    if (!isDisposed) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
