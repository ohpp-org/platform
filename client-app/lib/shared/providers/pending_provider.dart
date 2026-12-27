import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ohpp_client/core/observability/analytics_sink.dart';
import 'package:ohpp_client/core/observability/dev_logger.dart';
import 'package:ohpp_client/features/pending/answer_journal.dart';

/// State for the pending requests list.
class PendingState {
  final List<Map<String, dynamic>> requests;
  final bool isLoading;
  final String? error;
  final int offlineQueueCount;
  final Map<String, String> awaiting;

  const PendingState({
    this.requests = const [],
    this.isLoading = false,
    this.error,
    this.offlineQueueCount = 0,
    this.awaiting = const {},
  });

  PendingState copyWith({
    List<Map<String, dynamic>>? requests,
    bool? isLoading,
    String? error,
    int? offlineQueueCount,
    Map<String, String>? awaiting,
  }) {
    return PendingState(
      requests: requests ?? this.requests,
      isLoading: isLoading ?? this.isLoading,
      error: error,
      offlineQueueCount: offlineQueueCount ?? this.offlineQueueCount,
      awaiting: awaiting ?? this.awaiting,
    );
  }
}

/// Interface for fetching pending requests (injected dependency).
abstract class PendingDataSource {
  Future<List<Map<String, dynamic>>> fetchPending();
  List<Map<String, dynamic>> getCached();
}

/// Manages pending participation requests with stale-while-revalidate.
class PendingNotifier extends StateNotifier<PendingState> {
  final PendingDataSource _dataSource;
  final AnalyticsSink _analytics;
  final AnswerJournal? journal;
  int _generation = 0;
  bool _sending = false;

  PendingNotifier({
    required PendingDataSource dataSource,
    this.journal,
    AnalyticsSink analytics = const NoopAnalyticsSink(),
  }) : _dataSource = dataSource,
       _analytics = analytics,
       super(const PendingState()) {
    _init();
  }

  void _init() {
    // Show cached immediately
    final cached = _dataSource.getCached();
    state = state.copyWith(requests: cached);
    // Refresh in background
    refresh();
  }

  void onEvent(String event, Map<String, dynamic> data) {
    if (!mounted) return;
    switch (event) {
      case 'new_request':
      case 'pending_changed':
        // The stream is account-wide. Only a fresh inbox knows this
        // enrolment, current assignments and any sends since the last poll.
        unawaited(refresh());
      case 'request_expired':
      case 'request_cancelled':
        final interrupted = state.isLoading;
        removeById(data['requestId'] as String? ?? '');
        if (interrupted) unawaited(refresh());
    }
  }

  Future<void> refresh() async {
    await revalidate();
  }

  Future<bool> revalidate() async {
    if (!mounted) return false;
    final generation = ++_generation;
    bool current() => mounted && generation == _generation;
    state = state.copyWith(isLoading: true, error: state.error);
    try {
      final store = journal;
      if (store != null && !_sending) {
        final entries = await store.read();
        if (!current()) return false;
        state = state.copyWith(awaiting: entries, error: state.error);
      }
      final fresh = await _dataSource.fetchPending();
      if (!current()) return false;
      if (!_sending && state.awaiting.isNotEmpty) {
        final eligible = fresh
            .where(
              (r) =>
                  r['requestId'] is String &&
                  state.awaiting.containsKey(r['requestId']) &&
                  state.awaiting[r['requestId']] == r['appId'],
            )
            .map((r) => r['requestId'] as String);
        if (eligible.isNotEmpty) {
          await forget(eligible.toList());
          if (!current()) return false;
        }
      }
      state = state.copyWith(requests: fresh, isLoading: false);
      return current();
    } catch (e) {
      if (!current()) return false;
      state = state.copyWith(isLoading: false, error: 'Unavailable');
      return false;
    }
  }

  Future<void> forget(List<String> ids) async {
    final generation = _generation;
    await journal?.remove(ids);
    if (!mounted || generation != _generation) return;
    final entries = {...state.awaiting}
      ..removeWhere((id, _) => ids.contains(id));
    state = state.copyWith(awaiting: entries, error: state.error);
  }

  Future<void> beforePost(String id, String service) async {
    if (!mounted || _sending || state.awaiting.containsKey(id)) {
      throw StateError('Check status');
    }
    _sending = true;
    ++_generation;
    final entries = await journal?.mark(id, service);
    if (mounted) {
      state = state.copyWith(
        awaiting: entries,
        isLoading: false,
        error: state.error,
      );
    }
  }

  void afterPost() {
    if (!_sending) return;
    _sending = false;
    ++_generation;
    if (mounted) state = state.copyWith(isLoading: false, error: state.error);
  }

  void addFromSse(Map<String, dynamic> request) {
    DevLog.instance.debug('pending', 'Received a new request');
    final current = List<Map<String, dynamic>>.from(state.requests);
    // Dedup by requestId
    if (!current.any((r) => r['requestId'] == request['requestId'])) {
      current.insert(0, request);
      state = state.copyWith(requests: current, error: state.error);
      // Analytics: a new participation request arrived (non-PII props only).
      _analytics.capture(
        AnalyticsEvent.requestReceived,
        properties: {
          if (request['type'] is String)
            'request_type': request['type'] as String,
        },
      );
    }
  }

  /// Remove a request from the pending list by id (e.g. on an SSE
  /// request_expired / request_cancelled event).
  void removeById(String requestId) {
    if (requestId.isEmpty) return;
    ++_generation;
    state = state.copyWith(isLoading: false, error: state.error);
    final current = List<Map<String, dynamic>>.from(state.requests);
    final kept = current.where((r) => r['requestId'] != requestId).toList();
    if (kept.length != current.length) {
      state = state.copyWith(requests: kept, error: state.error);
    }
  }

  /// Remove requests whose expiry has passed, emitting request_expired for each.
  /// Call from a periodic sweep or on refresh where expiry is evaluated.
  void expireStale(DateTime now) {
    final current = List<Map<String, dynamic>>.from(state.requests);
    final kept = <Map<String, dynamic>>[];
    var expiredCount = 0;
    for (final r in current) {
      final expiryRaw = r['expiry'];
      final expiry = expiryRaw is String ? DateTime.tryParse(expiryRaw) : null;
      if (expiry != null && expiry.isBefore(now)) {
        expiredCount++;
        _analytics.capture(
          AnalyticsEvent.requestExpired,
          properties: {
            if (r['type'] is String) 'request_type': r['type'] as String,
          },
        );
      } else {
        kept.add(r);
      }
    }
    if (expiredCount > 0) {
      state = state.copyWith(requests: kept, error: state.error);
    }
  }

  void updateQueueCount(int count) {
    state = state.copyWith(offlineQueueCount: count, error: state.error);
  }
}

final pendingProvider = StateNotifierProvider<PendingNotifier, PendingState>((
  ref,
) {
  throw UnimplementedError('Must be overridden with data source');
});
