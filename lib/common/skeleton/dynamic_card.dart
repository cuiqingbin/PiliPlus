import 'package:PiliPlus/common/skeleton/skeleton.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:material_ui/material_ui.dart';

class DynamicCardSkeleton extends StatelessWidget {
  const DynamicCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final color = theme.colorScheme.onInverseSurface;
    return ExcludeSemantics(
      child: IgnorePointer(
        child: Skeleton(
          child: Container(
            padding: const EdgeInsets.only(left: 12, right: 12, top: 12),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 8,
                  color: theme.dividerColor.withValues(alpha: 0.05),
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: const BorderRadius.all(
                          Radius.circular(20),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          color: color,
                          width: 100,
                          height: 13,
                          margin: const EdgeInsets.only(bottom: 5),
                        ),
                        Container(color: color, width: 50, height: 11),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  color: color,
                  width: double.infinity,
                  height: 13,
                  margin: const EdgeInsets.only(bottom: 7),
                ),
                Container(
                  color: color,
                  width: double.infinity,
                  height: 13,
                  margin: const EdgeInsets.only(bottom: 7),
                ),
                Container(
                  color: color,
                  width: 300,
                  height: 13,
                  margin: const EdgeInsets.only(bottom: 7),
                ),
                Container(
                  color: color,
                  width: 250,
                  height: 13,
                  margin: const EdgeInsets.only(bottom: 7),
                ),
                Container(
                  color: color,
                  width: 100,
                  height: 13,
                  margin: const EdgeInsets.only(bottom: 7),
                ),
                if (GlobalData().dynamicsWaterfallFlow) const Spacer(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: List.generate(
                      3,
                      (_) => DecoratedBox(
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: const BorderRadius.all(
                            Radius.circular(4),
                          ),
                        ),
                        child: const SizedBox(width: 48, height: 14),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
