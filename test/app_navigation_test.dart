/*
 * App 根节点与 Navigator 路由生命周期的 Widget 回归测试。
 *
 * 覆盖 opaque/非 opaque 路由、替换移除、Navigator 2.0、嵌套 Navigator、Controller
 * 替换和 Boundary/Mixin 消费方式，验证路由历史、遮挡规则及 App 状态能组合成一致事件。
 */
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifecycle/lifecycle.dart';

import 'test_support.dart';

void main() {
  group('widget lifecycle APIs', () {
    // 仅快照变化应走节点监听，不重建读取 Scope 的普通组件或 Mixin。
    // 更换 Controller 身份时仍要重新解析父级并接收新父级的通知。
    testWidgets('scope separates identity from snapshot dependencies', (
      tester,
    ) async {
      final first = LifecycleController()..attach();
      final next = LifecycleController(
        constraint: const LifecycleConstraint.hidden(),
      )..attach();
      addTearDown(first.dispose);
      addTearDown(next.dispose);
      final lookups = <LifecycleController>[];
      final log = LifecycleEventLog();
      final phases = <LifecyclePhase>[];
      var mixinBuilds = 0;
      final child = Column(
        textDirection: TextDirection.ltr,
        children: [
          Builder(
            builder: (context) {
              lookups.add(LifecycleScope.of(context));
              return const SizedBox();
            },
          ),
          _MixinProbe(log: log, onBuild: () => mixinBuilds++),
          LifecycleListener(
            onTransition: (t) => phases.add(t.current.phase),
            child: const SizedBox(),
          ),
        ],
      );
      Widget tree(LifecycleController parent) =>
          LifecycleScope(controller: parent, child: child);
      await tester.pumpWidget(tree(first));
      first.updateLocal(constraint: const LifecycleConstraint.hidden());
      await tester.pumpWidget(tree(first));
      expect(lookups, [first]);
      expect(mixinBuilds, 1);
      expect(phases, [LifecyclePhase.active, LifecyclePhase.hidden]);
      expect(log['mixin'], [...createdAndActive, ...hiddenFromActive]);

      await tester.pumpWidget(tree(next));
      expect(lookups, [first, next]);
      expect(mixinBuilds, 2);
      first.updateLocal(constraint: const LifecycleConstraint.active());
      expect(phases.last, LifecyclePhase.hidden);
      next.updateLocal(constraint: const LifecycleConstraint.active());
      expect(phases.last, LifecyclePhase.active);
      expect(log['mixin'].last, LifecycleEvent.activated);
    });

    // 祖先边界更新后复用同一个 child，Builder 仍要在当帧刷新，不补一次冗余刷新。
    testWidgets('boundary refreshes a retained builder in the same frame', (tester) async {
      final phases = <LifecyclePhase>[];
      final child = LifecycleBuilder(builder: (_, value) {
        phases.add(value.phase);
        return const SizedBox();
      });
      await tester.pumpWidget(LifecycleBoundary(child: child));
      await tester.pumpWidget(LifecycleBoundary(
        constraint: const LifecycleConstraint.hidden(),
        child: child,
      ));
      expect(phases, [LifecyclePhase.active, LifecyclePhase.hidden]);
      await tester.pump();
      expect(phases, hasLength(2));
    });

    // 兄弟节点在 finalizeTree 中连续更新共享父级，仍挂载的 Builder 只能合帧刷新一次。
    testWidgets('builder coalesces updates during sibling disposal', (
      tester,
    ) async {
      final parent = LifecycleController()..attach();
      addTearDown(parent.dispose);
      final phases = <LifecyclePhase>[];
      final builder = LifecycleBuilder(
        builder: (_, value) {
          phases.add(value.phase);
          return const SizedBox();
        },
      );
      Widget tree(bool show) => LifecycleScope(
        controller: parent,
        child: Stack(
          textDirection: TextDirection.ltr,
          children: [
            builder,
            if (show)
              LifecycleListener(
                onEvent: (event, _) {
                  if (event != LifecycleEvent.disposed) return;
                  parent.updateLocal(
                    constraint: const LifecycleConstraint.hidden(),
                  );
                  parent.updateLocal(
                    constraint: const LifecycleConstraint.visible(),
                  );
                },
                child: const SizedBox(),
              ),
          ],
        ),
      );
      await tester.pumpWidget(tree(true));
      await tester.pumpWidget(tree(false));
      expect(tester.takeException(), isNull);
      await tester.pump();
      expect(phases, [LifecyclePhase.active, LifecyclePhase.visible]);
      // 动画阶段的通知应赶上当前帧，不应一律延迟。
      tester.binding.scheduleFrameCallback((_) {
        parent.updateLocal(constraint: const LifecycleConstraint.active());
      });
      await tester.pump();
      expect(phases.last, LifecyclePhase.active);
    });

    // 在应用已经 inactive 时创建根节点，首次快照就应与后续状态映射一致。
    testWidgets('app initializes from the current binding state', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      final app = AppLifecycleController();
      addTearDown(app.dispose);
      expect(app.appState, AppLifecycleState.inactive);
      expect(app.value.phase, LifecyclePhase.visible);
      expect(app.lastTransition!.cause, LifecycleCause.app);
    });

    // 在通知中显式销毁也必须注销观察者，并保留唯一的终态和指定原因。
    testWidgets('explicit app disposal unregisters during notification', (
      tester,
    ) async {
      final app = AppLifecycleController();
      final causes = <LifecycleCause>[];
      app.addListener(() {
        causes.add(app.lastTransition!.cause);
        app.disposeWithCause(LifecycleCause.custom);
      });
      app.didChangeAppLifecycleState(AppLifecycleState.inactive);
      expect(tester.binding.removeObserver(app), isFalse);
      expect(causes, [LifecycleCause.app, LifecycleCause.custom]);
      expect(app.value.phase, LifecyclePhase.disposed);
      app.dispose();
    });

    // 验证 LifecycleApp 将 resumed、inactive、hidden 等应用状态映射为确定的事件和原因。
    testWidgets('LifecycleApp maps app states into deterministic events', (
      tester,
    ) async {
      final log = LifecycleEventLog();
      final causes = <LifecycleCause>[];

      await tester.pumpWidget(
        LifecycleApp(
          child: LifecycleListener(
            onTransition: (transition) => causes.add(transition.cause),
            onEvent: (event, _) => log.add('app', event),
            child: const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();

      expect(log['app'], createdAndActive);
      expect(causes, everyElement(LifecycleCause.widgetTree));
      log.clear();
      causes.clear();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();

      expect(log['app'], [
        LifecycleEvent.deactivated,
        LifecycleEvent.disappeared,
      ]);
      expect(causes, everyElement(LifecycleCause.app));
      log.clear();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(log['app'], [LifecycleEvent.appeared, LifecycleEvent.activated]);
    });

    // 验证自定义 Boundary 会限制后代状态，并驱动 LifecycleBuilder 显示最新 phase。
    testWidgets(
      'LifecycleBoundary composes state and LifecycleBuilder rebuilds',
      (tester) async {
        final log = LifecycleEventLog();
        final fixtureKey = GlobalKey<_BoundaryFixtureState>();

        await tester.pumpWidget(
          LifecycleApp(
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: _BoundaryFixture(key: fixtureKey, log: log),
            ),
          ),
        );
        await tester.pump();

        expect(log['boundary'], [LifecycleEvent.created]);
        expect(log['child'], [LifecycleEvent.created]);
        expect(find.text('hidden'), findsOneWidget);
        log.clear();

        fixtureKey.currentState!.show();
        await tester.pump();

        expect(log['boundary'], [
          LifecycleEvent.appeared,
          LifecycleEvent.activated,
        ]);
        expect(log['child'], [
          LifecycleEvent.appeared,
          LifecycleEvent.activated,
        ]);
        expect(find.text('active'), findsOneWidget);
        log.clear();

        fixtureKey.currentState!.setInactive();
        await tester.pump();
        expect(log['boundary'], [LifecycleEvent.deactivated]);
        expect(log['child'], [LifecycleEvent.deactivated]);
        expect(find.text('visible'), findsOneWidget);
      },
    );

    // 验证 LifecycleStateMixin 在 State 挂载和移除时收到完整的创建与销毁事件。
    testWidgets('LifecycleStateMixin receives creation and disposal events', (
      tester,
    ) async {
      final log = LifecycleEventLog();

      await tester.pumpWidget(LifecycleApp(child: _MixinProbe(log: log)));
      await tester.pump();
      expect(log['mixin'], createdAndActive);

      log.clear();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(log['mixin'], disposedFromActive);
      expect(
        log.transitions('mixin').last.current.appState,
        AppLifecycleState.resumed,
      );
    });

    // 验证 Boundary 更新使用调用方指定的 cause，而不是丢失为默认 custom。
    testWidgets('LifecycleBoundary preserves a custom transition cause', (
      tester,
    ) async {
      final causes = <LifecycleCause>[];
      final fixtureKey = GlobalKey<_BoundaryFixtureState>();

      await tester.pumpWidget(
        LifecycleApp(
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: _BoundaryFixture(
              key: fixtureKey,
              log: LifecycleEventLog(),
              cause: LifecycleCause.route,
              causes: causes,
            ),
          ),
        ),
      );
      await tester.pump();
      causes.clear();

      fixtureKey.currentState!.show();
      await tester.pump();

      expect(causes, contains(LifecycleCause.route));
    });

    // 验证 Scope 在缺失时可安全返回 null、of 会明确失败，存在时则返回同一个 controller。
    testWidgets('LifecycleScope lookup distinguishes absent and present scope',
        (
      tester,
    ) async {
      LifecycleController? maybeWithoutScope;

      await tester.pumpWidget(
        Builder(
          builder: (context) {
            maybeWithoutScope = LifecycleScope.maybeOf(context);
            expect(() => LifecycleScope.of(context), throwsAssertionError);
            return const SizedBox.shrink();
          },
        ),
      );
      expect(maybeWithoutScope, isNull);

      final controller = LifecycleController()..attach();
      addTearDown(controller.dispose);
      LifecycleController? resolved;
      await tester.pumpWidget(
        LifecycleScope(
          controller: controller,
          child: Builder(
            builder: (context) {
              resolved = LifecycleScope.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(resolved, same(controller));
    });

    // 验证 Mixin 的默认空回调无需覆写即可使用，并能通过 lifecycle getter 读取当前状态。
    testWidgets('LifecycleStateMixin default callbacks and getter are safe', (
      tester,
    ) async {
      await tester.pumpWidget(
        const LifecycleApp(
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: _DefaultMixinProbe(),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('active'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    // 验证 Builder 从树中移除时不会因终止 transition 在 dispose 阶段调用 setState。
    testWidgets('LifecycleBuilder can be removed without a terminal rebuild', (
      tester,
    ) async {
      var buildCount = 0;
      await tester.pumpWidget(
        LifecycleApp(
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: LifecycleBuilder(
              builder: (context, lifecycle) {
                buildCount++;
                return Text(lifecycle.phase.name);
              },
            ),
          ),
        ),
      );
      await tester.pump();
      final countBeforeRemoval = buildCount;

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(buildCount, countBeforeRemoval);
      expect(tester.takeException(), isNull);
    });

    // 验证 LifecycleListener 从 Widget 树移除时会收到最终 disposed 事件序列。
    testWidgets('LifecycleListener emits disposed when removed', (
      tester,
    ) async {
      final log = LifecycleEventLog();

      await tester.pumpWidget(
        LifecycleApp(
          child: LifecycleProbe(name: 'listener', log: log),
        ),
      );
      await tester.pump();
      log.clear();

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(log['listener'], disposedFromActive);
      final terminal = log.transitions('listener').last;
      expect(terminal.current.phase, LifecyclePhase.disposed);
      expect(terminal.current.appState, AppLifecycleState.resumed);
    });

    // 验证 LifecycleApp 可使用外部 controller，并在热替换 controller 后正确迁移子节点状态。
    testWidgets('LifecycleApp supports an external controller and hot swap', (
      tester,
    ) async {
      final external = AppLifecycleController(debugLabel: 'external');
      addTearDown(external.dispose);
      final log = LifecycleEventLog();
      LifecycleController? capturedController;

      Widget child() => Builder(
            builder: (context) {
              capturedController = LifecycleScope.of(context);
              return LifecycleProbe(name: 'swap', log: log);
            },
          );

      await tester.pumpWidget(LifecycleApp(child: child()));
      await tester.pump();
      expect(capturedController, isA<AppLifecycleController>());
      log.clear();

      await tester.pumpWidget(
        LifecycleApp(controller: external, child: child()),
      );
      await tester.pump();

      expect(capturedController, same(external));
      expect(log['swap'], [
        LifecycleEvent.deactivated,
        LifecycleEvent.disappeared,
        LifecycleEvent.appeared,
        LifecycleEvent.activated,
      ]);
    });

    // 验证 paused 和 detached 都映射为 hidden，同时保留最近的原始 AppLifecycleState。
    testWidgets('AppLifecycleController maps paused and detached states', (
      tester,
    ) async {
      final controller = AppLifecycleController();
      addTearDown(controller.dispose);

      expect(controller.appState, AppLifecycleState.resumed);
      controller.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(controller.value.phase, LifecyclePhase.hidden);
      expect(controller.appState, AppLifecycleState.paused);

      controller.didChangeAppLifecycleState(AppLifecycleState.detached);
      expect(controller.appState, AppLifecycleState.detached);
    });

    // 验证 NavigatorLifecycleScope 更换 controller 时旧树隐藏、新树接管当前 Route。
    testWidgets('NavigatorLifecycleScope migrates between controllers', (
      tester,
    ) async {
      final first = NavigatorLifecycleController();
      final second = NavigatorLifecycleController();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final fixtureKey = GlobalKey<_NavigationScopeSwapFixtureState>();

      await tester.pumpWidget(
        LifecycleApp(
          child: _NavigationScopeSwapFixture(
            key: fixtureKey,
            first: first,
            second: second,
          ),
        ),
      );
      await tester.pump();
      expect(first.lifecycle.phase, LifecyclePhase.active);

      fixtureKey.currentState!.swap();
      await tester.pump();
      expect(first.lifecycle.phase, LifecyclePhase.hidden);
      expect(second.lifecycle.phase, LifecyclePhase.active);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(second.lifecycle.phase, LifecyclePhase.hidden);
    });

    // 验证 Navigator controller 不变而外层 Scope 更换时，根节点会 reparent 到新父状态。
    testWidgets('NavigatorLifecycleScope reparents when its parent changes', (
      tester,
    ) async {
      final visibleParent = LifecycleController()..attach();
      final hiddenParent = LifecycleController(
        constraint: const LifecycleConstraint.hidden(),
      )..attach();
      final navigation = NavigatorLifecycleController();
      addTearDown(visibleParent.dispose);
      addTearDown(hiddenParent.dispose);
      addTearDown(navigation.dispose);
      final fixtureKey = GlobalKey<_NavigatorParentSwapFixtureState>();

      await tester.pumpWidget(
        _NavigatorParentSwapFixture(
          key: fixtureKey,
          visibleParent: visibleParent,
          hiddenParent: hiddenParent,
          navigation: navigation,
        ),
      );
      await tester.pump();
      expect(navigation.lifecycle.phase, LifecyclePhase.active);

      fixtureKey.currentState!.useHiddenParent();
      await tester.pump();
      expect(navigation.lifecycle.phase, LifecyclePhase.hidden);

      hiddenParent.updateLocal(
        constraint: const LifecycleConstraint.active(),
      );
      expect(navigation.lifecycle.phase, LifecyclePhase.active);
    });

    // 验证 Navigator 销毁后，仍在重建的 Route 子树不会挂到已销毁的 unknown controller。
    testWidgets('falls back safely when a disposed Navigator resolves a route',
        (
      tester,
    ) async {
      final navigation = NavigatorLifecycleController();
      final fixtureKey = GlobalKey<_DisposedNavigatorResolverFixtureState>();
      addTearDown(navigation.dispose);

      await tester.pumpWidget(
        LifecycleApp(
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: _DisposedNavigatorResolverFixture(
              key: fixtureKey,
              navigation: navigation,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      navigation.dispose();
      fixtureKey.currentState!.rebuildRouteTree();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });

  group('Navigator lifecycle', () {
    // Observer 仍绑定到真实 Navigator 时也不能通过已销毁的控制器删除路由。
    testWidgets('disposed controller cannot remove a live route', (
      tester,
    ) async {
      final navigation = _testNavigation();
      await tester.pumpWidget(
        lifecycleTestApp(navigation: navigation, home: const Text('root')),
      );
      final route = navigation.routes.single;
      navigation.dispose();
      expect(navigation.navigator, isNotNull);
      expect(() => navigation.removeRoute(route), throwsStateError);
      expect(route.isCurrent, isTrue);
    });

    // 验证压入不透明页面会隐藏旧页面，弹出后旧页面按 appeared、activated 顺序恢复。
    testWidgets('dispatches opaque page push and pop', (tester) async {
      final navigation = _testNavigation();
      final navigatorKey = GlobalKey<NavigatorState>();
      final log = LifecycleEventLog();

      await tester.pumpWidget(
        lifecycleTestApp(
          navigation: navigation,
          navigatorKey: navigatorKey,
          home: _LifecyclePage(name: 'home', log: log),
        ),
      );
      await tester.pumpAndSettle();
      expect(log['home'], createdAndActive);
      log.clear();

      navigatorKey.currentState!.push<void>(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/details'),
          builder: (_) => _LifecyclePage(name: 'details', log: log),
        ),
      );
      await tester.pumpAndSettle();

      expect(log['home'], hiddenFromActive);
      expect(log['details'], createdAndActive);
      expect(navigation.routeNamed('/details'), isNotNull);
      log.clear();

      navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();

      expect(log['details'], disposedFromActive);
      expect(log['home'], [LifecycleEvent.appeared, LifecycleEvent.activated]);
    });

    // 验证非透明 Dialog 只让下层页面失活而不消失，关闭 Dialog 后页面重新激活。
    testWidgets('keeps the page visible but inactive behind a dialog', (
      tester,
    ) async {
      final navigation = _testNavigation();
      final navigatorKey = GlobalKey<NavigatorState>();
      final log = LifecycleEventLog();

      await tester.pumpWidget(
        lifecycleTestApp(
          navigation: navigation,
          navigatorKey: navigatorKey,
          home: _LifecyclePage(name: 'home', log: log),
        ),
      );
      await tester.pumpAndSettle();
      log.clear();

      showDialog<void>(
        context: navigatorKey.currentContext!,
        routeSettings: const RouteSettings(name: '/dialog'),
        builder: (_) => LifecycleProbe(
          name: 'dialog',
          log: log,
          child: const AlertDialog(content: Text('Dialog')),
        ),
      );
      await tester.pumpAndSettle();

      expect(log['home'], [LifecycleEvent.deactivated]);
      expect(log['dialog'], createdAndActive);
      expect(navigation.routes.length, 2);
      log.clear();

      navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();

      expect(log['dialog'], disposedFromActive);
      final dialogTerminal = log.transitions('dialog').last;
      expect(dialogTerminal.previous.appState, AppLifecycleState.resumed);
      expect(dialogTerminal.current.appState, AppLifecycleState.resumed);
      expect(log['home'], [LifecycleEvent.activated]);
    });

    // 验证 Route replacement、按名称查询和 removeRoute 返回结果均与生命周期历史同步。
    testWidgets('supports replacement and removeRoute results', (tester) async {
      final navigation = _testNavigation();
      final navigatorKey = GlobalKey<NavigatorState>();
      final log = LifecycleEventLog();

      await tester.pumpWidget(
        lifecycleTestApp(
          navigation: navigation,
          navigatorKey: navigatorKey,
          home: _LifecyclePage(name: 'home', log: log),
        ),
      );
      await tester.pumpAndSettle();

      navigatorKey.currentState!.push<void>(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/first'),
          builder: (_) => _LifecyclePage(name: 'first', log: log),
        ),
      );
      await tester.pumpAndSettle();
      log.clear();

      navigatorKey.currentState!.pushReplacement<void, void>(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/replacement'),
          builder: (_) => _LifecyclePage(name: 'replacement', log: log),
        ),
      );
      await tester.pumpAndSettle();

      expect(log['first'], disposedFromActive);
      expect(log['replacement'], createdAndActive);

      final resultRoute = MaterialPageRoute<String>(
        settings: const RouteSettings(name: '/result'),
        builder: (_) => _LifecyclePage(name: 'result', log: log),
      );
      final resultFuture = navigatorKey.currentState!.push<String>(resultRoute);
      await tester.pumpAndSettle();

      navigation.removeRoute<String>(resultRoute, 'completed');
      await tester.pumpAndSettle();

      expect(await resultFuture, 'completed');
      expect(log['result'], [...createdAndActive, ...disposedFromActive]);
      expect(navigation.routeNamed('/result'), isNull);
    });

    // 验证交互式返回手势期间前一 Route 临时可见，手势取消后再次隐藏。
    testWidgets('exposes the previous route during a back gesture', (
      tester,
    ) async {
      final navigation = _testNavigation();
      final navigatorKey = GlobalKey<NavigatorState>();
      final log = LifecycleEventLog();

      await tester.pumpWidget(
        lifecycleTestApp(
          navigation: navigation,
          navigatorKey: navigatorKey,
          home: _LifecyclePage(name: 'home', log: log),
        ),
      );
      await tester.pumpAndSettle();

      final currentRoute = MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/current'),
        builder: (_) => _LifecyclePage(name: 'current', log: log),
      );
      navigatorKey.currentState!.push<void>(currentRoute);
      await tester.pumpAndSettle();
      final previousRoute = navigation.routes.first;
      log.clear();

      navigation.observer.didStartUserGesture(currentRoute, previousRoute);
      await tester.pump();
      expect(log['home'], [LifecycleEvent.appeared]);
      expect(log['current'], isEmpty);
      log.clear();

      navigation.observer.didStopUserGesture();
      await tester.pump();
      expect(log['home'], [LifecycleEvent.disappeared]);
    });

    // 验证嵌套 Navigator 的 Route 绑定各自 controller，不会污染外层路由历史。
    testWidgets('associates nested Navigators with their own controllers', (
      tester,
    ) async {
      final rootNavigation = _testNavigation();
      final nestedNavigation = _testNavigation();
      final log = LifecycleEventLog();

      await tester.pumpWidget(
        lifecycleTestApp(
          navigation: rootNavigation,
          home: NavigatorLifecycleScope(
            controller: nestedNavigation,
            child: Navigator(
              observers: [nestedNavigation.observer],
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                settings: const RouteSettings(name: '/nested'),
                builder: (_) => _LifecyclePage(name: 'nested', log: log),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(log['nested'], createdAndActive);
      expect(rootNavigation.routes.length, 1);
      expect(nestedNavigation.routeNamed('/nested'), isNotNull);
    });

    // 验证声明式 Navigator.pages 增删页面时，Route 生命周期创建、覆盖和销毁保持正确。
    testWidgets('supports Navigator pages additions and removals', (
      tester,
    ) async {
      final navigation = _testNavigation();
      final log = LifecycleEventLog();
      final pagesKey = GlobalKey<_PagesFixtureState>();

      await tester.pumpWidget(
        LifecycleApp(
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: _PagesFixture(
              key: pagesKey,
              navigation: navigation,
              log: log,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(log['page1'], createdAndActive);
      log.clear();

      pagesKey.currentState!.showSecond();
      await tester.pumpAndSettle();
      expect(log['page1'], hiddenFromActive);
      expect(log['page2'], createdAndActive);
      log.clear();

      pagesKey.currentState!.hideSecond();
      await tester.pumpAndSettle();
      expect(log['page2'], disposedFromActive);
      expect(log['page1'], [LifecycleEvent.appeared, LifecycleEvent.activated]);
    });
  });
}

NavigatorLifecycleController _testNavigation() {
  final controller = NavigatorLifecycleController();
  addTearDown(controller.dispose);
  return controller;
}

/// 在两个 Navigator Controller 之间切换，验证旧 Scope 会正确 detach。
class _NavigationScopeSwapFixture extends StatefulWidget {
  const _NavigationScopeSwapFixture({
    super.key,
    required this.first,
    required this.second,
  });

  final NavigatorLifecycleController first;
  final NavigatorLifecycleController second;

  @override
  State<_NavigationScopeSwapFixture> createState() =>
      _NavigationScopeSwapFixtureState();
}

class _NavigationScopeSwapFixtureState
    extends State<_NavigationScopeSwapFixture> {
  bool _useSecond = false;

  void swap() => setState(() => _useSecond = true);

  @override
  Widget build(BuildContext context) {
    return NavigatorLifecycleScope(
      controller: _useSecond ? widget.second : widget.first,
      child: const SizedBox.shrink(),
    );
  }
}

/// 路由测试中统一安装 Probe 的最小页面。
class _LifecyclePage extends StatelessWidget {
  const _LifecyclePage({required this.name, required this.log});

  final String name;
  final LifecycleEventLog log;

  @override
  Widget build(BuildContext context) {
    return LifecycleProbe(
      name: name,
      log: log,
      child: Scaffold(body: Text(name)),
    );
  }
}

/// 通过外部方法切换 Boundary 约束的测试夹具。
class _BoundaryFixture extends StatefulWidget {
  const _BoundaryFixture({
    super.key,
    required this.log,
    this.cause = LifecycleCause.custom,
    this.causes,
  });

  final LifecycleEventLog log;
  final LifecycleCause cause;
  final List<LifecycleCause>? causes;

  @override
  State<_BoundaryFixture> createState() => _BoundaryFixtureState();
}

class _BoundaryFixtureState extends State<_BoundaryFixture> {
  bool visible = false;
  bool active = false;

  void show() => setState(() {
        visible = true;
        active = true;
      });

  void setInactive() => setState(() => active = false);

  @override
  Widget build(BuildContext context) {
    return LifecycleBoundary(
      constraint: !visible
          ? const LifecycleConstraint.hidden()
          : active
              ? const LifecycleConstraint.active()
              : const LifecycleConstraint.visible(),
      cause: widget.cause,
      onTransition: (transition) => widget.causes?.add(transition.cause),
      onEvent: (event, _) => widget.log.add('boundary', event),
      child: LifecycleProbe(
        name: 'child',
        log: widget.log,
        child: LifecycleBuilder(
          builder: (context, lifecycle) => Text(lifecycle.phase.name),
        ),
      ),
    );
  }
}

/// 保留 Navigator Scope 但销毁其 controller，再重建带 ModalRoute 的子树。
class _DisposedNavigatorResolverFixture extends StatefulWidget {
  const _DisposedNavigatorResolverFixture({
    super.key,
    required this.navigation,
  });

  final NavigatorLifecycleController navigation;

  @override
  State<_DisposedNavigatorResolverFixture> createState() =>
      _DisposedNavigatorResolverFixtureState();
}

class _DisposedNavigatorResolverFixtureState
    extends State<_DisposedNavigatorResolverFixture> {
  int _version = 0;

  void rebuildRouteTree() => setState(() => _version++);

  @override
  Widget build(BuildContext context) {
    return NavigatorLifecycleScope(
      controller: widget.navigation,
      child: Navigator(
        key: ValueKey(_version),
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => LifecycleListener(
            key: ValueKey(_version),
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}

/// 收集 LifecycleStateMixin 回调的测试组件。
class _MixinProbe extends StatefulWidget {
  const _MixinProbe({required this.log, this.onBuild});

  final LifecycleEventLog log;
  final VoidCallback? onBuild;

  @override
  State<_MixinProbe> createState() => _MixinProbeState();
}

class _MixinProbeState extends State<_MixinProbe> with LifecycleStateMixin {
  @override
  void onLifecycleTransition(LifecycleTransition transition) {
    widget.log.addTransition('mixin', transition);
  }

  @override
  void onLifecycleEvent(LifecycleEvent event, LifecycleTransition transition) {
    widget.log.add('mixin', event);
  }

  @override
  Widget build(BuildContext context) {
    widget.onBuild?.call();
    return const SizedBox.shrink();
  }
}

/// 不覆写任何回调，只读取 Mixin getter，用于覆盖默认实现与安全销毁路径。
class _DefaultMixinProbe extends StatefulWidget {
  const _DefaultMixinProbe();

  @override
  State<_DefaultMixinProbe> createState() => _DefaultMixinProbeState();
}

class _DefaultMixinProbeState extends State<_DefaultMixinProbe>
    with LifecycleStateMixin {
  @override
  Widget build(BuildContext context) => Text(lifecycle.phase.name);
}

/// 在两个普通 LifecycleScope 之间迁移同一个 Navigator controller。
class _NavigatorParentSwapFixture extends StatefulWidget {
  const _NavigatorParentSwapFixture({
    super.key,
    required this.visibleParent,
    required this.hiddenParent,
    required this.navigation,
  });

  final LifecycleController visibleParent;
  final LifecycleController hiddenParent;
  final NavigatorLifecycleController navigation;

  @override
  State<_NavigatorParentSwapFixture> createState() =>
      _NavigatorParentSwapFixtureState();
}

class _NavigatorParentSwapFixtureState
    extends State<_NavigatorParentSwapFixture> {
  bool _hidden = false;

  void useHiddenParent() => setState(() => _hidden = true);

  @override
  Widget build(BuildContext context) {
    return LifecycleScope(
      controller: _hidden ? widget.hiddenParent : widget.visibleParent,
      child: NavigatorLifecycleScope(
        controller: widget.navigation,
        child: const SizedBox.shrink(),
      ),
    );
  }
}

/// 通过 Navigator.pages 动态增删声明式路由的夹具。
class _PagesFixture extends StatefulWidget {
  const _PagesFixture({super.key, required this.navigation, required this.log});

  final NavigatorLifecycleController navigation;
  final LifecycleEventLog log;

  @override
  State<_PagesFixture> createState() => _PagesFixtureState();
}

class _PagesFixtureState extends State<_PagesFixture> {
  bool _showSecond = false;

  void showSecond() => setState(() => _showSecond = true);

  void hideSecond() => setState(() => _showSecond = false);

  @override
  Widget build(BuildContext context) {
    return NavigatorLifecycleScope(
      controller: widget.navigation,
      child: Navigator(
        observers: [widget.navigation.observer],
        pages: [
          MaterialPage<void>(
            key: const ValueKey('page1'),
            name: '/page1',
            child: _LifecyclePage(name: 'page1', log: widget.log),
          ),
          if (_showSecond)
            MaterialPage<void>(
              key: const ValueKey('page2'),
              name: '/page2',
              child: _LifecyclePage(name: 'page2', log: widget.log),
            ),
        ],
        onDidRemovePage: (page) {
          if (page.name == '/page2' && _showSecond) {
            hideSecond();
          }
        },
      ),
    );
  }
}
