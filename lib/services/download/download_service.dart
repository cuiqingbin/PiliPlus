import 'dart:async';
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:io' show Directory, File;

import 'package:PiliPlus/grpc/dm.dart';
import 'package:PiliPlus/http/download.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/video/video_quality.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/models_new/download/bili_download_media_file_info.dart';
import 'package:PiliPlus/models_new/pgc/pgc_info_model/episode.dart' as pgc;
import 'package:PiliPlus/models_new/pgc/pgc_info_model/result.dart';
import 'package:PiliPlus/models_new/video/video_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_detail/episode.dart' as ugc;
import 'package:PiliPlus/models_new/video/video_detail/page.dart';
import 'package:PiliPlus/services/download/download_manager.dart';
import 'package:PiliPlus/utils/cache_manager.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:PiliPlus/utils/extension/file_ext.dart';
import 'package:PiliPlus/utils/extension/string_ext.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart'
    show kDebugMode, debugPrint, VoidCallback;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as path;
import 'package:synchronized/synchronized.dart';

// ref https://github.com/10miaomiao/bilimiao2/blob/master/bilimiao-download/src/main/java/cn/a10miaomiao/bilimiao/download/DownloadService.kt

class DownloadService extends GetxService {
  static const _entryFile = 'entry.json';
  static const _indexFile = 'index.json';
  static const _maxDanmakuConcurrency = 4;

  final _lock = Lock();
  final _entryJsonLock = Lock();
  int _downloadGen = 0;

  final flagNotifier = SetNotifier();
  final waitDownloadQueue = RxList<BiliDownloadEntryInfo>();
  final downloadList = <BiliDownloadEntryInfo>[];

  int? _curCid;
  int? get curCid => _curCid;
  final curDownload = Rxn<BiliDownloadEntryInfo>();
  void _updateCurStatus(DownloadStatus status) {
    if (curDownload.value != null) {
      curDownload
        ..value!.status = status
        ..refresh();
    }
  }

  DownloadManager? _downloadManager;
  DownloadManager? _audioDownloadManager;

  late Future<void> waitForInitialization;

  @override
  void onInit() {
    super.onInit();
    initDownloadList();
  }

  void initDownloadList() {
    waitForInitialization = _readDownloadList();
  }

  Future<void> _readDownloadList() {
    return _lock.synchronized(() async {
      if (curDownload.value != null ||
          _downloadManager != null ||
          _audioDownloadManager != null) {
        await _cancelDownloadLocked(isDelete: true);
      } else {
        ++_downloadGen;
      }
      downloadList.clear();
      waitDownloadQueue.clear();
      final downloadDir = Directory(await _getDownloadPath());
      await for (final dir in downloadDir.list()) {
        if (dir is Directory) {
          downloadList.addAll(await _readDownloadDirectory(dir));
        }
      }
      downloadList.sort(
        (a, b) => b.timeUpdateStamp.compareTo(a.timeUpdateStamp),
      );
      waitDownloadQueue.refresh();
      flagNotifier.refresh();
    });
  }

  @pragma('vm:notify-debugger-on-exception')
  Future<List<BiliDownloadEntryInfo>> _readDownloadDirectory(
    Directory pageDir,
  ) async {
    final result = <BiliDownloadEntryInfo>[];

    if (!pageDir.existsSync()) {
      return result;
    }

    await for (final entryDir in pageDir.list()) {
      if (entryDir is Directory) {
        final entryFile = File(path.join(entryDir.path, _entryFile));
        if (entryFile.existsSync()) {
          try {
            final entryJson = await entryFile.readAsString();
            final entry = BiliDownloadEntryInfo.fromJson(jsonDecode(entryJson))
              ..pageDirPath = pageDir.path
              ..entryDirPath = entryDir.path;
            if (entry.isCompleted) {
              result.add(entry);
            } else {
              waitDownloadQueue.add(entry..status = DownloadStatus.wait);
            }
          } catch (_) {}
        }
      }
    }

    return result;
  }

