import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:ohpp_client/core/auth/test_mode.dart';
import 'package:ohpp_client/core/theme/app_colors.dart';
import 'package:ohpp_client/core/theme/brand.dart';
import 'package:ohpp_client/shared/models/attestation.dart';
import 'package:ohpp_client/shared/models/enums.dart';
import 'package:ohpp_client/shared/models/participation_request.dart';
import 'package:ohpp_client/shared/providers/attestation_service_provider.dart';

// Only automated runs can substitute a deterministic picker result.
// Interactive simulators use the same controls as installed apps.
const bool _headlessPickers =
    simulationEnabled && bool.fromEnvironment('OHPP_HEADLESS_PICKERS');

/// Modal bottom sheet showing full request details and response input.
class RequestDetailSheet extends StatefulWidget {
  final ParticipationRequest request;
  final bool alreadyResolved;
  final Future<SubmitResult> Function(AttestationDecision decision) onSubmit;
  final Future<bool> Function()? onRefresh;
  final bool masked;
  final bool refreshFailed;
  final bool unavailable;

  const RequestDetailSheet({
    super.key,
    required this.request,
    this.alreadyResolved = false,
    required this.onSubmit,
    this.masked = false,
    this.refreshFailed = false,
    this.unavailable = false,
    this.onRefresh,
  });

  @override
  State<RequestDetailSheet> createState() => _RequestDetailSheetState();
}

class _RequestDetailSheetState extends State<RequestDetailSheet> {
  // Select state
  String? _selectedOption;

  // Multiselect state
  final Set<String> _selectedOptions = {};

  // Text/number state
  final TextEditingController _textController = TextEditingController();

  // Date/datetime state
  DateTime? _selectedDate;
  TimeOfDay? _selectedTime;

  AttestationDecision? _reviewed;
  bool _busy = false;

