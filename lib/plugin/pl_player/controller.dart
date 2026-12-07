import 'dart:async' show Completer, StreamSubscription, Timer, unawaited;
import 'dart:convert' show ascii, utf8;
import 'dart:io' show Platform;
import 'dart:math' show max, min;
import 'dart:ui' as ui;

import 'package:PiliPlus/common/assets.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/audio_normalization.dart';
import 'package:PiliPlus/models/common/super_resolution_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/user/danmaku_rule.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/models_new/video/video_shot/data.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/double_tap_type.dart';
import 'package:PiliPlus/plugin/pl_player/models/duration.dart';
import 'package:PiliPlus/plugin/pl_player/models/fullscreen_mode.dart';
import 'package:PiliPlus/plugin/pl_player/models/heart_beat_type.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/video_fit_type.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/plugin/pl_player/utils/fullscreen.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/android/android_helper.dart';
import 'package:PiliPlus/utils/android/bindings.g.dart';
import 'package:PiliPlus/utils/asset_utils.dart';
import 'package:PiliPlus/utils/desktop/window_controller.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/extension/box_ext.dart';
import 'package:PiliPlus/utils/extension/native_geometry_ext.dart';
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:PiliPlus/utils/image_utils.dart';
import 'package:PiliPlus/utils/ios/pip_helper.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/play_url_expiry.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:archive/archive.dart' show getCrc32;
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart'
    show DeviceOrientation, HapticFeedback, KeyDownEvent;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:native_device_orientation/native_device_orientation.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi show Size, Rectangle;
import 'package:path/path.dart' as path;
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

typedef PlayCallback = Future<void>? Function();
typedef PlayOwner = ({String tag, Type type});

/// Fetches a fresh play URL and re-initialises the player with it. Returns
/// whether the new source was actually loaded.
typedef SourceRefreshCallback = Future<bool> Function();

class PlPlayerController with BlockConfigMixin, AudioNormalizationMixin {
  Player? _videoPlayerController;
  VideoController? _videoController;

  static PlPlayerController? _instance;

  PlayerStatus _playerStatus = .paused;
  PlayerStatus get playerStatus => _playerStatus;
  set playerStatus(PlayerStatus value) {
    _playerStatus = value;
    isPlayingRx.value = value.isPlaying;
  }

  final RxBool isPlayingRx = false.obs;

  final Rx<DataStatus> dataStatus = Rx(.none);

  Duration? seekToPos;
  bool hasToasted = false;
  final RxBool isSeeking = false.obs;

  final RxInt position = RxInt(0);
  final RxInt seekPosition = RxInt(0);
  int get progress => isSeeking.value ? seekPosition.value : position.value;

  int get positionInMilliseconds =>
      videoPlayerController?.state.position.inMilliseconds ?? 0;

  final RxInt buffered = RxInt(0);

  final RxInt duration = RxInt(0);

  int durationInMilliseconds = 0;

  void updateDuration(Duration value) {
    duration.value = value.inSeconds;
    durationInMilliseconds = value.inMilliseconds;
    videoPlayerServiceHandler?.onUpdateDuration(value.inSeconds);
  }

  int _playerCount = 0;

  late double lastPlaybackSpeed = 1.0;
  final RxDouble _playbackSpeed = Pref.playSpeedDefault.obs;
  late final RxDouble _longPressSpeed = Pref.longPressSpeedDefault.obs;

  final RxDouble volume = RxDouble(
    PlatformUtils.isDesktop ? Pref.desktopVolume : 1.0,
  );
  final setSystemBrightness = Pref.setSystemBrightness;

  final RxDouble brightness = (-1.0).obs;

  final RxBool showControls = false.obs;

  final RxBool showBrightnessStatus = false.obs;

  final RxBool longPressStatus = false.obs;

  final RxBool controlsLock = false.obs;

  final RxBool isFullScreen = false.obs;
  bool isLive = false;

  bool _isVertical = false;

  final Rx<VideoFitType> videoFit = Rx(.contain);

  late final RxBool continuePlayInBackground =
      Pref.continuePlayInBackground.obs;

  bool _autoPlay = false;

  // 记录历史记录
  int? _aid;
  String? _bvid;
  int? cid;
  int? _epid;
  int? _seasonId;
  int? _pgcType;
  VideoType _videoType = VideoType.ugc;
  int _heartDuration = 0;
  int? width;
  int? height;

  late final tryLook = !Accounts.get(AccountType.video).isLogin && Pref.p1080;

  late DataSource dataSource;

  Timer? _timer;
  StreamSubscription? _subForSeek;

  Box setting = GStorage.setting;

  // final Durations durations;

  String get bvid => _bvid!;

  /// 视频播放速度
  double get playbackSpeed => _playbackSpeed.value;

  // 长按倍速
  double get longPressSpeed => _longPressSpeed.value;

  /// [videoPlayerController] instance of Player
  Player? get videoPlayerController => _videoPlayerController;

  /// [videoController] instance of Player
  VideoController? get videoController => _videoController;

  bool isMuted = false;

  /// 听视频
  late final RxBool onlyPlayAudio = false.obs;

  /// 镜像
  late final RxBool flipX = false.obs;

  late final RxBool flipY = false.obs;

  final RxBool isBuffering = true.obs;

  /// 全屏方向
  // ignore: unnecessary_getters_setters
  bool get isVertical => _isVertical;

  set isVertical(bool value) {
    _isVertical = value;
  }

  /// 弹幕开关
  late final RxBool enableShowDanmaku = Pref.enableShowDanmaku.obs;
  late final RxBool enableShowLiveDanmaku = Pref.enableShowLiveDanmaku.obs;
  RxBool get enableShowDanmakuAdaptive =>
      isLive ? enableShowLiveDanmaku : enableShowDanmaku;

  late final bool autoPiP = Pref.autoPiP;
  bool get isPipMode =>
      (Platform.isAndroid && AndroidHelper.isPipMode) ||
      (PlatformUtils.isDesktop && isDesktopPip);
  late bool isDesktopPip = false;
  late nativeapi.Rectangle _lastWindowBounds;
  static nativeapi.Rectangle? _lastPipBounds;

  nativeapi.Rectangle _adjustPipBounds(
    nativeapi.Rectangle lastRect,
    nativeapi.Size size,
    double aspectRatio,
  ) {
    final lastSize = lastRect.size;
    final lastOrientation = lastSize.orientation;
    final orientation = size.orientation;

    if (lastOrientation != orientation) {
      final double width, height;
      switch (orientation) {
        case .portrait:
          if (lastSize.width > size.height) {
            height = min(lastSize.width, _lastWindowBounds.size.height);
            width = height * aspectRatio;
          } else {
            height = size.height;
            width = size.width;
          }
        case .landscape:
          if (lastSize.height > size.width) {
            width = lastSize.height;
            height = width / aspectRatio;
          } else {
            height = size.height;
            width = size.width;
          }
      }

      return _lastPipBounds = nativeapi.Rectangle(
        x: lastRect.x,
        y: lastRect.y,
        width: width,
        height: height,
      );
    }
    return _lastPipBounds = nativeapi.Rectangle(
      x: lastRect.x,
      y: lastRect.y,
      width: lastSize.width,
      height: lastSize.width / aspectRatio,
    );
  }

  bool updatePipBounds(Window window) {
    if (isDesktopPip) {
      _lastPipBounds = window.bounds;
      return true;
    }
    return false;
  }

  late final showWindowTitleBar = Pref.showWindowTitleBar;
  late final RxBool isAlwaysOnTop = false.obs;
  void setAlwaysOnTop(bool value, {Window? window}) {
    window ??= WindowController.instance.window;
    if (window == null) return;

    isAlwaysOnTop.value = value;
    window.isAlwaysOnTop = value;
  }

  void exitDesktopPip() {
    final window = WindowController.instance.window;
    if (window == null) return;

    isDesktopPip = false;
    if (showWindowTitleBar) window.titleBarStyle = .normal;
    window
      ..minimumSize = DeviceUtils.desktopMinSize
      ..bounds = _lastWindowBounds
      ..aspectRatio = 0;
    setAlwaysOnTop(false, window: window);
  }

  void enterDesktopPip() {
    final window = WindowController.instance.window;
    if (window == null) return;

    if (isFullScreen.value) return;

    isDesktopPip = true;

    _lastWindowBounds = window.bounds;

    if (showWindowTitleBar) window.titleBarStyle = .hidden;

    const shortSide = 280.0;
    const minShortSide = 160.0;
    final nativeapi.Size size;
    final nativeapi.Size minimumSize;
    final state = videoPlayerController?.state;
    int width = state?.width ?? 0;
    int height = state?.height ?? 0;
    if (width == 0) width = this.width ?? 16;
    if (height == 0) height = this.height ?? 9;
    final aspectRatio = width / height;
    if (height > width) {
      size = nativeapi.Size(width: shortSide, height: shortSide / aspectRatio);
      minimumSize = nativeapi.Size(
        width: minShortSide,
        height: minShortSide / aspectRatio,
      );
    } else {
      size = nativeapi.Size(width: shortSide * aspectRatio, height: shortSide);
      minimumSize = nativeapi.Size(
        width: minShortSide * aspectRatio,
        height: minShortSide,
      );
    }

    window.minimumSize = minimumSize;
    setAlwaysOnTop(true, window: window);
    if (_lastPipBounds != null) {
      window.bounds = _adjustPipBounds(_lastPipBounds!, size, aspectRatio);
    } else {
      window.contentSize = size;
    }
    window.aspectRatio = aspectRatio;
  }