  bool _hasEntry(int cid) =>
      downloadList.any((e) => e.cid == cid) ||
      waitDownloadQueue.any((e) => e.cid == cid) ||
      curDownload.value?.cid == cid;

  (String pageDirPath, String entryDirPath) _resolveEntryPaths(
    BiliDownloadEntryInfo entry,
  ) {
    final String dirName;
    final String pageDirName;
    if (entry.ep case final ep?) {
      dirName = 's_${entry.seasonId}';
      pageDirName = ep.episodeId.toString();
    } else if (entry.pageData case final page?) {
      dirName = entry.avid.toString();
      pageDirName = 'c_${page.cid}';
    } else {
      throw StateError('Download entry missing both ep and pageData');
    }
    final pageDirPath = path.join(downloadPath, dirName);
    final entryDirPath = path.join(pageDirPath, pageDirName);
    return (pageDirPath, entryDirPath);
  }

  void _enqueueDownload(BiliDownloadEntryInfo entry) {
    final (pageDirPath, entryDirPath) = _resolveEntryPaths(entry);
    entry
      ..pageDirPath = pageDirPath
      ..entryDirPath = entryDirPath
      ..status = DownloadStatus.wait;
    waitDownloadQueue.add(entry);
    _createDownload(entry);
  }

  void downloadVideo({
    required int index,
    required Part page,
    VideoDetailData? videoDetail,
    ugc.EpisodeItem? videoArc,
    required VideoQuality videoQuality,
    SeasonInfo? seasonInfo,
  }) {
    final cid = page.cid!;
    if (_hasEntry(cid)) {
      return;
    }
    final pageData = PageInfo(
      cid: cid,
      page: page.page!,
      from: page.from,
      part: page.part,
      vid: page.vid,
      hasAlias: false,
      tid: 0,
      width: 0,
      height: 0,
      rotate: 0,
      downloadTitle: '视频已缓存完成',
      downloadSubtitle: videoDetail?.title ?? videoArc!.title,
    );
    final currentTime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final entry = BiliDownloadEntryInfo(
      mediaType: 2,
      hasDashAudio: false,
      isCompleted: false,
      totalBytes: 0,
      downloadedBytes: 0,
      title: videoDetail?.title ?? videoArc!.title!,
      typeTag: videoQuality.code.toString(),
      cover: (videoDetail?.pic ?? videoArc!.cover!).http2https,
      preferedVideoQuality: videoQuality.code,
      qualityPithyDescription: videoQuality.desc,
      guessedTotalBytes: 0,
      totalTimeMilli: (page.duration ?? 0) * 1000,
      danmakuCount:
          videoDetail?.stat?.danmaku ?? videoArc?.arc?.stat?.danmaku ?? 0,
      timeUpdateStamp: currentTime,
      timeCreateStamp: currentTime,
      canPlayInAdvance: true,
      interruptTransformTempFile: false,
      avid: videoDetail?.aid ?? videoArc!.aid!,
      spid: 0,
      seasonId: null,
      ep: null,
      source: null,
      bvid: videoDetail?.bvid ?? videoArc!.bvid!,
      ownerId: videoDetail?.owner?.mid ?? videoArc?.arc?.author?.mid,
      ownerName: videoDetail?.owner?.name ?? videoArc?.arc?.author?.name,
      pageData: pageData,
      seasonInfo: seasonInfo,
    );
    _enqueueDownload(entry);
  }

