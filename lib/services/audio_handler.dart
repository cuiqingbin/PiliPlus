import 'dart:io' show File, Platform;
import 'dart:ui' show PlatformDispatcher;

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/grpc/bilibili/app/listener/v1.pb.dart' show DetailItem;
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/models_new/live/live_room_info_h5/data.dart';
import 'package:PiliPlus/models_new/pgc/pgc_info_model/episode.dart';
import 'package:PiliPlus/models_new/video/video_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_detail/page.dart';
import 'package:PiliPlus/pages/common/common_intro_controller.dart';
import 'package:PiliPlus/pages/video/introduction/local/controller.dart';
import 'package:PiliPlus/pages/video/introduction/pgc/controller.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/controller.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/utils/android/bindings.g.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/image_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:audio_service/audio_service.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:get/get_core/src/get_main.dart';
import 'package:get/get_instance/src/extension_instance.dart';
import 'package:jni/jni.dart' show JStringExtension;
import 'package:path/path.dart' as path;

Future<VideoPlayerServiceHandler> initAudioService() {
  return AudioService.init(
    builder: VideoPlayerServiceHandler.new,
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.example.piliplus.audio',
      androidNotificationChannelName: 'Audio Service ${Constants.appName}',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
      fastForwardInterval: Duration(seconds: 10),
      rewindInterval: Duration(seconds: 10),
      androidNotificationChannelDescription: 'Media notification channel',
      androidNotificationIcon: 'drawable/ic_notification_icon',
    ),
  );
}

typedef _StatusConfig = (
  PlayerStatus status,
  bool isBuffering,
  bool isLive,
  double speed,
);

class VideoPlayerServiceHandler extends BaseAudioHandler with SeekHandler {
  VideoPlayerServiceHandler() {
    // Android 14 dispatches volume keys from the activity straight to the
    // session without checking canHandleVolumeKey(), so a FIXED remote
    // session swallows them there. Only verified to fall back on Android 16.
    if (Platform.isAndroid && DeviceUtils.sdkInt >= 36) {
      final jStr = AndroidHelper.manufacturer();
      if (jStr != null &&
          jStr.toDartString(releaseOriginal: true).toLowerCase() == 'vivo') {
        androidPlaybackInfo.add(
          RemoteAndroidPlaybackInfo(
            volumeControlType: .fixed,
            maxVolume: 100,
            volume: 50,
          ),
        );
      }
    }
  }

  static final List<(String herotag, MediaItem item)> _item = [];
  bool enableBackgroundPlay = Pref.enableBackgroundPlay;

  Future<void>? Function()? onPlay;
  Future<void>? Function()? onPause;
  Future<void>? Function(Duration position)? onSeek;
  void Function()? onSkipToNext;
  void Function()? onSkipToPrevious;
  void Function(bool duck)? onDuck;
  bool Function()? onIsPlaying;

  bool get isPlaying =>
      onIsPlaying?.call() ??
      (PlPlayerController.getPlayerStatusIfExists() == PlayerStatus.playing);

  @override
  Future<void> play() {
    return onPlay?.call() ??
        PlPlayerController.playIfExists() ??
        Future.syncValue(null);
  }

  @override
  Future<void> pause({bool isInterrupt = false}) {
    return onPause?.call() ??
        PlPlayerController.pauseIfExists(isInterrupt: isInterrupt) ??
        Future.syncValue(null);
  }

  CommonIntroController? _findIntroController() {
    final playOwner = PlPlayerController.playOwner;
    if (playOwner != null) {
      final tag = playOwner.tag;
      try {
        return switch (playOwner.type) {
          UgcIntroController => Get.find<UgcIntroController>(tag: tag),
          PgcIntroController => Get.find<PgcIntroController>(tag: tag),
          LocalIntroController => Get.find<LocalIntroController>(tag: tag),
          _ => throw UnimplementedError(playOwner.type.toString()),
        };
      } catch (_) {
        if (kDebugMode) rethrow;
      }
    }
    return null;
  }

  @override
  Future<void> skipToNext() {
    final func = onSkipToNext ?? _findIntroController()?.nextPlay;
    return func == null ? Future.syncValue(null) : Future.sync(func);
  }

  @override
  Future<void> skipToPrevious() {
    final func = onSkipToPrevious ?? _findIntroController()?.prevPlay;
    return func == null ? Future.syncValue(null) : Future.sync(func);
  }

