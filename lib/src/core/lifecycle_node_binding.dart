/*
 * Widget 层生命周期节点的内部统一实现。
 *
 * Binding 集中负责 Controller 创建、父节点同步、Scope 构建、回调分发和销毁，使
 * Listener、Builder、Boundary、Mixin 不再复制同一套节点维护代码。它不对外导出，
 * 从而避免内部装配细节成为公共 API。
 */
import 'package:flutter/widgets.dart';

import 'lifecycle_constraint.dart';
import 'lifecycle_controller.dart';
import 'lifecycle_event.dart';
import 'lifecycle_scope.dart';
import 'lifecycle_snapshot.dart';
import 'lifecycle_transition.dart';

/// Package-internal owner for a widget-level lifecycle node.
///
/// It centralizes controller creation, parent synchronization, callback
/// dispatch, scope construction, and disposal for lifecycle widgets and
/// mixins. It is intentionally not exported from the package library.
final class LifecycleNodeBinding {
  LifecycleNodeBinding({
    LifecycleConstraint constraint = const LifecycleConstraint.active(),
    String? debugLabel,
    VoidCallback? onChanged,
  })  : _onChanged = onChanged,
        controller = LifecycleController(
          constraint: constraint,
          debugLabel: debugLabel,
        ) {
    if (onChanged != null) controller.addListener(onChanged);
  }

  final VoidCallback? _onChanged;
  final LifecycleController controller;

  LifecycleSnapshot get value => controller.value;

  LifecycleTransition? get lastTransition => controller.lastTransition;

  /// Attaches to the nearest effective parent, or reparents after dependencies
  /// change. Widget attachment always uses [LifecycleCause.widgetTree].
  /// Only a builder needs same-frame invalidation when its scope rebuilds.
  void syncParent(BuildContext context, {bool includeSnapshot = false}) {
    final parent = resolveLifecycleParent(
      context,
      includeSnapshot: includeSnapshot,
    );
    if (controller.isAttached) {
      controller.reparent(parent);
    } else {
      controller.attach(parent: parent);
    }
  }

  void update({
    LifecycleConstraint? constraint,
    LifecycleCause cause = LifecycleCause.custom,
  }) {
    controller.updateLocal(
      constraint: constraint,
      cause: cause,
    );
  }

  void dispatch({
    LifecycleTransitionCallback? onTransition,
    LifecycleEventCallback? onEvent,
  }) {
    final transition = lastTransition;
    if (transition == null) return;
    onTransition?.call(transition);
    if (onEvent != null) {
      for (final event in transition.events) {
        onEvent(event, transition);
      }
    }
  }

  Widget buildScope({required Widget child}) {
    return LifecycleScope(
      controller: controller,
      child: child,
    );
  }

  /// Disposes the controller, optionally delivering its terminal transition
  /// to the registered callback.
  void dispose({bool deliverTerminalTransition = true}) {
    final onChanged = _onChanged;
    if (!deliverTerminalTransition && onChanged != null) {
      controller.removeListener(onChanged);
    }
    controller.dispose();
  }
}
