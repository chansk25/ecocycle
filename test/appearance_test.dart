import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/theme/appearance.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return ((x > y ? x : y) + .05) / ((x > y ? y : x) + .05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('white labels remain readable on brand backgrounds', () {
    for (final background in [
      AppColors.green,
      AppColors.greenDeep,
      AppColors.green2,
      AppColors.blue,
    ]) {
      expect(contrast(Colors.white, background), greaterThanOrEqualTo(4.5));
    }
  });

  for (final p in [AppPalette.light, AppPalette.dark]) {
    test(
      'semantic text is readable on ${p == AppPalette.dark ? 'dark' : 'light'} surfaces',
      () {
        for (final bg in [p.bg, p.bgTop, p.panel, p.field]) {
          for (final fg in [
            p.ink,
            p.muted,
            p.green,
            p.blue,
            p.red,
            p.amber,
            p.purple,
          ]) {
            expect(
              contrast(fg, bg),
              greaterThanOrEqualTo(4.5),
              reason: '$fg on $bg',
            );
          }
        }
        for (final pair in [
          (p.greenDeep, p.greenSoft),
          (p.blue, p.blueSoft),
          (p.red, p.redSoft),
          (p.amber, p.amberSoft),
        ]) {
          expect(contrast(pair.$1, pair.$2), greaterThanOrEqualTo(4.5));
        }
      },
    );
  }

  test(
    'theme selection persists and rapid writes keep the latest choice',
    () async {
      final c = AppearanceController();
      final a = c.select(ThemeMode.dark);
      final b = c.select(ThemeMode.light);
      final d = c.select(ThemeMode.dark);
      await Future.wait([a, b, d]);
      final restored = AppearanceController();
      await restored.load();
      expect(restored.mode, ThemeMode.dark);
      await restored.select(ThemeMode.system);
      expect(
        (await SharedPreferences.getInstance()).getString(
          AppearanceController.preferenceKey,
        ),
        'system',
      );
      c.dispose();
      restored.dispose();
    },
  );

  test('invalid stored setting falls back to system', () async {
    SharedPreferences.setMockInitialValues({
      AppearanceController.preferenceKey: 'invalid',
    });
    final c = AppearanceController();
    await c.load();
    expect(c.mode, ThemeMode.system);
    c.dispose();
  });

  testWidgets('toggle and profile setting share state without clearing input', (
    tester,
  ) async {
    final c = AppearanceController(initialMode: ThemeMode.light);
    final text = TextEditingController();
    await tester.pumpWidget(
      AppearanceScope(
        controller: c,
        child: ListenableBuilder(
          listenable: c,
          builder: (context, _) => MaterialApp(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: c.mode,
            home: Scaffold(
              body: Column(
                children: [
                  const ThemeToggleButton(),
                  const AppearanceSettings(),
                  TextField(controller: text),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Keep this booking address');
    await tester.tap(find.byKey(const Key('theme-toggle')));
    await tester.pumpAndSettle();
    expect(c.mode, ThemeMode.dark);
    expect(
      Theme.of(tester.element(find.byType(TextField))).brightness,
      Brightness.dark,
    );
    expect(text.text, 'Keep this booking address');
    await tester.tap(find.byKey(const ValueKey('appearance-light')));
    await tester.pumpAndSettle();
    expect(c.mode, ThemeMode.light);
    expect(text.text, 'Keep this booking address');
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    text.dispose();
  });

  for (final mode in [Brightness.light, Brightness.dark]) {
    testWidgets('rapid messages share one dismissible notice in $mode', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late BuildContext page;
      await tester.pumpWidget(
        MaterialApp(
          theme: mode == Brightness.dark ? AppTheme.dark : AppTheme.light,
          home: Builder(
            builder: (context) {
              page = context;
              return const Scaffold(body: Text('Original page'));
            },
          ),
        ),
      );
      AppNotice.show(page, 'First message');
      AppNotice.show(page, 'Latest message', kind: NoticeKind.success);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-notice')), findsOneWidget);
      expect(find.text('First message'), findsNothing);
      expect(find.text('Latest message'), findsOneWidget);
      await tester.tap(find.byKey(const Key('notice-dismiss')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-notice')), findsNothing);
      expect(find.text('Original page'), findsOneWidget);
      AppNotice.show(page, 'Dismiss with Escape');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('reduce motion removes dialog transition and action runs once', (
    tester,
  ) async {
    late BuildContext page;
    int actions = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );
    AppNotice.show(
      page,
      'Ready',
      actionLabel: 'View cart',
      onAction: () => actions++,
    );
    await tester.pumpAndSettle();
    final route = ModalRoute.of(
      tester.element(find.byKey(const Key('app-notice'))),
    );
    expect(route!.transitionDuration, Duration.zero);
    await tester.tap(find.text('View cart'));
    await tester.pumpAndSettle();
    expect(actions, 1);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('long error is scrollable at large text size on a short phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.8)),
          child: child!,
        ),
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );
    AppNotice.show(
      page,
      List.filled(
        8,
        'The connection is unavailable. Your entered details are kept.',
      ).join(' '),
      kind: NoticeKind.error,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('notice-dismiss')));
    await tester.tap(find.byKey(const Key('notice-dismiss')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets(
    'System follows device brightness while explicit light remains light',
    (tester) async {
      final c = AppearanceController();
      addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
      );
      await tester.pumpWidget(
        AppearanceScope(
          controller: c,
          child: ListenableBuilder(
            listenable: c,
            builder: (context, _) => MaterialApp(
              theme: AppTheme.light,
              darkTheme: AppTheme.dark,
              themeMode: c.mode,
              home: const Scaffold(body: AppearanceSettings()),
            ),
          ),
        ),
      );
      tester.binding.platformDispatcher.platformBrightnessTestValue =
          Brightness.dark;
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(AppearanceSettings))).brightness,
        Brightness.dark,
      );
      await tester.tap(find.byKey(const ValueKey('appearance-light')));
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(AppearanceSettings))).brightness,
        Brightness.light,
      );
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
}
