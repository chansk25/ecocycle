// Preview production widgets with local fixtures; no network or database writes.
// Generated images live outside the repository as required by AGENTS.md.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/admin_reward_rule_card.dart';
import 'package:ecocycle/src/screens/admin/admin_rewards_page.dart';
import '../../test/support/reward_fixtures.dart';
import '../../test/support/voucher_fixtures.dart';

void main() {
  testWidgets('render reward rule cards for visual review', (tester) async {
    await tester.runAsync(() async {
      for (final family in ['Roboto', 'Ahem']) {
        final loader = FontLoader(family);
        for (final face in ['regular', 'medium', 'bold', 'black']) {
          loader.addFont(
            File(
              'C:/Users/user/flutter/bin/cache/artifacts/material_fonts/roboto-$face.ttf',
            ).readAsBytes().then(ByteData.sublistView),
          );
        }
        await loader.load();
      }
      await (FontLoader('MaterialIcons')..addFont(
            File(
              'C:/Users/user/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
            ).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    });
    const output =
        'F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-rule-centered-points-2026-11-18';
    for (final (name, theme, width, height, scale) in [
      ('rules-desktop-light', AppTheme.light, 1180.0, 760.0, 1.0),
      ('rules-desktop-dark', AppTheme.dark, 1180.0, 760.0, 1.0),
      ('rules-mobile-dark', AppTheme.dark, 390.0, 1030.0, 1.0),
      ('rules-narrow-large-text', AppTheme.light, 320.0, 1200.0, 1.4),
    ]) {
      final key = GlobalKey();
      tester.view.physicalSize = Size(width, height);
      tester.view.devicePixelRatio = 1;
      final items = [
        ('phone_charger', 20),
        ('computer_mouse', 20),
        ('usb_cable', 10),
        ('wired_earphones', 15),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: RepaintBoundary(
            key: key,
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Reward rules',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (width > 600)
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 48),
                            ),
                            onPressed: () {},
                            icon: const Icon(Icons.add),
                            label: const Text('New rule'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    for (final (index, item) in items.indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: AdminRewardRuleCard(
                          rule: RewardRule.fromMap({
                            ...ruleRow(),
                            'rule_id': 'preview-$index',
                            'rule_key': 'smart_bin_${item.$1}',
                            'item_category': item.$1,
                            'base_points': item.$2,
                            'max_points': item.$2,
                            'is_active': width > 600 || index != 1,
                          }),
                          onEdit: () {},
                          onDelete: () {},
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final screenshot = await boundary.toImage(pixelRatio: 1.5);
        final bytes = await screenshot.toByteData(
          format: ui.ImageByteFormat.png,
        );
        await Directory(output).create(recursive: true);
        await File(
          '$output/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        screenshot.dispose();
      });
      await tester.pumpWidget(const SizedBox());
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  testWidgets('render Edit status panel and three-dot Delete menu', (
    tester,
  ) async {
    const output =
        'F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-rule-centered-points-2026-11-18';
    for (final (name, theme, menu) in [
      ('rule-edit-light', AppTheme.light, false),
      ('rule-edit-dark', AppTheme.dark, false),
      ('rule-delete-menu', AppTheme.light, true),
    ]) {
      final store = MemoryRewardStore()
        ..ruleData = [
          RewardRule.fromMap({
            ...ruleRow(),
            'rule_key': 'smart_bin_usb_cable',
            'max_points': 10,
            'is_active': true,
          }),
        ];
      final key = GlobalKey();
      tester.view.physicalSize = const Size(1100, 1000);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            theme: theme,
            home: Scaffold(
              body: AdminRewardsPage(
                store: store,
                voucherStore: MemoryAdminOfferStore(store),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = find.byTooltip(menu ? 'More rule actions' : 'Edit rule');
      await tester.scrollUntilVisible(action.hitTestable(), 200);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final screenshot = await boundary.toImage(pixelRatio: 1.2);
        final bytes = await screenshot.toByteData(
          format: ui.ImageByteFormat.png,
        );
        await Directory(output).create(recursive: true);
        await File(
          '$output/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        screenshot.dispose();
      });
      await tester.pumpWidget(const SizedBox());
      await store.close();
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
