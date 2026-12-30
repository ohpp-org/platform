import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ohpp_client/core/theme/app_theme.dart';
import 'package:ohpp_client/core/theme/brand.dart';
import 'package:ohpp_client/features/pending/pending_screen.dart';
import 'package:ohpp_client/shared/models/attestation.dart';
import 'package:ohpp_client/shared/models/participation_request.dart';
import 'package:ohpp_client/shared/providers/attestation_service_provider.dart';
import 'package:ohpp_client/shared/providers/history_provider.dart';
import 'package:ohpp_client/shared/providers/pending_provider.dart';

void main() {
  Future<void> review(WidgetTester tester) async {
    final button = find.byKey(const Key('detail-review'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Widget buildPending({
    List<Map<String, dynamic>> requests = const [],
    bool isLoading = false,
    String? error,
    int queueCount = 0,
  }) {
    return ProviderScope(
      overrides: [
        pendingProvider.overrideWith((ref) {
          final notifier = PendingNotifier(dataSource: _StaticSource(requests));
          if (queueCount > 0) notifier.updateQueueCount(queueCount);
          return notifier;
        }),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: const PendingScreen()),
    );
  }

  group('PendingScreen', () {
    testWidgets('A previous receipt never covers the next answer', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final questions = [
        _question,
        {..._question, 'requestId': 'r2', 'summary': 'Return day?'},
      ];
      final sender = _Sender();
      final history = _Records();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pendingProvider.overrideWith(
              (_) => PendingNotifier(dataSource: _StaticSource(questions)),
            ),
            attestationServiceProvider.overrideWithValue(sender),
            historyProvider.overrideWith(
              (_) => HistoryNotifier(dataSource: history),
            ),
          ],
          child: const MaterialApp(home: PendingScreen()),
        ),
      );
      await tester.pumpAndSettle();
      for (final summary in ['Visit day?', 'Return day?']) {
        await tester.tap(find.text(summary));
        await tester.pumpAndSettle();
        expect(find.text('View record'), findsNothing);
        await tester.tap(find.text('Friday'));
        await tester.pumpAndSettle();
        await review(tester);
        final submit = find.byKey(const Key('detail-submit'));
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pump();
        questions.removeAt(0);
        sender.result.complete(const SubmitResult(success: true));
        await tester.pumpAndSettle();
        sender.result = Completer<SubmitResult>();
        expect(
          find.text(hosted ? 'Answer sent to Saysoh' : 'Response submitted'),
          findsOneWidget,
        );
        if (hosted) {
          expect(
            find.text('Check with the service to see what happens next.'),
            findsOneWidget,
          );
        }
        expect(find.text('View record'), findsOneWidget);
      }
      expect(find.text('No questions waiting'), findsOneWidget);
      await tester.tap(find.text('View record'));
      await tester.pumpAndSettle();
      expect(history.fetched, ['r2']);
      expect(find.text('Answer record'), findsOneWidget);
    });

    testWidgets('Outstanding answers replace the empty inbox panel', (
      tester,
    ) async {
      final inbox = _Outstanding();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [pendingProvider.overrideWith((_) => inbox)],
          child: const MaterialApp(home: PendingScreen()),
        ),
      );
      await tester.pumpAndSettle();
      inbox.mark();
      await tester.pumpAndSettle();
      expect(find.text('Check record'), findsOneWidget);
      expect(find.byKey(const Key('pending-empty')), findsNothing);
    });

    testWidgets('Retry fetches fresh questions without exposing raw errors', (
      tester,
    ) async {
      final source = _RecoveringSource();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pendingProvider.overrideWith(
              (_) => PendingNotifier(dataSource: source),
            ),
          ],
          child: const MaterialApp(home: PendingScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pending-retry')));
      await tester.pumpAndSettle();
      expect(find.text('Visit day?'), findsOneWidget);
      expect(find.textContaining('raw exception'), findsNothing);
    });

    testWidgets(
      'Send is deliberate, single flight and retains the question until recorded',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final sender = _Sender();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              pendingProvider.overrideWith(
                (_) => PendingNotifier(dataSource: _StaticSource([_question])),
              ),
              attestationServiceProvider.overrideWithValue(sender),
            ],
            child: const MaterialApp(home: PendingScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Visit day?'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Friday'));
        await tester.pumpAndSettle();
        expect(sender.answers, isEmpty);
        expect(find.text('Close without answering'), findsOneWidget);
        await review(tester);
        expect(find.text('Friday'), findsOneWidget);
        final send = find.byKey(const Key('detail-submit'));
        await tester.ensureVisible(send);
        await tester.tap(send);
        await tester.pump();
        expect(find.text('Sending…'), findsOneWidget);
        expect(find.byKey(const Key('ohpp.pending.card.r1')), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.text('Sending…'), findsOneWidget);
        sender.result.complete(const SubmitResult(success: true));
        await tester.pumpAndSettle();
        expect(sender.answers, ['fri']);
        expect(
          find.textContaining(hosted ? 'View record' : 'History'),
          findsWidgets,
        );
      },
    );

    testWidgets(
      'A pause invalidates the pending device check even after return',
      (tester) async {
        final sender = _Sender();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              pendingProvider.overrideWith(
                (_) => PendingNotifier(dataSource: _StaticSource([_question])),
              ),
              attestationServiceProvider.overrideWithValue(sender),
            ],
            child: const MaterialApp(home: PendingScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Visit day?'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Friday'));
        await tester.pumpAndSettle();
        await review(tester);
        final send = find.byKey(const Key('detail-submit'));
        await tester.ensureVisible(send);
        await tester.tap(send);
        await tester.pump();
        expect(sender.current!(), isTrue);
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        expect(sender.current!(), isFalse);
        sender.result.complete(
          const SubmitResult(success: false, error: 'Review changed'),
        );
        await tester.pumpAndSettle();
        expect(send, findsNothing);
      },
    );

    testWidgets('Masked draft survives a cancelled check without echoing it', (
      tester,
    ) async {
      final sender = _Sender();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pendingProvider.overrideWith(
              (_) => PendingNotifier(
                dataSource: _StaticSource([
                  {
                    ..._question,
                    'type': 'text',
                    'masked': true,
                    'requiresDevice': true,
                  },
                ]),
              ),
            ),
            attestationServiceProvider.overrideWithValue(sender),
          ],
          child: const MaterialApp(home: PendingScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Visit day?'));
      await tester.pumpAndSettle();
      final field = find.byKey(const Key('ohpp.detail.text-field'));
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      await tester.enterText(field, 'Sensitive');
      await tester.pumpAndSettle();
      expect(find.textContaining('Face ID'), findsWidgets);
      await review(tester);
      expect(find.textContaining('Sensitive'), findsNothing);
      final send = find.byKey(const Key('detail-submit'));
      await tester.ensureVisible(send);
      await tester.tap(send);
      sender.result.complete(
        const SubmitResult(success: false, error: 'Authentication cancelled'),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'Sensitive');
      expect(find.textContaining('Nothing sent'), findsOneWidget);
      expect(
        find.descendant(of: send, matching: find.textContaining('Sensitive')),
        findsNothing,
      );
    });

    testWidgets('Unknown delivery requires a status check before retry', (
      tester,
    ) async {
      final sender = _Sender();
      final source = _RecoveringSource()..attempts = 1;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pendingProvider.overrideWith(
              (_) => PendingNotifier(dataSource: source),
            ),
            attestationServiceProvider.overrideWithValue(sender),
          ],
          child: const MaterialApp(home: PendingScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Visit day?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Friday'));
      await tester.pumpAndSettle();
      await review(tester);
      final send = find.byKey(const Key('detail-submit'));
      await tester.ensureVisible(send);
      await tester.tap(send);
      sender.result.complete(
        const SubmitResult(success: false, error: 'No network connection'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('r1'), findsOneWidget);
      expect(send, findsNothing);
      final check = find.text('Check status');
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(source.attempts, 3);
      expect(send, findsNothing);
      expect(find.byKey(const Key('detail-review')), findsOneWidget);
      expect(sender.answers, ['fri']);
    });

    testWidgets(
      'A withdrawn question closes answer controls without claiming resolution',
      (tester) async {
        await tester.pumpWidget(buildPending(requests: [_question]));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Visit day?'));
        await tester.pumpAndSettle();
        final context = tester.element(find.byType(PendingScreen));
        ProviderScope.containerOf(
          context,
          listen: false,
        ).read(pendingProvider.notifier).removeById('r1');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detail-submit')), findsNothing);
        expect(find.text('Already resolved'), findsNothing);
        expect(find.textContaining('no longer available'), findsOneWidget);
      },
    );

    testWidgets('Pending_WithRequests_ShowsCards', (tester) async {
      await tester.pumpWidget(
        buildPending(
          requests: [
            {
              'requestId': 'r1',
              'appId': 'pizza.test',
              'summary': 'Approve order',
              'type': 'select',
            },
            {
              'requestId': 'r2',
              'appId': 'bank.test',
              'summary': 'Transfer \$100',
              'type': 'select',
            },
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ohpp.pending.card.r1')), findsOneWidget);
      expect(find.byKey(const Key('ohpp.pending.card.r2')), findsOneWidget);
      expect(find.text('Approve order'), findsOneWidget);
      expect(find.text('Transfer \$100'), findsOneWidget);
    });

    testWidgets('Pending_Empty_ShowsEmptyState', (tester) async {
      await tester.pumpWidget(buildPending());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pending-empty')), findsOneWidget);
      expect(find.text('No questions waiting'), findsOneWidget);
    });

    testWidgets('Pending_QueueBadge_ShowsCount', (tester) async {
      await tester.pumpWidget(buildPending(queueCount: 3));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pending-queue-badge')), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
    });

    testWidgets('Pending_UrgentRequest_ShowsBadge', (tester) async {
      final urgentExpiry =
          DateTime.now()
              .toUtc()
              .add(const Duration(minutes: 10))
              .toIso8601String();
      await tester.pumpWidget(
        buildPending(
          requests: [
            {
              'requestId': 'r1',
              'appId': 'bank.test',
              'summary': 'Urgent',
              'type': 'select',
              'expiry': urgentExpiry,
            },
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('urgent-badge')), findsOneWidget);
    });
  });

  group('Golden tests - pending', () {
    testWidgets('pending_populated_light', (tester) async {
      await tester.pumpWidget(
        buildPending(
          requests: [
            {
              'requestId': 'r1',
              'appId': 'pizza.example.com',
              'summary': 'Approve order for \$45.00',
              'type': 'select',
            },
            {
              'requestId': 'r2',
              'appId': 'bank.example.com',
              'summary': 'Transfer to John Smith',
              'type': 'select',
            },
          ],
        ),
      );
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/pending_populated_light.png'),
      );
    });

    testWidgets('pending_empty_light', (tester) async {
      await tester.pumpWidget(buildPending());
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/pending_empty_light.png'),
      );
    });
  });
}

