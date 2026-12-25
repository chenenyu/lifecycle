/*
 * 为 Flutter PageView 的每个已实例化页面安装可组合生命周期节点。
 *
 * PageController.page 决定相邻页面的可见比例；拖动中页面保持 visible，滚动结束且命中
 * 选中页后才 active。稳定 page ID 与 findChildIndex 配对，规避列表重排时
 * State 和生命周期身份错配；Controller 替换时会迁移监听并重新同步初始页。
 */
// ignore_for_file: prefer_initializing_formals

import 'package:flutter/widgets.dart';

import '../core/lifecycle_event.dart';
import 'indexed_lifecycle_scope.dart';

/// Produces a stable identity for a lazily built page.
typedef LifecyclePageIdBuilder = Object Function(int index);

/// Resolves the current index of a stable page identity after reordering.
typedef LifecyclePageIndexResolver = int? Function(Object pageId);

class _LifecyclePageKey extends ValueKey<Object> {
  const _LifecyclePageKey(super.value);
}

/// A PageView whose children inherit composable page lifecycle scopes.
class LifecyclePageView extends StatefulWidget {
  /// Creates a lifecycle PageView from a fixed list of [children].
  const LifecyclePageView({
    super.key,
    required this.controller,
    required List<Widget> children,
    this.pageIdBuilder,
    this.findPageIndex,
    this.onPageChanged,
    this.onPageTransition,
    this.scrollDirection = Axis.horizontal,
    this.reverse = false,
    this.physics,
    this.pageSnapping = true,
    this.allowImplicitScrolling = false,
    this.padEnds = true,
  }) : children = children,
       itemBuilder = null,
       itemCount = children.length;

  /// Creates a lazy lifecycle PageView.
  const LifecyclePageView.builder({
    super.key,
    required this.controller,
    required this.itemCount,
    required IndexedWidgetBuilder this.itemBuilder,
    this.pageIdBuilder,
    this.findPageIndex,
    this.onPageChanged,
    this.onPageTransition,
    this.scrollDirection = Axis.horizontal,
    this.reverse = false,
    this.physics,
    this.pageSnapping = true,
    this.allowImplicitScrolling = false,
    this.padEnds = true,
  }) : assert(itemCount >= 0),
       children = null;

  /// Page controller used by both scrolling and lifecycle calculation.
  /// Use a dedicated controller per view. During a transient overlap this
  /// view follows its own scroll metrics instead of reading controller.page.
  final PageController controller;

  /// Fixed child list, or null for the builder constructor.
  final List<Widget>? children;

  /// Lazy item builder, or null for the fixed-list constructor.
  final IndexedWidgetBuilder? itemBuilder;

  /// Number of pages available to the view.
  final int itemCount;

  /// Optional stable ID builder for lazy or reorderable pages.
  final LifecyclePageIdBuilder? pageIdBuilder;

  /// Reverse lookup paired with [pageIdBuilder] when order can change.
  final LifecyclePageIndexResolver? findPageIndex;

  /// Called when the centered page changes.
  final ValueChanged<int>? onPageChanged;

  /// Called for lifecycle transitions from instantiated pages.
  final IndexedLifecycleTransitionCallback? onPageTransition;

  /// Axis along which pages scroll.
  final Axis scrollDirection;

  /// Whether the page order is reversed along [scrollDirection].
  final bool reverse;

  /// Scroll physics forwarded to Flutter's PageView.
  final ScrollPhysics? physics;

  /// Whether scrolling settles on page boundaries.
  final bool pageSnapping;

  /// Whether accessibility focus may implicitly scroll to a page.
  final bool allowImplicitScrolling;

  /// Whether the first and last pages are centered in the viewport.
  final bool padEnds;

  @override
  State<LifecyclePageView> createState() => _LifecyclePageViewState();
}

