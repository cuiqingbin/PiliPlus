import 'dart:io' show Platform;

import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/animated_height.dart';
import 'package:PiliPlus/common/widgets/color_palette.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/main.dart' show MyApp;
import 'package:PiliPlus/models/common/nav_bar_config.dart';
import 'package:PiliPlus/models/common/theme/theme_color_type.dart';
import 'package:PiliPlus/models/common/theme/theme_type.dart';
import 'package:PiliPlus/pages/mine/controller.dart';
import 'package:PiliPlus/pages/setting/slide_color_picker.dart';
import 'package:PiliPlus/pages/setting/widgets/popup_item.dart';
import 'package:PiliPlus/pages/setting/widgets/select_dialog.dart';
import 'package:PiliPlus/utils/extension/get_ext.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/theme_utils.dart';
import 'package:collection/collection.dart';
import 'package:flex_seed_scheme/flex_seed_scheme.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class ColorSelectPage extends StatefulWidget {
  const ColorSelectPage({super.key});

  @override
  State<ColorSelectPage> createState() => _ColorSelectPageState();
}

class Item {
  Item({
    required this.expandedValue,
    required this.headerValue,
    this.isExpanded = false,
  });

  String expandedValue;
  String headerValue;
  bool isExpanded;
}

class _ColorSelectPageState extends State<ColorSelectPage> {
  final ctr = Get.put(_ColorSelectController());
  FlexSchemeVariant _dynamicSchemeVariant = Pref.schemeVariant;

  Future<void> _onChanged([bool? val]) async {
    val ??= !ctr.dynamicColor.value;
    if (val && !await MyApp.initPlatformState()) {
      SmartDialog.showToast('设备可能不支持动态取色');
      if (kReleaseMode) {
        return;
      }
    }
    ctr.dynamicColor.value = val;
    await GStorage.setting.put(SettingBoxKey.dynamicColor, val);
    Get.updateMyAppTheme();
  }