  @override
  Future<void> seek(Duration position) {
    return onSeek?.call(position) ??
        PlPlayerController.seekToIfExists(position, isSeek: false) ??
        Future.syncValue(null);
  }

  void setMediaItem(MediaItem newMediaItem) {
    if (!enableBackgroundPlay) return;
    // if (kDebugMode) {
    //   debugPrint("此时调用栈为：");
    //   debugPrint(newMediaItem);
    //   debugPrint(newMediaItem.title);
    //   debugPrint(StackTrace.current.toString());
    // }
    if (!mediaItem.isClosed) mediaItem.add(newMediaItem);
  }

  void _updateAndroidPipActions(bool isLive, bool playing) {
    if (Platform.isAndroid &&
        (AndroidHelper.isPipMode ||
            PlPlayerController.instance?.isAutoEnterPip == true)) {
      AndroidHelper.updatePipActions(
        PlatformDispatcher.instance.engineId!,
        isLive,
        playing,
      );
    }
  }

  Duration? _lastPos;
  _StatusConfig? _lastConfig;
  void onUpdateState(
    PlayerStatus status,
    bool isBuffering,
    bool isLive, {
    required Duration position,
    required double speed,
    String? debugLabel,
  }) {
    if (onPlay != null && debugLabel == 'onVideoPaused') return;

    final AudioProcessingState processingState;
    final bool playing;
    switch (status) {
      case .completed:
        playing = false;
        processingState = .completed;
      case .playing:
        playing = true;
        processingState = isBuffering ? .buffering : .ready;
      case .paused:
        playing = false;
        processingState = isBuffering ? .buffering : .ready;
    }

    if (onPlay == null) {
      _updateAndroidPipActions(isLive, playing);
    }

    if (!enableBackgroundPlay || _item.isEmpty) {
      return;
    }

    final newConfig = (status, isBuffering, isLive, speed);
    if (_lastConfig == newConfig) {
      if (_lastPos != null) {
        final pos = position.inSeconds;
        final lastPos = _lastPos!.inSeconds;
        _lastPos = position;
        if (pos == lastPos && pos != 0) return;
      }
    }
    _lastConfig = newConfig;
    _lastPos = position;

    _updateState(
      processingState,
      playing,
      isLive,
      position: position,
      speed: speed,
    );
  }

  void _updateState(
    AudioProcessingState state,
    bool playing,
    bool isLive, {
    required Duration position,
    required double speed,
  }) {
    playbackState.add(
      playbackState.value.copyWith(
        processingState: state,
        updatePosition: position,
        speed: speed,
        controls: [
          if (!isLive) ...const [
            MediaControl.skipToPrevious,
            MediaControl(
              androidIcon: 'drawable/ic_player_rewind_10s',
              label: 'Rewind',
              action: .rewind,
            ),
          ],
          if (playing)
            const MediaControl(
              androidIcon: 'drawable/ic_player_pause',
              label: 'Pause',
              action: .pause,
            )
          else
            const MediaControl(
              androidIcon: 'drawable/ic_player_play',
              label: 'Play',
              action: .play,
            ),
          if (!isLive) ...const [
            MediaControl(
              androidIcon: 'drawable/ic_player_fast_forward_10s',
              label: 'Fast Forward',
              action: .fastForward,
            ),
            MediaControl.skipToNext,
          ],
        ],
        androidCompactActionIndices: isLive ? const [0] : const [0, 2, 4],
        playing: playing,
        systemActions: isLive
            ? const {}
            : const {.seek, .skipToPrevious, .skipToNext},
      ),
    );
  }

  void onUpdateDuration(int seconds, {int? cid, bool isAudio = false}) {
    if (!enableBackgroundPlay || _item.isEmpty || seconds <= 0) return;
    if (isAudio != (onPlay != null)) return;
    final (herotag, last) = _item.last;
    if (last.isLive == true) return;
    if (cid != null &&
        cid != 0 &&
        last.id != '$cid$herotag' &&
        last.id != '0$herotag') {
      return;
    }
    final newDuration = Duration(seconds: seconds);
    if (last.duration != newDuration) {
      final updated = last.copyWith(duration: newDuration);
      _item[_item.length - 1] = (herotag, updated);
      setMediaItem(updated);
    }
  }

