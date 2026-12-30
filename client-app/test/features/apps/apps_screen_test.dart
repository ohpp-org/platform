import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ohpp_client/core/theme/app_theme.dart';
import 'package:ohpp_client/core/theme/brand.dart';
import 'package:ohpp_client/features/apps/apps_screen.dart';
import 'package:ohpp_client/shared/providers/apps_provider.dart';
import 'package:ohpp_client/shared/providers/auth_provider.dart';

import '../../support/phone_golden.dart';

void main() {
  Widget buildApps({
    List<Map<String, dynamic>> apps = const [],
    bool isLoading = false,
    String? error,
    ThemeData? theme,
    bool showBanner = true,
  }) {
    final notifier = _TestAppsNotifier(
      apps: apps,
      isLoading: isLoading,
      error: error,
    );
    return ProviderScope(
      overrides: [appsProvider.overrideWith((ref) => notifier)],
      child: MaterialApp(
        debugShowCheckedModeBanner: showBanner,
        theme: theme ?? AppTheme.light(),
        home: const AppsScreen(),
      ),
    );
  }

  Map<String, dynamic> makeApp({
    String appId = 'pizza.example.com',
    String appName = 'Pizza App',
    String registeredAt = '2026-07-01T10:00:00Z',
    bool pushEnabled = true,
  }) {
    return {
      'appId': appId,
      'appName': appName,
      'registeredAt': registeredAt,
      'pushEnabled': pushEnabled,
    };
  }

  group('AppsScreen', () {
    testWidgets('Review binds consent to the pasted invitation', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final source = _RecordingAppsSource();
      final auth = AuthNotifier(activate: (_) async => true)
        ..login(userId: 'Sam', email: 'sam@example.test', accessToken: 'test');
      await auth.activate();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith((_) => auth),
            appsProvider.overrideWith((_) => AppsNotifier(dataSource: source)),
          ],
          child: const MaterialApp(home: AppsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String key) async {
        final target = find.byKey(Key(key));
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<String> review(String domain) async {
        final code = base64Url.encode(
          utf8.encode(
            jsonEncode({
              'challengeId': '0123456789abcdef0123456789abcdef',
              'requesterAppId': domain,
              'expiresAt': '2099-01-01T00:00:00Z',
              'createdAt': '2026-01-01T00:00:00Z',
            }),
          ),
        );
        await tap('apps-fab');
        await tap('connect-option-paste');
        await tester.enterText(
          find.byKey(const Key('paste-challenge-field')),
          'ohpp://register?challenge=$code',
        );
        await tap('paste-challenge-submit');
        expect(find.text('Connect to $domain'), findsOneWidget);
        expect(find.textContaining('sam@example.test'), findsOneWidget);
        if (hosted) {
          expect(find.text('Unverified service address'), findsOneWidget);
          final background = find.descendant(
            of: find.byKey(const Key('connection-confirm')),
            matching: find.byType(Material),
          );
          final shape = tester.widget<Material>(background).shape!;
          final path = shape.getOuterPath(tester.getRect(background));
          final label = tester
              .getRect(find.text('Connect to $domain'))
              .deflate(1);
          for (final corner in [
            label.topLeft,
            label.topRight,
            label.bottomLeft,
            label.bottomRight,
          ]) {
            expect(
              path.contains(corner),
              isTrue,
              reason:
                  'The full recipient must fit within the button background.',
            );
          }
          expect(find.textContaining('Expires ·'), findsOneWidget);
          expect(
            find.textContaining('a registration ID and an access token'),
            findsOneWidget,
          );
          expect(
            find.textContaining('the invitation ID and the time of connection'),
            findsOneWidget,
          );
        }
        expect(source.processedPayload, isNull);
        return code;
      }

      await review('unknown.test');
      await tap('connection-decline');
      expect(source.processedPayload, isNull);
      await review('familiar.test');
      await tap('connection-confirm');
      expect(find.textContaining('Connected to familiar.test'), findsNothing);
      expect(
        find.textContaining(
          hosted ? 'An old connection' : 'earlier connection',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('paste-challenge-field')), findsNothing);
      await tap('connection-decline');
      source.processedPayload = null;
      final payload = await review('demo.app');
      await tap('connection-confirm');
      expect(source.processedPayload, payload);
      expect(find.textContaining('Connected to demo.app'), findsOneWidget);
    });

    for (final nextUser in ['Sam', 'Bea']) {
      testWidgets('Consent does not carry over when $nextUser signs in again', (
        tester,
      ) async {
        final source = _RecordingAppsSource();
        final auth = AuthNotifier(activate: (_) async => true)
          ..login(userId: 'Sam', email: 'sam@example.test', accessToken: 'a');
        await auth.activate();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith((_) => auth),
              appsProvider.overrideWith(
                (_) => AppsNotifier(dataSource: source),
              ),
            ],
            child: const MaterialApp(home: AppsScreen()),
          ),
        );
        await tester.pumpAndSettle();
        for (final key in ['apps-fab', 'connect-option-paste']) {
          await tester.tap(find.byKey(Key(key)));
          await tester.pumpAndSettle();
        }
        final link = base64Url.encode(
          utf8.encode(
            '{"appId":"shop.test","id":"a","expiry":"2099-01-01T00:00:00Z"}',
          ),
        );
        await tester.enterText(
          find.byKey(const Key('paste-challenge-field')),
          link,
        );
        await tester.tap(find.byKey(const Key('paste-challenge-submit')));
        await tester.pumpAndSettle();
        await auth.logout();
        auth.login(
          userId: nextUser,
          email: '$nextUser@example.test',
          accessToken: 'b',
        );
        await auth.activate();
        await tester.tap(find.byKey(const Key('connection-confirm')));
        await tester.pumpAndSettle();
        expect(source.processedPayload, isNull);
        expect(find.byKey(const Key('connection-confirm')), findsNothing);
      });
    }

    testWidgets('Apps_WithApps_ShowsCards', (tester) async {
      await tester.pumpWidget(
        buildApps(
          apps: [
            makeApp(appId: 'pizza.example.com', appName: 'Pizza App'),
            makeApp(appId: 'bank.example.com', appName: 'Bank App'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('app-card-0')), findsOneWidget);
      expect(find.byKey(const Key('app-card-1')), findsOneWidget);
      expect(find.text('Pizza App'), findsOneWidget);
      expect(find.text('Bank App'), findsOneWidget);
    });

    testWidgets('Apps_Empty_ShowsConnectCTA', (tester) async {
      await tester.pumpWidget(buildApps());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('apps-empty')), findsOneWidget);
      expect(find.text('No services connected'), findsOneWidget);
    });

    testWidgets('Apps_TapCard_ShowsDetailSheet', (tester) async {
      await tester.pumpWidget(buildApps(apps: [makeApp()]));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('app-card-0')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('app-detail-sheet')), findsOneWidget);
      expect(find.text('Pizza App'), findsWidgets);
    });

    testWidgets('Apps_Revoke_ShowsConfirmation', (tester) async {
      await tester.pumpWidget(buildApps(apps: [makeApp()]));
      await tester.pumpAndSettle();

      // Open detail sheet
      await tester.tap(find.byKey(const Key('app-card-0')));
      await tester.pumpAndSettle();

      // Tap revoke button
      await tester.tap(find.byKey(const Key('app-revoke-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('revoke-confirm-dialog')), findsOneWidget);
      expect(find.text('Disconnect pizza.example.com?'), findsOneWidget);
    });

    testWidgets('Apps_Revoke_Confirmed_RemovesApp', (tester) async {
      await tester.pumpWidget(buildApps(apps: [makeApp()]));
      await tester.pumpAndSettle();

      // Open detail sheet
      await tester.tap(find.byKey(const Key('app-card-0')));
      await tester.pumpAndSettle();

      // Tap revoke
      await tester.tap(find.byKey(const Key('app-revoke-button')));
      await tester.pumpAndSettle();

      // Confirm revoke
      await tester.tap(find.byKey(const Key('revoke-confirm-yes')));
      await tester.pumpAndSettle();

      // App should be gone
      expect(find.byKey(const Key('app-card-0')), findsNothing);
      expect(find.byKey(const Key('apps-empty')), findsOneWidget);
    });

    testWidgets('Apps_FAB_ShowsConnectOptions', (tester) async {
      await tester.pumpWidget(buildApps());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('apps-fab')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('connect-option-qr')), findsOneWidget);
      expect(find.byKey(const Key('connect-option-paste')), findsOneWidget);
    });

    testWidgets('Non-mobile clients only offer paste', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await tester.pumpWidget(buildApps());
        await tester.tap(find.byKey(const Key('apps-fab')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('connect-option-qr')), findsNothing);
        expect(find.text('Paste link'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Unavailable saved notification state is clear on the switch', (
      tester,
    ) async {
      final app = makeApp()..remove('pushEnabled');
      await tester.pumpWidget(buildApps(apps: [app]));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('app-card-0')));
      await tester.pumpAndSettle();
      final toggle = find.byKey(const Key('app-notification-toggle'));
      expect(
        tester.getSemantics(toggle).label,
        hosted
            ? 'Push notifications · Default shown. We couldn’t check your saved setting.'
            : 'Push notifications',
      );
    });

    testWidgets('Apps_NotificationToggle_UpdatesPref', (tester) async {
      await tester.pumpWidget(buildApps(apps: [makeApp(pushEnabled: true)]));
      await tester.pumpAndSettle();

      // Open detail sheet
      await tester.tap(find.byKey(const Key('app-card-0')));
      await tester.pumpAndSettle();

      // Toggle notifications off
      final toggle = find.byKey(const Key('app-notification-toggle'));
      expect(toggle, findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      // Toggle should now reflect off state
      final switchWidget = tester.widget<Switch>(toggle);
      expect(switchWidget.value, isFalse);
    });
  });

  group('Golden tests - apps', () {
    testWidgets('apps_populated_light', (tester) async {
      await tester.pumpWidget(
        buildApps(
          apps: [
            makeApp(appId: 'pizza.example.com', appName: 'Pizza App'),
            makeApp(appId: 'bank.example.com', appName: 'Bank App'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/apps_populated_light.png'),
      );
    });

    testWidgets('apps_populated_dark', (tester) async {
      await tester.pumpWidget(
        buildApps(
          apps: [
            makeApp(appId: 'pizza.example.com', appName: 'Pizza App'),
            makeApp(appId: 'bank.example.com', appName: 'Bank App'),
          ],
          theme: AppTheme.dark(),
        ),
      );
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/apps_populated_dark.png'),
      );
    });

    testWidgets('apps_detail_sheet_light', (tester) async {
      await tester.pumpWidget(buildApps(apps: [makeApp()]));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('app-card-0')));
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/apps_detail_sheet_light.png'),
      );
    });

    group('Connect on mobile', () {
      phoneGoldens();
      testWidgets('apps_empty_light', (tester) async {
        await tester.pumpWidget(buildApps(showBanner: false));
        await tester.pumpAndSettle();

        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/apps_empty_light.png'),
        );
      });

      testWidgets('apps_empty_dark', (tester) async {
        await tester.pumpWidget(
          buildApps(showBanner: false, theme: AppTheme.dark()),
        );
        await tester.pumpAndSettle();

        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/apps_empty_dark.png'),
        );
      });

      testWidgets('apps_connect_options_light', (tester) async {
        await tester.pumpWidget(buildApps(showBanner: false));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('apps-fab')));
        await tester.pumpAndSettle();

        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/apps_connect_options_light.png'),
        );
      });
    });
  });

  _connectViaChallengeTests();
}

