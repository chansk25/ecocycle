import 'package:flutter/material.dart';

import 'app_routes.dart';
import 'models/app_models.dart';
import 'screens/auth/auth_navigation.dart';
import 'screens/auth/session_gate.dart';
import 'screens/auth_screens.dart';
import 'services/auth_service.dart';
import 'theme/app_theme.dart';

class EcoCycleApp extends StatelessWidget {
  const EcoCycleApp({super.key, this.authService});

  final AuthService? authService;

  @override
  Widget build(BuildContext context) {
    return AuthScope(
      service: authService ?? SupabaseAuthService.instance,
      child: MaterialApp(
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
