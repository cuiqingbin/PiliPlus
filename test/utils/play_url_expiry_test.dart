import 'package:PiliPlus/utils/play_url_expiry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PlayUrlExpiry', () {
    final now = DateTime.utc(2026, 11, 2, 12, 0, 0);
    final futureEpoch =
        now.add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000;
    final soonEpoch =
        now.add(const Duration(seconds: 30)).millisecondsSinceEpoch ~/ 1000;
    final pastEpoch =
        now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch ~/ 1000;

    test('parses deadline, expires, hdnts=exp, and encoded variants', () {
      expect(
        PlayUrlExpiry.deadlines(
          'https://cdn.example.com/v.m4s?deadline=$futureEpoch&foo=1',
        ).toList(),
        [futureEpoch],
      );
      expect(
        PlayUrlExpiry.deadlines(
          'https://live.example.com/stream.flv?expires=$futureEpoch',
        ).toList(),
        [futureEpoch],
      );
      expect(
        PlayUrlExpiry.deadlines(
          'https://akamai.example.com/seg.m4s?hdnts=exp=$futureEpoch~acl=/*',
        ).toList(),
        [futureEpoch],
      );
      expect(
        PlayUrlExpiry.deadlines(
          'edl://%90%https://a.example.com/v.m4s%3fdeadline%3d$futureEpoch%26x=1;'
          '!new_stream;%90%https://a.example.com/a.m4s?deadline=$soonEpoch',
        ).toList(),
        [futureEpoch, soonEpoch],
      );
    });

    test('ignores out-of-range or empty inputs', () {
      expect(PlayUrlExpiry.deadlines(null).toList(), isEmpty);
      expect(PlayUrlExpiry.deadlines('').toList(), isEmpty);
      expect(
        PlayUrlExpiry.deadlines('https://a.example.com/?deadline=12345').toList(),
        isEmpty,
      );
    });

    test('earliestExpiry picks minimum across multiple URLs', () {
      final expiry = PlayUrlExpiry.earliestExpiry([
        'https://a.example.com/v.m4s?deadline=$futureEpoch',
        'https://a.example.com/a.m4s?deadline=$soonEpoch',
      ]);
      expect(expiry?.millisecondsSinceEpoch, soonEpoch * 1000);
    });

    test('trustedExpiry rejects URLs with less than minUsableLifetime left', () {
      expect(
        PlayUrlExpiry.trustedExpiry(
          ['https://a.example.com/v.m4s?deadline=$futureEpoch'],
          now: now,
        ),
        isNotNull,
      );
      expect(
        PlayUrlExpiry.trustedExpiry(
          ['https://a.example.com/v.m4s?deadline=$soonEpoch'],
          now: now,
        ),
        isNull,
      );
    });

    test('isExpiredOrNear respects expiryMargin', () {
      expect(
        PlayUrlExpiry.isExpiredOrNear(
          ['https://a.example.com/v.m4s?deadline=$futureEpoch'],
          now: now,
        ),
        isFalse,
      );
      expect(
        PlayUrlExpiry.isExpiredOrNear(
          ['https://a.example.com/v.m4s?deadline=$soonEpoch'],
          now: now,
        ),
        isTrue,
      );
      expect(
        PlayUrlExpiry.isExpiredOrNear(
          ['https://a.example.com/v.m4s?deadline=$pastEpoch'],
          now: now,
        ),
        isTrue,
      );
    });
  });
}
