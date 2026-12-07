import 'package:dlna_dart/dlna.dart';

/// Treat legacy Lebo control URLs as relative paths, not URI schemes.
void normalizeLegacyDlnaControlUrls(DLNADevice device) {
  final base = Uri.tryParse(device.info.URLBase);
  for (final service in device.info.serviceList) {
    final path = service['controlURL'];
    if (path is String && path.startsWith('_urn:schemas-upnp-org:service:')) {
      if (base != null && base.hasScheme && base.hasAuthority) {
        final prefix = base.path.endsWith('/') ? base.path : '${base.path}/';
        service['controlURL'] = '${base.origin}$prefix$path';
      } else {
        service['controlURL'] = '/$path';
      }
    }
  }
}
