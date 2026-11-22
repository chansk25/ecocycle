import 'package:ecocycle/src/app.dart';
import 'package:ecocycle/src/app_routes.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/auth/auth_navigation.dart';
import 'package:ecocycle/src/screens/auth/auth_validators.dart';
import 'package:ecocycle/src/screens/auth/auth_widgets.dart';
import 'package:ecocycle/src/screens/auth/password_recovery_screens.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_auth_service.dart';

Finder field(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) => widget is AuthField && widget.label == label,
  ),
  matching: find.byType(TextFormField),
);

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      160,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> start(WidgetTester tester, FakeAuthService auth) async {
  await tester.pumpWidget(EcoCycleApp(authService: auth));
  await tester.pumpAndSettle();
}

void main() {
  WidgetController.hitTestWarningShouldBeFatal = true;
  test('Form validators cover email, legacy login and new password policy', () {
    expect(AuthValidators.email('wrong'), isNotNull);
    expect(AuthValidators.email(' user@example.com '), isNull);
    expect(AuthValidators.loginPassword('short'), isNull);
    expect(AuthValidators.newPassword('abcdefgh'), isNotNull);
    expect(AuthValidators.newPassword('12345678'), isNotNull);
    expect(AuthValidators.newPassword('GoodPass9'), isNull);
    expect(AuthValidators.phone('abc1234'), isNotNull);
    expect(AuthValidators.phone(''), isNull);
    expect(AuthValidators.code('123456'), isNull);
    expect(AuthValidators.code('000123'), isNull);
    for (final value in [
      null,
      '',
      '123',
      '1234567',
      '12345678',
      '12a456',
      ' 123456',
      '123456 ',
      '１２３４５６',
      '12345\n',
    ]) {
      expect(AuthValidators.code(value), isNotNull, reason: '$value');
    }
  });

  testWidgets('Login validates before sending any credentials', (tester) async {
    final auth = FakeAuthService();
    await start(tester, auth);
    expect(find.text('Welcome back'), findsOneWidget);
    await tapVisible(tester, find.text('Log in'));
    expect(find.text('Enter your email address.'), findsOneWidget);
    expect(find.text('Enter your password.'), findsOneWidget);
    expect(auth.loginCount, 0);
  });

  for (final purpose in VerificationPurpose.values) {
    testWidgets(
      '$purpose OTP accepts only six numeric digits in the editor and validator',
      (tester) async {
        final auth = FakeAuthService()
          ..verifyError = const AuthException('expired', code: 'otp_expired');
        await tester.pumpWidget(
          AuthScope(
            service: auth,
            child: MaterialApp(
              theme: AppTheme.light,
              home: OtpVerificationScreen(
                email: 'customer@example.com',
                purpose: purpose,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final code = field('Verification code');
        await tester.enterText(code, 'ab01234567');
        expect(tester.widget<TextFormField>(code).controller!.text, '012345');
        // Programmatic/autofill values must also fail validation, not only typing.
        for (final invalid in ['12345', '1234567', '12345678', '12345a']) {
          tester.widget<TextFormField>(code).controller!.text = invalid;
          await tapVisible(tester, find.text('Verify code'));
          expect(auth.verificationCount, 0);
        }
        await tester.enterText(code, '012345');
        await tapVisible(tester, find.text('Verify code'));
        expect(auth.verificationCount, 1);
        expect(auth.lastCode, '012345');
        expect(auth.lastPurpose, purpose);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('Customer login normalizes email and opens subsystem selection', (
    tester,
  ) async {
    final auth = FakeAuthService();
    await start(tester, auth);
    await tester.enterText(field('Email address'), ' CUSTOMER@EXAMPLE.COM ');
    await tester.enterText(field('Password'), 'GoodPass9');
    await tapVisible(tester, find.text('Log in'));
    expect(auth.lastEmail, 'customer@example.com');
    expect(find.text('Choose your service'), findsOneWidget);
    expect(find.text('Valuable E-Waste'), findsOneWidget);
    expect(find.text('Smart Bin Reward'), findsOneWidget);
  });

  testWidgets('Customer cannot use the staff entry', (tester) async {
    final auth = FakeAuthService();
    await start(tester, auth);
    await tapVisible(tester, find.text('Staff'));
    await tester.enterText(field('Email address'), 'customer@example.com');
    await tester.enterText(field('Password'), 'GoodPass9');
    await tapVisible(tester, find.text('Log in'));
    expect(auth.signOutCount, 1);
    expect(auth.profile, isNull);
    expect(
      find.text('This is a customer account. Select Customer to sign in.'),
      findsOneWidget,
    );
  });

  testWidgets('Switching login mode preserves entered details', (tester) async {
    await start(tester, FakeAuthService());
    await tester.enterText(field('Email address'), 'customer@example.com');
    await tester.enterText(field('Password'), 'GoodPass9');
    await tapVisible(tester, find.text('Staff'));
    expect(
      find.text('Admin and collector accounts are issued by EcoCycle.'),
      findsOneWidget,
    );
    expect(find.text('Create account'), findsNothing);
    await tapVisible(tester, find.text('Customer'));
    expect(find.text('Create account'), findsOneWidget);
    expect(
      tester.widget<TextFormField>(field('Email address')).controller!.text,
      'customer@example.com',
    );
    expect(
      tester.widget<TextFormField>(field('Password')).controller!.text,
      'GoodPass9',
    );
  });

  testWidgets('Login animations respect reduced motion', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: EcoCycleApp(authService: FakeAuthService()),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<AnimatedPositioned>(find.byType(AnimatedPositioned))
          .duration,
      Duration.zero,
    );
    await tapVisible(tester, find.text('Staff'));
    expect(find.byType(AnimatedSize), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Unconfirmed login offers resend and email verification', (
    tester,
  ) async {
    final auth = FakeAuthService()
      ..signInError = const AuthException(
        'unconfirmed',
        code: 'email_not_confirmed',
      );
    await start(tester, auth);
    await tester.enterText(field('Email address'), 'customer@example.com');
    await tester.enterText(field('Password'), 'GoodPass9');
    await tapVisible(tester, find.text('Log in'));
    await tapVisible(tester, find.text('Verify email address'));
    expect(auth.registrationResendCount, 1);
    expect(find.text('Verify your email'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Registration rejects mismatch and then opens verification', (
    tester,
  ) async {
    final auth = FakeAuthService();
    await start(tester, auth);
    await tapVisible(tester, find.text('Create account'));
    await tester.enterText(field('Full name'), 'Chan Soon Kit');
    await tester.enterText(field('Email address'), 'customer@example.com');
    await tester.enterText(field('Password'), 'GoodPass9');
    await tester.enterText(field('Confirm password'), 'Mismatch9');
    await tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Create account'),
    );
    expect(auth.registrationCount, 0);
    expect(find.text('Passwords do not match.'), findsOneWidget);
    await tester.enterText(field('Confirm password'), 'GoodPass9');
    await tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Create account'),
    );
    // The privacy notice must be accepted before an account is created.
    expect(auth.registrationCount, 0);
    expect(
      find.text('Agree to the privacy notice to create an account.'),
      findsOneWidget,
    );
    await tapVisible(tester, find.byKey(const Key('register-privacy')));
    await tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Create account'),
    );
    expect(auth.registrationCount, 1);
    expect(find.text('Verify your email'), findsOneWidget);
    await tester.enterText(field('Verification code'), '123456');
    await tapVisible(tester, find.text('Verify code'));
    expect(auth.lastPurpose, VerificationPurpose.registration);
    expect(find.text('Choose your service'), findsOneWidget);
  });

  testWidgets(
    'Recovery verifies OTP before changing password and returning to login',
    (tester) async {
      final auth = FakeAuthService();
      await start(tester, auth);
      await tapVisible(tester, find.text('Forgot password?'));
      await tester.enterText(field('Email address'), 'customer@example.com');
      await tapVisible(tester, find.text('Send verification code'));
      expect(auth.recoverySendCount, 1);
      expect(find.text('Check your inbox'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining('Resend code in'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      final resend = tester.widget<TextButton>(
        find.ancestor(
          of: find.textContaining('Resend code in'),
          matching: find.byType(TextButton),
        ),
      );
      expect(resend.onPressed, isNull);
      await tester.enterText(field('Verification code'), '12');
      await tapVisible(tester, find.text('Verify code'));
      expect(auth.verificationCount, 0);
      await tester.enterText(field('Verification code'), '123456');
      await tapVisible(tester, find.text('Verify code'));
      expect(auth.lastPurpose, VerificationPurpose.passwordRecovery);
      expect(find.text('Set a new password'), findsOneWidget);
      await tester.enterText(field('New password'), 'UpdatedPass9');
      await tester.enterText(field('Confirm new password'), 'UpdatedPass9');
      await tapVisible(tester, find.text('Update password'));
      expect(auth.passwordUpdateCount, 1);
      expect(find.text('Password updated'), findsOneWidget);
      expect(auth.profile, isNull);
      await tapVisible(tester, find.text('Back to login'));
      expect(find.text('Welcome back'), findsOneWidget);
      expect(find.text('Log in with your new password.'), findsOneWidget);
    },
  );

  testWidgets(
    'Invalid OTP stays on verification and does not change a password',
    (tester) async {
      final auth = FakeAuthService()
        ..verifyError = const AuthException('expired', code: 'otp_expired');
      await tester.pumpWidget(
        AuthScope(
          service: auth,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const OtpVerificationScreen(
              email: 'customer@example.com',
              purpose: VerificationPurpose.passwordRecovery,
            ),
          ),
        ),
      );
      await tester.enterText(field('Verification code'), '123456');
      await tapVisible(tester, find.text('Verify code'));
      expect(
        find.text(
          'This code is invalid or has expired. Please request a new code.',
        ),
        findsOneWidget,
      );
      expect(auth.passwordUpdateCount, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Anonymous access to admin route shows login', (tester) async {
    final auth = FakeAuthService();
    await start(tester, auth);
    Navigator.of(
      tester.element(find.text('Welcome back')),
    ).pushNamed(AppRoutes.admin);
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsWidgets);
    expect(find.text('Dashboard'), findsNothing);
  });

  testWidgets('Existing customer session is restored and logout clears it', (
    tester,
  ) async {
    final auth = FakeAuthService();
    auth.profile = auth.makeProfile();
    await start(tester, auth);
    expect(find.text('Choose your service'), findsOneWidget);
    await tapVisible(tester, find.text('Log out'));
    expect(auth.profile, isNotNull);
    expect(auth.signOutCount, 0);
    await tapVisible(tester, find.text('Confirm logout'));
    expect(auth.profile, isNull);
    expect(find.text('Welcome back'), findsOneWidget);
  });

  testWidgets('Wrong role cannot open admin route', (tester) async {
    final auth = FakeAuthService();
    auth.profile = auth.makeProfile(LoginRole.customer);
    await start(tester, auth);
    Navigator.of(
      tester.element(find.text('Choose your service')),
    ).pushNamed(AppRoutes.admin);
    await tester.pumpAndSettle();
    expect(
      find.text('This page is not available for your account.'),
      findsOneWidget,
    );
    expect(find.text('Dashboard'), findsNothing);
  });

  testWidgets(
    'Forced login after recovery does not restore an earlier session',
    (tester) async {
      final auth = FakeAuthService();
      auth.profile = auth.makeProfile();
      await start(tester, auth);
      Navigator.of(
        tester.element(find.text('Choose your service')),
      ).pushNamedAndRemoveUntil(
        AppRoutes.login,
        (_) => false,
        arguments: const LoginArguments(message: 'Password updated.'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Welcome back'), findsOneWidget);
      expect(find.text('Password updated.'), findsOneWidget);
    },
  );

  testWidgets('Small screen with large text has no layout exceptions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: EcoCycleApp(authService: FakeAuthService()),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tapVisible(tester, find.text('Create account'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Service choice remains readable on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = FakeAuthService();
    auth.profile = auth.makeProfile();
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: EcoCycleApp(authService: auth),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Valuable E-Waste'), findsOneWidget);
    expect(find.text('Smart Bin Reward'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
