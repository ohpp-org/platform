import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'app.dart';
import 'core/api/auth_interceptor.dart';
import 'core/api/cert_pinner.dart';
import 'core/api/cert_pinning_adapter.dart';
import 'core/api/dio_adapter.dart';
import 'core/api/logging_interceptor.dart';
import 'core/api/resolver_api_client.dart';
import 'core/api/resolver_auth.dart';
import 'core/api/resolver_data_sources.dart';
import 'core/api/sse_client.dart';
import 'core/api/typed_api_client.dart';
import 'core/auth/auto_approve_biometric_provider.dart';
import 'core/auth/biometric_service.dart';
import 'core/auth/provider_choice.dart';
import 'core/auth/real_local_auth_provider.dart';
import 'core/auth/test_mode.dart';
import 'core/crypto/agent_crypto_service.dart';
import 'core/crypto/crypto_service.dart';
import 'core/crypto/real_crypto_service.dart';
import 'core/device/device_registration_service.dart';
import 'core/lifecycle/app_lifecycle_manager.dart';
import 'core/navigation/app_router.dart';
import 'core/observability/analytics_sink.dart';
import 'core/observability/crash_reporter.dart';
import 'core/observability/dev_logger.dart';
import 'core/observability/sentry_crash_reporter.dart';
import 'core/observability/umami_analytics_sink.dart';
import 'core/telemetry/otlp_telemetry_service.dart';
import 'core/telemetry/telemetry_service.dart';
import 'core/theme/brand.dart';
import 'features/login/login_screen.dart';
import 'features/login/phone_activation.dart';
import 'features/pending/answer_journal.dart';
import 'features/pending/attestation_builder.dart';
import 'features/pending/pending_screen.dart';
import 'features/rules/rule_engine.dart';
import 'shared/providers/analytics_sink_provider.dart';
import 'shared/providers/apps_provider.dart';
import 'shared/providers/attestation_service_provider.dart';
import 'shared/providers/auth_provider.dart';
import 'shared/providers/crash_reporter_provider.dart';
import 'shared/providers/developer_settings_provider.dart';
import 'shared/providers/history_provider.dart';
import 'shared/providers/pending_provider.dart';
import 'shared/providers/rules_provider.dart';
import 'shared/providers/telemetry_service_provider.dart';
import 'shared/providers/user_profile_provider.dart';

// --- Observability config (U7.1) - all empty by default => the app runs with
// no-op seams unless explicitly configured at build time via --dart-define. ---

/// OpenTelemetry Collector base endpoint for app traces (OTLP/HTTP), e.g.
/// `http://<host-lan-ip>:4318`. Empty => telemetry export disabled.
const _otelEndpoint = String.fromEnvironment('OTEL_ENDPOINT', defaultValue: '');

/// GlitchTip DSN (Sentry-compatible) for crash reporting. Empty => disabled.
const _crashDsn = String.fromEnvironment('CRASH_DSN', defaultValue: '');

/// Umami host + website UUID (the analytics key) for product analytics.
/// Empty => disabled.
const _analyticsHost = String.fromEnvironment(
  'ANALYTICS_HOST',
  defaultValue: '',
);
const _analyticsKey = String.fromEnvironment('ANALYTICS_KEY', defaultValue: '');

/// Resolver certificate pin(s) - `sha256/<base64>`, comma-separated primary+backup.
/// Empty => pinning disabled (fail-open for non-TLS/dev). Set for pinned builds.
const _resolverCertPin = String.fromEnvironment(
  'RESOLVER_CERT_PIN',
  defaultValue: '',
);

