import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ohpp_client/core/theme/app_colors.dart';
import 'package:ohpp_client/core/theme/app_theme.dart';

void main() {
  test('OHPP uses the site mark, paper and blue on mobile', () {
    // SHA-256 of site/assets/mark-light.svg at protocol revision 99c04b9.
    final mark = File('assets/images/ohpp-favicon.svg').readAsBytesSync();
    expect(
      sha256.convert(mark).toString(),
      '72aff4971e71b3e8f863ebd8f3a72e32cefb2bc1b4cfefe5b94553832c8c77a6',
    );
    expect(AppTheme.light().scaffoldBackgroundColor, AppColors.paper);
    expect(AppTheme.light().colorScheme.primary, AppColors.blue);
    expect(
      File('ios/Runner/Info.plist').readAsStringSync(),
      contains('<string>OHPP</string>'),
    );
    expect(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      contains('android:label="OHPP"'),
    );
    for (final variant in ['drawable', 'drawable-v21']) {
      expect(
        File(
          'android/app/src/main/res/$variant/launch_background.xml',
        ).readAsStringSync(),
        contains('@mipmap/ic_launcher'),
      );
    }
  });
}