  void toggleDesktopPip() {
    if (isDesktopPip) {
      exitDesktopPip();
    } else {
      enterDesktopPip();
    }
  }

  late bool _isAutoEnterPip = false;
  bool get isAutoEnterPip => _isAutoEnterPip;

  static bool get _isCurrVideoPage {
    final routing = Get.routing;
    if (routing.route is! GetPageRoute) {
      return false;
    }
    return _isVideoPage(routing.current);
  }

  static bool _isVideoPage(String routeName) {
    return routeName == '/videoV' || routeName == '/liveRoom';
  }

  void enterPip({bool autoEnter = false}) {
    if (videoPlayerController case NativePlayer(:final state)) {
      if (Platform.isIOS) {
        if (videoController?.id.value case final textureId?) {
          IOSPipHelper.enter(
            textureId,
            width: state.width == 0 ? width : state.width,
            height: state.height == 0 ? height : state.height,
            autoEnter: autoEnter,
            state: _iosPipState(state),
          );
        }
        return;
      }
      PageUtils.enterPip(
        autoEnter: autoEnter,
        width: state.width == 0 ? width : state.width,
        height: state.height == 0 ? height : state.height,
        isLive: isLive,
        isPlaying: playerStatus.isPlaying,
      );
    }
  }

  void _disableAutoEnterPip() {
    if (_isAutoEnterPip) {
      if (Platform.isIOS) {
        IOSPipHelper.disableAutoEnter();
      } else {
        PiliAndroidHelper.disableAutoEnterPip();
      }
    }
  }

  void disableAutoEnterPip() => _disableAutoEnterPip();

  void enableAutoEnterPipIfNeeded() {
    if (_isAutoEnterPip && playerStatus.isPlaying) {
      if (_isCurrVideoPage) {
        enterPip(autoEnter: true);
      } else {
        _disableAutoEnterPip();
      }
    }
  }

  Map<String, Object> _iosPipState(PlayerState state, [Duration? position]) {
    return {
      'isPlaying': playerStatus.isPlaying,
      'isBuffering': isBuffering.value,
      'isLive': isLive,
      'position': (position ?? state.position).inMilliseconds,
      'duration': durationInMilliseconds,
      'speed': state.rate,
    };
  }

  void _updateIOSPip([Duration? position]) {
    if (Platform.isIOS && IOSPipHelper.needsUpdate) {
      if (_videoPlayerController case final player?) {
        IOSPipHelper.update(_iosPipState(player.state, position));
      }
    }
  }

  // 弹幕相关配置
  late final enableTapDm = PlatformUtils.isMobile && Pref.enableTapDm;
  late RuleFilter filters = Pref.danmakuFilterRule;
  // 关联弹幕控制器
  DanmakuController<DanmakuExtra>? danmakuController;
  bool showDanmaku = true;
  Set<int> dmState = <int>{};
  late final mergeDanmaku = Pref.mergeDanmaku;
  late final String midHash = getCrc32(
    ascii.encode(Accounts.main.mid.toString()),
    0,
  ).toRadixString(16);
  late final RxDouble danmakuOpacity = Pref.danmakuOpacity.obs;

  late List<double> speedList = Pref.speedList;
  late bool enableAutoLongPressSpeed = Pref.enableAutoLongPressSpeed;
  late final showControlDuration = Pref.enableLongShowControl
      ? const Duration(seconds: 30)
      : const Duration(seconds: 3);
  // 字幕
  late double subtitleFontScale = Pref.subtitleFontScale;
  late double subtitleFontScaleFS = Pref.subtitleFontScaleFS;
  late int subtitlePaddingH = Pref.subtitlePaddingH;
  int? tmpSubtitlePaddingB;
  late int subtitlePaddingB = Pref.subtitlePaddingB;
  late double subtitleBgOpacity = Pref.subtitleBgOpacity;
  final bool showVipDanmaku = Pref.showVipDanmaku; // loop unswitching
  late double subtitleStrokeWidth = Pref.subtitleStrokeWidth;
  late int subtitleFontWeight = Pref.subtitleFontWeight;

  // settings
  late final showFSActionItem = Pref.showFSActionItem;
  late final enableShrinkVideoSize = Pref.enableShrinkVideoSize;
  late final darkVideoPage = Pref.darkVideoPage;
  late final enableSlideVolumeBrightness = Pref.enableSlideVolumeBrightness;
  late final enableSlideFS = Pref.enableSlideFS;
  late final enableDragSubtitle = Pref.enableDragSubtitle;
  late final fastForBackwardDuration = Duration(
    seconds: Pref.fastForBackwardDuration,
  );

  late final horizontalSeasonPanel = Pref.horizontalSeasonPanel;
  late final preInitPlayer = Pref.preInitPlayer;
  late final showRelatedVideo = Pref.showRelatedVideo;
  late final showVideoReply = Pref.showVideoReply;
  late final showBangumiReply = Pref.showBangumiReply;
  late final reverseFromFirst = Pref.reverseFromFirst;
  late final horizontalPreview = Pref.horizontalPreview;
  late final showDmChart = Pref.showDmChart;
  late final showViewPoints = Pref.showViewPoints;
  late final showFsScreenshotBtn = Pref.showFsScreenshotBtn;
  late final showFsLockBtn = Pref.showFsLockBtn;
  late final keyboardControl = Pref.keyboardControl;
  late final uiScale = Pref.uiScale;

  late final bool autoEnterFullScreen = Pref.autoEnterFullScreen;
  late final bool autoExitFullscreen = Pref.autoExitFullscreen;
  late final bool autoPlayEnable = Pref.autoPlayEnable;
  late final bool enableVerticalExpand = Pref.enableVerticalExpand;
  late final bool pipNoDanmaku = Pref.pipNoDanmaku;

  late final bool tempPlayerConf = Pref.tempPlayerConf;

  late int? cacheVideoQa = PlatformUtils.isMobile ? null : Pref.defaultVideoQa;
  late int cacheAudioQa = Pref.defaultAudioQa;
  bool enableHeart = true;
  late final String? hwdec = Pref.enableHA ? Pref.hardwareDecoding : null;

  late final progressType = Pref.btmProgressBehavior;
  late final enableQuickDouble = Pref.enableQuickDouble;
  late final fullScreenGestureReverse = Pref.fullScreenGestureReverse;

  late final isRelative = Pref.useRelativeSlide;
  late final offset = isRelative
      ? Pref.sliderDuration / 100
      : Pref.sliderDuration * 1000;

  num get sliderScale => isRelative ? durationInMilliseconds * offset : offset;

  // 播放顺序相关
  late PlayRepeat playRepeat = Pref.playRepeat;

  TextStyle get subTitleStyle => TextStyle(
    height: 1.5,
    fontSize:
        16 * (isFullScreen.value ? subtitleFontScaleFS : subtitleFontScale),
    letterSpacing: 0.1,
    wordSpacing: 0.1,
    color: Colors.white,
    fontWeight: FontWeight.values[subtitleFontWeight],
    backgroundColor: subtitleBgOpacity == 0
        ? null
        : Colors.black.withValues(alpha: subtitleBgOpacity),
  );

  late final Rx<SubtitleViewConfiguration> subtitleConfig = getSubConfig.obs;

  SubtitleViewConfiguration get getSubConfig {
    final subTitleStyle = this.subTitleStyle;
    return SubtitleViewConfiguration(
      style: subTitleStyle,
      strokeStyle: subtitleBgOpacity == 0
          ? subTitleStyle.copyWith(
              color: null,
              background: null,
              backgroundColor: null,
              foreground: Paint()
                ..color = Colors.black
                ..style = PaintingStyle.stroke
                ..strokeWidth = subtitleStrokeWidth,
            )
          : null,
      padding: EdgeInsets.only(
        left: subtitlePaddingH.toDouble(),
        right: subtitlePaddingH.toDouble(),
        bottom: subtitlePaddingB.toDouble(),
      ),
      textScaleFactor: 1,
    );
  }

  void updateSubtitleStyle() {
    subtitleConfig.value = getSubConfig;
  }

  void onUpdatePadding(EdgeInsets padding) {
    tmpSubtitlePaddingB = null;
    subtitlePaddingB = padding.bottom.round().clamp(0, 200);
    updateSubtitleStyle();
    putSubtitleSettings();
  }

  static PlPlayerController? get instance => _instance;

  static bool instanceExists() {
    return _instance != null;
  }

  static void setPlayCallBack(
    PlayCallback? playCallBack, {
    PlayOwner? playOwner,
  }) {
    _playCallBack = playCallBack;
    _playOwner = playOwner;
  }

  static PlayOwner? _playOwner;
  static PlayOwner? get playOwner => _playOwner;
  static PlayCallback? _playCallBack;

  static Future<void>? playIfExists() {
    return _playCallBack?.call();
  }

  // try to get PlayerStatus
  static PlayerStatus? getPlayerStatusIfExists() {
    return _instance?.playerStatus;
  }

  static Future<void>? pauseIfExists({
    bool notify = true,
    bool isInterrupt = false,
  }) {
    if (_instance?.playerStatus.isPlaying ?? false) {
      return _instance?.pause(notify: notify, isInterrupt: isInterrupt);
    }
    return null;
  }

  static Future<void>? seekToIfExists(
    Duration position, {
    bool isSeek = true,
  }) {
    return _instance?.seekTo(position, isSeek: isSeek);
  }