/// Dev-only step-ca root CA (PEM) to trust in dev builds, via --dart-define.
const _devRootCaPem = String.fromEnvironment(
  'DEV_ROOT_CA_PEM',
  defaultValue: '',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // No ordinary auth router, SSE, telemetry, or baseline signer is
  // initialized in the isolated review build. Native must admit it.
  const strict = bool.fromEnvironment('OHPP_STRICT_REVIEW');
  if (!hosted && kDebugMode && strict) {
    runApp(const ProviderScope(child: MaterialApp(home: PendingScreen())));
    return;
  }

  final invitations = InvitationRoutes();
  const legacy = String.fromEnvironment('LEGACY_PROVIDER_ORIGIN');
  const name = String.fromEnvironment('PROVIDER_NAME');
  final initial = configuredProvider(
    providerUrl,
    saysoh: hosted,
    name: name.isEmpty ? null : name,
    legacy: legacy.isEmpty ? null : legacy,
    debug: kDebugMode,
  );
  if (initial == null ||
      (hosted && strict) ||
      (!kDebugMode &&
          (_devRootCaPem.isNotEmpty ||
              _resolverCertPin.isNotEmpty ||
              strict ||
              const String.fromEnvironment('OHPP_ANTI_AGENT_MODE') ==
                  'test'))) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: Text(
                hosted
                    ? 'Saysoh can’t start because its settings are missing or invalid.'
                    : 'Provider configuration unavailable. Contact your operator.',
              ),
            ),
          ),
        ),
      ),
    );
    return;
  }

  // --- Observability seams (U7.1) ---
  // Resolve each seam from its --dart-define; unset => no-op. Kept in main.dart
  // so the seam classes stay env-free and unit-testable.
  final crashReporter = await _initCrashReporter();
  final telemetry = _buildTelemetryService();
  final analytics = await _initAnalyticsSink();

  // Route Flutter framework + platform errors into the crash reporter. Fail-open.
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    crashReporter.recordError(
      details.exception,
      details.stack,
      context: {'source': 'FlutterError.onError'},
      fatal: false,
    );
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    crashReporter.recordError(
      error,
      stack,
      context: {'source': 'PlatformDispatcher.onError'},
    );
    return true; // handled
  };

  // Secure storage for auth tokens
  const storage = FlutterSecureStorage();

  final choice = ProviderChoice(
    storage,
    initial,
    fixed: hosted,
    legacyOrigin: providerAddress(legacy, debug: kDebugMode),
  );
  try {
    final selected = await choice.current();
    if (providerAddress(
          selected,
          debug: kDebugMode,
          configured: !hosted && selected == initial,
        ) !=
        selected) {
      throw const FormatException();
    }
    _start(
      selected,
      choice,
      invitations,
      analytics,
      telemetry,
      crashReporter,
      unbound: await choice.hasUnboundInstallation(),
    );
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: Text(
                hosted
                    ? 'Saysoh couldn’t load its settings. Unlock your phone and reopen the app.'
                    : 'Couldn’t read this phone’s provider. Unlock your phone and reopen the app.',
              ),
            ),
          ),
        ),
      ),
    );
    return;
  }
  await analytics.capture(AnalyticsEvent.appOpened);
}

