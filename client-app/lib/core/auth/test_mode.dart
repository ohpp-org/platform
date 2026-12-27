import 'package:flutter/foundation.dart';

/// Synthetic signing, QR input and pickers are debug-only test fixtures.
/// Device builds default to the platform signer even in debug mode.
const simulationEnabled =
    kDebugMode && String.fromEnvironment('OHPP_ANTI_AGENT_MODE') == 'test';
