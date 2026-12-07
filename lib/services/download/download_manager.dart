import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/utils/extension/string_ext.dart';
import 'package:dio/dio.dart';

class DownloadManager {
  static const int _flushThreshold = 1024 * 1024;

  final String url;
  final String path;
  final void Function(int, int)? onReceiveProgress;
  final void Function([Object? error]) onDone;

  DownloadStatus _status = DownloadStatus.downloading;
  bool _isCancelled = false;
  bool _isDeleting = false;

  DownloadStatus get status => _status;
  final _cancelToken = CancelToken();
  late Future<void> task;

  DownloadManager({
    required this.url,
    required this.path,
    required this.onReceiveProgress,
    required this.onDone,
  }) {
    task = _start();
  }

  static (int? start, int? total) _parseContentRange(Headers headers) {
    final contentRange = headers.value('content-range');
    if (contentRange == null) return (null, null);
    final slashIndex = contentRange.lastIndexOf('/');
    if (slashIndex == -1) return (null, null);

    int? total;
    final totalStr = contentRange.substring(slashIndex + 1).trim();
    if (totalStr != '*') {
      total = int.tryParse(totalStr);
    }

    int? start;
    final rangePart = contentRange.substring(0, slashIndex).trim();
    final spaceIndex = rangePart.indexOf(' ');
    final byteRange = spaceIndex != -1
        ? rangePart.substring(spaceIndex + 1).trim()
        : rangePart;
    final dashIndex = byteRange.indexOf('-');
    if (dashIndex > 0) {
      start = int.tryParse(byteRange.substring(0, dashIndex).trim());
    }

    return (start, total);
  }

  Future<void> _start() async {
    IOSink? sink;

    Future<void> closeSink() async {
      final s = sink;
      sink = null;
      if (s != null) {
        try {
          await s.flush();
        } catch (_) {}
        try {
          await s.close();
        } catch (_) {}
      }
    }

    Future<void> onError(Object e) async {
      await closeSink();
      if (_isCancelled || _isDeleting) {
        return;
      }
      if (_status == DownloadStatus.downloading) {
        _status = DownloadStatus.failDownload;
      }
      onDone(e);
    }

    try {
      final file = File(path);
      int received;
      // ignore: avoid_slow_async_io
      if (await file.exists()) {
        received = await file.length();
      } else {
        received = 0;
      }

      if (_isCancelled) return;

      final response = await Request.http11Dio.get<ResponseBody>(
        url.http2https,
        options: Options(
          headers: {'range': 'bytes=$received-'},
          responseType: ResponseType.stream,
          validateStatus: (status) =>
              status != null &&
              (status == 416 || (status >= 200 && status < 300)),
        ),
        cancelToken: _cancelToken,
      );

      final data = response.data!;
      final statusCode = response.statusCode ?? 200;

      if (_isCancelled) {
        await data.stream.drain<void>().catchError((_) {});
        return;
      }

      if (statusCode == 416) {
        await data.stream.drain<void>().catchError((_) {});
        final (_, rangeTotal) = _parseContentRange(response.headers);
        if (received > 0 && (rangeTotal == null || received == rangeTotal)) {
          final total = rangeTotal ?? received;
          onReceiveProgress?.call(total, total);
          _status = DownloadStatus.completed;
          onDone();
        } else {
          await onError(
            DioException.badResponse(
              statusCode: 416,
              requestOptions: response.requestOptions,
              response: response,
            ),
          );
        }
        return;
      }

      final FileMode mode;
      final int expectedTotal;
      if (statusCode == 206) {
        final (rangeStart, rangeTotal) = _parseContentRange(response.headers);
        if (rangeStart == 0 && received > 0) {
          received = 0;
          mode = FileMode.writeOnly;
        } else {
          mode = received == 0 ? FileMode.writeOnly : FileMode.writeOnlyAppend;
        }
        expectedTotal =
            rangeTotal ??
            (data.contentLength >= 0 ? data.contentLength + received : -1);
      } else {
        received = 0;
        mode = FileMode.writeOnly;
        expectedTotal = data.contentLength;
      }

      // ignore: avoid_slow_async_io
      if (!await file.exists()) {
        await file.create(recursive: true);
      }

      if (_isCancelled) {
        await data.stream.drain<void>().catchError((_) {});
        return;
      }

      final activeSink = file.openWrite(mode: mode);
      sink = activeSink;

      if (expectedTotal > 0) {
        onReceiveProgress?.call(received, expectedTotal);
      }

      int unflushed = 0;
      int? last;
      await for (final chunk in data.stream) {
        if (_isCancelled) {
          await closeSink();
          return;
        }
        activeSink.add(chunk);
        received += chunk.length;
        unflushed += chunk.length;
        if (unflushed >= _flushThreshold) {
          await activeSink.flush();
          unflushed = 0;
        }
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        if (last != now) {
          last = now;
          onReceiveProgress?.call(
            received,
            expectedTotal > 0 ? expectedTotal : received,
          );
        }
      }

      sink = null;
      await activeSink.flush();
      await activeSink.close();

      if (_isCancelled) return;

      if (expectedTotal > 0 && received < expectedTotal) {
        await onError(
          StateError(
            'Incomplete download: received $received of $expectedTotal bytes',
          ),
        );
        return;
      }

      final finalTotal = expectedTotal > 0 ? expectedTotal : received;
      onReceiveProgress?.call(received, finalTotal);
      _status = DownloadStatus.completed;
      onDone();
    } catch (e) {
      await onError(e);
    }
  }

  Future<void> cancel({required bool isDelete}) {
    _isCancelled = true;
    if (isDelete) {
      _isDeleting = true;
    } else if (_status == DownloadStatus.downloading) {
      _status = DownloadStatus.pause;
    }
    if (!_cancelToken.isCancelled) {
      _cancelToken.cancel();
    }
    return task;
  }
}