  static double? getVolumeIfExists() {
    return _instance?.volume.value;
  }

  static Future<void>? setVolumeIfExists(
    double volumeNew, {
    bool showIndicator = true,
  }) {
    return _instance?.setVolume(volumeNew, showIndicator: showIndicator);
  }

  bool _isDucked = false;
  double? _preDuckVolume;

  static void setDuckVolumeIfExists(bool duck) {
    _instance?._setDuckVolume(duck);
  }

  void _setDuckVolume(bool duck) {
    final player = _videoPlayerController;
    if (player == null) return;
    if (duck) {
      if (_isDucked) return;
      _isDucked = true;
      final currentVol =
          PlatformUtils.isMobile ? Pref.playerVolume / 100 : volume.value;
      _preDuckVolume = currentVol;
      if (!isMuted) {
        final fut = setVolumeCapped(player, currentVol * 0.5);
        if (fut != null) unawaited(fut);
      }
    } else {
      if (!_isDucked) return;
      _isDucked = false;
      final restoreVol =
          _preDuckVolume ??
          (PlatformUtils.isMobile ? Pref.playerVolume / 100 : volume.value);
      _preDuckVolume = null;
      if (!isMuted) {
        final fut = setVolumeCapped(player, restoreVol);
        if (fut != null) unawaited(fut);
      }
    }
  }

  Box video = GStorage.video;

  bool visible = true;

  DeviceOrientation? _orientation;
  late final checkIsAutoRotate = Platform.isAndroid && mode != .gravity;
  StreamSubscription<OrientationParams>? _orientationListener;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _wasDisconnected = false;

  void _stopOrientationListener() {
    _orientationListener?.cancel();
    _orientationListener = null;
  }

  void _onConnectivityChanged(List<ConnectivityResult> result) {
    final isNone =
        result.isEmpty || result.every((e) => e == ConnectivityResult.none);
    if (isNone) {
      _wasDisconnected = true;
      return;
    }
    final hadFailure =
        _wasDisconnected ||
        _recoverAttempts > 0 ||
        _needRefreshOnResume ||
        _recoverTimer != null ||
        dataStatus.value == DataStatus.error;
    _wasDisconnected = false;
    if (!hadFailure || _playerCount == 0 || !_hasDataSource || isFileSource) {
      return;
    }
    _resetRecoverBackoff();
    _cancelScheduledRecover();
    if (isLive ||
        ((_videoPlayerController?.state.playing ?? false) &&
            !isSeeking.value) ||
        dataStatus.value == DataStatus.error) {
      _scheduleRecover(const Duration(milliseconds: 500));
    } else if (_videoPlayerController != null) {
      _needRefreshOnResume = true;
    }
  }

  void _onOrientationChanged(OrientationParams param) {
    _orientation = param.orientation;
    if (Platform.isIOS && !visible) return;
    if (controlsLock.value) return;
    final orientation = param.orientation;
    final isFullScreen = this.isFullScreen.value;
    if (checkIsAutoRotate &&
        param.isAutoRotate != true &&
        (!isFullScreen ||
            _isVertical ||
            orientation == .portraitUp ||
            orientation == .portraitDown)) {
      return;
    }
    switch (orientation) {
      case .portraitUp:
        if (!horizontalScreen && !_isVertical && isFullScreen) {
          if (!isManualFS) {
            triggerFullScreen(status: false, orientation: orientation);
          }
        } else {
          portraitUpMode();
        }
      case .portraitDown:
        if (!horizontalScreen) return;
        portraitDownMode();
      case .landscapeLeft:
        if (!horizontalScreen && !isFullScreen) {
          triggerFullScreen(orientation: orientation, isManualFS: false);
        } else {
          landscapeLeftMode();
        }
      case .landscapeRight:
        if (!horizontalScreen && !isFullScreen) {
          triggerFullScreen(orientation: orientation, isManualFS: false);
        } else {
          landscapeRightMode();
        }
    }
  }

  // 添加一个私有构造函数
  PlPlayerController._() {
    if (PlatformUtils.isMobile) {
      _orientationListener = NativeDeviceOrientationPlatform.instance
          .onOrientationChanged(
            checkIsAutoRotate: checkIsAutoRotate,
            angleDegrees: Platform.isAndroid ? Pref.angleDegrees : null,
          )
          .listen(_onOrientationChanged);
    }

    _connectivitySub = Connectivity().onConnectivityChanged
        .skip(1)
        .listen(_onConnectivityChanged);

    if (!Accounts.heartbeat.isLogin || Pref.historyPause) {
      enableHeart = false;
    }

    if (Platform.isAndroid && autoPiP) {
      if (DeviceUtils.sdkInt < 31) {
        final func = Runnable.implement($Runnable(run: _onUserLeaveHint));
        AndroidHelper$ToDart.onUserLeaveHint = func;
        func.release();
      } else {
        _isAutoEnterPip = true;
      }
    } else if (Platform.isIOS && autoPiP && IOSPipHelper.isAvailable) {
      _isAutoEnterPip = true;
    }
  }

  void _onUserLeaveHint() {
    if (playerStatus.isPlaying && _isCurrVideoPage) {
      enterPip();
    }
  }

  // 获取实例 传参
  static PlPlayerController getInstance({bool isLive = false}) {
    // 如果实例尚未创建，则创建一个新实例
    return (_instance ??= PlPlayerController._())
      ..isLive = isLive
      .._playerCount += 1;
  }

  bool _processing = false;
  bool get processing => _processing;
  bool _hasDataSource = false;
  int _loadSeq = 0;
  Future<void>? _setDataSourceLock;
  Future<Player?>? _initPlayerFuture;
  bool _shaderInitialized = false;

  // offline
  bool get isFileSource => _hasDataSource && dataSource is FileSource;

  void updateCallbacks({
    VoidCallback? onInit,
    SourceRefreshCallback? onSourceRefresh,
  }) {
    _onInit = onInit;
    _onSourceRefresh = onSourceRefresh;
    if (_sourceExpiryTimer == null) {
      _startSourceExpiryTimer();
    }
  }

  // 初始化资源
  Future<void> setDataSource(
    DataSource dataSource, {
    bool isLive = false,
    bool autoplay = true,
    // 初始化播放位置
    Duration? seekTo,
    // 初始化播放速度
    double speed = 1.0,
    int? width,
    int? height,
    Duration? duration,
    // 方向
    bool? isVertical,
    // 记录历史记录
    int? aid,
    String? bvid,
    int? cid,
    int? epid,
    int? seasonId,
    int? pgcType,
    VideoType? videoType,
    VoidCallback? onInit,
    Volume? volume,
    bool autoFullScreenFlag = false,
    SourceRefreshCallback? onSourceRefresh,
  }) async {
    final loadSeq = ++_loadSeq;
    _processing = true;
    final prevLock = _setDataSourceLock;
    final lockCompleter = Completer<void>();
    _setDataSourceLock = lockCompleter.future;
    bool shouldCallOnInit = false;
    try {
      if (prevLock != null) {
        await prevLock;
      }
      if (loadSeq != _loadSeq || _playerCount == 0) {
        return;
      }
      _cancelScheduledRecover();
      _stopBufferingWatchdog();
      _needRefreshOnResume = false;
      // A refresh re-enters here; only a new load may reset the backoff.
      if (!_refreshingSource) {
        _resetRecoverBackoff();
        _lastRefreshAt = null;
        _decodeFallbackBurstCount = 0;
      }
      _lastValidPosition = seekTo ?? Duration.zero;
      this.isLive = isLive;
      _videoType = videoType ?? VideoType.ugc;
      this.width = width;
      this.height = height;
      this.dataSource = dataSource;
      _hasDataSource = true;
      _autoPlay = autoplay;
      // 初始化数据加载状态
      dataStatus.value = DataStatus.loading;
      // 初始化全屏方向
      _isVertical = isVertical ?? false;
      _aid = aid;
      _bvid = bvid;
      this.cid = cid;
      _epid = epid;
      _seasonId = seasonId;
      _pgcType = pgcType;
      _onInit = onInit;
      _onSourceRefresh = onSourceRefresh;
      _sourceExpiresAt = dataSource is FileSource
          ? null
          : PlayUrlExpiry.trustedExpiry([
              dataSource.videoSource,
              dataSource.audioSource,
            ]);
      _stopSourceExpiryTimer();

      if (showSeekPreview) {
        _clearPreview();
      }
      cancelLongPressTimer();
      if (_videoPlayerController?.state.playing == true) {
        await pause(notify: false);
      }

      if (loadSeq != _loadSeq || _playerCount == 0) {
        return;
      }
      // 配置Player 音轨、字幕等等
      final created = await _createVideoController(
        dataSource,
        seekTo,
        volume,
        loadSeq,
      );

      if (_playerCount == 0) {
        _removeListeners();
        _videoPlayerController?.dispose();
        _videoPlayerController = null;
        _videoController = null;
        return;
      }
      if (!created || loadSeq != _loadSeq) {
        return;
      }

      if (duration ?? _videoPlayerController?.state.duration case final d?) {
        updateDuration(d);
      }
      position.value = buffered.value = seekTo?.inSeconds ?? 0;
      _recoverPosition = position.value;

      dataStatus.value = .loaded;
      _startSourceExpiryTimer();

      if (autoFullScreenFlag && autoEnterFullScreen) {
        triggerFullScreen(status: true);
      }

      await _initializePlayer();
      if (loadSeq != _loadSeq || _playerCount == 0) {
        return;
      }
      shouldCallOnInit = true;
    } catch (err, stackTrace) {
      if (loadSeq == _loadSeq && _playerCount > 0) {
        _stopSourceExpiryTimer();
        dataStatus.value = DataStatus.error;
      }
      if (kDebugMode) {
        debugPrint(stackTrace.toString());
        debugPrint('plPlayer err:  $err');
      }
    } finally {
      if (loadSeq == _loadSeq || _playerCount == 0) {
        _processing = false;
      }
      if (identical(_setDataSourceLock, lockCompleter.future)) {
        _setDataSourceLock = null;
      }
      lockCompleter.complete();
    }
    if (shouldCallOnInit && loadSeq == _loadSeq && _playerCount > 0) {
      onInit?.call();
    }
  }

