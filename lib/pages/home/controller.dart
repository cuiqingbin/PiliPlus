import 'dart:async';
import 'dart:math';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/common/home_tab_type.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/utils/extension/scroll_controller_ext.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/wbi_sign.dart';
import 'package:easy_debounce/easy_throttle.dart';
import 'package:extended_nested_scroll_view/extended_nested_scroll_view.dart'
    show ExtendedNestedScrollViewState;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class HomeController extends GetxController
    with GetSingleTickerProviderStateMixin, ScrollOrRefreshMixin {
  late List<HomeTabType> tabs;
  late TabController tabController;

  RxBool? showTopBar;
  late final bool hideTopBar;
  late final bool useNestedHeader;
  final nestedScrollKey = GlobalKey<ExtendedNestedScrollViewState>();

  bool enableSearchWord = Pref.enableSearchWord;
  late final RxString defaultSearch = ''.obs;
  late int lateCheckSearchAt = 0;

  ScrollOrRefreshMixin get controller => tabs[tabController.index].ctr();

  @override
  ScrollController get scrollController => controller.scrollController;

  AccountService accountService = Get.find<AccountService>();

  @override
  void onInit() {
    super.onInit();

    hideTopBar = !Pref.useSideBar && Pref.hideTopBar;
    final mainCtr = Get.find<MainController>();
    useNestedHeader = hideTopBar && mainCtr.barHideType == .sync;
    if (hideTopBar) {
      switch (mainCtr.barHideType) {
        case .instant:
          showTopBar = RxBool(true);
        case .sync:
          if (mainCtr.hideBottomBar || (hideTopBar && !useNestedHeader)) {
            mainCtr.barOffset ??= RxDouble(0.0);
          }
      }
    }

    if (enableSearchWord) {
      lateCheckSearchAt = DateTime.now().millisecondsSinceEpoch;
      querySearchDefault();
    }

    setTabConfig();
  }

  @override
  Future<void> onRefresh() {
    return controller.onRefresh().catchError((e) {
      if (kDebugMode) debugPrint(e.toString());
    });
  }

  @override
  void animateToTop() {
    final state = nestedScrollKey.currentState;
    if (state != null && state.mounted) {
      _animateNestedToTop(state);
      return;
    }
    super.animateToTop();
  }

  @override
  void toTopOrRefresh() {
    final state = nestedScrollKey.currentState;
    if (state != null && state.mounted) {
      final innerPositions = state.innerNestedPositions;
      final atTop =
          (!state.outerController.hasClients ||
              state.outerController.offset == 0) &&
          innerPositions.every((p) => !p.hasPixels || p.pixels == 0);
      if (atTop) {
        EasyThrottle.throttle(
          'topOrRefresh',
          const Duration(milliseconds: 500),
          onRefresh,
        );
      } else {
        _animateNestedToTop(state);
      }
      return;
    }
    super.toTopOrRefresh();
  }

  void _animateNestedToTop(ExtendedNestedScrollViewState state) {
    final innerPositions = state.innerNestedPositions;
    bool jumped = false;
    for (final position in innerPositions) {
      if (position.hasPixels &&
          position.hasViewportDimension &&
          position.pixels >= position.viewportDimension * 7) {
        position.localJumpTo(0);
        jumped = true;
      }
    }
    if (state.outerController.hasClients) {
      if (jumped) {
        state.outerController.jumpTo(0);
      } else {
        state.outerController.animToTop();
      }
    } else {
      for (final position in innerPositions) {
        if (position.hasPixels && position.pixels > 0) {
          position.animateTo(
            0,
            curve: Curves.easeInOut,
            duration: const Duration(milliseconds: 500),
          );
        }
      }
    }
  }

  void setTabConfig() {
    final tabs = GStorage.setting.get(SettingBoxKey.tabBarSort) as List?;
    if (tabs != null) {
      this.tabs = tabs.map((i) => HomeTabType.values[i]).toList();
    } else {
      this.tabs = HomeTabType.values;
    }

    tabController = TabController(
      initialIndex: max(0, this.tabs.indexOf(HomeTabType.rcmd)),
      length: this.tabs.length,
      vsync: this,
    );
  }

  @override
  void onClose() {
    tabController.dispose();
    super.onClose();
  }

  Future<void> querySearchDefault() async {
    try {
      final res = await Request().get(
        Api.searchDefault,
        queryParameters: await WbiSign.makSign({'web_location': 333.1365}),
      );
      if (res.data['code'] == 0) {
        defaultSearch.value = res.data['data']?['name'] ?? '';
        // defaultSearch.value = res.data['data']?['show_name'] ?? '';
      }
    } catch (_) {}
  }
}

class HomeNestedScope extends InheritedWidget {
  const HomeNestedScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<HomeNestedScope>() != null;

  static ScrollController? controllerFor(
    BuildContext context,
    ScrollController fallback,
  ) => of(context) ? null : fallback;

  @override
  bool updateShouldNotify(covariant HomeNestedScope oldWidget) => false;
}