  void downloadBangumi({
    required int index,
    required PgcInfoModel pgcItem,
    required pgc.EpisodeItem episode,
    required VideoQuality quality,
  }) {
    final cid = episode.cid!;
    if (_hasEntry(cid)) {
      return;
    }
    final currentTime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final source = SourceInfo(
      avId: episode.aid!,
      cid: cid,
    );
    final ep = EpInfo(
      avId: source.avId,
      page: index,
      danmaku: source.cid,
      cover: episode.cover!,
      episodeId: episode.id!,
      index: episode.title!,
      indexTitle: episode.longTitle ?? '',
      showTitle: episode.showTitle,
      from: episode.from ?? 'bangumi',
      seasonType: pgcItem.type ?? (episode.from == 'pugv' ? -1 : 0),
      width: 0,
      height: 0,
      rotate: 0,
      link: episode.link ?? '',
      bvid: episode.bvid ?? IdUtils.av2bv(source.avId),
      sortIndex: index,
    );
    final entry = BiliDownloadEntryInfo(
      mediaType: 2,
      hasDashAudio: false,
      isCompleted: false,
      totalBytes: 0,
      downloadedBytes: 0,
      title: pgcItem.seasonTitle ?? pgcItem.title ?? '',
      typeTag: quality.code.toString(),
      cover: episode.cover!,
      preferedVideoQuality: quality.code,
      qualityPithyDescription: quality.desc,
      guessedTotalBytes: 0,
      totalTimeMilli:
          (episode.duration ?? 0) *
          (episode.from == 'pugv' ? 1000 : 1), // pgc millisec,, pugv sec
      danmakuCount: pgcItem.stat?.danmaku ?? 0,
      timeUpdateStamp: currentTime,
      timeCreateStamp: currentTime,
      canPlayInAdvance: true,
      interruptTransformTempFile: false,
      spid: 0,
      seasonId: pgcItem.seasonId!.toString(),
      bvid: episode.bvid ?? IdUtils.av2bv(source.avId),
      avid: source.avId,
      ep: ep,
      source: source,
      ownerId: pgcItem.upInfo?.mid,
      ownerName: pgcItem.upInfo?.uname,
      pageData: null,
    );
    _enqueueDownload(entry);
  }

  Future<void> _createDownload(BiliDownloadEntryInfo entry) async {
    int? startGen;
    await _lock.synchronized(() async {
      if (!waitDownloadQueue.contains(entry)) {
        return;
      }
      final entryDir = Directory(entry.entryDirPath);
      if (!entryDir.existsSync()) {
        await entryDir.create(recursive: true);
      }
      await _updateBiliDownloadEntryJson(entry);
      if (curDownload.value?.status.isDownloading != true) {
        startGen = await _prepareStartLocked(entry);
      }
    });
    if (startGen case final gen?) {
      await _startDownload(entry, gen);
    }
  }

