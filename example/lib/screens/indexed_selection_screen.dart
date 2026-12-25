/*
 * 演示 LifecycleCupertinoTabScaffold 与 LifecycleIndexedStack 的组合行为。
 *
 * 外层按需构建并保留已访问的 Cupertino Tab，内层 IndexedStack 保留所有子页并仅激活选中页。
 * 页面将两层 Transition 都写入共享 DemoLog，便于观察父子离散约束如何叠加。
 */
import 'package:cupertino_ui/cupertino_ui.dart' as ios;
import 'package:lifecycle/lifecycle.dart';
import 'package:material_ui/material_ui.dart';

import '../logging/demo_log.dart';
import '../widgets/demo_scaffold.dart';
import '../widgets/demo_widgets.dart';
import '../widgets/lifecycle_status_card.dart';

/// 展示 Cupertino Tab 与 IndexedStack 组合生命周期的页面。
class IndexedSelectionScreen extends StatefulWidget {
  const IndexedSelectionScreen({super.key, required this.log});

  final DemoLog log;

  @override
  State<IndexedSelectionScreen> createState() => _IndexedSelectionScreenState();
}

class _IndexedSelectionScreenState extends State<IndexedSelectionScreen> {
  final _tabs = ios.CupertinoTabController();
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return DemoScaffold(
      title: 'Indexed selection',
      log: widget.log,
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: DemoInstructions(
              action: 'switch the stack page, then toggle Cupertino tabs.',
              expected:
                  'hidden pages remain mounted without losing selection while their lifecycle becomes hidden.',
            ),
          ),
          Expanded(
            // MaterialApp 默认不注册 CupertinoLocalizations，显式注入避免 TabBar 缺少本地化资源。
            child: Localizations.override(
              context: context,
              delegates: const [ios.DefaultCupertinoLocalizations.delegate],
              child: LifecycleCupertinoTabScaffold(
                controller: _tabs,
                onTabTransition: (index, transition) =>
                    widget.log.record('cupertino tab $index', transition),
                tabBar: ios.CupertinoTabBar(
                  items: const [
                    BottomNavigationBarItem(
                      icon: Icon(Icons.layers),
                      label: 'Stack',
                    ),
                    BottomNavigationBarItem(
                      icon: Icon(Icons.person),
                      label: 'Profile',
                    ),
                  ],
                ),
                tabBuilder: (_, tab) => Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: tab == 1
                          ? const LifecycleStatusCard(label: 'Profile')
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                LifecycleIndexedStack(
                                  index: _index,
                                  onIndexTransition: (index, transition) =>
                                      widget.log.record(
                                        'stack page $index',
                                        transition,
                                      ),
                                  children: const [
                                    LifecycleStatusCard(label: 'Page A'),
                                    LifecycleStatusCard(label: 'Page B'),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _index = 1 - _index),
                                  child: const Text('Switch page'),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }
}
