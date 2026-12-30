import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ohpp_client/core/api/resolver_auth.dart';
import 'package:ohpp_client/core/theme/brand.dart';

import 'provider_picker.dart';

typedef LoginCallback = Future<bool> Function(String email, String password);

/// State for the login form.
class LoginState {
  final bool isLoading;
  final String? error;

  const LoginState({this.isLoading = false, this.error});
}

class LoginNotifier extends StateNotifier<LoginState> {
  final ResolverAuth? broker;
  final bool localOnly;
  final bool unbound;
  final LoginCallback _onLogin;
  final LoginCallback? _onRegister;

  LoginNotifier({
    required LoginCallback onLogin,
    LoginCallback? onRegister,
    this.localOnly = false,
    this.unbound = false,
    this.broker,
  }) : _onLogin = onLogin,
       _onRegister = onRegister,
       super(const LoginState());

  void clearError() {
    if (state.error != null) state = const LoginState();
  }

  Future<bool> login(String email, String password) => _run(
    () => _onLogin(email, password),
    'Check your email and password, then try again.',
  );

  Future<bool> register(String email, String password) => _run(
    () => _onRegister?.call(email, password) ?? Future.value(false),
    'Could not create your account. Check your details or sign in if you already have one.',
  );

  Future<bool> _run(Future<bool> Function() submit, String rejected) async {
    if (state.isLoading) return false;
    state = const LoginState(isLoading: true);
    try {
      final ok = await submit();
      if (mounted) state = LoginState(error: ok ? null : rejected);
      return ok;
    } catch (_) {
      if (mounted) {
        state = const LoginState(
          error:
              hosted
                  ? 'Can’t reach Saysoh. Check your connection and try again.'
                  : 'Could not reach your provider. Check your connection and try again.',
        );
      }
      return false;
    }
  }
}

