import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class PlayOrPauseButton extends StatefulWidget {
  final PlPlayerController plPlayerController;

  const PlayOrPauseButton({
    super.key,
    required this.plPlayerController,
  });

  @override
  PlayOrPauseButtonState createState() => PlayOrPauseButtonState();
}

class PlayOrPauseButtonState extends State<PlayOrPauseButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController controller;
  StreamSubscription<bool>? _subscription;

  bool get _isPlaying =>
      widget.plPlayerController.videoPlayerController?.state.playing ??
      widget.plPlayerController.isPlayingRx.value;

  void _subscribe() {
    _subscription?.cancel();
    _subscription = widget.plPlayerController.isPlayingRx.listen((playing) {
      if (playing) {
        controller.forward();
      } else {
        controller.reverse();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    controller = AnimationController(
      vsync: this,
      value: _isPlaying ? 1 : 0,
      duration: const Duration(milliseconds: 200),
    );
    _subscribe();
  }

  @override
  void didUpdateWidget(PlayOrPauseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plPlayerController != widget.plPlayerController) {
      controller.value = _isPlaying ? 1 : 0;
      _subscribe();
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 42,
      height: 34,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.plPlayerController.onDoubleTapCenter,
        child: Center(
          child: Obx(
            () => AnimatedIcon(
              semanticLabel: widget.plPlayerController.isPlayingRx.value
                  ? '暂停'
                  : '播放',
              progress: controller,
              icon: AnimatedIcons.play_pause,
              color: Colors.white,
              size: 20,
            ),
          ),
        ),
      ),
    );
  }
}
