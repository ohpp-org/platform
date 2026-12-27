import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ohpp_client/core/theme/app_colors.dart';
import 'package:ohpp_client/core/theme/app_theme.dart';
import 'package:ohpp_client/core/theme/brand.dart';

void main() {
  testWidgets('The hosted edition is opt-in and uses both lockups', (
    tester,
  ) async {
    const hosted = String.fromEnvironment('APP_BRAND') == 'saysoh';
    for (final dark in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? AppTheme.dark() : AppTheme.light(),
          home: const Scaffold(body: Brand()),
        ),
      );
      await tester.pumpAndSettle();
      if (hosted) {
        final image = tester.widget<Image>(find.byType(Image));
        expect(image.semanticLabel, 'Saysoh');
        expect(
          (image.image as AssetImage).assetName,
          dark ? 'assets/images/saysoh-dark.png' : 'assets/images/saysoh.png',
        );
      } else {
        expect(find.text('Participation'), findsOneWidget);
        expect(find.byType(Image), findsNothing);
      }
      expect(find.text('OHPP'), findsNothing);
    }
    expect(AppTheme.light().scaffoldBackgroundColor, AppColors.paper);
    expect(AppTheme.light().colorScheme.primary, AppColors.blue);
  });

  test('Both phone hosts accept invitations', () {
    expect(
      File('ios/Runner/Info.plist').readAsStringSync(),
      contains('<string>ohpp</string>'),
    );
    expect(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      contains('android:host="register"'),
    );
  });
}
