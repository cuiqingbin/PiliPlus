import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/view_insets_safe_area.dart';
import 'package:PiliPlus/common/widgets/view_sliver_safe_area.dart';
import 'package:PiliPlus/models/common/setting_type.dart';
import 'package:PiliPlus/pages/search/controller.dart' show DebounceStreamState;
import 'package:PiliPlus/pages/setting/models/model.dart';
import 'package:PiliPlus/utils/grid.dart';
import 'package:PiliPlus/utils/waterfall.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class SettingsSearchPage extends StatefulWidget {
  const SettingsSearchPage({super.key});

  @override
  State<SettingsSearchPage> createState() => _SettingsSearchPageState();
}

class _SettingsSearchPageState
    extends DebounceStreamState<SettingsSearchPage, String> {
  final _textEditingController = TextEditingController();
  final RxString _query = ''.obs;
  final RxList<(String, SettingsModel)> _list = <(String, SettingsModel)>[].obs;
  late final List<(String, SettingsModel)> _settings = [
    for (final type in const [
      SettingType.extraSetting,
      SettingType.privacySetting,
      SettingType.recommendSetting,
      SettingType.videoSetting,
      SettingType.playSetting,
      SettingType.styleSetting,
    ])
      for (final item in type.settings) (type.title, item),
  ];

  @override
  void onValueChanged(String value) {
    final trimmed = value.trim();
    _query.value = trimmed;
    if (trimmed.isEmpty) {
      _list.clear();
    } else {
      final lower = trimmed.toLowerCase();
      _list.value = _settings
          .where(
            (entry) =>
                entry.$2.effectiveTitle.toLowerCase().contains(lower) ||
                entry.$2.effectiveSubtitle?.toLowerCase().contains(lower) ==
                    true ||
                entry.$1.toLowerCase().contains(lower),
          )
          .toList();
    }
  }

  @override
  void dispose() {
    _textEditingController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SimpleScaffold(
      appBar: AppBar(
        actions: [
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _textEditingController,
            builder: (context, value, child) => value.text.isNotEmpty
                ? IconButton(
                    tooltip: '清空',
                    onPressed: () {
                      _textEditingController.clear();
                      _query.value = '';
                      _list.clear();
                    },
                    icon: const Icon(Icons.clear),
                  )
                : const SizedBox.shrink(),
          ),
          const SizedBox(width: 10),
        ],
        title: TextField(
          autofocus: true,
          controller: _textEditingController,
          textAlignVertical: TextAlignVertical.center,
          onChanged: (value) {
            if (value.isEmpty) {
              _query.value = '';
              _list.clear();
            }
            ctr!.add(value);
          },
          decoration: const InputDecoration(
            isDense: true,
            hintText: '搜索',
            visualDensity: .standard,
            border: InputBorder.none,
          ),
        ),
      ),
      body: ViewInsetsSafeArea(
        child: CustomScrollView(
          slivers: [
            ViewSliverSafeArea(
              sliver: Obx(() {
                final query = _query.value;
                if (query.isEmpty) {
                  final colorScheme = ColorScheme.of(context);
                  return SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Column(
                        mainAxisSize: .min,
                        spacing: 8,
                        children: [
                          Icon(
                            Icons.search,
                            size: 40,
                            color: colorScheme.outline.withValues(alpha: 0.5),
                          ),
                          Text(
                            '输入关键词搜索设置项',
                            style: TextStyle(
                              fontSize: 14,
                              color: colorScheme.outline,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                if (_list.isEmpty) {
                  return const HttpError(errMsg: '没有找到相关设置项');
                }
                return SliverMasonryGrid(
                  gridDelegate: gridDelegate,
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final (category, model) = _list[index];
                      final colorScheme = ColorScheme.of(context);
                      return Column(
                        mainAxisSize: .min,
                        crossAxisAlignment: .start,
                        children: [
                          Padding(
                            padding: const .fromLTRB(16, 8, 16, 0),
                            child: Text(
                              category,
                              style: TextStyle(
                                fontSize: 11,
                                color: colorScheme.primary,
                              ),
                            ),
                          ),
                          model.widget,
                        ],
                      );
                    },
                    childCount: _list.length,
                  ),
                );
              }),
            ),
          ],
        ),
      ),
    );
  }

  late final gridDelegate = SliverSimpleGridDelegateWithMaxCrossAxisExtent_(
    maxCrossAxisExtent: Grid.smallCardWidth * 2,
  );
}
