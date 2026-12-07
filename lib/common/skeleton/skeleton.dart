import 'dart:ui' as ui;

import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:material_ui/material_ui.dart';

class Skeleton extends StatefulWidget {
  final Widget child;

  const Skeleton({super.key, required this.child});

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late List<Color> _colors;
  final _matrix = Matrix4.identity();

  static const _stops = [0.1, 0.3, 0.5, 0.7];

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(vsync: this)
      ..repeat(min: -0.5, max: 1.5, period: const Duration(milliseconds: 1000));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final colorScheme = ColorScheme.of(context);
    final color = colorScheme.onSurface.withValues(
      alpha: colorScheme.isDark ? 0.08 : 0.05,
    );
    _colors = [Colors.transparent, color, color, Colors.transparent];
  }

  ui.Shader _createShader(Rect bounds) {
    final width = bounds.width;
    final height = bounds.height;
    _matrix[12] = width * _controller.value;
    return ui.Gradient.linear(
      Offset(0, 0.35 * height),
      Offset(width, 0.95 * height),
      _colors,
      _stops,
      TileMode.clamp,
      _matrix.storage,
    );
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        child: widget.child,
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: _createShader,
          child: child,
        ),
      ),
    );
  }
}