  @override
  void didUpdateWidget(RequestDetailSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.unavailable ||
        widget.refreshFailed ||
        widget.alreadyResolved ||
        oldWidget.request != widget.request ||
        oldWidget.masked != widget.masked) {
      _reviewed = null;
      _selectedOption = null;
      _selectedOptions.clear();
      _selectedDate = null;
      _selectedTime = null;
      _textController.clear();
    }
  }

  void _review() {
    if (!_hasValidInput) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _reviewed = _buildDecision();
      _notice = null;
    });
  }

  bool _uncertain = false;
  bool _closed = false;
  String? _notice;

  // Countdown timer for expiry
  Timer? _expiryTimer;
  Duration? _remaining;

  @override
  void initState() {
    super.initState();
    if (widget.request.expiry != null) {
      _startExpiryTimer();
    }
  }

  @override
  void dispose() {
    _textController.dispose();
    _expiryTimer?.cancel();
    super.dispose();
  }

  void _startExpiryTimer() {
    _updateRemaining();
    if (_isExpired) return;
    _expiryTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _updateRemaining();
    });
  }

  void _updateRemaining() {
    final expiry = widget.request.expiry;
    if (expiry == null) return;
    setState(() {
      // Compare in UTC: expiry is a UTC instant (see ParticipationRequest),
      // so `now` must also be UTC or the countdown skews by the local offset.
      _remaining = expiry.toUtc().difference(DateTime.now().toUtc());
      if (_remaining!.isNegative) {
        _remaining = Duration.zero;
        _expiryTimer?.cancel();
      }
    });
  }

  /// True once the request's expiry has passed (countdown hit zero).
  bool get _isExpired => _remaining == Duration.zero;

  bool get _hasValidInput {
    if (_busy ||
        _uncertain ||
        _closed ||
        widget.unavailable ||
        widget.alreadyResolved ||
        widget.refreshFailed) {
      return false;
    }
    // Can't answer an expired request; the resolver would reject it anyway.
    if (_isExpired) return false;
    switch (widget.request.type) {
      case RequestType.select:
        return _selectedOption != null;
      case RequestType.multiselect:
        return _selectedOptions.isNotEmpty;
      case RequestType.text:
        return _textController.text.trim().isNotEmpty;
      case RequestType.number:
        return _textController.text.trim().isNotEmpty &&
            double.tryParse(_textController.text.trim())?.isFinite == true;
      case RequestType.date:
        return _selectedDate != null;
      case RequestType.datetime:
        return _selectedDate != null && _selectedTime != null;
      case RequestType.signature:
        return false;
    }
  }

  Future<void> _handleSubmit() async {
    if (!_hasValidInput) return;
    FocusScope.of(context).unfocus();
    final decision = _reviewed;
    if (decision == null) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    SubmitResult result;
    try {
      result = await widget.onSubmit(decision);
    } catch (_) {
      result = const SubmitResult(success: false);
    }
    if (!mounted) return;
    if (result.success) {
      Navigator.pop(context, result);
      return;
    }
    final error = result.error ?? '';
    setState(() {
      _busy = false;
      _reviewed = null;
      if (error == 'Review changed') {
        _notice = 'Nothing sent. Check the latest question and review again.';
      } else if (error == 'Authentication cancelled' ||
          error == 'Authentication failed' ||
          error.startsWith('Signing failed') ||
          error.contains('requires an enrolled iPhone')) {
        _notice =
            widget.request.requiresDevice
                ? hosted
                    ? 'Nothing sent. Try Face ID on the linked iPhone or ask the service for a new question.'
                    : 'Nothing sent. Try Face ID on the enrolled iPhone or ask the service for a new question.'
                : error.contains('Signing key missing')
                ? 'Nothing sent. Sign out and relink this phone before answering.'
                : 'Nothing sent. The device check didn’t finish. Try again or close this question.';
      } else if (error.startsWith('Already resolved') ||
          error == 'This request has expired and can no longer be answered.') {
        _closed = true;
        _notice =
            error == 'This request has expired and can no longer be answered.'
                ? 'Time ran out. Ask the service for a new question.'
                : 'Already answered. Check History for the recorded answer.';
      } else {
        _uncertain = true;
        _notice =
            'We couldn’t confirm whether your answer arrived. Check status before sending again.';
      }
    });
  }

  Future<void> _checkStatus() async {
    if (_busy) return;
    setState(() => _busy = true);
    final pending = await widget.onRefresh!();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _reviewed = null;
      _uncertain = !pending;
      _notice =
          pending
              ? 'Still waiting for an answer. Review before sending again.'
              : 'Check History for the latest record.';
    });
  }

  AttestationDecision _buildDecision() {
    switch (widget.request.type) {
      case RequestType.select:
        return AttestationDecision(selectedOption: _selectedOption);
      case RequestType.multiselect:
        return AttestationDecision(selectedOptions: _selectedOptions.toList());
      case RequestType.text:
        return AttestationDecision(value: _textController.text.trim());
      case RequestType.number:
        return AttestationDecision(value: _textController.text.trim());
      case RequestType.date:
        return AttestationDecision(
          value: _selectedDate!.toIso8601String().split('T').first,
        );
      case RequestType.datetime:
        final dt = DateTime(
          _selectedDate!.year,
          _selectedDate!.month,
          _selectedDate!.day,
          _selectedTime!.hour,
          _selectedTime!.minute,
        );
        return AttestationDecision(value: dt.toUtc().toIso8601String());
      case RequestType.signature:
        throw UnsupportedError('Handwriting is unavailable');
    }
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    final theme = Theme.of(context);
    final closed = widget.alreadyResolved || widget.unavailable || _closed;
    final check = _uncertain || widget.refreshFailed;
    final choices =
        request.type == RequestType.select ||
        request.type == RequestType.multiselect;
    final options = request.options ?? const <RequestOption>[];
    final invalidOptions =
        choices &&
        (options.isEmpty ||
            options.any((o) => o.key.isEmpty || o.label.trim().isEmpty) ||
            options.map((o) => o.key).toSet().length != options.length);
    final reviewed = _reviewed;
    return PopScope(
      canPop: !_busy && !check && !_closed,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hosted) ...[const Brand(), const SizedBox(height: 20)],
                if (!widget.unavailable && !widget.refreshFailed) ...[
                  Container(
                    key: const Key('detail-header'),
                    padding: const EdgeInsets.all(22),
                    decoration: const BoxDecoration(
                      color: AppColors.blue,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(24),
                        bottom: Radius.circular(22),
                      ),
                    ),
                    child: DefaultTextStyle(
                      style: theme.textTheme.bodyLarge!.copyWith(
                        color: Colors.white,
                        fontSize: 16,
                        height: 1.35,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${request.appName.isEmpty ? request.appId : request.appName} asks',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 18,
                            ),
                          ),
                          if (request.appName.isNotEmpty &&
                              request.appName != request.appId)
                            Text(request.appId),
                          const SizedBox(height: 14),
                          Semantics(
                            header: true,
                            child: Text(
                              request.summary,
                              key: const Key('detail-summary'),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                fontSize: 28,
                                height: 1.09,
                                letterSpacing: -0.8,
                              ),
                            ),
                          ),
                          if (request.transactionLabel
                              case final transaction?) ...[
                            const SizedBox(height: 10),
                            Text(transaction),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: CustomPaint(
                      size: Size(32, 16),
                      painter: _SpeechTail(),
                    ),
                  ),
                ],
                if (widget.unavailable && !_busy)
                  const Text(
                    'This question is no longer available. Check History or ask the service for an update.',
                  ),
                if (widget.alreadyResolved)
                  const Text(
                    'Already resolved',
                    key: Key('detail-resolved-banner'),
                  ),
                if (request.expiry != null && !widget.unavailable)
                  _buildExpiryIndicator(),
                if (!widget.refreshFailed &&
                    !widget.unavailable &&
                    request.description != null) ...[
                  const SizedBox(height: 12),
                  _buildDescription(),
                ],
                if (!widget.refreshFailed &&
                    !widget.unavailable &&
                    request.rationale != null) ...[
                  const SizedBox(height: 8),
                  Text(request.rationale!),
                ],
                const SizedBox(height: 20),
                if (!closed && !_isExpired && !widget.refreshFailed) ...[
                  if (request.requiresDevice)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: Text(
                        hosted
                            ? 'Use the iPhone linked to this question. Face ID runs on that iPhone before sending.'
                            : 'Use your enrolled iPhone. Face ID checks locally before sending.',
                      ),
                    ),
                  if (invalidOptions)
                    const Text(
                      'These options can’t be answered here. Ask the service for a new question.',
                    )
                  else ...[
                    if (choices && options.any((o) => o.freeText))
                      const Text(
                        'Options needing extra text are unavailable here.',
                      ),
                    if (reviewed != null) ...[
                      Semantics(
                        liveRegion: true,
                        header: true,
                        child: Text(
                          'Review your answer',
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SurfaceCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _answerText(reviewed),
                              style: theme.textTheme.titleLarge?.copyWith(
                                color: theme.colorScheme.primary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text('To · ${request.appId}'),
                            if (!hosted)
                              Text('Provider · ${providerLabel(context)}'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        hosted
                            ? 'Saysoh records your answer and how you replied. The service decides what happens next.'
                            : 'The provider records your answer and how you replied. Check with the service for the outcome.',
                      ),
                    ] else
                      AbsorbPointer(
                        absorbing: _busy || check,
                        child: ExcludeFocus(
                          excluding: _busy || check,
                          child: _buildResponseInput(),
                        ),
                      ),
                    const SizedBox(height: 16),
                  ],
                ],
                if (_notice != null || widget.refreshFailed)
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        widget.refreshFailed
                            ? 'Couldn’t check this question. Check your connection and retry.'
                            : _notice!,
                        style: theme.textTheme.bodyLarge,
                      ),
                    ),
                  ),
                if (check || _closed) Text('Reference · ${request.requestId}'),
                if (_busy)
                  Semantics(
                    liveRegion: true,
                    child: Column(
                      children: [
                        const LinearProgressIndicator(),
                        const SizedBox(height: 10),
                        Text(check ? 'Checking status…' : 'Sending…'),
                      ],
                    ),
                  )
                else if (!closed &&
                    !_isExpired &&
                    check &&
                    widget.onRefresh != null)
                  FilledButton(
                    onPressed: _checkStatus,
                    child: const Text('Check status'),
                  )
                else if (!closed &&
                    !_isExpired &&
                    !check &&
                    !invalidOptions &&
                    request.type != RequestType.signature)
                  if (reviewed == null) ...[
                    if (!hosted) ...[
                      const Text('Review your answer before sending.'),
                      const SizedBox(height: 14),
                    ],
                    ElevatedButton(
                      key: const Key('detail-review'),
                      style: _button,
                      onPressed: _hasValidInput ? _review : null,
                      child: const Text('Review answer'),
                    ),
                  ] else ...[
                    ElevatedButton(
                      key: const Key('detail-submit'),
                      style: _button,
                      onPressed: _hasValidInput ? _handleSubmit : null,
                      child: Text(
                        request.requiresDevice
                            ? 'Use Face ID and send'
                            : 'Send answer',
                      ),
                    ),
                    TextButton(
                      key: const Key('detail-edit'),
                      onPressed: () => setState(() => _reviewed = null),
                      child: const Text('Edit answer'),
                    ),
                  ],
                if (!_busy)
                  TextButton(
                    key: const Key('detail-close'),
                    onPressed:
                        () => Navigator.pop(
                          context,
                          check || closed
                              ? const SubmitResult(success: false)
                              : null,
                        ),
                    child: Text(
                      check || closed || _isExpired
                          ? 'Close'
                          : 'Close without answering',
                    ),
                  ),
                if (hosted && !_busy) ...[
                  const Divider(height: 28),
                  AboutProvider(showAddress: reviewed == null),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static final _button = ElevatedButton.styleFrom(
    shape: const StadiumBorder(),
    minimumSize: const Size(48, 56),
  );

  String _answerText(AttestationDecision decision) {
    if (widget.masked) return 'Hidden answer';
    if (decision.value case final value?) {
      return widget.request.type == RequestType.datetime
          ? value.replaceFirst('T', ' ').replaceFirst(':00.000Z', ' UTC')
          : value;
    }
    return [
      for (final key in decision.selectedOptions ?? [decision.selectedOption])
        widget.request.options!.firstWhere((option) => option.key == key).label,
    ].join('\n');
  }

  Widget _buildExpiryIndicator() {
    final remaining = _remaining;
    if (remaining == null) return const SizedBox.shrink();

    final isUrgent = remaining.inMinutes < 15;
    final colors = Theme.of(context).colorScheme;
    final color = isUrgent ? colors.error : colors.onSurfaceVariant;

    String timeText;
    if (remaining == Duration.zero) {
      timeText = 'Expired';
    } else if (remaining.inHours > 0) {
      timeText = '${remaining.inHours}h ${remaining.inMinutes % 60}m remaining';
    } else if (remaining.inMinutes > 0) {
      timeText =
          '${remaining.inMinutes}m ${remaining.inSeconds % 60}s remaining';
    } else {
      timeText = '${remaining.inSeconds}s remaining';
    }

    return Padding(
      key: const Key('detail-expiry'),
      padding: const EdgeInsets.only(top: 8),
      child: Text(timeText, style: TextStyle(color: color)),
    );
  }

  Widget _buildDescription() {
    return MarkdownBody(
      key: const Key('detail-description'),
      data: widget.request.description!,
      sizedImageBuilder: (config) => Text(config.alt ?? 'Image omitted'),
      styleSheet: MarkdownStyleSheet.fromTheme(
        Theme.of(context),
      ).copyWith(p: Theme.of(context).textTheme.bodyMedium),
    );
  }

  Widget _buildResponseInput() {
    switch (widget.request.type) {
      case RequestType.select:
        return _buildSelectInput();
      case RequestType.multiselect:
        return _buildMultiselectInput();
      case RequestType.text:
        return _buildTextInput();
      case RequestType.number:
        return _buildNumberInput();
      case RequestType.date:
        return _buildDateInput();
      case RequestType.datetime:
        return _buildDatetimeInput();
      case RequestType.signature:
        return const Text(
          'This app can’t send a handwritten signature. Ask the service for another format.',
          key: Key('response-input-signature'),
        );
    }
  }

  Widget _buildSelectInput() => _choices(false);
  Widget _buildMultiselectInput() => _choices(true);

  Widget _choices(bool multiple) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final kind = multiple ? 'multiselect' : 'select';
    return Column(
      key: Key('response-input-$kind'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          multiple ? 'Choose one or more options' : 'Choose one answer',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        for (final option in widget.request.options ?? <RequestOption>[])
          Builder(
            builder: (context) {
              final selected =
                  multiple
                      ? _selectedOptions.contains(option.key)
                      : _selectedOption == option.key;
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  selected: selected,
                  inMutuallyExclusiveGroup: !multiple,
                  child: OutlinedButton(
                    key: Key('$kind-chip-${option.key}'),
                    onPressed:
                        option.freeText || _busy || _uncertain
                            ? null
                            : () {
                              setState(() {
                                if (multiple) {
                                  if (!_selectedOptions.remove(option.key)) {
                                    _selectedOptions.add(option.key);
                                  }
                                } else {
                                  _selectedOption = option.key;
                                }
                              });
                            },
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 56),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      foregroundColor:
                          selected ? colors.primary : colors.onSurface,
                      backgroundColor:
                          selected ? colors.primaryContainer : colors.surface,
                      side: BorderSide(
                        width: selected ? 2 : 1,
                        color: selected ? colors.primary : colors.outline,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          multiple
                              ? (selected
                                  ? Icons.check_box
                                  : Icons.check_box_outline_blank)
                              : (selected
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked),
                          size: 21,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            option.label,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildTextInput() {
    return Column(
      key: const Key('response-input-text'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!hosted) ...[
          const Text(
            'Enter your response',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          key: const Key('ohpp.detail.text-field'),
          controller: _textController,
          enabled: !_busy && !_uncertain,
          obscureText: widget.masked,
          autocorrect: !widget.masked,
          enableSuggestions: !widget.masked,
          maxLines: widget.masked ? 1 : 3,
          decoration:
              hosted
                  ? const InputDecoration(
                    labelText: 'Your answer',
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                  )
                  : const InputDecoration(hintText: 'Type your response...'),
          onChanged: (_) => setState(() {}),
        ),
      ],
    );
  }

  Widget _buildNumberInput() {
    return Column(
      key: const Key('response-input-number'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!hosted) ...[
          const Text(
            'Enter a numeric value',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          key: const Key('ohpp.detail.number-field'),
          controller: _textController,
          enabled: !_busy && !_uncertain,
          obscureText: widget.masked,
          autocorrect: !widget.masked,
          enableSuggestions: !widget.masked,
          keyboardType: const TextInputType.numberWithOptions(
            signed: true,
            decimal: true,
          ),
          decoration:
              hosted
                  ? const InputDecoration(
                    labelText: 'Enter a number',
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                  )
                  : const InputDecoration(hintText: 'Enter number...'),
          onChanged: (_) => setState(() {}),
        ),
      ],
    );
  }

  Widget _buildDateInput() {
    return Column(
      key: const Key('response-input-date'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Select a date',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: widget.alreadyResolved ? null : _pickDate,
          icon: const Icon(Icons.calendar_today, size: 18),
          label: Text(
            _selectedDate != null
                ? '${_selectedDate!.day}/${_selectedDate!.month}/${_selectedDate!.year}'
                : 'Select date',
          ),
        ),
      ],
    );
  }

  Widget _buildDatetimeInput() {
    return Column(
      key: const Key('response-input-datetime'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Select date and time',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton.icon(
              onPressed: widget.alreadyResolved ? null : _pickDate,
              icon: const Icon(Icons.calendar_today, size: 18),
              label: Text(
                _selectedDate != null
                    ? '${_selectedDate!.day}/${_selectedDate!.month}/${_selectedDate!.year}'
                    : 'Date',
              ),
            ),
            OutlinedButton.icon(
              onPressed: widget.alreadyResolved ? null : _pickTime,
              icon: const Icon(Icons.access_time, size: 18),
              label: Text(
                _selectedTime != null
                    ? '${_selectedTime!.hour.toString().padLeft(2, '0')}:${_selectedTime!.minute.toString().padLeft(2, '0')}'
                    : 'Time',
              ),
            ),
            const Text(
              hosted
                  ? 'Choose a time in your time zone. You’ll review it in UTC before sending.'
                  : 'Choose your local time. Review the UTC time before sending.',
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _pickDate() async {
    if (_headlessPickers) {
      // Test seam: no native modal; pick a deterministic date so the headless
      // OhppAttester can drive the date step. Use tomorrow (relative to now),
      // not a fixed calendar date: requester flows validate the chosen date
      // against a window (the pizza flow requires now <= date <= now + 7 days),
      // so a hardcoded past date would be rejected and abandon the flow.
      setState(
        () => _selectedDate = DateTime.now().add(const Duration(days: 1)),
      );
      return;
    }
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
    );
    if (mounted && picked != null) {
      setState(() => _selectedDate = picked);
    }
  }

  Future<void> _pickTime() async {
    if (_headlessPickers) {
      setState(() => _selectedTime = const TimeOfDay(hour: 12, minute: 0));
      return;
    }
    final picked = await showTimePicker(
      context: context,
      initialTime: _selectedTime ?? TimeOfDay.now(),
    );
    if (mounted && picked != null) {
      setState(() => _selectedTime = picked);
    }
  }
}

class _SpeechTail extends CustomPainter {
  const _SpeechTail();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..moveTo(0, -24)
        ..lineTo(0, size.height)
        ..lineTo(size.width, -4)
        ..close(),
      Paint()..color = AppColors.blue,
    );
  }

  @override
  bool shouldRepaint(_SpeechTail oldDelegate) => false;
}
