import 'dart:convert' show utf8;

import 'package:PiliPlus/utils/app_sign.dart';
import 'package:crypto/crypto.dart' show md5;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AppSign includes equals sign for empty string parameter values', () {
    final params = <String, dynamic>{
      'b': '',
      'a': '1',
    };
    AppSign.appSign(params, appkey: 'key', appsec: 'sec');

    final ts = params['ts'] as String;
    final expectedSign = md5
        .convert(utf8.encode('a=1&appkey=key&b=&ts=${Uri.encodeComponent(ts)}sec'))
        .toString();

    expect(params['sign'], expectedSign);
  });
}