  String? shadersDirPath;
  Future<String> get copyShadersToExternalDirectory async {
    if (shadersDirPath != null) {
      return shadersDirPath!;
    }

    return shadersDirPath = await AssetUtils.getOrCopy(
      'assets/shaders',
      Assets.mpvAnime4KShaders.followedBy(Assets.mpvAnime4KShadersLite),
      path.join(appSupportDirPath, 'anime_shaders'),
    );
  }

  late final isAnim = _pgcType == 1 || _pgcType == 4;
  late final Rx<SuperResolutionType> superResolutionType =
      (isAnim ? Pref.superResolutionType : SuperResolutionType.disable).obs;
  Future<void> setShader([SuperResolutionType? type, NativePlayer? pp]) async {
    if (type == null) {
      type = superResolutionType.value;
    } else {
      superResolutionType.value = type;
      if (isAnim && !tempPlayerConf) {
        setting.put(SettingBoxKey.superResolutionType, type.index);
      }
    }
    pp ??= _videoPlayerController;
    if (pp == null) return;
    switch (type) {
      case SuperResolutionType.disable:
        return pp.command(const ['change-list', 'glsl-shaders', 'clr', '']);
      case SuperResolutionType.efficiency:
        return pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          PathUtils.buildShadersAbsolutePath(
            await copyShadersToExternalDirectory,
            Assets.mpvAnime4KShadersLite,
          ),
        ]);
      case SuperResolutionType.quality:
        return pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          PathUtils.buildShadersAbsolutePath(
            await copyShadersToExternalDirectory,
            Assets.mpvAnime4KShaders,
          ),
        ]);
    }
  }

  VoidCallback? _onInit;
  SourceRefreshCallback? _onSourceRefresh;
  DateTime? _sourceExpiresAt;
  Timer? _sourceExpiryTimer;
  DateTime? _backgroundedAt;
  DateTime? _lastRefreshAt;
  Duration _lastValidPosition = Duration.zero;
  Duration get lastValidPosition => _lastValidPosition;
  bool _refreshingSource = false;
  bool _needRefreshOnResume = false;

  Timer? _recoverTimer;
  bool _scheduledForceNewUrl = false;

  int _recoverAttempts = 0;
  DateTime? _nextAutoRecoverAt;
  int _recoverPosition = 0;

  /// Automatic retries stop after this many attempts without playback
  /// progressing (~3.5 min of backoff), until the user retries.
  static const _maxAutoRecoverAttempts = 8;

  DateTime? _decodeErrorWindowStart;
  int _decodeErrorCount = 0;
  bool _hwdecFallbackApplied = false;
  int _decodeFallbackBurstCount = 0;

  Timer? _bufferingWatchdogTimer;
  static const _bufferingStallTimeout = Duration(seconds: 20);

  /// While paused in background, mpv stops reading once its cache is full, so
  /// a connection dropped by NAT/CDN or frozen by Android's cached apps
  /// freezer goes unnoticed until the cache drains mid-playback. Past this,
  /// reconnect on resume instead.
  static const _staleConnectionAfter = Duration(seconds: 30);

  void _startBufferingWatchdog() {
    if (_bufferingWatchdogTimer != null ||
        _playerCount == 0 ||
        isFileSource ||
        !isBuffering.value ||
        !playerStatus.isPlaying) {
      return;
    }
    _bufferingWatchdogTimer = Timer(_bufferingStallTimeout, () {
      _bufferingWatchdogTimer = null;
      if (_playerCount == 0 ||
          isFileSource ||
          !isBuffering.value ||
          !playerStatus.isPlaying ||
          isSeeking.value ||
          _processing ||
          _refreshingSource) {
        return;
      }
      unawaited(recoverSource());
    });
  }

  void _stopBufferingWatchdog() {
    _bufferingWatchdogTimer?.cancel();
    _bufferingWatchdogTimer = null;
  }

  void _resetRecoverBackoff() {
    _recoverAttempts = 0;
    _nextAutoRecoverAt = null;
  }

  // 3s, 6s, 12s, ... capped at 60s.
  static Duration _recoverBackoff(int attempts) =>
      Duration(seconds: min(60, 3 << (min(attempts, 6) - 1)));

  bool get _isSourceExpiredOrNear {
    final expiresAt = _sourceExpiresAt;
    if (expiresAt == null) return false;
    return !DateTime.now().isBefore(
      expiresAt.subtract(PlayUrlExpiry.expiryMargin),
    );
  }

  void _stopSourceExpiryTimer() {
    _sourceExpiryTimer?.cancel();
    _sourceExpiryTimer = null;
  }

  // An established FLV connection isn't re-validated by the CDN, only HLS
  // keeps refetching its playlist with the URL.
  bool get _refreshBeforeExpiry =>
      !isLive || (_hasDataSource && dataSource.videoSource.contains('.m3u8'));

  void _startSourceExpiryTimer() {
    _stopSourceExpiryTimer();
    final expiresAt = _sourceExpiresAt;
    if (expiresAt == null || _onSourceRefresh == null) return;
    if (!_refreshBeforeExpiry) return;
    _sourceExpiryTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_playerCount == 0 ||
          _refreshingSource ||
          _processing ||
          !playerStatus.isPlaying ||
          _videoPlayerController == null) {
        return;
      }
      if (!DateTime.now().isBefore(
        expiresAt.subtract(PlayUrlExpiry.refreshAhead),
      )) {
        _scheduleRecover(Duration.zero, forceNewUrl: true);
      }
    });
  }

  void onEnterBackground() {
    _backgroundedAt ??= DateTime.now();
  }

  void onExitBackground() {
    final bgAt = _backgroundedAt;
    _backgroundedAt = null;
    if (bgAt == null || isFileSource || isPipMode) return;
    if (_videoPlayerController?.state.playing ?? false) {
      // Kept playing in background, stream errors were handled as they came.
      if (_refreshBeforeExpiry && _isSourceExpiredOrNear) {
        _scheduleRecover(Duration.zero, forceNewUrl: true);
      }
    } else if (_isSourceExpiredOrNear ||
        DateTime.now().difference(bgAt) >= _staleConnectionAfter) {
      _needRefreshOnResume = true;
    }
  }

  /// Reopens the current source, or fetches a new URL when [forceNewUrl] is
  /// set, the URL is (nearly) expired, or a plain reopen didn't help.
  ///
  /// Automatic retries back off exponentially until playback progresses
  /// again; [userInitiated] retries bypass and reset the backoff.
  Future<bool> recoverSource({
    bool forceNewUrl = false,
    bool userInitiated = false,
  }) async {
    if (_playerCount == 0 ||
        _refreshingSource ||
        _processing ||
        dataStatus.value == DataStatus.loading ||
        (_videoPlayerController == null && _onSourceRefresh == null) ||
        isFileSource) {
      return false;
    }
    final now = DateTime.now();
    if (userInitiated) {
      _cancelScheduledRecover();
      _resetRecoverBackoff();
    } else if (_recoverAttempts >= _maxAutoRecoverAttempts) {
      return false;
    } else if (_nextAutoRecoverAt case final next? when now.isBefore(next)) {
      return false;
    }
    _recoverAttempts++;
    _nextAutoRecoverAt = now.add(_recoverBackoff(_recoverAttempts));
    _recoverPosition = position.value;

    final didRecentFastRefresh =
        _lastRefreshAt != null &&
        now.difference(_lastRefreshAt!) < const Duration(seconds: 25);
    final shouldForce =
        isLive ||
        forceNewUrl ||
        _isSourceExpiredOrNear ||
        didRecentFastRefresh ||
        _videoPlayerController == null;
    if (shouldForce && _onSourceRefresh != null) {
      _lastRefreshAt = null;
      _refreshingSource = true;
      try {
        if (await _onSourceRefresh!()) return true;
      } catch (_) {
      } finally {
        _refreshingSource = false;
      }
      if (_playerCount == 0) return false;
      if (isLive) {
        // Live room may be offline; don't fall through to refreshPlayer() loop.
        return false;
      }
      if (_isSourceExpiredOrNear || forceNewUrl) {
        // Nothing usable to reopen (or proactive refresh while still playing):
        // reschedule with backoff instead of reopening the dead/expiring URL.
        _scheduleRecover(Duration.zero, forceNewUrl: true);
        return false;
      }
    }
    _lastRefreshAt = now;
    final future = refreshPlayer();
    if (future == null) return false;
    await future;
    return true;
  }

  static const _streamBreakFragments = <String>[
    'Stream ends prematurely',
    'Seek failed',
    'URL read error',
    'Failed to reconnect',
    'Unexpected offset',
    'HTTP error ',
    'Error reading HTTP response',
    'tcp: ffurl_read returned ',
    'Failed to open https://',
    'Failed to open http://',
    'Can not open external file https://',
    'Can not open external file http://',
  ];

  /// Bitstream/decoder errors that are harmless in isolation; only a burst of
  /// them means the stream is corrupt and worth reopening.
  static const _decodeErrorFragments = <String>[
    'Invalid NAL unit size',
    'Error splitting the input into NAL',
    'missing picture in access unit',
    'Invalid OBU length',
    'extension_header_reserved_3bits',
    'Failed to dequeue output buffer',
    'Failed to dequeue input buffer',
  ];

  static final _urlQueryRegExp = RegExp(
    r'(https?://[^\s?;,\])"}]+)\?[^\s;,\])"}]*',
  );

  static String _redactUrls(String input) {
    return input.replaceAllMapped(_urlQueryRegExp, (m) => '${m[1]}?<redacted>');
  }

  void _fallbackToSoftwareDecode(NativePlayer player) {
    if (hwdec == null || _hwdecFallbackApplied) return;
    _hwdecFallbackApplied = true;
    player.setProperty('hwdec', 'no');
    SmartDialog.showToast('硬件解码异常，已自动切换至软解');
  }

  bool _isDecodeErrorBurst(String event) {
    if (!_decodeErrorFragments.any(event.contains)) return false;
    final now = DateTime.now();
    final windowStart = _decodeErrorWindowStart;
    if (windowStart == null ||
        now.difference(windowStart) > const Duration(seconds: 5)) {
      _decodeErrorWindowStart = now;
      _decodeErrorCount = 0;
    }
    if (++_decodeErrorCount < 10) return false;
    _decodeErrorWindowStart = null;
    return true;
  }

  void _cancelScheduledRecover() {
    _recoverTimer?.cancel();
    _recoverTimer = null;
    _scheduledForceNewUrl = false;
  }

  /// Runs an automatic [recoverSource] after [delay], postponed until the
  /// backoff allows it. Requests made while one is pending are merged into it.
  ///
  /// The retry must not be dropped: after a failed reopen mpv stays idle and
  /// reports nothing further.
  void _scheduleRecover(Duration delay, {bool forceNewUrl = false}) {
    _scheduledForceNewUrl |= forceNewUrl;
    if (_recoverTimer != null) return;
    if (_recoverAttempts >= _maxAutoRecoverAttempts) {
      _scheduledForceNewUrl = false;
      _needRefreshOnResume = true;
      return;
    }
    if (_nextAutoRecoverAt case final next?) {
      final wait = next.difference(DateTime.now());
      if (wait > delay) delay = wait;
    }
    _recoverTimer = Timer(delay, () {
      _recoverTimer = null;
      if (_playerCount == 0 || isFileSource) {
        _scheduledForceNewUrl = false;
        return;
      }
      if (_nextAutoRecoverAt case final next?
          when DateTime.now().isBefore(next)) {
        _scheduleRecover(Duration.zero);
        return;
      }
      final force = _scheduledForceNewUrl;
      _scheduledForceNewUrl = false;
      // A running load/recovery cancels or reschedules this itself.
      if (_refreshingSource || _processing) return;
      if (isLive ||
          ((_videoPlayerController?.state.playing ?? false) &&
              !isSeeking.value) ||
          dataStatus.value == DataStatus.error) {
        unawaited(recoverSource(forceNewUrl: force));
      } else {
        _needRefreshOnResume = true;
      }
    });
  }

  /// [fromLog] events come from the raw mpv log rather than [Player.stream]'s
  /// error stream; they are only used to detect a broken stream.
  void _handlePlayerError(
    NativePlayer player,
    String event, {
    bool fromLog = false,
  }) {
    if (isFileSource && event.startsWith("Failed to open file")) {
      return;
    }
    final isStreamBreak = _streamBreakFragments.any(event.contains);
    final isDecodeBurst = !isStreamBreak && _isDecodeErrorBurst(event);
    if (isStreamBreak || isDecodeBurst) {
      if (isDecodeBurst) {
        _decodeFallbackBurstCount++;
        if (hwdec != null &&
            !_hwdecFallbackApplied &&
            _decodeFallbackBurstCount >= 2) {
          _fallbackToSoftwareDecode(player);
        }
      }
      if (isLive) {
        _scheduleRecover(
          const Duration(milliseconds: 1500),
          forceNewUrl: true,
        );
      } else if (player.state.playing) {
        _scheduleRecover(const Duration(milliseconds: 1000));
      } else {
        _needRefreshOnResume = true;
      }
      return;
    }
    if (isLive || fromLog) return;
    if (event.startsWith('Could not open codec')) {
      if (hwdec != null && !_hwdecFallbackApplied) {
        _fallbackToSoftwareDecode(player);
        if (!isFileSource && player.state.playing) {
          _scheduleRecover(const Duration(milliseconds: 500));
        }
      } else {
        SmartDialog.showToast('无法加载解码器, $event，可能会切换至软解');
      }
    } else if (!onlyPlayAudio.value) {
      if (event.startsWith("error running") ||
          event.startsWith("Failed to open .") ||
          event.startsWith("Cannot open") ||
          event.startsWith("Can not open")) {
        return;
      }
      if (!kDebugMode) {
        Utils.reportError(_redactUrls('$event\n${player.state.playlist}'));
      }
    }
  }

  Future<Player?> _initPlayer() async {
    assert(_videoPlayerController == null);
    final opt = {
      'video-sync': Pref.videoSync,
      if (Platform.isAndroid) 'ao': Pref.audioOutput,
      'network-timeout': '10',
    };
    final autosync = Pref.autosync;
    if (autosync != '0') {
      opt['autosync'] = autosync;
    }

    final player = await Player.create(
      configuration: PlayerConfiguration(
        logLevel: kDebugMode ? .warn : .error,
        options: opt,
      ),
    );

    if (_playerCount == 0) {
      await player.dispose();
      return null;
    }

    // >100% 的音量走 af 增益+限幅，避免直接放大 mpv volume 导致削波
    await setVolumeCapped(
      player,
      PlatformUtils.isMobile ? Pref.playerVolume / 100 : volume.value,
    );

    assert(_videoController == null);

    final VideoController videoController;
    try {
      videoController = await VideoController.create(
        player,
        configuration: VideoControllerConfiguration(
          enableHardwareAcceleration: hwdec != null,
          androidAttachSurfaceAfterVideoParameters: false,
          hwdec: hwdec,
        ),
      );
    } catch (_) {
      await player.dispose();
      rethrow;
    }

    if (_playerCount == 0) {
      await player.dispose();
      return null;
    }

    _videoController = videoController;

    if (Platform.isAndroid) {
      // Avoid sizing the surface using mpv's idle window between media loads.
      player.setProperty('force-window', 'no');
    }

    player.setMediaHeader(userAgent: BrowserUa.pc, referer: HttpString.baseUrl);

    _videoPlayerController = player;
    _startListeners(player);

    return player;
  }

  late final buffer = Pref.initBuffer(_playbackSpeed.value);
  late final liveBuffer = Pref.initLiveBuffer();

  // 配置播放器
  Future<bool> _createVideoController(
    DataSource dataSource,
    Duration? seekTo,
    Volume? volume,
    int loadSeq,
  ) async {
    isBuffering.value = false;
    _stopBufferingWatchdog();
    _needRefreshOnResume = false;
    _heartDuration = 0;
    danmakuController?.clear();

    var player = _videoPlayerController;

    if (player == null) {
      player = await (_initPlayerFuture ??= _initPlayer().whenComplete(() {
        _initPlayerFuture = null;
      }));
      if (player == null || _playerCount == 0 || loadSeq != _loadSeq) {
        return false;
      }
    }

    if (!_shaderInitialized && isAnim && superResolutionType.value != .disable) {
      _shaderInitialized = true;
      await setShader(null, player);
      if (_playerCount == 0 || loadSeq != _loadSeq) {
        return false;
      }
    }

    final Map<String, String> extras = {
      if (dataSource is FileSource)
        'cache': 'no'
      else if (isLive)
        ...liveBuffer
      else
        ...buffer,
    };

    String video = dataSource.videoSource;
    if (dataSource.audioSource case final audio? when (audio.isNotEmpty)) {
      if (onlyPlayAudio.value) {
        video = audio;
      } else {
        // dely_open need provide length
        video =
            ('edl://'
            '!no_chapters;'
            // '!delay_open,media_type=video;'
            '%${isFileSource ? utf8.encode(video).length : video.length}%$video;'
            '!new_stream;!no_chapters;'
            // '!delay_open,media_type=audio;'
            '%${isFileSource ? utf8.encode(audio).length : audio.length}%$audio');
      }
      audioFilterExtras(volume, map: extras);
    }

    assert(!isLive || seekTo == null);
    await player.open(
      Media(
        video,
        start: seekTo,
        extras: extras.isEmpty ? null : extras,
      ),
      play: false,
    );
    return loadSeq == _loadSeq && _playerCount > 0;
  }

  Future<void>? refreshPlayer() {
    if (isFileSource) {
      return null;
    }
    if (_videoPlayerController case final ctr? when (ctr.current.isNotEmpty)) {
      _cancelScheduledRecover();
      _needRefreshOnResume = false;
      var media = ctr.current.last;
      if (!isLive) {
        var pos = ctr.state.position;
        if (pos == Duration.zero) {
          pos = _lastValidPosition > Duration.zero
              ? _lastValidPosition
              : (media.start ?? Duration(seconds: position.value));
        } else {
          _lastValidPosition = pos;
        }
        if (pos > Duration.zero) {
          media = media.copyWith(start: pos);
        }
      }
      _refreshingSource = true;
      return ctr.open(media, play: true).whenComplete(() {
        _refreshingSource = false;
        _onInit?.call();
      });
    }
    return null;
  }

  // 开始播放
  Future<void> _initializePlayer() async {
    if (_instance == null) return;
    // 设置倍速
    if (_videoPlayerController case final player?) {
      final speed = isLive ? 1.0 : playbackSpeed;
      if (player.state.rate != speed) {
        await setPlaybackSpeed(speed);
      }
    }
    _initVideoFit();

    // 自动播放
    if (_autoPlay) {
      playIfExists();
    }
  }

  List<StreamSubscription>? _subscriptions;
  final Set<ValueChanged<Duration>> _positionListeners = {};
  final Set<ValueChanged<PlayerStatus>> _statusListeners = {};

  Timer? _wakeLockTimer;

  void _startWakeLockTimer() {
    _wakeLockTimer?.cancel();
    _wakeLockTimer = Timer(
      const Duration(milliseconds: 500),
      _stopWakeLock,
    );
  }

  void _stopWakeLockTimer() {
    _wakeLockTimer?.cancel();
    _wakeLockTimer = null;
  }

  void _stopWakeLock() {
    _wakeLockTimer = null;
    WakelockPlus.disable();
    if (!playerStatus.isCompleted) {
      _updatePlaybackState(debugLabel: 'onVideoPaused');
    }
  }

  void _updatePlaybackState({Duration? position, String? debugLabel}) {
    final pos = position ?? _videoPlayerController?.state.position;
    if (pos == null) return;
    videoPlayerServiceHandler?.onUpdateState(
      playerStatus,
      isBuffering.value,
      isLive,
      position: pos,
      speed: playbackSpeed,
      debugLabel: debugLabel,
    );
    _updateIOSPip(position);
  }

  /// 播放事件监听
  void _startListeners(NativePlayer player) {
    assert(_subscriptions == null);
    final stream = player.stream;
    _subscriptions = [
      /// playing
      stream.playing.listen((bool playing) {
        if (playing) {
          if (_needRefreshOnResume && !_refreshingSource && !_processing) {
            _needRefreshOnResume = false;
            _scheduleRecover(
              Duration.zero,
              forceNewUrl: _isSourceExpiredOrNear,
            );
          }
          playerStatus = .playing;
          _stopWakeLockTimer();
          _updatePlaybackState();
          WakelockPlus.enable();
          if (isBuffering.value) {
            _startBufferingWatchdog();
          }

          if (_isAutoEnterPip) {
            if (_isCurrVideoPage) {
              enterPip(autoEnter: true);
            } else {
              _disableAutoEnterPip();
            }
          }
        } else {
          _stopBufferingWatchdog();
          if (!player.state.completed && !playerStatus.isCompleted) {
            playerStatus = .paused;
            _startWakeLockTimer();
          } else {
            isPlayingRx.value = false;
            _stopWakeLockTimer();
            WakelockPlus.disable();
          }
          _disableAutoEnterPip();
          _updateIOSPip();
        }

        if (playing || !player.state.completed) {
          for (final element in _statusListeners) {
            element(playing ? .playing : .paused);
          }
        }

        final seconds = player.state.position.inSeconds;
        if (seconds != 0) {
          makeHeartBeat(seconds, type: .status, isManual: !playing);
        }
      }),

      ///completed
      stream.completed.listen((bool completed) {
        if (completed) {
          playerStatus = .completed;
          isBuffering.value = false;
          _stopBufferingWatchdog();
          _stopWakeLockTimer();
          WakelockPlus.disable();
          _disableAutoEnterPip();
          _updatePlaybackState(position: Duration(seconds: duration.value));

          for (final element in _statusListeners) {
            element(.completed);
          }

          makeHeartBeat(-1, type: .completed);
        }
      }),

      /// position
      stream.position.listen((Duration position) {
        if (position == Duration.zero &&
            (_processing || _refreshingSource) &&
            _lastValidPosition > Duration.zero) {
          return;
        }
        if (position > Duration.zero) {
          _lastValidPosition = position;
        }
        final posInSeconds = position.inSeconds;
        if (_recoverAttempts > 0) {
          if (posInSeconds < _recoverPosition) {
            _recoverPosition = posInSeconds;
          } else {
            final threshold = duration.value > 0
                ? min(30, max(5, duration.value ~/ 2))
                : 30;
            if (posInSeconds - _recoverPosition >= threshold) {
              _resetRecoverBackoff();
            }
          }
        }

        if (posInSeconds != this.position.value) {
          if (!isBuffering.value) {
            _stopBufferingWatchdog();
          }
          if (posInSeconds == 0 && playerStatus.isPlaying) {
            _updatePlaybackState(position: position);
          }

          this.position.value = posInSeconds;

          makeHeartBeat(posInSeconds);
        }

        for (final element in _positionListeners) {
          element(position);
        }
      }),
      stream.duration.listen((Duration duration) {
        if (duration == Duration.zero &&
            (_processing || _refreshingSource) &&
            this.duration.value > 0) {
          return;
        }
        updateDuration(duration);
        _updateIOSPip();
      }),
      stream.buffer.listen((Duration buffer) {
        buffered.value = buffer.inSeconds;
      }),
      stream.buffering.listen((bool buffering) {
        if (player.state.completed || playerStatus.isCompleted) {
          isBuffering.value = false;
          _stopBufferingWatchdog();
          return;
        }
        isBuffering.value = buffering;
        if (buffering && playerStatus.isPlaying) {
          _startBufferingWatchdog();
        } else {
          _stopBufferingWatchdog();
        }
        if (playerStatus.isPlaying) {
          _stopWakeLockTimer();
          _updatePlaybackState();
        }
      }),
      stream.log.listen((PlayerLog log) {
        if (log.level == 'error' || log.level == 'fatal') {
          if (kDebugMode) {
            Utils.reportError(
              _redactUrls(
                '${log.level}: ${log.prefix}: ${log.text}\n${player.state.playlist}',
              ),
              null,
            );
          }
          // media_kit already forwards these to `stream.error`.
          const errorPrefixes = {
            'file',
            'ffmpeg',
            'vd',
            'ad',
            'cplayer',
            'stream',
          };
          if (log.level != 'error' || !errorPrefixes.contains(log.prefix)) {
            _handlePlayerError(player, log.text, fromLog: true);
          }
        } else if (kDebugMode) {
          debugPrint(log.toString());
        }
      }),
      stream.error.listen((String event) => _handlePlayerError(player, event)),
    ];
  }

  /// 移除事件监听
  void _removeListeners() {
    _subscriptions?.forEach((e) => e.cancel());
    _subscriptions?.clear();
    _subscriptions = null;
  }

  void _cancelSubForSeek() {
    if (_subForSeek != null) {
      _subForSeek!.cancel();
      _subForSeek = null;
    }
  }

  Future<void> seek(Duration position, {bool isSeek = false}) async {
    danmakuController?.clear();
    try {
      await _videoPlayerController?.seek(position);
      _updatePlaybackState(position: position);
    } catch (e) {
      if (kDebugMode) debugPrint('seek failed: $e');
    }
  }

  /// 跳转至指定位置
  Future<void> seekTo(Duration position, {bool isSeek = true}) async {
    if (_playerCount == 0) {
      return;
    }
    if (position < Duration.zero) {
      position = Duration.zero;
    }
    _lastValidPosition = position;
    _heartDuration = position.inSeconds;
    _recoverPosition = position.inSeconds;

    if (duration.value > 0) {
      return seek(position, isSeek: isSeek);
    } else {
      // if (kDebugMode) debugPrint('seek duration else');
      _subForSeek?.cancel();
      _subForSeek = duration.listen((d) {
        if (d > 0) {
          seek(position, isSeek: isSeek);
          _cancelSubForSeek();
        }
      });
    }
  }

  /// 设置倍速
  Future<void> setPlaybackSpeed(double speed) async {
    lastPlaybackSpeed = playbackSpeed;

    if (speed == _videoPlayerController?.state.rate) return;

    await _videoPlayerController?.setRate(speed);
    if (!isLive) _playbackSpeed.value = speed;
    _updatePlaybackState();
    if (danmakuController != null) {
      try {
        danmakuController?.updateOption(
          danmakuController!.option.copyWith(
            duration: DanmakuOptions.danmakuDuration / speed,
            staticDuration: DanmakuOptions.danmakuStaticDuration / speed,
          ),
        );
      } catch (_) {}
    }
  }

  /// 播放视频
  Future<void> play({bool repeat = false, bool hideControls = true}) async {
    if (_playerCount == 0) return;
    // 播放时自动隐藏控制条
    controls = !hideControls;
    // repeat为true，将从头播放
    if (repeat) {
      position.value = 0;
      await seekTo(Duration.zero, isSeek: false);
    }
    if (!isFileSource && (_needRefreshOnResume || _isSourceExpiredOrNear)) {
      _needRefreshOnResume = false;
      final recovered = await recoverSource(
        forceNewUrl: _isSourceExpiredOrNear,
        userInitiated: true,
      );
      if (recovered) {
        audioSessionHandler?.setActive(true);
        playerStatus = .playing;
        return;
      }
    }

    await _videoPlayerController?.play();

    audioSessionHandler?.setActive(true);

    playerStatus = .playing;
  }

  /// 暂停播放
  Future<void> pause({bool notify = true, bool isInterrupt = false}) async {
    _stopBufferingWatchdog();
    await _videoPlayerController?.pause();
    playerStatus = .paused;

    // 主动暂停时让出音频焦点
    if (!isInterrupt) {
      audioSessionHandler?.setActive(false);
    }
  }

  bool tripling = false;

  /// 隐藏控制条
  void hideTaskControls() {
    _timer?.cancel();
    _timer = Timer(showControlDuration, () {
      if (!isSeeking.value && !tripling) {
        controls = false;
      }
      _timer = null;
    });
  }

  void onSeekStart(int seekFrom) {
    seekPosition.value = seekFrom;
    isSeeking.value = true;
  }

  void onSeekEnd() {
    if (showSeekPreview) {
      showPreview.value = false;
    }
    hasToasted = false;
    isSeeking.value = false;
    hideTaskControls();
  }

  final RxBool volumeIndicator = false.obs;
  Timer? volumeTimer;
  bool volumeInterceptEventStream = false;

  final double maxVolume = PlatformUtils.isDesktop ? Pref.maxVolume : 1.0;
  Future<void> setVolume(double volume, {bool showIndicator = true}) async {
    final wasMuted = isMuted;
    if (wasMuted) {
      isMuted = false;
    }
    if (this.volume.value != volume || wasMuted) {
      this.volume.value = volume;
      try {
        if (PlatformUtils.isDesktop) {
          if (_isDucked) {
            _preDuckVolume = volume;
            await setVolumeCapped(_videoPlayerController, volume * 0.5);
          } else {
            await setVolumeCapped(_videoPlayerController, volume);
          }
        } else {
          FlutterVolumeController.updateShowSystemUI(false);
          await FlutterVolumeController.setVolume(volume);
          if (wasMuted) {
            await setVolumeCapped(
              _videoPlayerController,
              _isDucked ? Pref.playerVolume / 200 : Pref.playerVolume / 100,
            );
          }
        }
      } catch (err) {
        if (kDebugMode) debugPrint(err.toString());
      }
    }
    if (showIndicator) {
      volumeIndicator.value = true;
    }
    volumeInterceptEventStream = true;
    volumeTimer?.cancel();
    volumeTimer = Timer(const Duration(milliseconds: 200), () {
      volumeIndicator.value = false;
      volumeInterceptEventStream = false;
      if (PlatformUtils.isDesktop) {
        setting.put(SettingBoxKey.desktopVolume, volume.toPrecision(3));
      }
    });
  }

  /// Toggle Change the videofit accordingly
  void toggleVideoFit(VideoFitType value) {
    _prefFit = videoFit.value = value;
    video.put(VideoBoxKey.cacheVideoFit, value.index);
  }

  /// 读取fit
  var _prefFit = VideoFitType.values[Pref.cacheVideoFit];
  void _initVideoFit() {
    if (_prefFit == .fill && _isVertical) {
      videoFit.value = .contain;
    } else {
      videoFit.value = _prefFit;
    }
  }

  /// 设置后台播放
  void setBackgroundPlay(bool val) {
    videoPlayerServiceHandler?.enableBackgroundPlay = val;
    if (!tempPlayerConf) {
      setting.put(SettingBoxKey.enableBackgroundPlay, val);
    }
  }

  set controls(bool visible) {
    showControls.value = visible;
    _timer?.cancel();
    if (visible) {
      hideTaskControls();
    }
  }

  Timer? longPressTimer;
  void cancelLongPressTimer() {
    longPressTimer?.cancel();
    longPressTimer = null;
  }

  /// 设置长按倍速状态 live模式下禁用
  Future<void> setLongPressStatus(bool val) async {
    if (isLive) {
      return;
    }
    if (controlsLock.value) {
      return;
    }
    if (longPressStatus.value == val) {
      return;
    }
    if (val) {
      if (playerStatus.isPlaying) {
        longPressStatus.value = val;
        HapticFeedback.lightImpact();
        await setPlaybackSpeed(
          enableAutoLongPressSpeed ? playbackSpeed * 2 : longPressSpeed,
        );
      }
    } else {
      // if (kDebugMode) debugPrint('$playbackSpeed');
      longPressStatus.value = val;
      await setPlaybackSpeed(lastPlaybackSpeed);
    }
  }

  bool get isCompleted =>
      (videoPlayerController?.state.completed ?? false) ||
      (durationInMilliseconds > 0 &&
          durationInMilliseconds - positionInMilliseconds <= 50);

  // 双击播放、暂停
  Future<void> onDoubleTapCenter() async {
    final player = videoPlayerController;
    if (player == null) return;
    if (!isLive && isCompleted) {
      await play(repeat: true, hideControls: false);
    } else if (player.state.playing) {
      await pause();
    } else {
      await play(hideControls: false);
    }
  }

  final RxBool mountSeekBackwardButton = false.obs;
  final RxBool mountSeekForwardButton = false.obs;

  void onDoubleTapSeekBackward() {
    mountSeekBackwardButton.value = true;
  }

  void onDoubleTapSeekForward() {
    mountSeekForwardButton.value = true;
  }

  void onForward(Duration duration) {
    final player = videoPlayerController;
    if (player == null) return;
    onForwardBackward(player.state.position + duration);
  }

  void onBackward(Duration duration) {
    final player = videoPlayerController;
    if (player == null) return;
    onForwardBackward(player.state.position - duration);
  }

  void onForwardBackward(Duration duration) {
    final player = videoPlayerController;
    if (player == null) return;
    seekTo(
      duration.clamp(Duration.zero, player.state.duration),
      isSeek: false,
    ).whenComplete(play);
  }

  void doubleTapFuc(DoubleTapType type) {
    if (!enableQuickDouble) {
      onDoubleTapCenter();
      return;
    }
    switch (type) {
      case DoubleTapType.left:
        // 双击左边区域 👈
        onDoubleTapSeekBackward();
        break;
      case DoubleTapType.center:
        onDoubleTapCenter();
        break;
      case DoubleTapType.right:
        // 双击右边区域 👈
        onDoubleTapSeekForward();
        break;
    }
  }

  /// 关闭控制栏
  void onLockControl(bool val) {
    feedBack();
    controlsLock.value = val;
    if (!val && showControls.value) {
      showControls.refresh();
    }
    controls = !val;
  }

  void _setFullScreen(bool val) {
    isFullScreen.value = val;
    updateSubtitleStyle();
  }

  double screenRatio = 0.0;
  bool isManualFS = true;
  late final FullScreenMode mode = Pref.fullScreenMode;
  late final horizontalScreen = Pref.horizontalScreen;
  late final removeSafeArea = Pref.removeSafeArea;

  Future<void>? changeOrientation({
    required bool isVertical,
    DeviceOrientation? orientation,
  }) {
    if (orientation == null && (mode == .none || mode == .gravity)) {
      return null;
    }
    if (orientation == null &&
        (mode == .vertical ||
            (mode == .auto && isVertical) ||
            (mode == .ratio && (isVertical || screenRatio < kScreenRatio)))) {
      return portraitUpMode();
    } else {
      // https://github.com/flutter/flutter/issues/73651
      // https://github.com/flutter/flutter/issues/183708
      if (Platform.isAndroid) {
        if ((orientation ?? _orientation) == .landscapeRight) {
          return landscapeRightMode();
        } else {
          return landscapeLeftMode();
        }
      } else {
        if (orientation == .landscapeLeft) {
          return landscapeLeftMode();
        } else {
          return landscapeRightMode();
        }
      }
    }
  }

  // 全屏
  bool _fsProcessing = false;
  Future<void> triggerFullScreen({
    bool status = true,
    bool inAppFullScreen = false,
    DeviceOrientation? orientation,
    bool isManualFS = true,
  }) async {
    if (isDesktopPip) return;
    if (isFullScreen.value == status) return;

    if (_fsProcessing) return;
    _fsProcessing = true;
    this.isManualFS = isManualFS;
    try {
      if (status) {
        if (PlatformUtils.isMobile) {
          hideSystemBar();
          await changeOrientation(
            isVertical: isVertical,
            orientation: orientation,
          );
        } else {
          enterDesktopFullScreen(inAppFullScreen: inAppFullScreen);
        }
      } else {
        if (PlatformUtils.isMobile) {
          if (!removeSafeArea) {
            showSystemBar();
          }
          if (orientation == null && mode == .none) {
            return;
          }
          await resetScreenRotation();
        } else {
          exitDesktopFullScreen();
        }
      }
    } finally {
      _setFullScreen(status);
      _fsProcessing = false;
    }
  }

  void addPositionListener(ValueChanged<Duration> listener) {
    if (_playerCount == 0) return;
    _positionListeners.add(listener);
  }

  void removePositionListener(ValueChanged<Duration> listener) =>
      _positionListeners.remove(listener);

  void addStatusLister(ValueChanged<PlayerStatus> listener) {
    if (_playerCount == 0) return;
    _statusListeners.add(listener);
  }

  void removeStatusLister(ValueChanged<PlayerStatus> listener) =>
      _statusListeners.remove(listener);

  // 记录播放记录
  Future<void>? makeHeartBeat(
    int progress, {
    HeartBeatType type = .playing,
    bool isManual = false,
    dynamic aid,
    dynamic bvid,
    dynamic cid,
    dynamic epid,
    dynamic seasonId,
    dynamic pgcType,
    VideoType? videoType,
  }) {
    if (isLive ||
        !enableHeart ||
        progress == 0 ||
        (playerStatus.isPaused && !isManual)) {
      return null;
    }

    Future<void> send() {
      return VideoHttp.heartBeat(
        aid: aid ?? _aid,
        bvid: bvid ?? _bvid,
        cid: cid ?? this.cid,
        progress: progress,
        epid: epid ?? _epid,
        seasonId: seasonId ?? _seasonId,
        subType: pgcType ?? _pgcType,
        videoType: videoType ?? _videoType,
      );
    }

    switch (type) {
      case .playing:
        if (progress - _heartDuration >= 5) {
          _heartDuration = progress;
          return send();
        }
      case .status:
        if (progress - _heartDuration >= 2) {
          _heartDuration = progress;
          return send();
        }
      case .completed:
        if (playerStatus.isCompleted &&
            (durationInMilliseconds - positionInMilliseconds) <= 1000) {
          progress = -1;
        }
        return send();
    }
    return null;
  }

  void setPlayRepeat(PlayRepeat type) {
    playRepeat = type;
    if (!tempPlayerConf) video.put(VideoBoxKey.playRepeat, type.index);
  }

  void putSubtitleSettings() {
    setting.putAllNE({
      SettingBoxKey.subtitleFontScale: subtitleFontScale,
      SettingBoxKey.subtitleFontScaleFS: subtitleFontScaleFS,
      SettingBoxKey.subtitlePaddingH: subtitlePaddingH,
      SettingBoxKey.subtitlePaddingB: subtitlePaddingB,
      SettingBoxKey.subtitleBgOpacity: subtitleBgOpacity,
      SettingBoxKey.subtitleStrokeWidth: subtitleStrokeWidth,
      SettingBoxKey.subtitleFontWeight: subtitleFontWeight,
    });
  }

  bool _isCloseAll = false;
  bool get isCloseAll => _isCloseAll;

  Future<void>? resetScreenRotation() {
    if (horizontalScreen) {
      return fullMode();
    } else {
      return portraitUpMode();
    }
  }

  void onCloseAll() {
    _isCloseAll = true;
    if (PlatformUtils.isDesktop) {
      if (isDesktopPip) {
        exitDesktopPip();
      }
      exitDesktopFullScreen();
    }
    dispose();
    Get.until((route) => route.isFirst);
  }

  void dispose({SourceRefreshCallback? sourceRefresh}) {
    // 每次减1，最后销毁
    resetScreenRotation();
    cancelLongPressTimer();
    _cancelSubForSeek();
    if (!_isCloseAll && _playerCount > 1) {
      _playerCount -= 1;
      _heartDuration = 0;
      if (sourceRefresh == null || _onSourceRefresh == sourceRefresh) {
        _cancelScheduledRecover();
        _stopSourceExpiryTimer();
        _stopBufferingWatchdog();
        _onSourceRefresh = null;
        _onInit = null;
        _needRefreshOnResume = false;
      }
      return;
    }

    _playerCount = 0;
    _loadSeq++;
    _processing = false;
    _hasDataSource = false;
    _shaderInitialized = false;
    _hwdecFallbackApplied = false;
    _decodeFallbackBurstCount = 0;
    _isDucked = false;
    _preDuckVolume = null;
    playerStatus = .paused;
    _cancelScheduledRecover();
    _stopBufferingWatchdog();
    _onInit = null;
    _onSourceRefresh = null;
    _sourceExpiresAt = null;
    _stopSourceExpiryTimer();
    _backgroundedAt = null;
    _lastRefreshAt = null;
    _resetRecoverBackoff();
    _lastValidPosition = Duration.zero;
    _refreshingSource = false;
    _needRefreshOnResume = false;
    volumeTimer?.cancel();
    volumeTimer = null;
    volumeInterceptEventStream = false;
    if (PlatformUtils.isDesktop && isDesktopPip) {
      exitDesktopPip();
    }
    if (isFullScreen.value || removeSafeArea) {
      showSystemBar();
    }
    danmakuController = null;
    _stopOrientationListener();
    _connectivitySub?.cancel();
    _connectivitySub = null;
    _disableAutoEnterPip();
    setPlayCallBack(null);
    dmState.clear();
    if (showSeekPreview) {
      _clearPreview();
    }
    if (Platform.isAndroid) {
      AndroidHelper$ToDart.onUserLeaveHint = null;
    } else if (Platform.isIOS) {
      IOSPipHelper.dispose();
    }
    _timer?.cancel();
    _timer = null;
    // _position.close();
    // _playerEventSubs?.cancel();
    // _sliderPosition.close();
    // _sliderTempPosition.close();
    // _isSliderMoving.close();
    // _duration.close();
    // _buffered.close();
    // _showControls.close();
    // _controlsLock.close();

    // playerStatus.close();
    // dataStatus.close();

    if (PlatformUtils.isDesktop && isAlwaysOnTop.value) {
      WindowController.instance.window?.isAlwaysOnTop = false;
    }

    _removeListeners();
    _positionListeners.clear();
    _statusListeners.clear();
    _stopWakeLockTimer();
    WakelockPlus.disable();
    audioSessionHandler?.setActive(false);
    if (kDebugMode) {
      debugPrint('dispose player');
    }
    _videoPlayerController?.dispose();
    _videoPlayerController = null;
    _videoController = null;
    _instance = null;
    videoPlayerServiceHandler?.clear();
  }

  static void updatePlayCount() {
    if (_instance?._playerCount == 1) {
      _instance?.dispose();
    } else {
      _instance?._playerCount -= 1;
    }
  }

  void setContinuePlayInBackground() {
    continuePlayInBackground.toggle();
    if (!tempPlayerConf) {
      setting.put(
        SettingBoxKey.continuePlayInBackground,
        continuePlayInBackground.value,
      );
    }
  }

  late final Map<String, ui.Image?> previewCache = {};
  LoadingState<VideoShotData>? videoShot;
  late final RxBool showPreview = false.obs;
  late final showSeekPreview = Pref.showSeekPreview;
  late final previewIndex = RxnInt();

  void updatePreviewIndex(int seconds) {
    if (videoShot == null) {
      videoShot = LoadingState.loading();
      getVideoShot();
      return;
    }
    if (videoShot case Success(:final response)) {
      showPreview.value = true;
      previewIndex.value = max(
        0,
        (response.index.where((item) => item <= seconds).length - 2),
      );
    }
  }

  void _clearPreview() {
    showPreview.value = false;
    previewIndex.value = null;
    videoShot = null;
    for (final i in previewCache.values) {
      i?.dispose();
    }
    previewCache.clear();
  }

  Future<void> getVideoShot() async {
    videoShot = await VideoHttp.videoshot(bvid: bvid, cid: cid!);
  }

  int _screenshotState = 0;
  Future<void> takeScreenshot() async {
    if (_screenshotState > 0) return;
    _screenshotState = 1;
    ui.Image? image;
    Future<void>? saveFuture;
    try {
      SmartDialog.showToast('截图中');
      image = await videoPlayerController?.screenshot();
      if (image != null) {
        final ctx = Get.context;
        if (ctx == null || !ctx.mounted) return;
        final capturedImage = image;
        var dialogOpen = true;
        SmartDialog.showToast('点击弹窗或按 Enter 保存截图');
        await showDialog(
          context: ctx,
          requestFocus: true,
          builder: (dialogContext) {
            Future<void> save() async {
              if (_screenshotState > 1) return;
              _screenshotState = 2;
              try {
                final bytes = await capturedImage.toByteData(format: .png);
                if (bytes != null) {
                  final time = DurationUtils.formatDuration(
                    positionInMilliseconds / 1000,
                  ).replaceAll(':', '-');
                  await ImageUtils.saveByteImg(
                    bytes: bytes.buffer.asUint8List(),
                    fileName: 'screenshot_${cid}_$time',
                  );
                } else {
                  SmartDialog.showToast('保存失败');
                }
              } catch (_) {
                SmartDialog.showToast('保存失败');
              } finally {
                if (dialogOpen && dialogContext.mounted) {
                  Navigator.of(dialogContext).pop();
                }
              }
            }

            void triggerSave() {
              saveFuture ??= save();
            }

            return Focus(
              autofocus: true,
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent) {
                  final key = event.logicalKey;
                  if (key == .keyS || key == .enter || key == .numpadEnter) {
                    triggerSave();
                    return .handled;
                  }
                }
                return .ignored;
              },
              child: GestureDetector(
                onTap: triggerSave,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: min(
                          MediaQuery.widthOf(dialogContext) / 3,
                          350,
                        ),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(
                            width: 5,
                            color: ColorScheme.of(dialogContext).surface,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(5),
                          child: RawImage(image: capturedImage),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
        dialogOpen = false;
        await saveFuture;
      } else {
        SmartDialog.showToast('截图失败');
      }
    } finally {
      try {
        await saveFuture;
      } catch (_) {}
      image?.dispose();
      _screenshotState = 0;
    }
  }

  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (didPop) {
      if (playerStatus.isPlaying) {
        pause();
      }

      setPlayCallBack(null);

      if (Platform.isAndroid && _playerCount <= 1) {
        _disableAutoEnterPip();
        if (!setSystemBrightness) {
          ScreenBrightnessPlatform.instance.resetApplicationScreenBrightness();
        }
      }

      return;
    }

    if (controlsLock.value) {
      onLockControl(false);
      return;
    }
    if (isDesktopPip) {
      exitDesktopPip();
      return;
    }
    if (isFullScreen.value) {
      triggerFullScreen(status: false);
      return;
    }
    Get.back();
  }
}