// Every login owns one origin, router, Riverpod container and transport.
// A switch never retargets an existing service or copies a credential.
void _start(
  String origin,
  ProviderChoice choice,
  InvitationRoutes invitations,
  AnalyticsSink analytics,
  TelemetryService telemetry,
  CrashReporter crashReporter, {
  bool login = false,
  bool localOnly = false,
  bool unbound = false,
}) {
  final storage = choice.storage;
  var active = true;
  late final AuthNotifier session;
  final transport = Dio(
    BaseOptions(
      baseUrl: origin,
      followRedirects: false,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 30),
    ),
  );
  final authInterceptor = AuthInterceptor(
    transport: transport,
    storage: storage,
    refreshUrl: '$origin/api/auth/refresh',
    onSessionExpired: () {
      if (session.isAuthenticated) session.logout();
    },
    onDeviceRejected: () {
      session.requireRepair();
    },
  );

  // Dio instance with auth and retry interceptors
  final dio = Dio(
    BaseOptions(
      baseUrl: origin,
      followRedirects: false,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 30),
      headers: {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
    ),
  );
  for (final client in [transport, dio]) {
    client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          if (!active || request.uri.origin != origin) {
            return handler.reject(
              DioException(
                requestOptions: request,
                type: DioExceptionType.cancel,
              ),
            );
          }
          request.followRedirects = false;
          handler.next(request);
        },
      ),
    );
  }
  dio.interceptors.add(authInterceptor);
  dio.interceptors.add(RetryInterceptor(dio: dio));
  // Diagnostic logging (after auth so it can report the attached token type).
  // No-ops unless developer logging is enabled in Settings > Developer.
  dio.interceptors.add(LoggingInterceptor());

  // Certificate pinning (U7.1, Phase 6). Enforced when RESOLVER_CERT_PIN is set
  // (fail-closed); dev builds may also trust the local step-ca root via
  // DEV_ROOT_CA_PEM. No-op when neither is provided.
  applyCertPinning(
    dio,
    CertPinner.fromDefine(origin == choice.initial ? _resolverCertPin : ''),
    devRootCaPem: !kDebugMode || _devRootCaPem.isEmpty ? null : _devRootCaPem,
  );

  // Refresh and one-shot read replay share TLS policy without recursive auth.
  transport.httpClientAdapter = dio.httpClientAdapter;

  // Typed API client (instrumented with telemetry; no-op unless OTEL_ENDPOINT set)
  final typedApi = TypedApiClient(dio: DioAdapter(dio), telemetry: telemetry);

  // Real data sources backed by the API client
  final rulesSource = ResolverRulesDataSource(api: typedApi);
  final appsSource = ResolverAppsDataSource(api: typedApi);
  final historySource = ResolverHistoryDataSource(api: typedApi);

  final broker = ResolverAuth(transport, origin);
  late String scope;
  late AnswerJournal journal;
  late DeviceRegistrationService deviceService;
  late DeviceKeyStore cryptoService;
  DeviceRegistrationService device({bool legacy = false}) =>
      DeviceRegistrationService(
        storage: storage,
        resolverBaseUrl: origin,
        transport: transport,
        prefix: scope,
        legacyInstall: legacy,
      );
  DeviceKeyStore signer(String alias) =>
      simulationEnabled
          ? AgentCryptoService(storage: storage, scope: alias)
          : RealCryptoService(platform: CryptoService(scope: alias));
  bool logoutLocalOnly = false;

  void restart(String address) {
    if (!active || (hosted && address != choice.initial)) return;
    active = false;
    transport.close(force: true);
    dio.close(force: true);
    DevLog.instance.clear();
    _start(
      address,
      choice,
      invitations,
      analytics,
      telemetry,
      crashReporter,
      login: true,
      localOnly: logoutLocalOnly,
      unbound: unbound,
    );
  }

  final BiometricProvider biometricProvider =
      simulationEnabled
          ? const AutoApproveBiometricProvider()
          : RealLocalAuthProvider();
  DevLog.instance.info(
    'auth',
    'Signing mode (${simulationEnabled ? 'software signer + auto-approve' : 'device signer'})',
  );

  final deviceWrites = DeviceSessionQueue();
  Future<void> clearSession() async {
    String? token;
    try {
      token = await authInterceptor.validToken().timeout(
        const Duration(seconds: 5),
      );
    } catch (_) {
      /* Leave the provider locked until an online check. */
    }
    await authInterceptor.endSession();
    // Freeze the old session before querying its complete inbox. Device
    // pending alone omits questions bound to other keys.
    await deviceWrites.run(deviceService.clearRegistration);
    await choice.finish(scope, journal, () async {
      if (token == null) return false;
      final response = await transport.get<dynamic>(
        '/api/users/me/summary',
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
            'Cache-Control': 'no-store',
          },
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      return response.statusCode == 200 &&
          response.data is Map &&
          response.data['pendingCount'] == 0;
    });
    final refresh = await storage.read(
      key: authInterceptor.key('refresh_token'),
    );
    await Future.wait([
      for (final name in ['access_token', 'refresh_token', 'token_expires_at'])
        storage.delete(key: authInterceptor.key(name)),
    ]);
    if (refresh != null) {
      try {
        logoutLocalOnly =
            !await broker.logout(refresh).timeout(const Duration(seconds: 5));
      } catch (_) {
        logoutLocalOnly = true;
      }
    }
  }

  session = AuthNotifier(
    validToken: authInterceptor.validToken,
    clearSession: clearSession,
    resume:
        (token, current) => deviceWrites.run(() async {
          if (!current()) throw StateError('Session ended');
          // Only an operator-pinned upgrade may try the original binding.
          // Only a matching account, installation and public key may claim it.
          var legacy = false;
          if (await device().storedInstallId() == null &&
              await choice.mayCheckLegacy(origin, scope) &&
              await device(legacy: true).storedInstallId() != null) {
            legacy = true;
          }
          final candidate = device(legacy: legacy);
          final signing = signer(legacy ? '' : scope);
          final status = await resumePhone(
            dio: transport,
            identityToken: token,
            device: candidate,
            publicKey: signing.existingPublicKey,
            current: current,
          );
          if (!current()) return status;
          // A revoked or changed server row identifies the old account for
          // the inbox check, but never authorizes reuse of its key.
          if (legacy && status.recognizesInstallation) {
            await choice.bindLegacy(scope);
          }
          if (status != PhoneResume.ready) return status;
          deviceService = candidate;
          cryptoService = signing;
          await choice.confirmed(scope);
          return PhoneResume.ready;
        }),
    activate:
        (token) => deviceWrites.run(() async {
          if (!await activatePhone(
            identityToken: token,
            device: deviceService,
            publicKey: cryptoService.ensurePublicKey,
          )) {
            return false;
          }
          await choice.confirmed(scope);
          return true;
        }),
  );

  runApp(
    Operator(
      key: UniqueKey(),
      origin: origin,
      restart: restart,
      select:
          (address) async =>
              active &&
              session.readyToChoose &&
              await choice.select(address, debug: kDebugMode),
      child: ProviderScope(
        overrides: [
          startAtLogin.overrideWithValue(login),
          activeProviderOrigin.overrideWithValue(origin),
          authProvider.overrideWith((ref) {
            // Recreate account-scoped state only after successful activation.
            // Rebuilding PendingNotifier during sign-out would start a fetch.
            final remove = session.addListener((auth) {
              if (auth.state == AuthState.unauthenticated) {
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => restart(origin),
                );
                WidgetsBinding.instance.scheduleFrame();
                return;
              }
              if (auth.state != AuthState.authenticated) return;
              ref.invalidate(pendingProvider);
              ref.invalidate(historyProvider);
              ref.invalidate(appsProvider);
              ref.invalidate(rulesProvider);
              ref.invalidate(profileDataProvider);
            }, fireImmediately: false);
            ref.onDispose(remove);
            return session;
          }),
          loginProvider.overrideWith((ref) {
            // Only a confirmed returning device bypasses setup.

            Future<bool> submit(
              String email,
              String password, {
              bool create = false,
            }) async {
              final attempt = ref.read(authProvider);
              if (attempt.state != AuthState.unauthenticated) return false;
              bool current() =>
                  active && identical(ref.read(authProvider), attempt);
              final account = await broker.authenticate(
                email,
                password,
                create: create,
              );
              if (account == null) return false;
              final accessToken = account.accessToken;
              final refreshToken = account.refreshToken;
              final expiresIn = account.expiresInSeconds;
              final expiresAt = DateTime.now().toUtc().add(
                Duration(seconds: expiresIn),
              );

              if (!current()) return false;
              scope = accountScope(origin, account.userId);
              await choice.begin(scope);
              if (!current()) return false;
              journal = AnswerJournal(storage, origin, account.userId);
              deviceService = device();
              cryptoService = signer(scope);
              authInterceptor.startSession(
                subject: account.userId,
                prefix: scope,
              );
              await storage.write(
                key: authInterceptor.key('access_token'),
                value: accessToken,
              );
              if (refreshToken != null) {
                await storage.write(
                  key: authInterceptor.key('refresh_token'),
                  value: refreshToken,
                );
              } else {
                await storage.delete(key: authInterceptor.key('refresh_token'));
              }
              await storage.write(
                key: authInterceptor.key('token_expires_at'),
                value: expiresAt.toIso8601String(),
              );

              if (!current()) return false;

              final returning =
                  await choice.needsConsent(scope) &&
                  (await deviceService.storedInstallId() != null ||
                      (await choice.mayCheckLegacy(origin, scope) &&
                          await device(legacy: true).storedInstallId() !=
                              null));
              if (!current()) return false;
              ref
                  .read(authProvider.notifier)
                  .login(
                    confirmReturn: returning,
                    userId: account.userId,
                    email: account.email,
                    accessToken: accessToken,
                  );
              return true;
            }

            return LoginNotifier(
              broker: broker,
              localOnly: localOnly,
              unbound: unbound,
              onLogin: submit,
              onRegister:
                  (email, password) => submit(email, password, create: true),
            );
          }),
          pendingProvider.overrideWith((ref) {
            final account = ref.read(authProvider).userId;
            return PendingNotifier(
              journal:
                  account == null
                      ? null
                      : AnswerJournal(storage, origin, account),
              dataSource: ResolverPendingDataSource(api: typedApi),
              analytics: analytics,
            );
          }),
          historyProvider.overrideWith((ref) {
            return HistoryNotifier(dataSource: historySource);
          }),
          rulesProvider.overrideWith((ref) {
            return RulesNotifier(dataSource: rulesSource);
          }),
          appsProvider.overrideWith((ref) {
            return AppsNotifier(dataSource: appsSource);
          }),
          profileDataLoaderProvider.overrideWith(
            (ref) => () async {
              final auth = ref.read(authProvider);
              final currentId = await deviceService.getDeviceId();
              final raw = await typedApi.getDevices();
              final devices =
                  raw
                      .map(
                        (d) => {
                          ...d,
                          'isCurrent':
                              currentId != null && d['id'] == currentId,
                        },
                      )
                      .toList();
              return ProfileData(
                user: {'email': auth.email ?? '', 'resolverUrl': origin},
                devices: devices,
              );
            },
          ),
          attestationServiceProvider.overrideWith(
            (ref) => AttestationService(
              authenticatesWhileSigning:
                  Platform.isAndroid && !simulationEnabled,
              ruleEngine: RuleEngine(),
              biometricService: BiometricService(provider: biometricProvider),
              attestationBuilder: AttestationBuilder(
                cryptoService: cryptoService,
              ),
              api: typedApi,
              getDeviceId: deviceService.getDeviceId,
              getRules: () => [],
              analytics: analytics,
            ),
          ),
          sseClientProvider.overrideWith((ref) {
            return SseClient(
              baseUrl: origin,
              // The events endpoint requires the DEVICE token (same as other
              // /api/devices/me/* routes), read from secure storage.
              getAuthToken: deviceService.getDeviceToken,
              onEvent: (event) {
                if (!session.isAuthenticated) return;
                ref
                    .read(pendingProvider.notifier)
                    .onEvent(event.type, event.data);
              },
              connectionProvider: HttpSseConnectionProvider(transport),
              onConnectionStateChanged: (connected) {
                // Drive the poll-fallback: poll only while SSE is NOT live.
                ref.read(sseConnectedProvider.notifier).state = connected;
              },
              onAuthExpired: session.requireRepair,
            );
          }),
          // Observability seams (U7.1). Resolved above from --dart-define; default
          // to no-op when unconfigured.
          telemetryServiceProvider.overrideWithValue(telemetry),
          crashReporterProvider.overrideWithValue(crashReporter),
          analyticsSinkProvider.overrideWithValue(analytics),
          // Developer settings persisted in secure storage; loads the saved
          // logging flag and syncs DevLog on startup.
          developerSettingsProvider.overrideWith(
            (ref) => DeveloperSettingsNotifier(storage: storage),
          ),
        ],
        child: OhppApp(routes: invitations),
      ),
    ),
  );
}