class _TestAppsNotifier extends AppsNotifier {
  _TestAppsNotifier({
    List<Map<String, dynamic>> apps = const [],
    bool isLoading = false,
    String? error,
  }) : super(dataSource: _StaticAppsSource(apps)) {
    state = AppsState(apps: apps, isLoading: isLoading, error: error);
  }

  @override
  Future<void> fetchApps() async {}

  @override
  Future<bool> revokeApp(String appId) async {
    state = state.copyWith(
      apps: state.apps.where((a) => a['appId'] != appId).toList(),
    );
    return true;
  }
}

class _StaticAppsSource implements AppsDataSource {
  final List<Map<String, dynamic>> _apps;
  _StaticAppsSource(this._apps);

  @override
  Future<List<Map<String, dynamic>>> fetchApps() async => _apps;

  @override
  Future<void> revokeApp(String appId) async {}

  @override
  Future<void> setNotificationPreference(String appId, bool enabled) async {}

  @override
  Future<Map<String, dynamic>> processChallenge(String base64Payload) async =>
      {};
}

/// Records what connectViaChallenge dispatches, so the regression test for the
/// "parse but never register" bug can assert processChallenge is actually
/// called and the list is refreshed afterwards.
class _RecordingAppsSource implements AppsDataSource {
  final List<Map<String, dynamic>> appsAfterConnect;
  String? processedPayload;
  int fetchCount = 0;
  bool throwOnProcess = false;

