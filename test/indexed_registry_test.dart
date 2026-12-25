// 直接验证内部分页注册表的异常恢复和重入，不依赖滚动动画的调度时序。
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifecycle/lifecycle.dart';
import 'package:lifecycle/src/page/indexed_lifecycle_scope.dart';

void main() {
  // 模拟未被 ChangeNotifier 隔离的同步异常，确保重试不会跳过尚未更新的兄弟页。
  test('retries an interrupted batch at the same position', () {
    var page = 0;
    final registry = IndexedLifecycleRegistry(
      () => (page: page.toDouble(), activeIndex: page),
    );
    final first = _Host(registry, 0);
    final second = _Host(registry, 1);
    first.onApply = () => throw StateError('interrupted');
    page = 1;
    expect(registry.syncAll, throwsStateError);
    expect(second.constraint.active, isFalse);
    first.onApply = null;
    registry.syncAll();
    expect(second.constraint.active, isTrue);
    second.onApply = () => fail('completed batch was not cached');
    registry.syncAll();
  });

  // 较旧的外层批次不能覆盖回调发起的新一轮选中状态。
  test('nested synchronization supersedes the outer batch', () {
    var page = 0;
    final registry = IndexedLifecycleRegistry(
      () => (page: page.toDouble(), activeIndex: page),
    );
    final first = _Host(registry, 0);
    final second = _Host(registry, 1);
    first.onApply = () {
      first.onApply = null;
      page = 0;
      registry.syncAll();
    };
    page = 1;
    registry.syncAll();
    expect(first.constraint.active, isTrue);
    expect(second.constraint.active, isFalse);
  });
}

/// 仅替代 host 接收约束的入口，允许模拟同步失败及重入。
class _Host extends IndexedLifecycleScopeState {
  _Host(IndexedLifecycleRegistry registry, int index)
      : widget = IndexedLifecycleScope(
          registry: registry,
          index: index,
          cause: LifecycleCause.page,
          child: const SizedBox(),
        ) {
    registry.register(this);
  }

  @override
  final IndexedLifecycleScope widget;
  late LifecycleConstraint constraint;
  VoidCallback? onApply;

  @override
  void applyConstraint(LifecycleConstraint constraint) {
    this.constraint = constraint;
    onApply?.call();
  }
}