  static Future<String> _getDownloadPath() async {
    final dir = Directory(downloadPath);
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  Future<void> _cancelManagers({bool isDelete = false}) async {
    final videoMgr = _downloadManager;
    final audioMgr = _audioDownloadManager;
    _downloadManager = null;
    _audioDownloadManager = null;
    await videoMgr?.cancel(isDelete: isDelete);
    await audioMgr?.cancel(isDelete: isDelete);
  }

  Future<int> _prepareStartLocked(BiliDownloadEntryInfo entry) async {
    final gen = ++_downloadGen;
    await _cancelManagers();
    if (curDownload.value case final curEntry?) {
      if (curEntry.cid != entry.cid && curEntry.status.isDownloading) {
        curEntry.status = DownloadStatus.pause;
      }
    }
    _curCid = entry.cid;
    entry.status = DownloadStatus.getDanmaku;
    curDownload.value = entry;
    waitDownloadQueue.refresh();
    return gen;
  }

  Future<void> startDownload(BiliDownloadEntryInfo entry) async {
    final gen = await _lock.synchronized(() => _prepareStartLocked(entry));
    await _startDownload(entry, gen);
  }

  bool _isStale(int gen, int cid) =>
      _downloadGen != gen || curDownload.value?.cid != cid;

  Future<bool> downloadDanmaku({
    required BiliDownloadEntryInfo entry,
    bool isUpdate = false,
    int? downloadGen,
  }) async {
    final cid = entry.pageData?.cid ?? entry.source?.cid;
    if (cid == null) return false;
    final danmakuFile = File(
      path.join(entry.entryDirPath, PathUtils.danmakuName),
    );
    if (isUpdate || !danmakuFile.existsSync()) {
      try {
        if (downloadGen != null && _downloadGen != downloadGen) return false;
        if (!isUpdate) {
          _updateCurStatus(DownloadStatus.getDanmaku);
        }
        final seg = (entry.totalTimeMilli / DmUtils.segLength).ceil();
        if (seg <= 0) {
          throw StateError('Invalid danmaku segment count: $seg');
        }

        final danmaku = (await DmGrpc.dmSegMobile(
          cid: cid,
          segmentIndex: 1,
        )).data;
        if (downloadGen != null && _downloadGen != downloadGen) return false;
        for (var start = 2; start <= seg; start += _maxDanmakuConcurrency) {
          final end = start + _maxDanmakuConcurrency - 1;
          final responses = await Future.wait([
            for (var index = start; index <= seg && index <= end; index++)
              DmGrpc.dmSegMobile(cid: cid, segmentIndex: index),
          ]);
          if (downloadGen != null && _downloadGen != downloadGen) return false;
          for (final response in responses) {
            danmaku.elems.addAll(response.data.elems);
          }
          responses.clear();
        }
        if (downloadGen != null && _downloadGen != downloadGen) return false;
        await danmakuFile.writeAsBytes(danmaku.writeToBuffer());

        return true;
      } catch (e) {
        if (!isUpdate && (downloadGen == null || _downloadGen == downloadGen)) {
          _updateCurStatus(DownloadStatus.failDanmaku);
        }
        if (kDebugMode) SmartDialog.showToast(e.toString());
        return false;
      }
    }
    return true;
  }

  Future<bool> _downloadCover({
    required BiliDownloadEntryInfo entry,
  }) async {
    try {
      final filePath = path.join(entry.entryDirPath, PathUtils.coverName);
      if (File(filePath).existsSync()) {
        return true;
      }
      final file = (await CacheManager.manager.getFileFromCache(
        entry.cover,
      ))?.file;
      if (file != null) {
        await file.copy(filePath);
      } else {
        await Request.dio.download(entry.cover, filePath);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updateSegments(BiliDownloadEntryInfo entry) {
    if (entry.pageData != null) {
      return _updateBlockSegments(entry);
    } else {
      return _updatePgcSegments(entry);
    }
  }

  Future<bool> _updateBlockSegments(BiliDownloadEntryInfo entry) async {
    final res = await SponsorBlock.getSkipSegments(
      bvid: entry.bvid,
      cid: entry.pageData!.cid,
    );
    if (res case Success(:final response)) {
      if (response.isNotEmpty) {
        entry.segments = response;
        await _updateBiliDownloadEntryJson(entry);
      }
      return true;
    }
    return false;
  }

  Future<bool> _updatePgcSegments(BiliDownloadEntryInfo entry) async {
    final ep = entry.ep;
    if (ep == null) return false;
    final res = await VideoHttp.videoUrl(
      avid: entry.avid,
      bvid: entry.bvid,
      cid: entry.cid,
      seasonId: entry.seasonId,
      epid: ep.episodeId,
      qn: entry.preferedVideoQuality,
      tryLook: false,
      videoType: switch (ep.from) {
        'pugv' => .pugv,
        _ => .pgc,
      },
    );
    if (res case Success(:final response)) {
      final clipInfoList = response.clipInfoList;
      if (clipInfoList != null && clipInfoList.isNotEmpty) {
        entry.segments = clipInfoList;
        await _updateBiliDownloadEntryJson(entry);
      }
      return true;
    }
    return false;
  }

  Future<void> _failAndAdvance(int gen, DownloadStatus status) async {
    var shouldAdvance = false;
    await _lock.synchronized(() async {
      if (_downloadGen != gen) return;
      ++_downloadGen;
      if (curDownload.value case final entry?) {
        entry.status = status;
        await _updateBiliDownloadEntryJson(entry);
      }
      _curCid = null;
      curDownload.value = null;
      waitDownloadQueue.refresh();
      shouldAdvance = true;
    });
    if (shouldAdvance) {
      nextDownload();
    }
  }

  Future<void> _startDownload(BiliDownloadEntryInfo entry, int gen) async {
    try {
      if (_isStale(gen, entry.cid)) return;

      if (!await downloadDanmaku(entry: entry, downloadGen: gen)) {
        if (_isStale(gen, entry.cid)) return;
        await _failAndAdvance(gen, DownloadStatus.failDanmaku);
        return;
      }
      if (_isStale(gen, entry.cid)) return;

      // ugc segments
      if (entry.pageData != null && Pref.enableSponsorBlock) {
        await _updateBlockSegments(entry);
        if (_isStale(gen, entry.cid)) return;
      }

      _updateCurStatus(DownloadStatus.getPlayUrl);

      final noSegmentBefore = entry.segments == null;

      final mediaFileInfo = await DownloadHttp.getVideoUrl(
        entry: entry,
        ep: entry.ep,
        source: entry.source,
        pageData: entry.pageData,
      );
      if (_isStale(gen, entry.cid)) return;

      // pgc segments
      if (noSegmentBefore && entry.segments != null) {
        await _updateBiliDownloadEntryJson(entry);
        if (_isStale(gen, entry.cid)) return;
      }

      final videoDir = Directory(path.join(entry.entryDirPath, entry.typeTag));
      if (!videoDir.existsSync()) {
        await videoDir.create(recursive: true);
        if (_isStale(gen, entry.cid)) return;
      }

      final mediaJsonFile = File(path.join(videoDir.path, _indexFile));
      await Future.wait([
        mediaJsonFile.writeAsString(jsonEncode(mediaFileInfo.toJson())),
        _downloadCover(entry: entry),
      ]);
      if (_isStale(gen, entry.cid)) return;

      await _lock.synchronized(() async {
        if (_isStale(gen, entry.cid)) return;

        switch (mediaFileInfo) {
          case Type1 mediaFileInfo:
            final first = mediaFileInfo.segmentList.first;
            _downloadManager = DownloadManager(
              url: first.url,
              path: path.join(videoDir.path, PathUtils.videoNameType1),
              onReceiveProgress: (progress, total) =>
                  _onReceive(gen, progress, total),
              onDone: ([error]) => _onDone(gen, error),
            );
            break;
          case Type2 mediaFileInfo:
            final first = mediaFileInfo.video.first;
            entry.pageData
              ?..width = first.width
              ..height = first.height;
            entry.ep
              ?..width = first.width
              ..height = first.height;
            await _updateBiliDownloadEntryJson(entry);
            if (_isStale(gen, entry.cid)) return;

            _downloadManager = DownloadManager(
              url: first.baseUrl,
              path: path.join(videoDir.path, PathUtils.videoNameType2),
              onReceiveProgress: (progress, total) =>
                  _onReceive(gen, progress, total),
              onDone: ([error]) => _onDone(gen, error),
            );
            final audio = mediaFileInfo.audio;
            if (audio != null && audio.isNotEmpty) {
              _audioDownloadManager = DownloadManager(
                url: audio.first.baseUrl,
                path: path.join(videoDir.path, PathUtils.audioNameType2),
                onReceiveProgress: null,
                onDone: ([error]) => _onAudioDone(gen, error),
              );
            }
            break;
          default:
            break;
        }
      });
    } catch (e) {
      if (_isStale(gen, entry.cid)) return;
      if (kDebugMode) {
        debugPrint('get download url error: $e');
      }
      await _failAndAdvance(gen, DownloadStatus.failPlayUrl);
    }
  }

  Future<void> _updateBiliDownloadEntryJson(BiliDownloadEntryInfo entry) {
    return _entryJsonLock.synchronized(() async {
      final entryJsonFile = File(path.join(entry.entryDirPath, _entryFile));
      if (!entryJsonFile.parent.existsSync()) {
        return;
      }
      await entryJsonFile.writeAsString(jsonEncode(entry.toJson()));
    });
  }

  void _onReceive(int gen, int progress, int total) {
    if (_downloadGen != gen) return;
    if (curDownload.value case final entry?) {
      final totalChanged = total > 0 && entry.totalBytes != total;
      if (totalChanged) {
        entry.totalBytes = total;
      }
      entry
        ..downloadedBytes = progress
        ..status = DownloadStatus.downloading;
      curDownload.refresh();
      if (totalChanged) {
        _updateBiliDownloadEntryJson(entry);
      }
    }
  }

  Future<void> _handleDownloadError(
    int gen, {
    required DownloadStatus failStatus,
    required bool cancelVideo,
    required bool cancelAudio,
  }) async {
    var shouldAdvance = false;
    await _lock.synchronized(() async {
      if (_downloadGen != gen) return;
      ++_downloadGen;
      final videoMgr = _downloadManager;
      final audioMgr = _audioDownloadManager;
      _downloadManager = null;
      _audioDownloadManager = null;
      if (cancelVideo) {
        await videoMgr?.cancel(isDelete: false);
      }
      if (cancelAudio) {
        await audioMgr?.cancel(isDelete: false);
      }
      if (curDownload.value case final entry?) {
        entry.status = failStatus;
        await _updateBiliDownloadEntryJson(entry);
      }
      _curCid = null;
      curDownload.value = null;
      waitDownloadQueue.refresh();
      shouldAdvance = true;
    });
    if (shouldAdvance) {
      nextDownload();
    }
  }

  void _onDone(int gen, [Object? error]) {
    if (_downloadGen != gen) return;
    if (error != null) {
      _handleDownloadError(
        gen,
        failStatus: DownloadStatus.failDownload,
        cancelVideo: false,
        cancelAudio: true,
      );
      return;
    }
    _onVideoCompleted(gen);
  }

  Future<void> _onVideoCompleted(int gen) async {
    var shouldAdvance = false;
    await _lock.synchronized(() async {
      if (_downloadGen != gen) return;
      final audioStatus = _audioDownloadManager?.status;
      if (audioStatus == null || audioStatus == DownloadStatus.completed) {
        shouldAdvance = await _completeDownloadLocked(gen);
        return;
      }
      if (audioStatus == DownloadStatus.downloading) {
        if (curDownload.value case final curEntryInfo?) {
          curEntryInfo
            ..downloadedBytes = curEntryInfo.totalBytes
            ..status = DownloadStatus.audioDownloading;
          curDownload.refresh();
          await _updateBiliDownloadEntryJson(curEntryInfo);
        }
        return;
      }
      ++_downloadGen;
      final audioMgr = _audioDownloadManager;
      _downloadManager = null;
      _audioDownloadManager = null;
      await audioMgr?.cancel(isDelete: false);
      if (curDownload.value case final curEntryInfo?) {
        curEntryInfo
          ..downloadedBytes = curEntryInfo.totalBytes
          ..status = audioStatus == DownloadStatus.failDownload
              ? DownloadStatus.failDownloadAudio
              : audioStatus;
        await _updateBiliDownloadEntryJson(curEntryInfo);
      }
      _curCid = null;
      curDownload.value = null;
      waitDownloadQueue.refresh();
      shouldAdvance = true;
    });
    if (shouldAdvance) {
      nextDownload();
    }
  }

  void _onAudioDone(int gen, [Object? error]) {
    if (_downloadGen != gen) return;
    if (error != null) {
      _handleDownloadError(
        gen,
        failStatus: DownloadStatus.failDownloadAudio,
        cancelVideo: true,
        cancelAudio: false,
      );
      return;
    }
    _onAudioCompleted(gen);
  }

  Future<void> _onAudioCompleted(int gen) async {
    var shouldAdvance = false;
    await _lock.synchronized(() async {
      if (_downloadGen != gen) return;
      if (_downloadManager?.status == DownloadStatus.completed) {
        shouldAdvance = await _completeDownloadLocked(gen);
      }
    });
    if (shouldAdvance) {
      nextDownload();
    }
  }

  Future<bool> _completeDownloadLocked(int gen) async {
    if (_downloadGen != gen) {
      return false;
    }
    final entry = curDownload.value;
    if (entry == null) {
      return false;
    }
    ++_downloadGen;
    entry
      ..downloadedBytes = entry.totalBytes
      ..status = DownloadStatus.completed
      ..isCompleted = true;
    await _updateBiliDownloadEntryJson(entry);
    waitDownloadQueue.remove(entry);
    downloadList.insert(0, entry);
    flagNotifier.refresh();
    _curCid = null;
    curDownload.value = null;
    _downloadManager = null;
    _audioDownloadManager = null;
    return true;
  }

  void nextDownload() {
    final next = waitDownloadQueue.firstWhereOrNull(
      (e) => e.status == DownloadStatus.wait,
    );
    if (next != null) {
      startDownload(next);
    }
  }

  Future<void> deleteDownload({
    required BiliDownloadEntryInfo entry,
    bool removeList = false,
    bool removeQueue = false,
    bool refresh = true,
    bool downloadNext = true,
  }) async {
    var shouldDownloadNext = false;
    await _lock.synchronized(() async {
      if (removeList) {
        downloadList.remove(entry);
      }
      if (removeQueue) {
        waitDownloadQueue.remove(entry);
      }
      if (curDownload.value?.cid == entry.cid) {
        await _cancelDownloadLocked(isDelete: true);
        shouldDownloadNext = downloadNext;
      }
      final downloadDir = Directory(entry.pageDirPath);
      if (downloadDir.existsSync()) {
        if (!await downloadDir.lengthGte(2)) {
          await downloadDir.tryDel(recursive: true);
        } else {
          final entryDir = Directory(entry.entryDirPath);
          if (entryDir.existsSync()) {
            await entryDir.tryDel(recursive: true);
          }
        }
      }
      if (refresh) {
        flagNotifier.refresh();
      }
    });
    if (shouldDownloadNext) {
      nextDownload();
    }
  }

  Future<void> deletePage({
    required String pageDirPath,
    bool refresh = true,
  }) async {
    var shouldDownloadNext = false;
    await _lock.synchronized(() async {
      final wasCurrent = curDownload.value?.pageDirPath == pageDirPath;
      waitDownloadQueue.removeWhere((e) => e.pageDirPath == pageDirPath);
      if (wasCurrent) {
        shouldDownloadNext = curDownload.value?.status.isDownloading == true;
        await _cancelDownloadLocked(isDelete: true);
      }
      await Directory(pageDirPath).tryDel(recursive: true);
      downloadList.removeWhere((e) => e.pageDirPath == pageDirPath);
      if (refresh) {
        flagNotifier.refresh();
      }
    });
    if (shouldDownloadNext) {
      nextDownload();
    }
  }

  Future<void> _cancelDownloadLocked({required bool isDelete}) async {
    ++_downloadGen;
    await _cancelManagers(isDelete: isDelete);
    if (!isDelete) {
      final entry = curDownload.value;
      if (entry != null) {
        entry.status = DownloadStatus.pause;
        await _updateBiliDownloadEntryJson(entry);
      }
      _updateCurStatus(DownloadStatus.pause);
    } else {
      _curCid = null;
      curDownload.value = null;
    }
    waitDownloadQueue.refresh();
  }

  Future<void> cancelDownload({
    required bool isDelete,
    bool downloadNext = true,
  }) async {
    await _lock.synchronized(() => _cancelDownloadLocked(isDelete: isDelete));
    if (downloadNext) {
      nextDownload();
    }
  }
}

typedef SetNotifier = Set<VoidCallback>;

extension SetNotifierExt on SetNotifier {
  void refresh() {
    for (final i in this) {
      i();
    }
  }
}