  _RecordingAppsSource({this.appsAfterConnect = const []});

  @override
  Future<List<Map<String, dynamic>>> fetchApps() async {
    fetchCount++;
    return appsAfterConnect;
  }

  @override
  Future<void> revokeApp(String appId) async {}

  @override
  Future<void> setNotificationPreference(String appId, bool enabled) async {}

  @override
  Future<Map<String, dynamic>> processChallenge(String base64Payload) async {
    if (throwOnProcess) throw Exception('process failed');
    processedPayload = base64Payload;
    return {'appId': 'demo.app'};
  }
}

void _connectViaChallengeTests() {
  group(
    'AppsNotifier.connectViaChallenge (regression: connect must register)',
    () {
      test(
        'calls processChallenge with the payload and refreshes the list',
        () async {
          final source = _RecordingAppsSource(
            appsAfterConnect: [
              {
                'id': 'reg-1',
                'appId': 'demo.app',
                'appName': 'Demo',
                'isActive': true,
              },
            ],
          );
          final notifier = AppsNotifier(dataSource: source);

          final ok = await notifier.connectViaChallenge(
            'BASE64PAYLOAD',
            'demo.app',
          );

          expect(ok, isTrue);
          expect(
            source.processedPayload,
            'BASE64PAYLOAD',
            reason:
                'the challenge payload must reach the Resolver, not just be parsed',
          );
          expect(
            source.fetchCount,
            greaterThanOrEqualTo(1),
            reason: 'the apps list must refresh so the new app appears',
          );
          expect(notifier.state.apps, isNotEmpty);
        },
      );

      test(
        'refreshes connections without confirming when processChallenge fails',
        () async {
          final source = _RecordingAppsSource()..throwOnProcess = true;
          final notifier = AppsNotifier(dataSource: source);

          final ok = await notifier.connectViaChallenge('BAD', 'demo.app');

          expect(ok, isFalse);
          expect(source.fetchCount, 1);
        },
      );
    },
  );
}
