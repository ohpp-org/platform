import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/lifecycle/app_lifecycle_manager.dart';
import 'core/navigation/app_router.dart';
import 'core/navigation/deep_link_handler.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/brand.dart';
import 'features/apps/connection_dialog.dart';
import 'shared/providers/appearance_provider.dart';
import 'shared/providers/auth_provider.dart';

/// Install before Flutter mounts its View. The default route observer tries
/// to decode query parameters before application widgets receive the link.
class InvitationRoutes with WidgetsBindingObserver {
  InvitationRoutes() {
    WidgetsBinding.instance.addObserver(this);
  }

  String _initial = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
  void Function(String)? _receive;

  @override
  Future<bool> didPushRouteInformation(
    RouteInformation routeInformation,
  ) async {
    if (routeInformation.uri.scheme != 'ohpp') return false;
    final link = routeInformation.uri.toString();
    final receive = _receive;
    if (receive == null) {
      _initial = link;
    } else {
      receive(link);
    }
    return true;
  }

  void _attach(void Function(String) receive) {
    _receive = receive;
    receive(_initial);
    _initial = '';
  }

  void _dispose(bool owned) {
    _receive = null;
    if (owned) WidgetsBinding.instance.removeObserver(this);
  }
}

class OhppApp extends ConsumerStatefulWidget {
  const OhppApp({super.key, this.routes});
  final InvitationRoutes? routes;
  @override
  ConsumerState<OhppApp> createState() => _OhppAppState();
}

class _OhppAppState extends ConsumerState<OhppApp> {
  late final InvitationRoutes _routes;
  late final _links = DeepLinkHandler(
    isAuthenticated:
        () => ref.read(authProvider).state == AuthState.authenticated,
    onProcessChallenge: _open,
    onError: (_) => _linksError(),
  );
  bool _reviewing = false;

  @override
  void initState() {
    super.initState();
    _routes = widget.routes ?? InvitationRoutes();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _routes._attach(_links.handleDeepLink);
    });
  }

  @override
  void dispose() {
    _routes._dispose(widget.routes == null);
    super.dispose();
  }

  void _linksError() {
    final context =
        ref.read(routerProvider).routerDelegate.navigatorKey.currentContext;
    if (context != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Invalid invitation. Ask the service for a new link.'),
        ),
      );
    }
  }

  void _open(String challenge) {
    if (_reviewing) return;
    final account = ref.read(authProvider);
    final router = ref.read(routerProvider);
    // A warm invitation must never take over an existing review or send.
    if (router.canPop()) return;
    _reviewing = true;
    router.go(AppRoutes.apps);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted || !identical(account, ref.read(authProvider))) return;
        final context =
            router.routerDelegate.navigatorKey.currentState?.overlay?.context;
        if (!router.canPop() && context != null) {
          await reviewConnection(context, initialLink: challenge);
        }
      } finally {
        _reviewing = false;
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AuthData>(authProvider, (previous, next) {
      if (next.state == AuthState.authenticated) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(next, ref.read(authProvider))) {
            _links.processQueuedLink();
          }
        });
      } else if (next.state == AuthState.signingOut ||
          next.state == AuthState.unauthenticated) {
        _links.clear();
      }
    });
    final router = ref.watch(routerProvider);
    final appearance = ref.watch(appearanceProvider);

    return AppLifecycleManager(
      child: MaterialApp.router(
        title: productName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: appearance.themeMode,
        routerConfig: router,
      ),
    );
  }
}