class _Outstanding extends PendingNotifier {
  _Outstanding() : super(dataSource: _StaticSource([]));
  void mark() {
    state = state.copyWith(awaiting: {'r1': 'service.test'});
  }
}

class _StaticSource implements PendingDataSource {
  final List<Map<String, dynamic>> data;
  _StaticSource(this.data);

  @override
  List<Map<String, dynamic>> getCached() => data;

  @override
  Future<List<Map<String, dynamic>>> fetchPending() async => data;
}

const _question = <String, dynamic>{
  'requestId': 'r1',
  'summary': 'Visit day?',
  'type': 'select',
  'appId': 'repairs.test',
  'options': [
    {'key': 'fri', 'label': 'Friday'},
  ],
};

class _RecoveringSource extends _StaticSource {
  _RecoveringSource() : super([]);
  int attempts = 0;
  @override
  Future<List<Map<String, dynamic>>> fetchPending() async {
    if (attempts++ == 0) throw StateError('raw exception');
    return [_question];
  }
}

class _Sender implements AttestationService {
  var result = Completer<SubmitResult>();
  final answers = <String?>[];
  bool Function()? current;
  @override
  Future<SubmitResult> submit(
    ParticipationRequest request,
    AttestationDecision decision, {
    bool Function()? isCurrent,
    Future<void> Function()? beforePost,
  }) {
    current = isCurrent;
    answers.add(decision.selectedOption);
    return result.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Records extends Fake implements HistoryDetailDataSource {
  final fetched = <String>[];
  @override
  Future<Map<String, dynamic>> fetchDetail(String requestId) async {
    fetched.add(requestId);
    return {
      'appId': 'repairs.test',
      'requestId': requestId,
      'status': 'resolved',
    };
  }
}
