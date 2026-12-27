import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ohpp_client/core/auth/provider_choice.dart';
import 'package:ohpp_client/core/theme/brand.dart';
import 'package:ohpp_client/shared/providers/auth_provider.dart';

class ProviderPicker extends StatefulWidget {
  final String origin;
  final Future<bool> Function(String) select;
  const ProviderPicker({super.key, required this.origin, required this.select});
  @override
  State<ProviderPicker> createState() => _ProviderPickerState();
}

class _ProviderPickerState extends State<ProviderPicker> {
  final _input = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    if (_busy) return;
    final address = providerAddress(_input.text, debug: kDebugMode);
    if (address == null) {
      setState(
        () =>
            _error =
                'Enter an HTTPS address without a path, invitation or sign-in details.',
      );
      return;
    }
    setState(() => _busy = true);
    try {
      if (await widget.select(address)) {
        if (mounted) Navigator.pop(context, address);
        return;
      }
      _error =
          'Sign in again with your previous account. Finish waiting questions and check uncertain answers, then sign out while online. If your original phone link is missing, open your previous provider’s web app and contact them for help.';
    } catch (_) {
      _error =
          'Couldn’t check this phone. Keep your current provider and try again.';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      scrollable: true,
      title: const Text('Change provider'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Now using ${widget.origin}'),
          const SizedBox(height: 12),
          const Text(
            'Use the address of a compatible provider you trust. It will receive your sign-in details. You’ll need to link this phone and your services there. Your rules and history stay here.',
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('provider-address'),
            controller: _input,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Provider address',
              hintText: 'https://…',
            ),
          ),
          if (_error != null)
            Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('provider-confirm'),
          onPressed: _busy ? null : _choose,
          child: const Text('Use provider'),
        ),
      ],
    ),
  );
}

Future<void> openProviderWeb(BuildContext context, String selected) async {
  final origin = hosted ? providerOrigin : selected;
  try {
    if (providerAddress(origin, debug: kDebugMode) == origin &&
        await const MethodChannel(
              'dev.ohpp/provider',
            ).invokeMethod<bool>('open', origin) ==
            true) {
      return;
    }
  } catch (_) {
    /* A browser may not be installed. */
  }
  if (context.mounted) {
    await showDialog<void>(
      context: context,
      builder:
          (context) => AlertDialog(
            scrollable: true,
            title: const Text('Open in your browser'),
            content: SelectableText(origin),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
    );
  }
}
