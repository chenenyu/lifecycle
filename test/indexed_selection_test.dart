// 验证离散选择容器在保留 State 时仍能正确隐藏后代。
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifecycle/lifecycle.dart';

/// 用于验证带 key 重排时子页自身 StatefulWidget State 与生命周期节点同步保留。
class _StatefulProbe extends StatefulWidget {
  const _StatefulProbe({super.key, required this.id, required this.onAttach});

  final String id;
  final void Function(String id, LifecycleController controller) onAttach;

  @override
  State<_StatefulProbe> createState() => _StatefulProbeState();
}

class _StatefulProbeState extends State<_StatefulProbe> {
  int count = 0;

  @override
  Widget build(BuildContext context) {
    widget.onAttach(widget.id, LifecycleScope.of(context));
    return GestureDetector(
      onTap: () => setState(() => count++),
      child: Text('${widget.id}:$count'),
    );
  }
}

void main() {
  // 帧末校正不能覆盖业务方先写入的合法选择；校正前也不应出现空白页。
  testWidgets('preserves a newer valid external selection', (tester) async {
    final controller = CupertinoTabController(initialIndex: 2);
    addTearDown(controller.dispose);
    tester.binding.addPostFrameCallback((_) => controller.index = 0);
    await tester.pumpWidget(
      CupertinoApp(
        home: LifecycleCupertinoTabScaffold(
          controller: controller,
          tabBar: CupertinoTabBar(
            items: const [
              BottomNavigationBarItem(icon: Text('A')),
              BottomNavigationBarItem(icon: Text('B')),
            ],
          ),
          tabBuilder: (_, i) => Text('body $i'),
        ),
      ),
    );
    expect(find.text('body 1'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(controller.index, 0);
    expect(find.text('body 0'), findsOneWidget);
  });

  // 外部控制器被祖先监听时，初始越界和缩容都不能在构建中同步通知祖先。
  testWidgets('clamps external tabs outside ancestor build', (tester) async {
    final controller = CupertinoTabController(initialIndex: 2);
    addTearDown(controller.dispose);
    Widget view(int count) => CupertinoApp(
      home: ListenableBuilder(
        listenable: controller,
        builder: (_, _) => LifecycleCupertinoTabScaffold(
          controller: controller,
          tabBar: CupertinoTabBar(
            items: [
              for (var i = 0; i < count; i++)
                BottomNavigationBarItem(icon: Text('T$i')),
            ],
          ),
          tabBuilder: (_, i) => Text('body $i'),
        ),
      ),
    );
    await tester.pumpWidget(view(2));
    await tester.pumpAndSettle();
    expect(controller.index, 1);
    expect(find.text('body 1'), findsOneWidget);
    await tester.pumpWidget(view(3));
    controller.index = 2;
    await tester.pumpAndSettle();
    await tester.pumpWidget(view(2));
    await tester.pumpAndSettle();
    expect(controller.index, 1);
    await tester.tap(find.text('T0'));
    await tester.pumpAndSettle();
    expect(controller.index, 0);
    expect(find.text('body 0'), findsOneWidget);
  });

  // 自定义原因仅用于本地约束变化，换父、销毁和继承变化各自保留来源。
  testWidgets('boundary separates attachment, local and inherited causes', (
    tester,
  ) async {
    final a = LifecycleController()..attach();
    final b = LifecycleController()..attach();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    final causes = <LifecycleCause>[];
    Future<void> show(
      LifecycleController parent,
      LifecycleCause cause, {
      bool hide = false,
    }) => tester.pumpWidget(
      LifecycleScope(
        controller: parent,
        child: LifecycleBoundary(
          cause: cause,
          constraint: hide
              ? const LifecycleConstraint.hidden()
              : const LifecycleConstraint.active(),
          onTransition: (t) => causes.add(t.cause),
          child: const SizedBox(),
        ),
      ),
    );
    await show(a, LifecycleCause.route);
    await show(a, LifecycleCause.custom);
    expect(causes, [LifecycleCause.widgetTree]);
    await show(a, LifecycleCause.route, hide: true);
    await show(a, LifecycleCause.route);
    a.updateLocal(
      constraint: const LifecycleConstraint.hidden(),
      cause: LifecycleCause.app,
    );
    await show(b, LifecycleCause.route);
    await tester.pumpWidget(const SizedBox());
    expect(causes, [
      LifecycleCause.widgetTree,
      LifecycleCause.route,
      LifecycleCause.route,
      LifecycleCause.app,
      LifecycleCause.widgetTree,
      LifecycleCause.widgetTree,
    ]);
  });

  // 交换带 key 的子页，验证控制器和内部 State 随页面移动，null 隐藏所有页。
  testWidgets('stack preserves keyed nodes, state, and supports no selection', (
    tester,
  ) async {
    final nodes = <String, LifecycleController>{};
    final changes = <int, List<LifecycleTransition>>{};
    Future<void> show(int? index, List<String> ids) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: LifecycleIndexedStack(
          index: index,
          onIndexTransition: (i, t) => (changes[i] ??= []).add(t),
          children: [
            for (final id in ids)
              _StatefulProbe(
                key: ValueKey(id),
                id: id,
                onAttach: (id, controller) => nodes[id] = controller,
              ),
          ],
        ),
      ),
    );
    await show(0, ['a', 'b']);
    final first = nodes['a']!;
    expect(first.value.active, isTrue);
    expect(nodes['b']!.value.visible, isFalse);

    await tester.tap(find.text('a:0'));
    await tester.pump();
    expect(find.text('a:1'), findsOneWidget);

    changes.clear();
    await show(0, ['b', 'a']);
    expect(nodes['a'], same(first));
    expect(first.value.visible, isFalse);
    expect(changes.keys, unorderedEquals([0, 1]));
    expect(changes[1]!.single.events, [
      LifecycleEvent.deactivated,
      LifecycleEvent.disappeared,
    ]);
    expect(changes[0]!.single.events, [
      LifecycleEvent.appeared,
      LifecycleEvent.activated,
    ]);
    expect(
      changes.values.map((list) => list.single.cause),
      everyElement(LifecycleCause.page),
    );
    expect(nodes['b']!.value.active, isTrue);
    // 重排到非选中位置后 State 仍应保留计数值。
    expect(find.text('a:1', skipOffstage: false), findsOneWidget);

    await show(null, ['b', 'a']);
    expect(nodes['b']!.value.visible, isFalse);
    await show(null, []);
    expect(first.isDisposed, isTrue);
  });

  // 验证父级隐藏约束组合、无 key 子页切换及空列表默认 index: 0 的合法边界。
  testWidgets(
    'stack respects parent boundary, unkeyed children, and empty list',
    (tester) async {
      final nodes = <int, LifecycleController>{};
      final causes = <int, LifecycleCause>{};

      Future<void> show(
        int? index, {
        bool parentHidden = false,
        int count = 2,
      }) => tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LifecycleBoundary(
            constraint: parentHidden
                ? const LifecycleConstraint.hidden()
                : const LifecycleConstraint.active(),
            child: LifecycleIndexedStack(
              index: index,
              onIndexTransition: (i, t) => causes[i] = t.cause,
              children: [
                for (var i = 0; i < count; i++)
                  Builder(
                    builder: (context) {
                      nodes[i] = LifecycleScope.of(context);
                      return Text('item $i');
                    },
                  ),
              ],
            ),
          ),
        ),
      );

      await show(0);
      expect(nodes[0]!.value.active, isTrue);
      expect(nodes[1]!.value.visible, isFalse);
      expect(causes, {
        0: LifecycleCause.widgetTree,
        1: LifecycleCause.widgetTree,
      });
      causes.clear();

      await show(1);
      expect(causes, {
        0: LifecycleCause.page,
        1: LifecycleCause.page,
      });
      expect(nodes[0]!.value.visible, isFalse);
      expect(nodes[1]!.value.active, isTrue);

      await show(1, parentHidden: true);
      expect(nodes[0]!.value.visible, isFalse);
      expect(nodes[1]!.value.visible, isFalse);

      // 与原生 IndexedStack 契约一致：空列表搭配 index: 0 合法且旧节点会被 dispose。
      await show(0, count: 0);
      expect(nodes[0]!.isDisposed, isTrue);
      expect(nodes[1]!.isDisposed, isTrue);
    },
  );

  // 验证初始懒加载、点击、代码切换、换控制器与父级限制。
  testWidgets('Cupertino tabs follow the current controller and parent', (
    tester,
  ) async {
    final old = CupertinoTabController(initialIndex: 1);
    final next = CupertinoTabController();
    addTearDown(old.dispose);
    addTearDown(next.dispose);
    final nodes = <int, LifecycleController>{};
    final changes = <int, LifecycleTransition>{};
    Future<void> show(
      CupertinoTabController controller, {
      bool hidden = false,
    }) async {
      await tester.pumpWidget(
        CupertinoApp(
          home: LifecycleBoundary(
            constraint: hidden
                ? const LifecycleConstraint.hidden()
                : const LifecycleConstraint.active(),
            child: LifecycleCupertinoTabScaffold(
              controller: controller,
              tabBar: CupertinoTabBar(
                items: const [
                  BottomNavigationBarItem(icon: Text('A')),
                  BottomNavigationBarItem(icon: Text('B')),
                ],
              ),
              onTabTransition: (i, t) => changes[i] = t,
              tabBuilder: (context, i) {
                nodes[i] = LifecycleScope.of(context);
                return Text('tab $i');
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(old);
    expect(nodes.keys, [1]);
    expect(changes[1]!.cause, LifecycleCause.widgetTree);
    changes.clear();
    final first = nodes[1]!;
    await tester.tap(find.text('A'));
    await tester.pumpAndSettle();
    expect(first.value.visible, isFalse);
    expect(changes[0]!.cause, LifecycleCause.widgetTree);
    expect(changes[1]!.cause, LifecycleCause.page);
    old.index = 1;
    await tester.pumpAndSettle();
    expect(nodes[1], same(first));
    expect(first.value.active, isTrue);
    await show(next);
    old.index = 0;
    old.index = 1;
    await tester.pumpAndSettle();
    expect(nodes[0]!.value.active, isTrue);
    await show(next, hidden: true);
    expect(nodes[0]!.value.visible, isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(first.isDisposed, isTrue);
  });

  // 验证省略 controller 时支持 currentIndex 初始化、状态恢复、onTap 与 items 缩减 clamp。
  testWidgets(
    'Cupertino tabs manage internal controller, restoration, onTap, and item shrinking',
    (tester) async {
      final nodes = <int, LifecycleController>{};
      final tapped = <int>[];

      Widget buildApp({
        required int itemCount,
        int initialIndex = 1,
      }) => CupertinoApp(
        // 必须由 CupertinoApp 自身开启 restorationScopeId，否则内部 WidgetsApp 会隔断外层根作用域。
        restorationScopeId: 'app',
        home: LifecycleCupertinoTabScaffold(
          restorationId: 'tabs',
          tabBar: CupertinoTabBar(
            currentIndex: initialIndex,
            onTap: tapped.add,
            items: [
              for (var i = 0; i < itemCount; i++)
                BottomNavigationBarItem(icon: Text('T$i')),
            ],
          ),
          tabBuilder: (context, i) {
            nodes[i] = LifecycleScope.of(context);
            return Text('body $i');
          },
        ),
      );

      await tester.pumpWidget(buildApp(itemCount: 3, initialIndex: 1));
      await tester.pumpAndSettle();
      expect(nodes.keys, [1]);
      expect(nodes[1]!.value.active, isTrue);

      await tester.tap(find.text('T2'));
      await tester.pumpAndSettle();
      expect(tapped, [2]);
      expect(nodes[1]!.value.visible, isFalse);
      expect(nodes[2]!.value.active, isTrue);

      final saved = await tester.getRestorationData();
      // 清空旧引用，确保后续断言验证的是状态恢复后重建的新活跃节点。
      nodes.clear();
      await tester.restartAndRestore();
      expect(nodes.keys, [2]);
      expect(nodes[2]!.value.active, isTrue);

      // 缩减 tabBar.items 后原生 scaffold 会 clamp 当前 index，生命周期应同步到新尾项。
      await tester.pumpWidget(buildApp(itemCount: 2, initialIndex: 0));
      await tester.pumpAndSettle();
      expect(nodes[1]!.value.active, isTrue);
      // 用旧的三页快照恢复两页布局，首次构建之前必须修正越界索引。
      nodes.clear();
      await tester.restoreFrom(saved);
      await tester.pumpAndSettle();
      expect(nodes[1]!.value.active, isTrue);
      expect(
        tester
            .widget<CupertinoTabScaffold>(find.byType(CupertinoTabScaffold))
            .controller!
            .index,
        1,
      );
    },
  );

  // 反复切换内外部控制器，确认恢复注册、缩容及外部对象所有权。
  testWidgets('switches controller ownership with restoration enabled', (
    tester,
  ) async {
    final external = CupertinoTabController(initialIndex: 2);
    addTearDown(external.dispose);
    Future<void> show(
      CupertinoTabController? controller,
      int count,
      int expected,
    ) async {
      await tester.pumpWidget(
        CupertinoApp(
          restorationScopeId: 'app',
          home: LifecycleCupertinoTabScaffold(
            restorationId: 'tabs',
            controller: controller,
            tabBar: CupertinoTabBar(
              currentIndex: 1,
              items: [
                for (var i = 0; i < count; i++)
                  BottomNavigationBarItem(icon: Text('T$i')),
              ],
            ),
            tabBuilder: (_, i) => Text('body $i'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('body $expected'), findsOneWidget);
    }

    await show(null, 2, 1);
    await show(external, 3, 2);
    // 同一外部控制器缩容时应回退到最后一个可用 Tab。
    await show(external, 2, 1);
    expect(external.index, 1);
    await show(null, 2, 1);
    external.index = 0;
    await tester.pumpAndSettle();
    expect(find.text('body 1'), findsOneWidget);
    await show(external, 2, 0);
    await tester.pumpWidget(const SizedBox());
    external.index = 1;
    expect(external.index, 1);
  });

  // 双向切换只保证各节点内部的有序事件，不假定兄弟间通知顺序。
  testWidgets('orders events per node in both directions', (tester) async {
    final events = <int, List<LifecycleEvent>>{};
    for (final (step, index) in [0, 1, 0].indexed) {
      events.clear();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LifecycleIndexedStack(
            index: index,
            children: const [SizedBox(), SizedBox()],
            onIndexTransition: (i, t) => (events[i] ??= []).addAll(t.events),
          ),
        ),
      );
      if (step == 0) {
        // 首次挂载选中页也应按固定顺序发出 created -> appeared -> activated。
        expect(events[index], [
          LifecycleEvent.created,
          LifecycleEvent.appeared,
          LifecycleEvent.activated,
        ]);
        expect(events[1 - index], [LifecycleEvent.created]);
        continue;
      }
      expect(events[index], [
        LifecycleEvent.appeared,
        LifecycleEvent.activated,
      ]);
      expect(events[1 - index], [
        LifecycleEvent.deactivated,
        LifecycleEvent.disappeared,
      ]);
    }
  });
}
