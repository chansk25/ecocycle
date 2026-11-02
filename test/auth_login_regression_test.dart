import 'dart:async';

import 'package:ecocycle/src/app.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/auth/auth_widgets.dart';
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
        same(passwordState),
      );
      expect(
        tester.widget<EditableText>(_field('Password')).focusNode,
        same(passwordFocus),
      );
      expect(find.byTooltip('Hide password'), findsOneWidget);
      await tester.tap(_field('Email address'));
      await tester.enterText(_field('Email address'), 'correct@example.com');
      await tester.tap(_field('Password'));
      await tester.enterText(_field('Password'), 'CorrectPass9');
      expect(passwordFocus.hasFocus, isTrue);
      await tester.tap(find.byTooltip('Hide password'));
      await tester.pumpAndSettle();
      auth.signInError = null;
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
