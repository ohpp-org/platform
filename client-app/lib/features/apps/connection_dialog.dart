import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ohpp_client/core/theme/brand.dart';
import 'package:ohpp_client/shared/providers/apps_provider.dart';
import 'package:ohpp_client/shared/providers/auth_provider.dart';

import 'challenge_parser.dart';

/// Paste and simulated scans both stop at a local review before registration.
class ConnectionDialog extends ConsumerStatefulWidget {
  const ConnectionDialog({super.key, this.initialLink});
  final String? initialLink;

  @override
  ConsumerState<ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends ConsumerState<ConnectionDialog> {
  final _input = TextEditingController();
  ParsedChallenge? _invitation;
  String? _error;
  AuthData? _reviewedSession;
  bool _sending = false;
  String? _uncertain;

  @override
  void initState() {
    super.initState();
    if (widget.initialLink case final link?) {
      _input.text = link;
      _parse();
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _parse() {
    final result = ChallengeParser().parse(_input.text.trim());
    _reviewedSession = ref.read(authProvider);
    _invitation = result.challenge;
    _error = switch (result.error) {
      ChallengeError.expired =>
        'This link expired. Ask the service for a new link.',
      ChallengeError.format || ChallengeError.invalid =>
        hosted
            ? 'Paste the full invitation link or code from the service.'
            : 'Paste the full OHPP link or code from the service.',
      null => null,
    };
  }

  Future<void> _connect(ParsedChallenge invitation) async {
    if (_sending) return;
    final auth = ref.read(authProvider);
    if (auth.state != AuthState.authenticated ||
        (auth.userId?.isEmpty ?? true) ||
        !identical(auth, _reviewedSession)) {
      setState(() {
        _invitation = null;
        _error = 'Check your account and review the link again.';
      });
      return;
    }
    if (!invitation.expiry.isAfter(DateTime.now())) {
      setState(_parse);
      return;
    }
    setState(() => _sending = true);
    final ok = await ref
        .read(appsProvider.notifier)
        .connectViaChallenge(invitation.base64Payload, invitation.appId);
    if (!mounted) return;
    if (!identical(auth, ref.read(authProvider))) {
      Navigator.pop(context);
      return;
    }
    if (ok) {
      Navigator.pop(context, invitation.appId);
      return;
    }
    setState(() {
      _sending = false;
      _invitation = null;
      _input.clear();
      _uncertain = invitation.appId;
    });
  }

  @override
  Widget build(BuildContext context) {
    final invitation = _invitation;
    final theme = Theme.of(context);
    if (_uncertain case final domain?) {
      return AlertDialog(
        scrollable: true,
        title: const Text('Did it connect?'),
        content: Text(
          hosted
              ? 'Check Connected services for $domain. An old connection may still be listed. Ask the service to confirm this one before trying a new link.'
              : 'We couldn’t confirm the connection to $domain. Check Connected services. An earlier connection may still appear even if this attempt failed. Check with the service and ask for a fresh link if needed.',
        ),
        actions: [
          FilledButton(
            key: const Key('connection-decline'),
            onPressed: () => Navigator.pop(context),
            child: const Text('Check services'),
          ),
        ],
      );
    }
    return PopScope(
      canPop: !_sending,
      child: AlertDialog(
        key: const Key('paste-challenge-dialog'),
        scrollable: true,
        title: Text(invitation == null ? 'Paste link' : 'Review connection'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (invitation == null) ...[
              const Text(
                'Copy the connection link from your service and paste it here. You’ll review it before anything is sent.',
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('paste-challenge-field'),
                controller: _input,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText:
                      hosted ? 'Invitation link or code' : 'OHPP link or code',
                  hintText: 'ohpp://register?…',
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
              if (_error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
            ] else ...[
              const Brand(),
              const SizedBox(height: 16),
              const Text(
                hosted
                    ? 'Unverified service address'
                    : 'Claimed domain · not verified',
              ),
              Text(
                invitation.appId,
                style: theme.textTheme.titleLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
                textDirection: TextDirection.ltr,
              ),
              const SizedBox(height: 8),
              const Text(
                hosted
                    ? 'This address comes from the invitation. Only connect if you requested it and recognise the address.'
                    : 'This domain comes from the link. It hasn’t been verified here. Only connect if you recognise it.',
              ),
              const Divider(height: 28),
              Text('Account · ${_reviewedSession?.email ?? 'Unavailable'}'),
              if (!hosted) Text('Provider · ${providerLabel(context)}'),
              Text(
                'Expires · ${MaterialLocalizations.of(context).formatMediumDate(invitation.expiry.toLocal())} · ${TimeOfDay.fromDateTime(invitation.expiry.toLocal()).format(context)}',
              ),
              const SizedBox(height: 12),
              if (hosted) ...[
                const Text(
                  'Saysoh checks the service before connecting. The service can ask questions and see your answers and how you replied.',
                ),
                const SizedBox(height: 12),
                Semantics(
                  header: true,
                  child: Text(
                    'Connection details',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Saysoh shares your account ID, its service address, a registration ID and an access token. It also returns the invitation ID and the time of connection.',
                ),
              ] else
                const Text(
                  'Your provider checks the service, then shares your account ID, its service address, a registration ID and an access token. It can ask questions and receive your answers and how they were made.',
                ),
              const SizedBox(height: 12),
              const Text(
                'Your sign-in email stays private. Connecting sends no answer. Disconnect later in Connected services.',
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            key: const Key('connection-decline'),
            onPressed: _sending ? null : () => Navigator.pop(context),
            child: Text(invitation == null ? 'Cancel' : 'Don’t connect'),
          ),
          if (invitation == null)
            FilledButton(
              key: const Key('paste-challenge-submit'),
              onPressed: () {
                FocusScope.of(context).unfocus();
                setState(_parse);
              },
              child: const Text('Review connection'),
            )
          else
            FilledButton(
              key: const Key('connection-confirm'),
              // Keep wrapped service addresses inside the button at large text sizes.
              style:
                  hosted
                      ? FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      )
                      : null,
              onPressed: _sending ? null : () => _connect(invitation),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _sending ? 'Connecting…' : 'Connect to ${invitation.appId}',
                  textAlign: hosted ? TextAlign.center : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Future<bool> reviewConnection(
  BuildContext context, {
  String? initialLink,
}) async {
  final domain = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ConnectionDialog(initialLink: initialLink),
  );
  if (domain == null || !context.mounted) return false;
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text('Connected to $domain')));
  return true;
}
