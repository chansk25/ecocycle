import 'package:flutter/material.dart';

import 'app_routes.dart';
import 'models/app_models.dart';
import 'screens/auth/auth_navigation.dart';
import 'screens/auth/session_gate.dart';
import 'screens/auth_screens.dart';
import 'services/auth_service.dart';
import 'theme/app_theme.dart';

class EcoCycleApp extends StatefulWidget {
  const EcoCycleApp({super.key, this.authService});

  final AuthService? authService;

  @override
  State<EcoCycleApp> createState() => _EcoCycleAppState();
}

class _EcoCycleAppState extends State<EcoCycleApp> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();

  AuthService get _auth => widget.authService ?? SupabaseAuthService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
    return AuthScope(
      service: _auth,
      child: MaterialApp(
        navigatorKey: _navigator,
        title: 'EcoCycle',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        initialRoute: AppRoutes.login,
        routes: {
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
    );
  }
}
