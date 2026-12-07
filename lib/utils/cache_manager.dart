import 'dart:io' show Directory, File;

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:cached_network_image_ce/cached_network_image.dart';
import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

Future<Directory> _cacheDirectoryProvider() async {
  final dirPath =
      tmpDirPath.isNotEmpty
          ? tmpDirPath
          : await PathProviderPlatform.instance.getTemporaryPath();
  if (dirPath == null || dirPath.isEmpty) {
    throw MissingPlatformDirectoryException(
      'Unable to get temporary directory',
    );
  }
  if (PlatformUtils.isDesktop) {
    return Directory(path.join(dirPath, Constants.packageId));
  }
  return Directory(dirPath);
}

abstract final class CacheManager {
  static late final DefaultCacheManager manager;

  static Future<void> ensureInitialized() => DefaultCacheManager.init(
    maxNrOfCacheLength: Pref.maxCacheSize.toInt(),
    cacheDirectoryProvider: _cacheDirectoryProvider,
  ).then((i) => manager = i);

  // 获取缓存目录
  @pragma('vm:notify-debugger-on-exception')
  static Future<int> loadApplicationCache() async {
    try {
      if (PlatformUtils.isDesktop) {
        return manager.getTotalLength();
      }

      final Directory tempDirectory = await getTemporaryDirectory();
      if (tempDirectory.existsSync()) {
        return await getTotalSizeOfFilesInDir(tempDirectory);
      }
    } catch (_) {}
    return 0;
  }

  // 循环计算文件的大小
  @pragma('vm:notify-debugger-on-exception')
  static Future<int> getTotalSizeOfFilesInDir(Directory file) async {
    int total = 0;
    await for (final child in file.list(recursive: false)) {
      try {
        if (child is File) {
          total += await child.length();
        } else if (child is Directory) {
          if (path.equals(child.path, manager.cacheDir)) {
            total += manager.getTotalLength();
          } else {
            await for (final i in child.list(recursive: true)) {
              if (i is File) {
                try {
                  total += await i.length();
                } catch (_) {}
              }
            }
          }
        }
      } catch (_) {}
    }
    return total;
  }

  // 清除 Library/Caches 目录及文件缓存
  @pragma('vm:notify-debugger-on-exception')
  static Future<void> clearLibraryCache() async {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    try {
      await manager.emptyCache();
    } catch (_) {}
    if (PlatformUtils.isDesktop) return;

    try {
      final tempDirectory = await getTemporaryDirectory();
      if (tempDirectory.existsSync()) {
        await for (final file in tempDirectory.list(recursive: false)) {
          if (file is Directory && path.equals(file.path, manager.cacheDir)) {
            continue;
          }
          try {
            await file.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }
}
