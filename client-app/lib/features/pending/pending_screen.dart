import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ohpp_client/core/theme/brand.dart';
import 'package:ohpp_client/features/history/history_detail_screen.dart';
import 'package:ohpp_client/features/pending/request_detail_sheet.dart';
import 'package:ohpp_client/features/pending/strict_pending.dart';
import 'package:ohpp_client/shared/models/enums.dart';
import 'package:ohpp_client/shared/models/participation_request.dart';
import 'package:ohpp_client/shared/providers/attestation_service_provider.dart';
import 'package:ohpp_client/shared/providers/auth_provider.dart';
import 'package:ohpp_client/shared/providers/history_provider.dart';
import 'package:ohpp_client/shared/providers/pending_provider.dart';

class PendingScreen extends ConsumerWidget {
  const PendingScreen({
    super.key,
    this.strictReview = const bool.fromEnvironment('OHPP_STRICT_REVIEW'),
  });

  // Selects a surface only. No flag installs credentials or trust.
  final bool strictReview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (strictReview) return const StrictPending();
    final state = ref.watch(pendingProvider);
    final refresh = ref.read(pendingProvider.notifier).refresh;
    final theme = Theme.of(context);
    final waiting = state.requests.where(
      (item) => !state.awaiting.containsKey(item['requestId']),
    );
    final count = waiting.length;
    return Scaffold(
      appBar: AppBar(
        title: hosted ? const Brand() : const Text('Questions'),
        actions: [
          if (state.offlineQueueCount > 0)
            Tooltip(
              message: 'Waiting for delivery',
              child: Badge(
                key: const Key('pending-queue-badge'),
                label: Text('${state.offlineQueueCount}'),
                child: const Icon(Icons.cloud_upload_outlined),
              ),
            ),
          IconButton(
            tooltip: 'Refresh questions',
            icon: const Icon(Icons.refresh),
            onPressed: state.isLoading ? null : refresh,
          ),
        ],
      ),
      body: RefreshIndicator(
        key: const Key('pending-refresh'),
        onRefresh: refresh,
        child: ListView(
          key: const Key('pending-list'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            if (hosted)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text('Questions', style: theme.textTheme.headlineMedium),
              ),
            for (final entry in state.awaiting.entries)
              _RecordLink(
                key: ValueKey(entry.key),
                id: entry.key,
                service: entry.value,
              ),
            if (state.isLoading)
              const LinearProgressIndicator(key: Key('pending-skeleton')),
            if (state.error != null)
              Padding(
                key: const Key('pending-error'),
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Icon(
                      Icons.cloud_off_outlined,
                      size: 40,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Couldn’t update questions',
                      style: theme.textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Check your connection and retry. If this continues, check your device setup in Account.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      key: const Key('pending-retry'),
                      onPressed: refresh,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else if (count == 0 && state.awaiting.isEmpty && !state.isLoading)
              Padding(
                key: const Key('pending-empty'),
                padding: const EdgeInsets.fromLTRB(32, 64, 32, 16),
                child: Column(
                  children: [
                    Icon(
                      Icons.mark_email_read_outlined,
                      size: 56,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'No questions waiting',
                      style: theme.textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      hosted
                          ? 'Have an invitation? Open Services and tap Connect.'
                          : 'Questions from connected services appear here. Open Services and tap Connect to scan a QR code or paste a link.',
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              )
            else if (count > 0) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Text(
                  '$count waiting for you',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              for (final (index, item) in waiting.indexed)
                _card(context, ref, item, index),
            ],
          ],
        ),
      ),
    );
  }

  Widget _card(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> item,
    int index,
  ) {
    final request = ParticipationRequest.fromJson(item);
    final theme = Theme.of(context);
    final remaining = request.expiry?.difference(DateTime.now());
    final urgent = remaining != null && remaining.inMinutes < 15;
    final supported = RequestType.values.any(
      (type) => type.name == item['type']?.toString().toLowerCase(),
    );
    return Card(
      key:
          request.requestId.isEmpty
              ? Key('pending-card-$index')
              : Key('ohpp.pending.card.${request.requestId}'),
      child: InkWell(
        onTap:
            supported && !ref.read(pendingProvider).isLoading
                ? () => _open(context, ref, item, request)
                : null,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                request.appId,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: 6),
              Text(request.summary, style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              if (request.requiresDevice)
                const Text(
                  hosted
                      ? 'Linked iPhone and Face ID required'
                      : 'Enrolled iPhone and Face ID required',
                ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      !supported
                          ? 'Unsupported question format'
                          : switch (request.type) {
                            RequestType.select => 'Choose one',
                            RequestType.multiselect => 'Choose one or more',
                            RequestType.text => 'Write an answer',
                            RequestType.number => 'Enter a number',
                            RequestType.date => 'Choose a date',
                            RequestType.datetime => 'Choose a date and time',
                            RequestType.signature => 'Handwriting unavailable',
                          },
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (supported) const Icon(Icons.chevron_right),
                ],
              ),
              if (urgent)
                Text(
                  remaining.isNegative
                      ? 'Expired'
                      : remaining.inMinutes < 5
                      ? 'Under 5 minutes left'
                      : 'Under 15 minutes left',
                  key: const Key('urgent-badge'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> item,
    ParticipationRequest request,
  ) async {
    // A receipt action belongs to the previous question. History keeps
    // the record available while this sheet takes over the screen.
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    // A refresh can remove or replace a request during review. Never carry a
    // draft to different content or a different device requirement.
    final account = ref.read(authProvider);
    final inbox = ref.read(pendingProvider.notifier);
    final reviewed = jsonEncode(item);
    bool current(PendingState state) =>
        state.error == null &&
        state.requests.any(
          (r) =>
              r['requestId'] == request.requestId && reviewed == jsonEncode(r),
        );
    final result = await showModalBottomSheet<SubmitResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: false,
      builder:
          (_) => Consumer(
            builder: (context, ref, _) {
              final state = ref.watch(pendingProvider);
              return RequestDetailSheet(
                request: request,
                masked: item['masked'] == true,
                unavailable: state.error == null && !current(state),
                refreshFailed: state.error != null,
                onRefresh: () async {
                  final checked = await inbox.revalidate();
                  return checked &&
                      context.mounted &&
                      identical(account, ref.read(authProvider)) &&
                      !ref.read(pendingProvider).isLoading &&
                      current(ref.read(pendingProvider)) &&
                      !ref
                          .read(pendingProvider)
                          .awaiting
                          .containsKey(request.requestId);
                },
                onSubmit: (answer) async {
                  var interrupted = false;
                  bool valid() =>
                      !interrupted &&
                      context.mounted &&
                      identical(account, ref.read(authProvider)) &&
                      identical(inbox, ref.read(pendingProvider.notifier)) &&
                      current(ref.read(pendingProvider));
                  if (!valid()) {
                    return const SubmitResult(
                      success: false,
                      error: 'Review changed',
                    );
                  }
                  final lifecycle = AppLifecycleListener(
                    onHide: () => interrupted = true,
                    onPause: () => interrupted = true,
                    onDetach: () => interrupted = true,
                  );
                  try {
                    final result = await ref
                        .read(attestationServiceProvider)
                        .submit(
                          request,
                          answer,
                          isCurrent: valid,
                          beforePost: () async {
                            // Authentication can take the app into the background.
                            // Revalidate before dispatch, even when SSE stays quiet.
                            final checked = await inbox.revalidate();
                            if (!checked ||
                                !valid() ||
                                ref.read(pendingProvider).isLoading) {
                              throw StateError('Stale');
                            }
                            await inbox.beforePost(
                              request.requestId,
                              request.appId,
                            );
                          },
                        );
                    if (result.success && !result.queued) {
                      // Failed cleanup leaves an extra status check. It must
                      // never turn an acknowledgement into a second send.
                      try {
                        await inbox.forget([request.requestId]);
                      } catch (_) {}
                    }
                    return result;
                  } finally {
                    lifecycle.dispose();
                    inbox.afterPost();
                  }
                },
              );
            },
          ),
    );
    if (!context.mounted ||
        result == null ||
        !identical(account, ref.read(authProvider))) {
      return;
    }
    final notifier = ref.read(pendingProvider.notifier);
    if (result.success) notifier.removeById(request.requestId);
    unawaited(notifier.refresh());
    if (!result.success) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          persist: false,
          duration: const Duration(seconds: 8),
          action:
              result.queued
                  ? null
                  : SnackBarAction(
                    label: 'View record',
                    onPressed: () {
                      if (context.mounted &&
                          identical(account, ref.read(authProvider))) {
                        unawaited(
                          _openRecord(
                            context,
                            ref,
                            request.requestId,
                            request.appId,
                          ),
                        );
                      }
                    },
                  ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                result.queued
                    ? 'Saved on this phone. Waiting for delivery.'
                    : hosted
                    ? 'Answer sent to Saysoh'
                    : 'Response submitted',
              ),
              if (!result.queued)
                const Text(
                  hosted
                      ? 'Check with the service to see what happens next.'
                      : 'Open History for the provider’s record. Check with the service for the outcome.',
                ),
            ],
          ),
        ),
      );
  }
}

Future<void> _openRecord(
  BuildContext context,
  WidgetRef ref,
  String id,
  String service,
) async {
  final account = ref.read(authProvider);
  final inbox = ref.read(pendingProvider.notifier);
  try {
    final entry = await ref.read(historyProvider.notifier).record(id, service);
    if (!context.mounted ||
        !identical(account, ref.read(authProvider)) ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (const {
      'resolved',
      'expired',
      'cancelled',
    }.contains(entry['status']?.toString().toLowerCase())) {
      unawaited(inbox.forget([id]).catchError((_) {}));
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HistoryDetailScreen(entry: entry),
      ),
    );
  } catch (_) {
    if (!context.mounted || !identical(account, ref.read(authProvider))) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'This record is unavailable. Refresh Questions or check History before trying again.',
        ),
      ),
    );
  }
}

class _RecordLink extends ConsumerStatefulWidget {
  const _RecordLink({super.key, required this.id, required this.service});
  final String id;
  final String service;
  @override
  ConsumerState<_RecordLink> createState() => _RecordLinkState();
}

class _RecordLinkState extends ConsumerState<_RecordLink> {
  bool _busy = false;
  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.service,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Text(
              hosted
                  ? 'Check whether Saysoh recorded your answer. If offline, reconnect and refresh Questions. Nothing will be sent automatically.'
                  : 'Check the provider’s record. If you’re offline, reconnect and refresh Questions. Nothing will be sent automatically.',
            ),
            Text(
              'Reference · ${widget.id}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            TextButton(
              onPressed:
                  _busy
                      ? null
                      : () async {
                        setState(() => _busy = true);
                        await _openRecord(
                          context,
                          ref,
                          widget.id,
                          widget.service,
                        );
                        if (mounted) setState(() => _busy = false);
                      },
              child: Text(_busy ? 'Checking…' : 'Check record'),
            ),
          ],
        ),
      ),
    );
  }
}
