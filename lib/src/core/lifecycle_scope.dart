/*
 * 通过 InheritedWidget 在 Widget 树中传播 LifecycleController。
 *
 * 普通后代读取最近节点；导航场景额外用私有 route resolver 将当前 ModalRoute 映射
 * 到对应 Controller。Scope 只暴露 controller/child，路由识别留在内部，以避免调用方
 * 构造与 Navigator 历史不一致的作用域。
 */
import 'package:flutter/widgets.dart';

import 'lifecycle_controller.dart';
import 'lifecycle_snapshot.dart';

/// Exposes a lifecycle controller to descendant lifecycle widgets.
///
/// The current route identity is captured automatically from [context]. The
/// scope does not own [controller]; its creator remains responsible for
/// disposing it.
class LifecycleScope extends StatelessWidget {
  /// Creates a scope for [controller].
  const LifecycleScope({
    super.key,
    required this.controller,
    required this.child,
  });

  /// The controller provided by this scope.
  final LifecycleController controller;

  /// Subtree that inherits [controller].
  final Widget child;

  /// Returns the nearest explicit [LifecycleScope] controller, or null.
  ///
  /// This lookup does not resolve a Navigator route or listen to snapshots.
  /// Use LifecycleBuilder or LifecycleListener for route-aware updates.
  static LifecycleController? maybeOf(BuildContext context) {
    return _LifecycleScopeData.maybeOf(context)?.controller;
  }

  /// Like [maybeOf], but requires an explicit ancestor [LifecycleScope].
  static LifecycleController of(BuildContext context) {
    final result = maybeOf(context);
    assert(result != null, 'No LifecycleScope found in context.');
    return result!;
  }

  @override
  Widget build(BuildContext context) {
    return _LifecycleScopeData(
      controller: controller,
      snapshot: controller.value,
      route: ModalRoute.of(context),
      child: child,
    );
  }
}

enum _ScopeAspect { identity, snapshot }

/// 所有依赖者都关心节点身份，只有 Builder 还需要祖先构建时的快照。
class _LifecycleScopeData extends InheritedModel<_ScopeAspect> {
  const _LifecycleScopeData({
    required this.controller,
    required this.snapshot,
    required this.route,
    required super.child,
  });

  final LifecycleController controller;
  // 仅比较祖先本次构建时的快照，不订阅 Controller。Boundary 更新时即便
  // child 是 const，也能在当前帧刷新依赖它的 Builder，无需等待帧末回调。
  final LifecycleSnapshot snapshot;
  final ModalRoute<dynamic>? route;

  static _LifecycleScopeData? maybeOf(
    BuildContext context, {
    bool includeSnapshot = false,
  }) {
    return context.dependOnInheritedWidgetOfExactType<_LifecycleScopeData>(
      aspect: includeSnapshot ? _ScopeAspect.snapshot : _ScopeAspect.identity,
    );
  }

  bool _identityChanged(_LifecycleScopeData oldWidget) =>
      controller != oldWidget.controller || route != oldWidget.route;

  @override
  bool updateShouldNotify(_LifecycleScopeData oldWidget) {
    return _identityChanged(oldWidget) || snapshot != oldWidget.snapshot;
  }

  @override
  bool updateShouldNotifyDependent(
    _LifecycleScopeData oldWidget,
    Set<_ScopeAspect> dependencies,
  ) {
    return _identityChanged(oldWidget) ||
        dependencies.contains(_ScopeAspect.snapshot);
  }
}

typedef LifecycleRouteResolver = LifecycleController? Function(
    Route<dynamic> route);

class LifecycleRouteResolverScope extends InheritedWidget {
  const LifecycleRouteResolverScope({
    super.key,
    required this.resolver,
    required super.child,
  });

  final LifecycleRouteResolver resolver;

  static LifecycleRouteResolverScope? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<LifecycleRouteResolverScope>();
  }

  @override
  bool updateShouldNotify(LifecycleRouteResolverScope oldWidget) {
    return resolver != oldWidget.resolver;
  }
}

LifecycleController? resolveLifecycleParent(
  BuildContext context, {
  bool includeSnapshot = false,
}) {
  // Navigator 子树优先按 ModalRoute 解析路由节点；找不到 Route 或 resolver 时才回退到
  // 最近普通 Scope，避免移除动画中的 route 意外继承 App 根节点。
  final localScope = _LifecycleScopeData.maybeOf(
    context,
    includeSnapshot: includeSnapshot,
  );
  final route = ModalRoute.of(context);

  if (localScope != null && localScope.route == route) {
    return localScope.controller;
  }

  final routeResolver = LifecycleRouteResolverScope.maybeOf(context);
  if (route != null && routeResolver != null) {
    final routeController = routeResolver.resolver(route);
    if (routeController != null) {
      return routeController;
    }
  }

  return localScope?.controller;
}