final loginProvider = StateNotifierProvider<LoginNotifier, LoginState>((ref) {
  throw UnimplementedError('Must be overridden');
});

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.create = false});
  final bool create;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _visible = false;

  bool _emailSetup = false;
  bool _checking = false;
  bool _unavailable = false;
  bool _sent = false;
  bool _recover = false;

  @override
  void initState() {
    super.initState();
    _options();
  }

  Future<void> _options() async {
    final broker = ref.read(loginProvider.notifier).broker;
    if (broker == null) return;
    _checking = true;
    try {
      _emailSetup = await broker.usesEmailSetup();
      _unavailable = false;
    } catch (_) {
      _unavailable = true;
    }
    if (mounted) setState(() => _checking = false);
  }

  bool get _create => widget.create;
  bool get _mail => _recover || (_create && _emailSetup);

  Future<void> _mailLink(ResolverAuth broker) async {
    setState(() => _checking = true);
    var ok = false;
    try {
      ok = await broker.sendSetup(_email.text.trim(), create: _create);
    } catch (_) {
      /* Leave the current invitation and address intact. */
    }
    if (!mounted) return;
    setState(() {
      _sent = ok;
      _checking = false;
    });
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            hosted
                ? 'Couldn’t request the email. Try again later.'
                : 'Couldn’t request the email. Try later or contact your provider.',
          ),
        ),
      );
    }
  }

  Future<void> _pick(Operator operator) async {
    FocusScope.of(context).unfocus();
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder:
          (_) =>
              ProviderPicker(origin: operator.origin, select: operator.select),
    );
    if (mounted && choice != null && choice != operator.origin) {
      _email.clear();
      _password.clear();
      operator.restart(choice);
    }
  }

  bool get _empty =>
      _email.text.trim().isEmpty || (!_mail && _password.text.isEmpty);

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _switch() {
    ref.read(loginProvider.notifier).clearError();
    context.go(_create ? '/login' : '/register');
  }

  void _submit() {
    if (_empty || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final auth = ref.read(loginProvider.notifier);
    if (_mail) {
      _mailLink(auth.broker!);
    } else if (_create) {
      auth.register(_email.text.trim(), _password.text);
    } else {
      auth.login(_email.text.trim(), _password.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(loginProvider);
    final operator = Operator.of(context);
    final busy = state.isLoading || (_checking && (_create || _recover));
    final theme = Theme.of(context);
    final webButton =
        operator == null
            ? null
            : TextButton(
              key: const Key('provider-web'),
              onPressed:
                  busy ? null : () => openProviderWeb(context, operator.origin),
              child: const Text(
                hosted ? 'Open Saysoh on the web' : 'Open web app',
              ),
            );
    return Scaffold(
      appBar: AppBar(
        title: const Brand(),
        leading: IconButton(
          key: Key(_create ? 'register-back' : 'login-back'),
          tooltip: _create ? 'Back to sign in' : 'Introduction',
          onPressed:
              busy
                  ? null
                  : () {
                    if (_create) return _switch();
                    ref.read(loginProvider.notifier).clearError();
                    context.go('/onboarding');
                  },
          icon: const Icon(Icons.arrow_back),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: AutofillGroup(
                child: Form(
                  key: _form,
                  onChanged: () {
                    ref.read(loginProvider.notifier).clearError();
                    setState(() {});
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          _recover
                              ? 'Reset your password'
                              : _create
                              ? 'Create your account'
                              : hosted
                              ? 'Sign in to Saysoh'
                              : 'Welcome back',
                          style: theme.textTheme.headlineMedium,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (!hosted)
                        Text(
                          'Provider · ${providerLabel(context)}',
                          style: theme.textTheme.bodyLarge,
                        ),
                      if (ref.read(loginProvider.notifier).unbound)
                        const Text(
                          hosted
                              ? 'We can’t verify where this phone was linked before. To keep that link, check with whoever set it up before adding this phone.'
                              : 'This phone has an older link with no verified provider address. To keep using that link, contact your original provider before adding a new one.',
                        ),
                      if (ref.read(loginProvider.notifier).localOnly)
                        const Text(
                          hosted
                              ? 'You’re signed out on this phone. We couldn’t confirm your Saysoh session ended.'
                              : 'Signed out on this phone. Your provider couldn’t confirm ending the session. Check active sessions with your provider.',
                        ),
                      if (!hosted && operator != null)
                        Wrap(
                          children: [
                            TextButton(
                              key: const Key('login-provider'),
                              onPressed: busy ? null : () => _pick(operator),
                              child: const Text('Change provider'),
                            ),
                            if (webButton != null) webButton,
                          ],
                        ),
                      const SizedBox(height: 20),
                      if (_sent)
                        const SurfaceCard(
                          child: Text(
                            hosted
                                ? 'Check your email. If a link arrives, use it soon to set your password. Then come back to sign in. No email? Go back to sign in and choose Forgot password.'
                                : 'Check your email. If eligible, you’ll get a short-lived link to set your password. Then return here to sign in. If it doesn’t arrive, try Forgot password or contact your provider.',
                          ),
                        )
                      else if (_create && _checking)
                        const LinearProgressIndicator()
                      else if (_create && _unavailable)
                        TextButton(
                          onPressed:
                              () => setState(() {
                                _options();
                              }),
                          child: const Text(
                            hosted
                                ? 'Retry account setup'
                                : 'Retry provider check',
                          ),
                        )
                      else
                        SurfaceCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextFormField(
                                key: Key(
                                  _create
                                      ? 'ohpp.register.email'
                                      : 'login-email',
                                ),
                                controller: _email,
                                enabled: !busy,
                                keyboardType: TextInputType.emailAddress,
                                autocorrect: false,
                                enableSuggestions: false,
                                autofillHints: const [AutofillHints.email],
                                decoration: const InputDecoration(
                                  labelText: 'Email',
                                ),
                                validator:
                                    (value) =>
                                        ResolverAuth.validEmail(value!)
                                            ? null
                                            : 'Enter an email address.',
                                textInputAction: TextInputAction.next,
                              ),
                              const SizedBox(height: 16),
                              if (_mail)
                                const Text(
                                  hosted
                                      ? 'Use an email address you can open to set your password.'
                                      : 'Your provider will email a link so you can set your password.',
                                )
                              else
                                TextFormField(
                                  key: Key(
                                    _create
                                        ? 'ohpp.register.password'
                                        : 'login-password',
                                  ),
                                  controller: _password,
                                  enabled: !busy,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  autofillHints: [
                                    _create
                                        ? AutofillHints.newPassword
                                        : AutofillHints.password,
                                  ],
                                  obscureText: !_visible,
                                  decoration: InputDecoration(
                                    labelText: 'Password',
                                    suffixIcon: IconButton(
                                      key: Key(
                                        _create
                                            ? 'ohpp.register.password-toggle'
                                            : 'ohpp.login.password-toggle',
                                      ),
                                      tooltip:
                                          _visible
                                              ? 'Hide password'
                                              : 'Show password',
                                      onPressed:
                                          () => setState(
                                            () => _visible = !_visible,
                                          ),
                                      icon: Icon(
                                        _visible
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined,
                                      ),
                                    ),
                                  ),
                                  onFieldSubmitted: (_) => _submit(),
                                ),
                              if (state.error != null) ...[
                                const SizedBox(height: 16),
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    state.error!,
                                    key: Key(
                                      _create
                                          ? 'ohpp.register.error'
                                          : 'login-error',
                                    ),
                                    style: TextStyle(
                                      color: theme.colorScheme.error,
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 20),
                              ElevatedButton(
                                key: Key(
                                  _create
                                      ? 'ohpp.register.submit'
                                      : 'login-submit',
                                ),
                                onPressed: busy || _empty ? null : _submit,
                                child:
                                    busy
                                        ? SizedBox.square(
                                          dimension: 20,
                                          key: Key(
                                            _create
                                                ? 'ohpp.register.loading'
                                                : 'login-loading',
                                          ),
                                          child:
                                              const CircularProgressIndicator(
                                                strokeWidth: 2,
                                                semanticsLabel:
                                                    hosted
                                                        ? 'Contacting Saysoh'
                                                        : 'Contacting provider',
                                              ),
                                        )
                                        : Text(
                                          _recover
                                              ? 'Send reset link'
                                              : _create
                                              ? 'Create account'
                                              : 'Sign in',
                                        ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 8),
                      TextButton(
                        key: Key(
                          _create
                              ? 'ohpp.register.to-login'
                              : 'login-register-link',
                        ),
                        onPressed: busy ? null : _switch,
                        child: Text(
                          _create
                              ? 'Already have an account? Sign in'
                              : 'Create account',
                        ),
                      ),
                      if (!_create && _emailSetup)
                        TextButton(
                          key: const Key('login-recover'),
                          onPressed:
                              busy
                                  ? null
                                  : () => setState(() {
                                    _recover = !_recover;
                                    _sent = false;
                                    _password.clear();
                                  }),
                          child: Text(
                            _recover ? 'Back to sign in' : 'Forgot password?',
                          ),
                        ),
                      if (hosted && webButton != null) webButton,
                      const AboutProvider(showAddress: false),
                      if (!_create)
                        const ExpansionTile(
                          title: Text('Trouble signing in?'),
                          children: [
                            Padding(
                              padding: EdgeInsets.all(16),
                              child: Text(
                                hosted
                                    ? 'Lost your phone? Open Devices in Saysoh on the web to remove it. Never share your password.'
                                    : 'Check the provider address above. For a forgotten password or lost phone, contact your provider through its usual support channel. Never share your password.',
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