  late ThemeData theme;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    theme = Theme.of(context);
  }

  @override
  Widget build(BuildContext context) {
    final titleStyle = theme.textTheme.titleMedium!;
    final subTitleStyle = theme.textTheme.labelMedium!.copyWith(
      color: theme.colorScheme.outline,
    );
    final padding = MediaQuery.viewPaddingOf(
      context,
    ).copyWith(top: 0, bottom: 0);
    return SimpleScaffold(
      appBar: AppBar(title: const Text('选择应用主题')),
      body: ListView(
        padding: .only(
          bottom: MediaQuery.viewPaddingOf(context).bottom + 100,
        ),
        children: [
          ListTile(
            onTap: () async {
              final result = await showDialog<ThemeType>(
                context: context,
                builder: (context) => SelectDialog<ThemeType>(
                  title: '主题模式',
                  value: ctr.themeType.value,
                  values: ThemeType.values.map((e) => (e, e.label)).toList(),
                ),
              );
              if (result != null) {
                try {
                  Get.find<MineController>().themeType.value = result;
                } catch (_) {}
                ctr.themeType.value = result;
                GStorage.setting.put(SettingBoxKey.themeMode, result.index);
                Get.changeThemeMode(ThemeUtils.themeMode = result.toThemeMode);
              }
            },
            leading: const Icon(Icons.flashlight_on_outlined),
            title: Text('主题模式', style: titleStyle),
            subtitle: Obx(
              () => Text(
                '当前模式：${ctr.themeType.value.label}',
                style: subTitleStyle,
              ),
            ),
          ),
          Obx(
            () => PopupListTile<FlexSchemeVariant>(
              enabled: !ctr.dynamicColor.value,
              leading: const Icon(Icons.palette_outlined),
              title: const Text('调色板风格'),
              value: () =>
                  (_dynamicSchemeVariant, _dynamicSchemeVariant.variantName),
              itemBuilder: (_) => FlexSchemeVariant.values
                  .map(
                    (e) => PopupMenuItem(value: e, child: Text(e.variantName)),
                  )
                  .toList(),
              onSelected: (value, setState) {
                _dynamicSchemeVariant = value;
                GStorage.setting
                    .put(SettingBoxKey.schemeVariant, value.index)
                    .whenComplete(Get.updateMyAppTheme);
              },
            ),
          ),
          if (!Platform.isIOS)
            Obx(
              () => ListTile(
                title: const Text('动态取色'),
                leading: ExcludeFocus(
                  child: Checkbox(
                    value: ctr.dynamicColor.value,
                    onChanged: _onChanged,
                    materialTapTargetSize: .shrinkWrap,
                    visualDensity: const .new(horizontal: -4, vertical: -4),
                  ),
                ),
                onTap: _onChanged,
              ),
            ),
          Padding(
            padding: padding + const .all(12),
            child: Obx(_buildColorPanel),
          ),
          Padding(
            padding: padding + const .symmetric(horizontal: 12),
            child: const ExcludeFocus(
              child: IgnorePointer(
                child: _ThemePreview(),
              ),
            ),
          ),
          ExcludeFocus(
            child: IgnorePointer(
              child: NavigationBar(
                destinations: NavigationBarType.values
                    .map(
                      (item) => NavigationDestination(
                        icon: item.icon,
                        label: item.label,
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildColorPanel() {
    final currentColor = ctr.currentColor.value;
    return AnimatedHeightWidgetExt(
      expand: !ctr.dynamicColor.value,
      duration: const Duration(milliseconds: 200),
      child: Wrap(
        spacing: 22,
        runSpacing: 18,
        alignment: .center,
        children: [
          Builder(
            builder: (context) {
              final isCurr = currentColor > colorThemeTypes.length;
              final color = isCurr
                  ? Color(currentColor)
                  : colorThemeTypes[currentColor].color;
              return GestureDetector(
                behavior: .opaque,
                onTap: () {
                  showDialog(
                    context: context,
                    builder: (context) => AlertDialog(
                      clipBehavior: .hardEdge,
                      contentPadding: const .symmetric(vertical: 16),
                      title: const Text('Color Picker'),
                      content: SlideColorPicker(
                        color: color,
                        onChanged: (Color? color) {
                          if (color != null) {
                            final res = color.toARGB32();
                            ctr.currentColor.value = res;
                            GStorage.setting
                                .put(SettingBoxKey.customColor, res)
                                .whenComplete(Get.updateMyAppTheme);
                          }
                        },
                      ),
                    ),
                  );
                },
                child: Column(
                  spacing: 3,
                  children: [
                    ColorPalette(
                      colorScheme: color.asColorSchemeSeed(
                        _dynamicSchemeVariant,
                        theme.brightness,
                      ),
                      selected: isCurr,
                    ),
                    Text(
                      '自定义',
                      style: TextStyle(
                        fontSize: 12,
                        color: isCurr
                            ? null
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          ...colorThemeTypes.mapIndexed(
            (i, e) {
              final color = e.color;
              final isCurr = currentColor == i;
              return GestureDetector(
                behavior: .opaque,
                onTap: () {
                  ctr.currentColor.value = i;
                  GStorage.setting
                      .put(SettingBoxKey.customColor, i)
                      .whenComplete(Get.updateMyAppTheme);
                },
                child: Column(
                  spacing: 3,
                  children: [
                    ColorPalette(
                      colorScheme: color.asColorSchemeSeed(
                        _dynamicSchemeVariant,
                        theme.brightness,
                      ),
                      selected: isCurr,
                    ),
                    Text(
                      e.label,
                      style: TextStyle(
                        fontSize: 12,
                        color: isCurr ? null : theme.colorScheme.outline,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ColorSelectController extends GetxController {
  final RxBool dynamicColor = Pref.dynamicColor.obs;
  final RxInt currentColor = Pref.customColor.obs;
  final Rx<ThemeType> themeType = Pref.themeType.obs;
}

class _ThemePreview extends StatelessWidget {
  const _ThemePreview();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final feedBg = colorScheme.isDark
        ? colorScheme.surface
        : Style.feedBackground;
    final cardBg = colorScheme.isDark
        ? colorScheme.surfaceContainer
        : colorScheme.surface;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: Style.mdRadius,
        border: Border.all(
          color: colorScheme.outline.withValues(alpha: 0.16),
        ),
      ),
      child: ClipRRect(
        borderRadius: Style.mdRadius,
        child: Column(
          mainAxisSize: .min,
          children: [
            // Mock search bar
            Padding(
              padding: const .fromLTRB(12, 10, 12, 6),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 15,
                    backgroundColor: colorScheme.primaryContainer,
                    child: Icon(
                      Icons.person,
                      size: 16,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colorScheme.onSecondaryContainer.withValues(
                          alpha: 0.06,
                        ),
                        borderRadius: const .all(.circular(16)),
                      ),
                      child: SizedBox(
                        height: 30,
                        child: Padding(
                          padding: const .symmetric(horizontal: 10),
                          child: Row(
                            children: [
                              Icon(
                                Icons.search_outlined,
                                size: 16,
                                color: colorScheme.outline,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '搜索',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colorScheme.outline,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Icon(
                    Icons.mail_outline,
                    size: 20,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
            // Mock tabs
            Padding(
              padding: const .symmetric(horizontal: 12),
              child: Row(
                mainAxisAlignment: .spaceEvenly,
                children: [
                  for (final (label, selected) in const [
                    ('直播', false),
                    ('推荐', true),
                    ('热门', false),
                    ('追番', false),
                  ])
                    Padding(
                      padding: const .symmetric(horizontal: 8, vertical: 6),
                      child: Column(
                        mainAxisSize: .min,
                        children: [
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: selected ? .w600 : .w400,
                              color: selected
                                  ? colorScheme.primary
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 3),
                          SizedBox(
                            width: 18,
                            height: 2.5,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: selected
                                    ? colorScheme.primary
                                    : Colors.transparent,
                                borderRadius: const .all(.circular(2)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            // Mock feed with 2 video cards
            ColoredBox(
              color: feedBg,
              child: Padding(
                padding: const .all(8),
                child: Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: _buildMockCard(
                        colorScheme: colorScheme,
                        cardBg: cardBg,
                        title: '示例视频卡片标题预览效果',
                        upName: 'UP主示例',
                        views: '12.3万',
                        duration: '05:20',
                      ),
                    ),
                    Expanded(
                      child: _buildMockCard(
                        colorScheme: colorScheme,
                        cardBg: cardBg,
                        title: '主题配色卡片布局展示',
                        upName: '哔哩哔哩',
                        views: '8.6万',
                        duration: '10:08',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMockCard({
    required ColorScheme colorScheme,
    required Color cardBg,
    required String title,
    required String upName,
    required String views,
    required String duration,
  }) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: Style.mdRadius,
      ),
      child: ClipRRect(
        borderRadius: Style.mdRadius,
        child: Column(
          crossAxisAlignment: .start,
          mainAxisSize: .min,
          children: [
            AspectRatio(
              aspectRatio: Style.aspectRatio,
              child: Stack(
                fit: .expand,
                children: [
                  ColoredBox(
                    color: colorScheme.secondaryContainer.withValues(
                      alpha: 0.5,
                    ),
                    child: Center(
                      child: Icon(
                        Icons.play_circle_outline,
                        size: 28,
                        color: colorScheme.onSecondaryContainer.withValues(
                          alpha: 0.5,
                        ),
                      ),
                    ),
                  ),
                  const Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: .topCenter,
                          end: .bottomCenter,
                          colors: [Colors.transparent, Colors.black54],
                        ),
                      ),
                      child: SizedBox(height: 28),
                    ),
                  ),
                  Positioned(
                    left: 6,
                    right: 6,
                    bottom: 4,
                    child: Row(
                      children: [
                        const Icon(
                          Icons.play_arrow_outlined,
                          size: 13,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 2),
                        Expanded(
                          child: Text(
                            views,
                            maxLines: 1,
                            overflow: .ellipsis,
                            style: const TextStyle(
                              fontSize: 10,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        Text(
                          duration,
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const .fromLTRB(6, 7, 6, 6),
              child: Column(
                crossAxisAlignment: .start,
                mainAxisSize: .min,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: .ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.25,
                      fontWeight: .w500,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    spacing: 4,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: const .all(.circular(2)),
                          border: .all(color: colorScheme.outline, width: 0.7),
                        ),
                        child: Padding(
                          padding: const .symmetric(horizontal: 3, vertical: 1),
                          child: Text(
                            'UP',
                            style: TextStyle(
                              fontSize: 8,
                              height: 1,
                              color: colorScheme.outline,
                              fontWeight: .w600,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          upName,
                          maxLines: 1,
                          overflow: .ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: colorScheme.outline,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
