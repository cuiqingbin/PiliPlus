import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:audio_session/audio_session.dart';

class AudioSessionHandler {
  Future<AudioSession>? _sessionFuture;
  bool _playInterrupted = false;
  bool _isDucked = false;

  Future<bool> setActive(bool active) async {
    final session = await (_sessionFuture ??= _createSession());
    return session.setActive(active);
  }

  Future<void> initSession() async {
    await (_sessionFuture ??= _createSession());
  }

  void _setDuck(bool duck) {
    final onDuck = videoPlayerServiceHandler?.onDuck;
    if (onDuck != null) {
      onDuck(duck);
    } else {
      PlPlayerController.setDuckVolumeIfExists(duck);
    }
  }

  Future<AudioSession> _createSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());

      session.interruptionEventStream.listen((event) {
        final handler = videoPlayerServiceHandler;
        if (event.begin) {
          final isPlaying =
              handler?.isPlaying ??
              (PlPlayerController.getPlayerStatusIfExists() ==
                  PlayerStatus.playing);
          if (!isPlaying) return;
          switch (event.type) {
            case AudioInterruptionType.duck:
              if (!_isDucked) {
                _isDucked = true;
                _setDuck(true);
              }
              break;
            case AudioInterruptionType.pause:
              if (handler != null) {
                handler.pause(isInterrupt: true);
              } else {
                PlPlayerController.pauseIfExists(isInterrupt: true);
              }
              _playInterrupted = true;
              break;
            case AudioInterruptionType.unknown:
              if (handler != null) {
                handler.pause(isInterrupt: true);
              } else {
                PlPlayerController.pauseIfExists(isInterrupt: true);
              }
              _playInterrupted = true;
              break;
          }
        } else {
          switch (event.type) {
            case AudioInterruptionType.duck:
              if (_isDucked) {
                _isDucked = false;
                _setDuck(false);
              }
              break;
            case AudioInterruptionType.pause:
              if (_isDucked) {
                _isDucked = false;
                _setDuck(false);
              }
              if (_playInterrupted) {
                if (handler != null) {
                  handler.play();
                } else {
                  PlPlayerController.playIfExists();
                }
              }
              break;
            case AudioInterruptionType.unknown:
              if (_isDucked) {
                _isDucked = false;
                _setDuck(false);
              }
              break;
          }
          _playInterrupted = false;
        }
      });

      // 耳机拔出暂停
      session.becomingNoisyEventStream.listen((_) {
        if (videoPlayerServiceHandler case final handler?) {
          handler.pause();
        } else {
          PlPlayerController.pauseIfExists();
        }
      });

      return session;
    } catch (_) {
      _sessionFuture = null;
      rethrow;
    }
  }
}
