import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_routes.dart';
import 'models/app_models.dart';
import 'screens/auth/auth_navigation.dart';
import 'screens/auth/session_gate.dart';
import 'screens/auth/collector_activation_page.dart';
import 'screens/auth_screens.dart';
import 'services/auth_service.dart';
import 'theme/app_theme.dart';
import 'theme/appearance.dart';

class EcoCycleApp extends StatefulWidget {
  const EcoCycleApp({super.key, this.authService, this.appearance});

  final AuthService? authService;
  final AppearanceController? appearance;

  @override
  State<EcoCycleApp> createState() => _EcoCycleAppState();
}

class _EcoCycleAppState extends State<EcoCycleApp> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  final _pageVisits = RouteObserver<PageRoute<dynamic>>();
  late final _appearance = widget.appearance ?? AppearanceController();
  StreamSubscription<Uri>? _activationLinks;
  bool _activationOpen = false;

  AuthService get _auth => widget.authService ?? SupabaseAuthService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.appearance == null) _appearance.load();
    if (!kIsWeb && widget.authService == null) {
      final links = AppLinks();
      _activationLinks = links.uriLinkStream.listen(
        _openActivation,
        onError: (Object _) {},
      );
      links.getInitialLink().then((uri) {
        if (uri != null) _openActivation(uri);
      }, onError: (Object _) {});
    }
  }

  void _openActivation(Uri uri) {
    if (uri.scheme != 'ecocycle' ||
        uri.host != 'activate-collector' ||
        _activationOpen ||
        !mounted) {
      return;
    }
    _activationOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await _navigator.currentState?.pushNamed('/activate-collector');
      _activationOpen = false;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _activationLinks?.cancel();
    if (widget.appearance == null) _appearance.dispose();
    super.dispose();
  }

  /// Each time the app is opened or left counts as use. A device left unused
  /// past its idle window (session_policy.dart) is signed out when it returns.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        state != AppLifecycleState.paused) {
      return;
    }
    _auth.recordAppActivity().then((signedOut) {
      if (!signedOut || !mounted) return;
      _navigator.currentState?.pushNamedAndRemoveUntil(
        AppRoutes.login,
        (_) => false,
        arguments: LoginArguments(message: _auth.sessionNotice),
      );
    }, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    return AppearanceScope(
      controller: _appearance,
      child: ListenableBuilder(
        listenable: _appearance,
        builder: (context, _) => AuthScope(
          service: _auth,
          child: MaterialApp(
            navigatorKey: _navigator,
            navigatorObservers: [_pageVisits],
            title: 'EcoCycle',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: _appearance.mode,
            themeAnimationDuration: AppMotion.of(context, AppMotion.medium),
            builder: (context, child) {
              final dark = Theme.of(context).brightness == Brightness.dark;
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  statusBarIconBrightness: dark
                      ? Brightness.light
                      : Brightness.dark,
                  statusBarBrightness: dark
                      ? Brightness.dark
                      : Brightness.light,
                  systemNavigationBarColor: context.colors.panel,
                  systemNavigationBarIconBrightness: dark
                      ? Brightness.light
                      : Brightness.dark,
                ),
                child: child!,
              );
            },
            initialRoute: AppRoutes.login,
            routes: {
              '/activate-collector': (_) => const CollectorActivationPage(),
              AppRoutes.login: (context) {
                final args = ModalRoute.of(context)?.settings.arguments;
                return args is LoginArguments
                    ? LoginScreen(email: args.email, message: args.message)
                    : const SessionGate();
              },
              AppRoutes.register: (_) => const RegisterScreen(),
              AppRoutes.forgotPassword: (context) => ForgotPasswordScreen(
                email: ModalRoute.of(context)?.settings.arguments as String?,
              ),
              AppRoutes.subsystem: (_) =>
                  const SessionGate(requiredRole: LoginRole.customer),
              AppRoutes.collector: (_) =>
                  const SessionGate(requiredRole: LoginRole.collector),
              AppRoutes.admin: (_) =>
                  const SessionGate(requiredRole: LoginRole.admin),
            },
          ),
        ),
      ),
    );
  }
}
