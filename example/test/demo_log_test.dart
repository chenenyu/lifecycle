/*
 * DemoLog 的结构化数据回归测试。
 *
 * 重点覆盖无语义 Event 的 fraction-only Transition，以及 Dialog 销毁时继承 appState 的
 * terminal 记录，防止日志层只显示事件而悄悄丢失快照变化。
 */
import 'package:example/logging/demo_log.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifecycle/lifecycle.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 超出容量时只淘汰最旧的记录，暂停和清空不能污染已经读出的快照。
  test('bounds the queue and refreshes snapshots after changes', () {
    final log = DemoLog();
    final node = LifecycleController()..attach();
    addTearDown(log.dispose);
    addTearDown(node.dispose);
    for (var i = 0; i <= DemoLog.maximumEntries; i++) {
      log.record('$i', node.lastTransition!);
    }
    final entries = log.entries;
    expect(entries.length, DemoLog.maximumEntries);
    expect(entries.first.sequence, 2);
    expect(entries.last.sequence, DemoLog.maximumEntries + 1);
    expect(entries.clear, throwsUnsupportedError);
    log.togglePaused();
    log.record('ignored', node.lastTransition!);
    expect(log.entries, same(entries));
    log.clear();
    expect(log.entries, isEmpty);
    expect(entries, isNotEmpty);
  });

  // 验证结构化日志不会丢弃 events 为空、仅 visibleFraction 变化的 transition。
  test('records snapshot-only transitions', () {
    final log = DemoLog();
    addTearDown(log.dispose);
    final transition = LifecycleTransition(
      previous: const LifecycleSnapshot.visible(
        visibleFraction: 0.8,
        appState: AppLifecycleState.resumed,
      ),
      current: const LifecycleSnapshot.visible(
        visibleFraction: 0.4,
        appState: AppLifecycleState.resumed,
      ),
      cause: LifecycleCause.viewport,
      events: const [],
    );

    log.record('item', transition);

    expect(log.entries, hasLength(1));
    expect(log.entries.single.eventSummary, 'snapshot changed');
    expect(log.entries.single.copyText, contains('fraction 0.80 → 0.40'));
  });

  // 验证 terminal transition 的结构化日志文本包含最终保留的 App 状态。
  test('retains terminal app state in structured entries', () {
    final parent = LifecycleController(appState: AppLifecycleState.inactive)
      ..attach();
    final child = LifecycleController()..attach(parent: parent);
    late LifecycleTransition terminal;
    child.addListener(() => terminal = child.lastTransition!);

    child.dispose();
    final log = DemoLog()..record('dialog', terminal);
    addTearDown(log.dispose);
    addTearDown(parent.dispose);

    expect(log.entries.single.current.appState, AppLifecycleState.inactive);
  });
}
