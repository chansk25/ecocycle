// Local-only browser reproduction of the production login UI.
// No Supabase initialization, network auth, or persisted credentials.
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ecocycle/src/app_routes.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/auth/login_screen.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/theme/appearance.dart';
import '../../test/support/fake_auth_service.dart';

class BrowserAuthFixture extends FakeAuthService {
  @override
  Future<UserProfile> signIn(String email, String password) async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    loginCount++;
    lastEmail = email;
    if (password != 'CorrectPass9') {
      throw const AuthException(
        'Invalid login credentials',
        code: 'invalid_credentials',
      );
    }
    return makeProfile(
      email.startsWith('customer') ? LoginRole.customer : LoginRole.admin,
    );
  }
}

void main() {
  final auth = BrowserAuthFixture();
  final appearance = AppearanceController(initialMode: ThemeMode.dark);
  runApp(
    AppearanceScope(
      controller: appearance,
      child: ListenableBuilder(
        listenable: appearance,
        builder: (_, _) => AuthScope(
          service: auth,
          child: MaterialApp(
            title: 'EcoCycle login QA (local fixture)',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: appearance.mode,
            home: const LoginScreen(email: 'staff@example.com'),
            routes: {
              for (final route in [AppRoutes.admin, AppRoutes.subsystem])
                route: (_) => Scaffold(
                  body: Center(
                    child: Text(
                      'QA sign-in succeeded after ${auth.loginCount} attempts',
                    ),
                  ),
                ),
            },
          ),
        ),
      ),
    ),
  );
}