  void onVideoDetailChange(
    dynamic data,
    int cid,
    String herotag, {
    String? artist,
    String? cover,
  }) {
    if (!enableBackgroundPlay) return;
    // if (kDebugMode) {
    //   debugPrint('当前调用栈为：');
    //   debugPrint(StackTrace.current);
    // }
    if (data == null) return;

    Uri getUri(String? cover) => Uri.parse(ImageUtils.safeThumbnailUrl(cover));

    Duration resolveDuration(int fallbackSeconds) {
      if (data is! DetailItem) {
        final player = PlPlayerController.instance;
        if (player != null &&
            (player.cid == cid || cid == 0) &&
            player.duration.value > 0) {
          return Duration(seconds: player.duration.value);
        }
      }
      return Duration(seconds: fallbackSeconds);
    }

    late final id = '$cid$herotag';
    final MediaItem mediaItem;
    switch (data) {
      case VideoDetailData(:final pages):
        final current =
            pages?.firstWhereOrNull((e) => e.cid == cid) ?? pages?.firstOrNull;
        final fallbackSeconds = current?.duration ?? data.duration ?? 0;
        if (pages != null && pages.length > 1) {
          mediaItem = MediaItem(
            id: id,
            title: current?.part ?? '',
            artist: data.owner?.name,
            duration: resolveDuration(fallbackSeconds),
            artUri: getUri(data.pic),
          );
        } else {
          mediaItem = MediaItem(
            id: id,
            title: data.title ?? '',
            artist: data.owner?.name,
            duration: resolveDuration(fallbackSeconds),
            artUri: getUri(data.pic),
          );
        }
      case EpisodeItem():
        mediaItem = MediaItem(
          id: id,
          title: data.showTitle ?? data.longTitle ?? data.title ?? '',
          artist: artist,
          duration: resolveDuration(
            data.from == 'pugv'
                ? (data.duration ?? 0)
                : (data.duration ?? 0) ~/ 1000,
          ),
          artUri: getUri(data.cover),
        );
      case RoomInfoH5Data():
        mediaItem = MediaItem(
          id: id,
          title: data.roomInfo?.title ?? '',
          artist: data.anchorInfo?.baseInfo?.uname,
          artUri: getUri(data.roomInfo?.cover),
          isLive: true,
        );
      case Part():
        mediaItem = MediaItem(
          id: id,
          title: data.part ?? '',
          artist: artist,
          duration: resolveDuration(data.duration ?? 0),
          artUri: getUri(cover),
        );
      case DetailItem(:final arc):
        mediaItem = MediaItem(
          id: id,
          title: arc.title,
          artist: data.owner.name,
          duration: resolveDuration(arc.duration.toInt()),
          artUri: getUri(arc.cover),
        );
      case BiliDownloadEntryInfo():
        final coverFile = File(
          path.join(data.entryDirPath, PathUtils.coverName),
        );
        final uri = coverFile.existsSync()
            ? coverFile.absolute.uri
            : getUri(data.cover);
        mediaItem = MediaItem(
          id: id,
          title: data.showTitle,
          artist: data.ownerName,
          duration: resolveDuration(data.totalTimeMilli ~/ 1000),
          artUri: uri,
        );
      default:
        return;
    }
    _item
      ..removeWhere((e) => e.$1 == herotag)
      ..add((herotag, mediaItem));
    setMediaItem(mediaItem);
  }

  void onVideoDetailDispose(String herotag) {
    _lastConfig = null;
    _lastPos = null;

    if (_item.isNotEmpty) {
      _item.removeWhere((e) => e.$1 == herotag);
    }
    if (!enableBackgroundPlay) return;
    if (_item.isNotEmpty) {
      setMediaItem(_item.last.$2);
      playbackState.add(
        playbackState.value.copyWith(processingState: .ready, playing: false),
      );
    }
  }

  void clearIfNeeded() {
    if (_item.isEmpty) clear();
  }

  void clear() {
    final hadMedia = _item.isNotEmpty || mediaItem.value != null;
    if (!mediaItem.isClosed) mediaItem.add(null);
    _item.clear();
    _lastPos = null;
    _lastConfig = null;
    /**
     * if (playbackState.processingState == AudioProcessingState.idle &&
            previousState?.processingState != AudioProcessingState.idle) {
          await AudioService._stop();
        }
     */
    if (playbackState.value.processingState == .idle) {
      if (!hadMedia) return;
      playbackState.add(PlaybackState(processingState: .completed));
    }
    playbackState.add(PlaybackState(processingState: .idle));
  }
}
