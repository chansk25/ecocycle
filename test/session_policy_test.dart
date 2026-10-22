import 'package:ecocycle/src/app.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/services/session_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service_test.dart' show AuthHttpFixture, email;
import 'support/fake_auth_service.dart';

class MemorySessionPrefs implements SessionPrefs {
  bool? rememberValue;
  DateTime? lastActiveValue;
  String? emailValue;

  @override
  Future<bool?> remember() async => rememberValue;

  @override
  Future<DateTime?> lastActive() async => lastActiveValue;

  @override
  Future<String?> rememberedEmail() async => emailValue;

  @override
  Future<void> startSession({
    required bool remember,
    required String email,
    required DateTime now,
  }) async {
    rememberValue = remember;
    lastActiveValue = now;
    emailValue = remember ? email : null;
  }

  @override
  Future<void> touch(DateTime now) async {
    if (rememberValue == false) return;
    rememberValue = true;
    lastActiveValue = now;
  }

  @override
  Future<void> endSession() async => lastActiveValue = null;
}

void main() {
  final now = DateTime(2026, 10, 22, 9);

  group('launch decision', () {
    test('a session saved before Remember me is kept', () {
      expect(
        launchDecision(remember: null, lastActive: null, now: now),
        LaunchDecision.keep,
      );
    });

    test('without Remember me the next launch signs out', () {
      expect(
        launchDecision(remember: false, lastActive: now, now: now),
        LaunchDecision.notRemembered,
      );
    });

    test('remembered sessions last 30 days from the last use', () {
      expect(
        launchDecision(
          remember: true,
          lastActive: now.subtract(const Duration(days: 29, hours: 23)),
          now: now,
        ),
        LaunchDecision.keep,
      );
      expect(
        launchDecision(
          remember: true,
          lastActive: now.subtract(const Duration(days: 30)),
          now: now,
        ),
        LaunchDecision.expired,
      );
    });
  });

  group('device storage', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('remembering saves the email; not remembering forgets it', () async {
      const prefs = SharedSessionPrefs();
      await prefs.startSession(remember: true, email: email, now: now);
      expect(await prefs.remember(), isTrue);
      expect(await prefs.rememberedEmail(), email);
      expect(await prefs.lastActive(), now);
      await prefs.startSession(remember: false, email: email, now: now);
      expect(await prefs.rememberedEmail(), isNull);
    });

    test('use moves the window; sign-out clears it', () async {
      const prefs = SharedSessionPrefs();
      await prefs.startSession(remember: true, email: email, now: now);
      final later = now.add(const Duration(days: 12));
      await prefs.touch(later);
      expect(await prefs.lastActive(), later);
      await prefs.endSession();
      expect(await prefs.lastActive(), isNull);
      expect(await prefs.rememberedEmail(), email);
    });

    test('a session that was not remembered is not extended', () async {
      const prefs = SharedSessionPrefs();
      await prefs.startSession(remember: false, email: email, now: now);
      await prefs.touch(now.add(const Duration(days: 1)));
      expect(await prefs.lastActive(), now);
    });
  });

  group('auth service', () {
    Future<(AuthHttpFixture, MemorySessionPrefs)> signedIn({
      required bool remember,
    }) async {
      final fixture = AuthHttpFixture();
      final prefs = MemorySessionPrefs();
      await SupabaseAuthService(
        fixture.client,
        sessionPrefs: prefs,
        clock: () => now,
      ).signIn(email, 'GoodPass9', rememberMe: remember);
      return (fixture, prefs);
    }

    test('Remember me is saved at sign-in', () async {
      final (fixture, prefs) = await signedIn(remember: true);
      addTearDown(fixture.client.dispose);
      expect(prefs.rememberValue, isTrue);
      expect(prefs.emailValue, email);
      expect(prefs.lastActiveValue, now);
    });

    test('next launch signs out a session that was not remembered', () async {
      final (fixture, prefs) = await signedIn(remember: false);
      addTearDown(fixture.client.dispose);
      final relaunched = SupabaseAuthService(
        fixture.client,
        sessionPrefs: prefs,
        clock: () => now.add(const Duration(minutes: 5)),
      );
      expect(await relaunched.currentProfile(), isNull);
      expect(fixture.client.auth.currentSession, isNull);
      expect(relaunched.sessionNotice, isNull);
    });

    test('a remembered device used within 30 days stays signed in', () async {
      final (fixture, prefs) = await signedIn(remember: true);
      addTearDown(fixture.client.dispose);
      final later = now.add(const Duration(days: 29));
      final relaunched = SupabaseAuthService(
        fixture.client,
        sessionPrefs: prefs,
        clock: () => later,
      );
      expect(await relaunched.currentProfile(), isNotNull);
      expect(prefs.lastActiveValue, later);
    });

    test('a remembered device unused for 30 days is signed out', () async {
      final (fixture, prefs) = await signedIn(remember: true);
      addTearDown(fixture.client.dispose);
      final relaunched = SupabaseAuthService(
        fixture.client,
        sessionPrefs: prefs,
        clock: () => now.add(const Duration(days: 31)),
      );
      expect(await relaunched.currentProfile(), isNull);
      expect(fixture.client.auth.currentSession, isNull);
      expect(relaunched.sessionNotice, rememberWindowExpiredMessage);
      expect(
        fixture.requests.where((r) => r.url.path.endsWith('/logout')),
        isNotEmpty,
      );
    });

    test('resuming after 30 days away signs out', () async {
      final (fixture, prefs) = await signedIn(remember: true);
      addTearDown(fixture.client.dispose);
      var clock = now;
      final auth = SupabaseAuthService(
        fixture.client,
        sessionPrefs: prefs,
        clock: () => clock,
      );
      expect(await auth.currentProfile(), isNotNull);
      clock = now.add(const Duration(days: 10));
      expect(await auth.recordAppActivity(), isFalse);
      expect(prefs.lastActiveValue, clock);
      clock = clock.add(const Duration(days: 30));
      expect(await auth.recordAppActivity(), isTrue);
      expect(fixture.client.auth.currentSession, isNull);
    });
  });

  group('login screen', () {
    testWidgets('Remember me is off by default and sent with sign-in', (
      tester,
    ) async {
      final auth = FakeAuthService();
      await tester.pumpWidget(EcoCycleApp(authService: auth));
      await tester.pumpAndSettle();
      final checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
      expect(checkbox.value, isFalse);
      await tester.tap(find.byKey(const Key('remember-me')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Unused for 30 days, it signs out'),
        findsOneWidget,
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email address'),
        email,
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'GoodPass9',
      );
      await tester.ensureVisible(find.text('Log in'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();
      expect(auth.lastRememberMe, isTrue);
    });

    testWidgets('a remembered email is filled in with Remember me ticked', (
      tester,
    ) async {
      final auth = FakeAuthService()..savedEmail = 'saved@example.com';
      await tester.pumpWidget(EcoCycleApp(authService: auth));
      await tester.pumpAndSettle();
      expect(find.text('saved@example.com'), findsOneWidget);
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
      // Filling the email is not typing, so nothing is flagged yet.
      expect(find.text('Enter your password.'), findsNothing);
    });

    testWidgets('the 30-day sign-out is explained on the login screen', (
      tester,
    ) async {
      final auth = FakeAuthService()
        ..sessionNotice = rememberWindowExpiredMessage;
      await tester.pumpWidget(EcoCycleApp(authService: auth));
      await tester.pumpAndSettle();
      expect(find.text(rememberWindowExpiredMessage), findsOneWidget);
    });

    testWidgets('coming back after the window returns to the login screen', (
      tester,
    ) async {
      final auth = FakeAuthService();
      auth.profile = auth.makeProfile();
      auth.expireOnActivity = true;
      await tester.pumpWidget(EcoCycleApp(authService: auth));
      await tester.pumpAndSettle();
      expect(find.text('Choose your service'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      // Frames are off while paused; coming back shows the result.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(auth.activityCount, 2);
      expect(find.text('Welcome back'), findsOneWidget);
      expect(find.text(rememberWindowExpiredMessage), findsOneWidget);
    });
  });
}
