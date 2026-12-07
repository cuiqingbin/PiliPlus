import 'dart:convert';
import 'dart:typed_data';

import 'package:PiliPlus/tcp/live.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _buildFrame(Map<String, dynamic> payload) {
  final body = utf8.encode(jsonEncode(payload));
  const header = PackageHeader(protocolVer: 0, operationCode: 5, seq: 1);
  final builder = BytesBuilder()
    ..add(header.toBytes(body.length))
    ..add(body);
  return builder.toBytes();
}

void main() {
  group('PackageHeaderRes.fromBytesData', () {
    test('returns null for truncated headers under 16 bytes (including 10-15 bytes)', () {
      for (int len = 0; len < 16; len++) {
        expect(PackageHeaderRes.fromBytesData(Uint8List(len)), isNull);
      }
    });

    test('round-trips PackageHeader.toBytes', () {
      const header = PackageHeader(protocolVer: 3, operationCode: 7, seq: 42);
      final bytes = header.toBytes(128);
      final parsed = PackageHeaderRes.fromBytesData(bytes);
      expect(parsed, isNotNull);
      expect(parsed!.totalSize, 144);
      expect(parsed.headerSize, 16);
      expect(parsed.protocolVer, 3);
      expect(parsed.operationCode, 7);
      expect(parsed.seq, 42);
    });
  });

  group('LiveMessageStream.onData', () {
    test('ignores non-Uint8List payloads and zero-totalSize malformed frames without crashing', () {
      final stream = LiveMessageStream(
        streamToken: 'tok',
        roomId: 1,
        uid: 0,
        servers: const [],
      );
      final received = <dynamic>[];
      stream
        ..addEventListener(received.add)
        // Non-Uint8List frame should be ignored safely.
        ..onData('text frame');
      expect(received, isEmpty);

      // Zero totalSize frame previously caused infinite recursion.
      final malformed = Uint8List(20);
      stream.onData(malformed);
      expect(received, isEmpty);

      // Concatenated valid frames should all be dispatched iteratively.
      final combined = BytesBuilder()
        ..add(_buildFrame({'cmd': 'DANMU_MSG', 'idx': 1}))
        ..add(_buildFrame({'cmd': 'DANMU_MSG', 'idx': 2}));
      stream.onData(combined.toBytes());
      expect(received.length, 2);
      expect(received[0]['idx'], 1);
      expect(received[1]['idx'], 2);
    });
  });
}
