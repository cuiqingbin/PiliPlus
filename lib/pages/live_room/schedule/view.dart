import 'dart:io' show Platform;
import 'dart:math' show max, min;

import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/main.dart' show webViewEnvironment;
import 'package:PiliPlus/models_new/live/live_room_tab/item.dart';
import 'package:PiliPlus/plugin/linux_webview.dart';
import 'package:PiliPlus/utils/app_scheme.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:PiliPlus/utils/theme_utils.dart';
import 'package:flutter/foundation.dart' show Factory;
import 'package:flutter/gestures.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class LiveSchedulePanel extends StatefulWidget {
  const LiveSchedulePanel({
    super.key,
    required this.tabs,
    this.initialIndex = 0,
  });

  final List<LiveRoomScheduleTab> tabs;
  final int initialIndex;

  static const _tabHeight = 46.0;

  static Future<void> show(
    BuildContext context, {
    required List<LiveRoomScheduleTab> tabs,
    int initialIndex = 0,
  }) {
    if (tabs.isEmpty) {
      return Future.value();
    }
    final darkTheme = ThemeUtils.darkTheme;
    final bgColor =
        darkTheme.bottomSheetTheme.backgroundColor ??
        darkTheme.colorScheme.surfaceContainerLow;
    return showModalBottomSheet(
      context: context,
      useSafeArea: false,
      isScrollControlled: true,
      enableDrag: false,
      barrierColor: Colors.transparent,
      backgroundColor: bgColor,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: Style.bottomSheetRadius,
      ),
      constraints: const BoxConstraints(maxWidth: double.infinity),
      builder: (context) {
        final size = MediaQuery.sizeOf(context);
        final padding = MediaQuery.viewPaddingOf(context);
        // Sit fully below the 16:9 player (LiveRoomPage._buildPH), with a small
        // gap so the tab bar does not cover the picture.
        const gap = 12.0;
        final maxAllowed = max(0.0, size.height - padding.top);
        final videoHeight = size.width / Style.aspectRatio16x9;
        final videoBottom = padding.top + kToolbarHeight + videoHeight;
        final available = size.height - videoBottom - gap;
        final preferredHeight = size.height > size.width
            ? available
            : min(size.height * 0.55, size.height - padding.vertical);
        final sheetHeight = min(maxAllowed, max(240.0, preferredHeight));
        final sheetWidth = size.shortestSide > 600
            ? min(520.0, size.width)
            : size.width;
        return Theme(
          data: darkTheme,
          child: SizedBox(
            height: sheetHeight,
            width: sheetWidth,
            child: SafeArea(
              top: false,
              child: LiveSchedulePanel(
                tabs: tabs,
                initialIndex: initialIndex.clamp(0, tabs.length - 1),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  State<LiveSchedulePanel> createState() => _LiveSchedulePanelState();
}

class _LiveSchedulePanelState extends State<LiveSchedulePanel>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late int _currentIndex;
  late final Set<int> _loadedTabs;
  late final List<bool> _canGoBackList;
  late final List<Future<void> Function()?> _goBackHandlers;

  bool get _showBack => _canGoBackList[_currentIndex];

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _loadedTabs = {_currentIndex};
    _canGoBackList = List<bool>.filled(widget.tabs.length, false);
    _goBackHandlers = List<Future<void> Function()?>.filled(
      widget.tabs.length,
      null,
    );
    _tabController = TabController(
      length: widget.tabs.length,
      vsync: this,
      initialIndex: widget.initialIndex,
    )..addListener(_onTabChanged);
  }

  void _selectTab(int index) {
    if (_currentIndex == index) return;
    setState(() {
      _currentIndex = index;
      _loadedTabs.add(index);
    });
  }

  void _onTabChanged() {
    if (_tabController.index != _currentIndex) {
      _selectTab(_tabController.index);
    }
  }

  Future<void> _onBack() async {
    if (_showBack) {
      await _goBackHandlers[_currentIndex]?.call();
    }
  }

  @override
  void dispose() {
    _tabController
      ..removeListener(_onTabChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final accentColor = colorScheme.vipColor;
    return PopScope(
      canPop: !_showBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _onBack();
        }
      },
      child: Column(
        children: [
          SizedBox(
            height: LiveSchedulePanel._tabHeight,
            child: Row(
              children: [
                if (_showBack)
                  IconButton(
                    tooltip: '返回',
                    onPressed: _onBack,
                    icon: const Icon(Icons.arrow_back, size: 20),
                  ),
                Expanded(
                  child: TabBar(
                    controller: _tabController,
                    onTap: _selectTab,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    dividerHeight: 0,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 14),
                    labelColor: accentColor,
                    unselectedLabelColor: colorScheme.onSurfaceVariant,
                    indicatorColor: accentColor,
                    indicatorSize: TabBarIndicatorSize.label,
                    tabs: widget.tabs.map((e) => Tab(text: e.title)).toList(),
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: Get.back,
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            color: colorScheme.outline.withValues(alpha: 0.2),
          ),
          Expanded(
            child: IndexedStack(
              index: _currentIndex,
              children: [
                for (var i = 0; i < widget.tabs.length; i++)
                  if (_loadedTabs.contains(i))
                    _ScheduleWebView(
                      key: ValueKey(widget.tabs[i].url),
                      url: widget.tabs[i].url,
                      onGoBackReady: (goBack) => _goBackHandlers[i] = goBack,
                      onCanGoBackChanged: (canGoBack) {
                        if (_canGoBackList[i] == canGoBack) {
                          return;
                        }
                        setState(() => _canGoBackList[i] = canGoBack);
                      },
                    )
                  else
                    const SizedBox.shrink(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ScheduleWebView extends StatefulWidget {
  const _ScheduleWebView({
    super.key,
    required this.url,
    required this.onGoBackReady,
    required this.onCanGoBackChanged,
  });

  final String url;
  final ValueChanged<Future<void> Function()> onGoBackReady;
  final ValueChanged<bool> onCanGoBackChanged;

  @override
  State<_ScheduleWebView> createState() => _ScheduleWebViewState();
}

class _ScheduleWebViewState extends State<_ScheduleWebView> {
  InAppWebViewController? _controller;
  LinuxWebviewController? _linuxController;
  double _progress = 0;
  String? _errorMessage;

  static final _settings = InAppWebViewSettings(
    javaScriptEnabled: true,
    forceDark: ForceDark.AUTO,
    useHybridComposition: true,
    algorithmicDarkeningAllowed: true,
    useShouldOverrideUrlLoading: true,
    userAgent: BrowserUa.mob,
    mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
    disableVerticalScroll: false,
    disableHorizontalScroll: false,
    verticalScrollBarEnabled: true,
  );

  static final _gestureRecognizers = {
    const Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
  };

  @override
  void initState() {
    super.initState();
    widget.onGoBackReady(goBack);
  }

  Future<void> goBack() async {
    try {
      if (Platform.isLinux) {
        await _linuxController?.goBack();
        await _notifyHistory();
        return;
      }
      if (await _controller?.canGoBack() == true) {
        await _controller?.goBack();
      }
    } catch (_) {}
  }

  Future<void> _reload() async {
    if (mounted) {
      setState(() {
        _errorMessage = null;
        _progress = 0.05;
      });
    }
    try {
      if (Platform.isLinux) {
        await _linuxController?.reload();
      } else {
        await _controller?.reload();
      }
    } catch (_) {}
  }

  Future<void> _notifyHistory() async {
    try {
      final current = Platform.isLinux
          ? (_linuxController?.currentUrl ?? widget.url)
          : (await _controller?.getUrl())?.toString() ?? widget.url;
      final leftInitialPage = !_samePage(current, widget.url);
      final hasHistory = Platform.isLinux
          ? leftInitialPage
          : leftInitialPage && await _controller?.canGoBack() == true;
      if (mounted) {
        widget.onCanGoBackChanged(hasHistory);
      }
    } catch (_) {}
  }

  static bool _samePage(String a, String b) {
    final ua = Uri.tryParse(a);
    final ub = Uri.tryParse(b);
    if (ua == null || ub == null) {
      return a == b;
    }
    String normPath(String p) =>
        p.length > 1 && p.endsWith('/') ? p.substring(0, p.length - 1) : p;
    return ua.host.toLowerCase() == ub.host.toLowerCase() &&
        normPath(ua.path) == normPath(ub.path) &&
        ua.query == ub.query &&
        ua.fragment == ub.fragment;
  }

  Widget _buildErrorView(ColorScheme colorScheme) {
    return ColoredBox(
      color: colorScheme.surfaceContainerLow,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Icon(
                Icons.error_outline,
                size: 36,
                color: colorScheme.onSurfaceVariant,
              ),
              Text(
                _errorMessage ?? '加载失败',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              FilledButton.tonal(
                onPressed: _reload,
                child: const Text('重新加载'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final Widget webView;
    if (Platform.isLinux) {
      webView = LinuxWebview(
        initialUrl: widget.url,
        userAgent: BrowserUa.mob,
        onWebViewCreated: (controller) {
          _linuxController = controller;
        },
        onUrlChanged: (_) => _notifyHistory(),
        onProgress: (progress) {
          if (mounted) {
            setState(() {
              _progress = progress;
              if (progress >= 1.0) {
                _errorMessage = null;
              }
            });
          }
        },
        onNavigationRequest: (url) {
          final uri = Uri.tryParse(url);
          final scheme = uri?.scheme.toLowerCase() ?? '';
          if (scheme.isNotEmpty &&
              scheme != 'http' &&
              scheme != 'https' &&
              scheme != 'about' &&
              scheme != 'blob' &&
              scheme != 'data') {
            PiliScheme.routePushFromUrl(url);
          }
        },
        onLoadFailed: (url, error) {
          if (mounted) {
            setState(() {
              _progress = 1.0;
              _errorMessage = error.isNotEmpty ? error : '加载失败';
            });
          }
        },
      );
    } else {
      webView = InAppWebView(
        webViewEnvironment: webViewEnvironment,
        initialSettings: _settings,
        gestureRecognizers: _gestureRecognizers,
        initialUrlRequest: URLRequest(
          url: WebUri.uri(Uri.tryParse(widget.url) ?? Uri()),
        ),
        onWebViewCreated: (controller) {
          _controller = controller;
        },
        onLoadStart: (controller, _) {
          if (mounted) {
            setState(() {
              _errorMessage = null;
              _progress = 0.05;
            });
          }
        },
        onProgressChanged: (controller, progress) {
          if (mounted) {
            setState(() => _progress = progress / 100.0);
          }
        },
        onLoadStop: (controller, _) {
          if (mounted) {
            setState(() => _progress = 1.0);
          }
          _notifyHistory();
        },
        onUpdateVisitedHistory: (controller, _, _) => _notifyHistory(),
        onReceivedError: (controller, request, error) {
          if (!(request.isForMainFrame ?? true) ||
              error.type == WebResourceErrorType.CANCELLED) {
            return;
          }
          if (mounted) {
            setState(() {
              _progress = 1.0;
              _errorMessage = error.description.isNotEmpty
                  ? error.description
                  : '加载失败';
            });
          }
        },
        onReceivedHttpError: (controller, request, errorResponse) {
          final statusCode = errorResponse.statusCode ?? 0;
          if (!(request.isForMainFrame ?? true) || statusCode < 400) {
            return;
          }
          if (mounted) {
            setState(() {
              _progress = 1.0;
              _errorMessage = '加载失败 ($statusCode)';
            });
          }
        },
        shouldOverrideUrlLoading: (controller, navigationAction) async {
          final uri = navigationAction.request.url;
          if (uri == null) {
            return NavigationActionPolicy.ALLOW;
          }
          final scheme = uri.scheme.toLowerCase();
          if (scheme != 'http' && scheme != 'https') {
            if (scheme == 'about' || scheme == 'blob' || scheme == 'data') {
              return NavigationActionPolicy.ALLOW;
            }
            if (scheme != 'javascript') {
              final urlStr = uri.toString();
              if (urlStr.isNotEmpty) {
                PiliScheme.routePushFromUrl(urlStr);
              }
            }
            return NavigationActionPolicy.CANCEL;
          }
          return NavigationActionPolicy.ALLOW;
        },
      );
    }

    return Stack(
      children: [
        webView,
        if (_errorMessage != null)
          Positioned.fill(child: _buildErrorView(colorScheme)),
        if (_progress > 0 && _progress < 1)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(
              value: _progress,
              minHeight: 2,
              color: colorScheme.vipColor,
              backgroundColor: Colors.transparent,
            ),
          ),
      ],
    );
  }
}
