import 'dart:async';

import 'package:ecocycle/src/app.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/auth/auth_widgets.dart';
import 'package:ecocycle/src/screens/auth/login_screen.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_auth_service.dart';

class _DelayedAuth extends FakeAuthService {
  Completer<void>? pending;
  final remembered = Completer<String?>();

  @override
  Future<String?> rememberedEmail() => remembered.future;

  @override
  Future<UserProfile> signIn(String email, String password) async {
    if (pending != null) await pending!.future;
    return super.signIn(email, password);
  }
}

Finder _field(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is AuthField && w.label == label),
  matching: find.byType(EditableText),
);

void main() {
  for (final staff in [false, true]) {
    for (final visible in [false, true]) {
      testWidgets(
        'Keyboard input survives repeated failures: staff=$staff, visible=$visible',
        (tester) async {
          final auth = _DelayedAuth()
            ..pending = Completer<void>()
            ..signInError = const AuthException(
              'Invalid credentials',
              code: 'invalid_credentials',
            );
          auth.remembered.complete(null);
          await tester.pumpWidget(
            AuthScope(
              service: auth,
              child: MaterialApp(
                home: const LoginScreen(),
                routes: {
                  '/admin': (_) => const Scaffold(body: Text('Signed in')),
                  '/subsystem': (_) => const Scaffold(body: Text('Signed in')),
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
          if (staff) {
            await tester.tap(find.text('Staff'));
            await tester.pumpAndSettle();
          }
          await tester.enterText(_field('Email address'), 'tester@example.com');
          await tester.enterText(_field('Password'), 'WrongPass9');
          if (visible) {
            await tester.tap(find.byTooltip('Show password'));
            await tester.pumpAndSettle();
          }
          for (var attempt = 0; attempt < 2; attempt++) {
            final oldEditor = tester.state<EditableTextState>(
              _field('Password'),
            );
            final previousText = tester
                .widget<EditableText>(_field('Password'))
                .controller
                .text;
            await tester.ensureVisible(find.text('Log in'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Log in'));
            await tester.pump();
            expect(
              tester.widget<EditableText>(_field('Password')).readOnly,
              isTrue,
            );
            auth.pending!.complete();
            await tester.pumpAndSettle();
            final editor = tester.widget<EditableText>(_field('Password'));
            expect(
              tester.state<EditableTextState>(_field('Password')),
              isNot(same(oldEditor)),
            );
            expect(editor.readOnly, isFalse);
            expect(editor.obscureText, !visible);
            expect(editor.controller.text, previousText);
            await tester.tap(_field('Password'));
            await tester.pumpAndSettle();
            expect(editor.focusNode.hasFocus, isTrue);
            expect(tester.testTextInput.hasAnyClients, isTrue);
            // Send a platform editing update instead of replacing the controller.
            tester.testTextInput.enterText('CorrectPass${attempt + 1}');
            await tester.pump();
            expect(editor.controller.text, 'CorrectPass${attempt + 1}');
            auth.pending = Completer<void>();
          }
          auth.signInError = null;
          auth.profile = auth.makeProfile(
            staff ? LoginRole.admin : LoginRole.customer,
          );
          auth.pending!.complete();
          await tester.ensureVisible(find.text('Log in'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Log in'));
          await tester.pumpAndSettle();
          expect(auth.loginCount, 3);
          expect(auth.lastPassword, 'CorrectPass2');
          expect(find.text('Signed in'), findsOneWidget);
        },
      );
    }
  }
  testWidgets('Show/Hide keeps password focus and selection', (tester) async {
    await tester.pumpWidget(EcoCycleApp(authService: FakeAuthService()));
    await tester.pumpAndSettle();
    final password = _field('Password');
    await tester.enterText(password, 'WrongPass9');
    final editor = tester.widget<EditableText>(password);
    editor.controller.selection = const TextSelection(
      baseOffset: 2,
      extentOffset: 6,
    );
    for (final tooltip in ['Show password', 'Hide password']) {
      await tester.tap(find.byTooltip(tooltip));
      await tester.pumpAndSettle();
      expect(editor.focusNode.hasFocus, isTrue);
      expect(
        editor.controller.selection,
        const TextSelection(baseOffset: 2, extentOffset: 6),
      );
    }
  });

  testWidgets(
    'Visible password remains editable after delayed incorrect login and retry',
    (tester) async {
      final auth = _DelayedAuth()
        ..pending = Completer<void>()
        ..signInError = const AuthException(
          'Invalid login credentials',
          code: 'invalid_credentials',
        );
      auth.remembered.complete(null);
      await tester.pumpWidget(EcoCycleApp(authService: auth));
      await tester.pumpAndSettle();
      await tester.enterText(_field('Email address'), 'wrong@example.com');
      await tester.enterText(_field('Password'), 'WrongPass9');
      await tester.tap(find.byTooltip('Show password'));
      await tester.pumpAndSettle();
      final passwordState = tester.state<EditableTextState>(_field('Password'));
      final passwordFocus = tester
          .widget<EditableText>(_field('Password'))
          .focusNode;
      await tester.tap(find.text('Log in'));
      await tester.pump();
      expect(find.text('Please wait...'), findsOneWidget);
      auth.pending!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Please wait...'), findsNothing);
      expect(
        tester.state<EditableTextState>(_field('Password')),
        isNot(same(passwordState)),
      );
      expect(
        tester.widget<EditableText>(_field('Password')).focusNode,
        same(passwordFocus),
      );
      expect(find.byTooltip('Hide password'), findsOneWidget);
      await tester.tap(_field('Email address'));
      await tester.enterText(_field('Email address'), 'correct@example.com');
      await tester.tap(_field('Password'));
      await tester.pumpAndSettle();
      expect(passwordFocus.hasFocus, isTrue);
      expect(tester.testTextInput.hasAnyClients, isTrue);
      tester.testTextInput.enterText('CorrectPass9');
      await tester.pump();
      expect(
        tester.widget<EditableText>(_field('Password')).controller.text,
        'CorrectPass9',
      );
      await tester.tap(find.byTooltip('Hide password'));
      await tester.pumpAndSettle();
      auth.signInError = null;
      // With the error notice showing, the button sits below the test viewport.
      await tester.ensureVisible(find.text('Log in'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();
      expect(auth.loginCount, 2);
      expect(auth.lastEmail, 'correct@example.com');
      expect(auth.lastPassword, 'CorrectPass9');
      expect(find.text('Choose your service'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Remembered email arriving during password entry does not rebuild the form',
    (tester) async {
      final auth = _DelayedAuth();
      await tester.pumpWidget(EcoCycleApp(authService: auth));
      await tester.pumpAndSettle();
      await tester.enterText(_field('Password'), 'KeepTyping9');
      await tester.tap(find.byTooltip('Show password'));
      await tester.pumpAndSettle();
      final editor = tester.state<EditableTextState>(_field('Password'));
      auth.remembered.complete('saved@example.com');
      await tester.pumpAndSettle();
      expect(tester.state<EditableTextState>(_field('Password')), same(editor));
      expect(find.byTooltip('Hide password'), findsOneWidget);
      expect(
        tester.widget<EditableText>(_field('Password')).controller.text,
        'KeepTyping9',
      );
      expect(
        tester.widget<EditableText>(_field('Password')).focusNode.hasFocus,
        isTrue,
      );
      expect(find.text('Enter your password.'), findsNothing);
    },
  );
}