class _LifecyclePageViewState extends State<LifecyclePageView> {
  late final _registry = IndexedLifecycleRegistry(_position);
  int? _selectedIndex;
  double? _lastPage;
  bool _scrolling = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncPages);
    _syncAfterLayout();
  }

  @override
  void didUpdateWidget(LifecyclePageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = oldWidget.controller != widget.controller;
    if (changed) {
      oldWidget.controller.removeListener(_syncPages);
      _selectedIndex = null;
      _lastPage = null;
      _scrolling = false;
      widget.controller.addListener(_syncPages);
    }
    if (changed || oldWidget.itemCount != widget.itemCount) _syncAfterLayout();
  }

  void _syncAfterLayout() {
    final controller = widget.controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(controller, widget.controller)) return;
      _confirmPage();
    });
  }

  void _confirmPage() {
    if (!_scrolling) _selectedIndex = _page.round();
    _syncPages();
  }

  double get _page {
    if (widget.itemCount == 0) return 0;
    // PageStorage 或新布局可能改变实际页而不触发 onPageChanged。
    final controller = widget.controller;
    final count = controller.positions.length;
    if (count == 1) _lastPage = controller.page;
    final actual = count == 0 ? null : _lastPage;
    return (actual ?? controller.initialPage.toDouble())
        .clamp(0.0, (widget.itemCount - 1).toDouble())
        .toDouble();
  }

  IndexedPosition _position() {
    final page = _page;
    // jumpToPage 先通知位置再发 ScrollStart，不能在位置变化时提前激活目标页。
    return (
      page: page,
      activeIndex: _scrolling ? null : _selectedIndex ?? page.round(),
    );
  }

  Object _pageId(int index, Widget child) {
    return widget.pageIdBuilder?.call(index) ?? child.key ?? index;
  }

  int? _findChildIndex(Key key) {
    if (key is! _LifecyclePageKey) return null;
    final resolver = widget.findPageIndex;
    if (resolver != null) {
      final index = resolver(key.value);
      if (index == null || index < 0 || index >= widget.itemCount) return null;
      return index;
    }

    final children = widget.children;
    if (children == null) return null;
    for (var index = 0; index < children.length; index++) {
      if (_pageId(index, children[index]) == key.value) return index;
    }
    return null;
  }

  void _syncPages() {
    if (!mounted) return;
    _registry.syncAll();
  }

  // 通知中的 PageMetrics 副本没有扣除超宽页面的居中偏移。重叠时按通知
  // 来源找到本视图的实际 PagePosition，让 Flutter 自己完成页码换算。
  void _syncOverlappingPage(BuildContext? source, PageMetrics metrics) {
    if (metrics.viewportFraction <= 1) {
      _lastPage = metrics.page ?? _lastPage;
      return;
    }
    for (final position in widget.controller.positions) {
      if (source == null ||
          !identical(position.context.notificationContext, source)) {
        continue;
      }
      if (position.hasContentDimensions && position is PageMetrics) {
        _lastPage = (position as PageMetrics).page ?? _lastPage;
      }
      return;
    }
  }

  bool _handleMetricsNotification(ScrollMetricsNotification notification) {
    final metrics = notification.metrics;
    if (notification.depth != 0 || metrics is! PageMetrics) return false;
    // PageStorage 恢复只更新布局尺寸时没有 ScrollStart/End。重叠期间仅有
    // 该视图的 metrics 能确定恢复位置；拖动中仍等到 ScrollEnd 才激活。
    if (widget.controller.positions.length > 1) {
      _syncOverlappingPage(notification.context, metrics);
    }
    _confirmPage();
    return false;
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    // 只处理本 PageView 的 PageMetrics，忽略页面内部嵌套 Scrollable 的通知。
    final metrics = notification.metrics;
    if (notification.depth != 0 || metrics is! PageMetrics) {
      return false;
    }
    // 多个位置跨帧共存时 controller.page 不可读，detach 也不一定会通知。
    // 只采纳当前 PageView 冒泡的进度，避免其他视图的滚动污染选中索引。
    final overlap = widget.controller.positions.length > 1;
    if (overlap) _syncOverlappingPage(notification.context, metrics);
    if (notification is ScrollStartNotification) {
      _scrolling = true;
    } else if (notification is ScrollEndNotification) {
      _scrolling = false;
      _selectedIndex = _page.round();
    } else if (!overlap || notification is! ScrollUpdateNotification) {
      // 单一位置的连续位移已经由 PageController 监听器处理。
      return false;
    }
    _syncPages();
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: _handleMetricsNotification,
      child: NotificationListener<ScrollNotification>(
        onNotification: _handleScrollNotification,
        child: _buildPageView(),
      ),
    );
  }

  Widget _buildPageView() {
    return PageView.builder(
      controller: widget.controller,
      itemCount: widget.itemCount,
      scrollDirection: widget.scrollDirection,
      reverse: widget.reverse,
      physics: widget.physics,
      pageSnapping: widget.pageSnapping,
      allowImplicitScrolling: widget.allowImplicitScrolling,
      padEnds: widget.padEnds,
      onPageChanged: widget.onPageChanged,
      findChildIndexCallback: _findChildIndex,
      itemBuilder: (context, index) {
        final child =
            widget.children?[index] ?? widget.itemBuilder!.call(context, index);
        final id = _pageId(index, child);
        return IndexedLifecycleScope(
          key: _LifecyclePageKey(id),
          index: index,
          registry: _registry,
          cause: LifecycleCause.page,
          onTransition: widget.onPageTransition,
          child: child,
        );
      },
    );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncPages);
    super.dispose();
  }
}
