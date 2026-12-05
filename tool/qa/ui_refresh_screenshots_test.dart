// Screenshots of the refreshed home and login pages. Production widgets with
// isolated fixtures; no network access. Output goes to the external artifact
// folder (see AGENTS.md).
//
//   flutter test tool/qa/ui_refresh_screenshots_test.dart
//   ECOCYCLE_UI_REFRESH_SET=before flutter test tool/qa/ui_refresh_screenshots_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ecocycle/src/data/marketplace_demo_data.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/auth/login_screen.dart';
import 'package:ecocycle/src/screens/auth/password_recovery_screens.dart';
import 'package:ecocycle/src/screens/auth/register_screen.dart';
import 'package:ecocycle/src/screens/auth/subsystem_selection_screen.dart';
import 'package:ecocycle/src/screens/customer/customer_shell.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/theme/appearance.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test/marketplace_page_test.dart' as market;
import '../../test/support/fake_auth_service.dart';
import 'preview_support.dart';
import 'screenshot_fixtures.dart';

final _boundary = GlobalKey();

/// Reproduce a particular phone: logical width and the system font scale.
final _phoneWidth =
    double.tryParse(Platform.environment['ECOCYCLE_UI_WIDTH'] ?? '') ?? 390;
final _textScale =
    double.tryParse(Platform.environment['ECOCYCLE_UI_SCALE'] ?? '') ?? 1;
final _out = Directory(
  previewDirectory(
    'ui-refresh-2026-11-30/'
    '${Platform.environment['ECOCYCLE_UI_REFRESH_SET'] ?? 'after'}',
  ),
);

Future<void> _mount(
  WidgetTester t,
  Widget page,
  ThemeMode mode, {
  required Size size,
  FakeAuthService? auth,
}) async {
  await t.pumpWidget(const SizedBox.shrink());
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  final appearance = AppearanceController(initialMode: mode);
  addTearDown(appearance.dispose);
  await t.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: AuthScope(
        service: auth ?? FakeAuthService(),
        child: AppearanceScope(
          controller: appearance,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(_textScale)),
              child: child!,
            ),
            theme: mode == ThemeMode.dark ? AppTheme.dark : AppTheme.light,
            home: page,
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  // Asset images decode on a real event loop, which widget tests do not run.
  await t.runAsync(() async {
    final context = t.element(find.byType(MaterialApp));
    for (final asset in const [
      'assets/brand/ecocycle-mint.jpg',
      'assets/marketplace/phone_graphite.png',
      'assets/marketplace/phone_blue.png',
    ]) {
      await precacheImage(AssetImage(asset), context);
    }
    for (final width in const [44, 52]) {
      await precacheImage(
        ResizeImage(
          const AssetImage('assets/brand/ecocycle-mint.jpg'),
          width: width,
        ),
        context,
      );
    }
  });
  await t.pumpAndSettle();
}

Future<void> _snap(WidgetTester t, String name) async {
  await t.pumpAndSettle();
  expect(t.takeException(), isNull, reason: name);
  final boundary =
      _boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
  noteCrampedSpots(boundary, _out.path, name);
  await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await _out.create(recursive: true);
    await File(
      '${_out.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

/// Tests draw shadows as flat blocks by default; screenshots need the real
/// blurred ones. The flag must be restored before the test body returns.
void _case(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      debugDisableShadows = false;
      try {
        await body(t);
      } finally {
        debugDisableShadows = true;
      }
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadPreviewFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final phone = Size(_phoneWidth, 844);
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    _case('home ${mode.name}', (t) async {
      addTearDown(t.view.reset);
      final auth = FakeAuthService();
      auth.profile = auth.makeProfile();
      await _mount(
        t,
        CustomerShell(
          subsystem: Subsystem.homeCollection,
          accountStore: ShotAccountStore(),
          marketplaceStore: market.FakeMarketplaceStore(
            listings: MarketplaceDemoData.products,
          ),
          notificationStore: ShotNotificationStore([]),
        ),
        mode,
        size: phone,
        auth: auth,
      );
      await _snap(t, 'home-${mode.name}');
      await t.drag(find.byType(Scrollable).first, const Offset(0, -420));
      await _snap(t, 'home-${mode.name}-scrolled');
    });

    _case('service choice ${mode.name}', (t) async {
      addTearDown(t.view.reset);
      final auth = FakeAuthService();
      auth.profile = auth.makeProfile();
      await _mount(
        t,
        const SubsystemSelectionScreen(),
        mode,
        size: phone,
        auth: auth,
      );
      await _snap(t, 'service-${mode.name}');
    });

    _case('login ${mode.name}', (t) async {
      addTearDown(t.view.reset);
      await _mount(t, const LoginScreen(), mode, size: phone);
      await _snap(t, 'login-${mode.name}');
      await t.tap(find.text('Staff'));
      await _snap(t, 'login-${mode.name}-staff');
    });
  }

  _case('register and password recovery', (t) async {
    addTearDown(t.view.reset);
    await _mount(t, const RegisterScreen(), ThemeMode.light, size: phone);
    await captureScreenfuls(t, 'register-light', (name) => _snap(t, name));
    await _mount(
      t,
      const ForgotPasswordScreen(email: 'customer@example.com'),
      ThemeMode.light,
      size: phone,
    );
    await _snap(t, 'forgot-light');
    await _mount(
      t,
      const OtpVerificationScreen(
        email: 'customer@example.com',
        purpose: VerificationPurpose.passwordRecovery,
      ),
      ThemeMode.light,
      size: phone,
    );
    await _snap(t, 'otp-light');
  });

  _case('login desktop', (t) async {
    addTearDown(t.view.reset);
    await _mount(
      t,
      const LoginScreen(),
      ThemeMode.light,
      size: const Size(1440, 900),
    );
    await _snap(t, 'login-desktop-light');
  });
}
