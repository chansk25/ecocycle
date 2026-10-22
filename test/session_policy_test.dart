import 'package:ecocycle/src/app.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/services/session_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service_test.dart' show AuthHttpFixture, email;
import 'support/fake_auth_service.dart';

class MemorySessionPrefs implements SessionPrefs {
  DateTime? lastActiveValue;
  String? roleValue;
  String? emailValue;

  @override
  Future<DateTime?> lastActive() async => lastActiveValue;

  @override
  Future<String?> role() async => roleValue;

  @override
  Future<String?> rememberedEmail() async => emailValue;

  @override
  Future<void> startSession({
    required String email,
    required DateTime now,
  }) async {
    lastActiveValue = now;
    emailValue = email;
    roleValue = null;
  }

  @override
  Future<void> touch(DateTime now, {String? role}) async {
    lastActiveValue = now;
    if (role != null) roleValue = role;
  }

  @override
  Future<void> endSession() async {
    lastActiveValue = null;
    roleValue = null;
  }
}

void main() {
  final now = DateTime(2026, 10, 22, 9);

  group('idle window', () {
    test('admins get 7 days, everyone else 30', () {
      expect(sessionWindowFor('admin'), const Duration(days: 7));
      expect(sessionWindowFor('customer'), const Duration(days: 30));
      expect(sessionWindowFor('collector'), const Duration(days: 30));
      expect(sessionWindowFor(null), const Duration(days: 30));
    });

    test('a session expires only after its whole window without use', () {
      bool expired(Duration idle, Duration window) => sessionExpired(
        lastActive: now.subtract(idle),
        window: window,
        now: now,
      );
      expect(
        expired(const Duration(days: 29, hours: 23), customerSessionWindow),
        isFalse,
      );
      expect(expired(const Duration(days: 30), customerSessionWindow), isTrue);
      expect(
        expired(const Duration(days: 6, hours: 23), adminSessionWindow),
        isFalse,
      );
      expect(expired(const Duration(days: 7), adminSessionWindow), isTrue);
    });

    test('a session saved before this policy is kept', () {
      expect(
        sessionExpired(lastActive: null, window: adminSessionWindow, now: now),
        isFalse,
      );
    });

    test('the sign-out notice names the window', () {
      expect(sessionExpiredMessage(adminSessionWindow), contains('7 days'));
      expect(sessionExpiredMessage(customerSessionWindow), contains('30 days'));
    });
  });

  group('device storage', () {
    setUp(
      () => SharedPreferences.setMockInitialValues({
        'ecocycle.remember_me': false,
      }),
    );

    test('sign-in saves the email and starts the window', () async {
      const prefs = SharedSessionPrefs();
      await prefs.startSession(email: email, now: now);
      expect(await prefs.rememberedEmail(), email);
      expect(await prefs.lastActive(), now);
      final stored = await SharedPreferences.getInstance();
      expect(stored.containsKey('ecocycle.remember_me'), isFalse);
    });

    test(
      'use moves the window and saves the role; sign-out clears it',
      () async {
        const prefs = SharedSessionPrefs();
        await prefs.startSession(email: email, now: now);
        final later = now.add(const Duration(days: 5));
        await prefs.touch(later, role: 'admin');
        expect(await prefs.lastActive(), later);
        expect(await prefs.role(), 'admin');
        await prefs.endSession();
        expect(await prefs.lastActive(), isNull);
        expect(await prefs.role(), isNull);
        expect(await prefs.rememberedEmail(), email);
      },
    );
  });

  group('auth service', () {
    Future<(AuthHttpFixture, MemorySessionPrefs)> signedIn({
      String role = 'customer',
    }) async {
      final fixture = AuthHttpFixture()..role = role;
      final prefs = MemorySessionPrefs();
      await SupabaseAuthService(
        fixture.client,
        sessionPrefs: prefs,
        clock: () => now,
      ).signIn(email, 'GoodPass9');
      return (fixture, prefs);
    }

    SupabaseAuthService relaunch(
      AuthHttpFixture fixture,
      MemorySessionPrefs prefs,
      DateTime at,
    ) => SupabaseAuthService(
      fixture.client,
      sessionPrefs: prefs,
      clock: () => at,
    );

    test('sign-in saves the email, time and role', () async {
      final (fixture, prefs) = await signedIn();
      addTearDown(fixture.client.dispose);
      expect(prefs.emailValue, email);
      expect(prefs.lastActiveValue, now);
      expect(prefs.roleValue, 'customer');
    });

    test('a customer who keeps using the app stays signed in', () async {
      final (fixture, prefs) = await signedIn();
      addTearDown(fixture.client.dispose);
      final later = now.add(const Duration(days: 29));
      expect(await relaunch(fixture, prefs, later).currentProfile(), isNotNull);
      expect(prefs.lastActiveValue, later);
      final evenLater = later.add(const Duration(days: 29));
      expect(
        await relaunch(fixture, prefs, evenLater).currentProfile(),
        isNotNull,
      );
    });

    test('a customer away for 30 days is signed out', () async {
      final (fixture, prefs) = await signedIn();
      addTearDown(fixture.client.dispose);
      final auth = relaunch(fixture, prefs, now.add(const Duration(days: 31)));
      expect(await auth.currentProfile(), isNull);
      expect(fixture.client.auth.currentSession, isNull);
      expect(auth.sessionNotice, sessionExpiredMessage(customerSessionWindow));
      expect(
        fixture.requests.where((r) => r.url.path.endsWith('/logout')),
        isNotEmpty,
      );
    });

    test('an admin away for 7 days is signed out', () async {
      final (fixture, prefs) = await signedIn(role: 'admin');
      addTearDown(fixture.client.dispose);
      expect(prefs.roleValue, 'admin');
      final auth = relaunch(fixture, prefs, now.add(const Duration(days: 8)));
      expect(await auth.currentProfile(), isNull);
      expect(auth.sessionNotice, sessionExpiredMessage(adminSessionWindow));
    });

    test('an admin back within 7 days stays signed in', () async {
      final (fixture, prefs) = await signedIn(role: 'admin');
      addTearDown(fixture.client.dispose);
      final auth = relaunch(fixture, prefs, now.add(const Duration(days: 6)));
      expect(await auth.currentProfile(), isNotNull);
    });

    test('resuming after the window signs out', () async {
      final (fixture, prefs) = await signedIn();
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
    testWidgets('there is no Remember me box', (tester) async {
      await tester.pumpWidget(EcoCycleApp(authService: FakeAuthService()));
      await tester.pumpAndSettle();
      expect(find.byType(Checkbox), findsNothing);
      expect(find.textContaining('Remember me'), findsNothing);
    });

    testWidgets('the last email is filled in without flagging the password', (
      tester,
    ) async {
      final auth = FakeAuthService()..savedEmail = 'saved@example.com';
      await tester.pumpWidget(EcoCycleApp(authService: auth));
      await tester.pumpAndSettle();
      expect(find.text('saved@example.com'), findsOneWidget);
      // Filling the email is not typing, so nothing is flagged yet.
      expect(find.text('Enter your password.'), findsNothing);
    });

    testWidgets('the idle sign-out is explained on the login screen', (
      tester,
    ) async {
      final auth = FakeAuthService()
        ..sessionNotice = sessionExpiredMessage(customerSessionWindow);
      await tester.pumpWidget(EcoCycleApp(authService: auth));
      await tester.pumpAndSettle();
      expect(
        find.text(sessionExpiredMessage(customerSessionWindow)),
        findsOneWidget,
      );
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
      expect(
        find.text(sessionExpiredMessage(customerSessionWindow)),
        findsOneWidget,
      );
    });
  });
}
