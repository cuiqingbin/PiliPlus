import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/services/logger.dart';
import 'package:catcher_2/catcher_2.dart';

class JsonFileHandler extends ReportHandler {
  static const int _maxLogBytes = 2 * 1024 * 1024;
  static final RegExp _urlQueryRegex = RegExp(r'(https?://[^\s?#]+)\?[^\s#"\x27}\]]+');

  final bool enableDeviceParameters;
  final bool enableApplicationParameters;
  final bool enableStackTrace;
  final bool enableCustomParameters;
  final bool printLogs;
  final bool handleWhenRejected;

  static bool _isInitialized = false;
  static bool get isInitialized => _isInitialized;

  static Future<RandomAccessFile>? _future;

  static Future<RandomAccessFile> _ensureOpen() =>
      _future ??= LoggerUtils.getLogsPath()
          .then((file) => file.open(mode: FileMode.writeOnlyAppend))
          .then((raf) => raf.writeFrom(const []))
          .then(_flush);

  JsonFileHandler._({
    this.enableDeviceParameters = true,
    this.enableApplicationParameters = true,
    this.enableStackTrace = true,
    this.enableCustomParameters = true,
    this.printLogs = false,
    this.handleWhenRejected = false,
  });

  static Future<JsonFileHandler?> init({
    bool enableDeviceParameters = true,
    bool enableApplicationParameters = true,
    bool enableStackTrace = true,
    bool enableCustomParameters = true,
    bool printLogs = false,
    bool handleWhenRejected = false,
  }) async {
    try {
      await _ensureOpen();
      _isInitialized = true;
      return JsonFileHandler._(
        enableDeviceParameters: enableDeviceParameters,
        enableApplicationParameters: enableApplicationParameters,
        enableStackTrace: enableStackTrace,
        enableCustomParameters: enableCustomParameters,
        printLogs: printLogs,
        handleWhenRejected: handleWhenRejected,
      );
    } catch (e, s) {
      logger.e('Init log file', error: e, stackTrace: s);
      return null;
    }
  }

  static Future<RandomAccessFile> _flush(RandomAccessFile raf) => raf.flush();

  static Future<RandomAccessFile> add(
    Future<RandomAccessFile> Function(RandomAccessFile) onValue,
  ) {
    return _future = _ensureOpen().then(onValue).then(_flush);
  }

  static String _sanitizeText(String input) =>
      input.replaceAllMapped(_urlQueryRegex, (m) => '${m.group(1)}?[REDACTED]');

  @override
  Future<bool> handle(Report report) async {
    try {
      await _processReport(report);
      return true;
    } catch (exc, stackTrace) {
      logger.e(
        'Write Json Exception occurred',
        error: exc,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  Future<void> _processReport(Report report) {
    if (printLogs) {
      logger.d('Writing report to file');
    }
    final json = report.toJson(
      enableDeviceParameters: enableDeviceParameters,
      enableApplicationParameters: enableApplicationParameters,
      enableStackTrace: enableStackTrace,
      enableCustomParameters: enableCustomParameters,
    );
    final sanitized = _sanitizeText(jsonEncode(json));
    return add((raf) async {
      if (await raf.length() >= _maxLogBytes) {
        await raf.setPosition(0);
        await raf.truncate(0);
      }
      return raf.writeString('$sanitized\n');
    });
  }
}
