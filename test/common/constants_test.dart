import 'package:PiliPlus/common/constants.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Constants.packageId is valid ASCII for HTTP headers and paths', () {
    expect(Constants.packageId, isNotEmpty);
    for (final codeUnit in Constants.packageId.codeUnits) {
      expect(codeUnit, greaterThan(31));
      expect(codeUnit, lessThan(128));
    }
  });
}