/// Build the telemetry exporter. OTLP/HTTP when OTEL_ENDPOINT is set, else no-op.
TelemetryService _buildTelemetryService() {
  if (!kDebugMode || _otelEndpoint.trim().isEmpty) {
    return const NoopTelemetryService();
  }
  return OtlpTelemetryService(
    endpoint: _otelEndpoint,
    poster: (url, headers, body) async {
      final dio = Dio();
      final response = await dio.postUri<dynamic>(
        url,
        data: body,
        options: Options(
          headers: headers,
          // Never throw on non-2xx; the caller is fail-open.
          validateStatus: (_) => true,
        ),
      );
      return response.statusCode ?? 0;
    },
  );
}

/// Initialize crash reporting. Sentry (-> GlitchTip) when CRASH_DSN is set, else no-op.
Future<CrashReporter> _initCrashReporter() async {
  if (!kDebugMode || _crashDsn.trim().isEmpty) {
    return const NoopCrashReporter();
  }
  try {
    await SentryFlutter.init((options) {
      options.dsn = _crashDsn;
      options.tracesSampleRate = 0.0; // errors only; traces go via OTLP
      options.attachStacktrace = true;
      // Do not send user PII by default (NFR-S1).
      options.sendDefaultPii = false;
    });
    return const SentryCrashReporter();
  } catch (e) {
    debugPrint('[main] Sentry init failed ($e); crash reporting disabled');
    return const NoopCrashReporter();
  }
}

/// Initialize analytics. Umami when ANALYTICS_HOST + ANALYTICS_KEY (the Umami
/// website UUID) are set, else no-op. Construction alone does not touch the
/// network; capture() is fail-open.
Future<AnalyticsSink> _initAnalyticsSink() async {
  if (!kDebugMode ||
      _analyticsHost.trim().isEmpty ||
      _analyticsKey.trim().isEmpty) {
    return const NoopAnalyticsSink();
  }
  try {
    return UmamiAnalyticsSink(host: _analyticsHost, websiteId: _analyticsKey);
  } catch (e) {
    debugPrint('[main] Umami analytics init failed ($e); analytics disabled');
    return const NoopAnalyticsSink();
  }
}
