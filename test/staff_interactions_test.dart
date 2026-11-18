import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/staff_interactions.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'staff row covers its edges and works with touch and keyboard in ${brightness.name}',
      (t) async {
        var opened = 0;
        await t.pumpWidget(
          MaterialApp(
            theme: brightness == Brightness.dark
                ? AppTheme.dark
                : AppTheme.light,
            home: StaffAppearance(
              child: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 280,
                    height: 64,
                    child: StaffActionSurface(
                      onTap: () => opened++,
                      child: const Center(child: Text('Buyback transfers')),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final surface = find.byType(StaffActionSurface);
        final bounds = t.getRect(surface);
        final ink = find.descendant(
          of: surface,
          matching: find.byType(InkWell),
        );
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(bounds.topRight + const Offset(-10, 10));
        await t.pumpAndSettle();
        expect(
          t.widget<InkWell>(ink).statesController!.value,
          contains(WidgetState.hovered),
        );
        expect(t.getRect(ink), bounds);
        await mouse.removePointer();
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pumpAndSettle();
        final material = t.widget<Material>(
          find.descendant(of: surface, matching: find.byType(Material)).first,
        );
        expect((material.shape! as RoundedRectangleBorder).side.width, 2);
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pumpAndSettle();
        expect(opened, 1);
        await t.tapAt(bounds.bottomLeft + const Offset(12, -9));
        await t.pumpAndSettle();
        expect(opened, 2);
        expect(t.getRect(surface), bounds);
      },
    );
  }

  testWidgets(
    'staff detail inherits reduced motion and customer routes use the original theme',
    (t) async {
      for (final staff in [true, false]) {
        late bool scoped;
        final trigger = Builder(
          builder: (context) => TextButton(
            onPressed: () {
              Navigator.of(context).push(
                StaffAppearance.route(
                  context,
                  builder: (context) {
                    scoped = StaffAppearance.active(context);
                    if (staff) {
                      expect(
                        Theme.of(
                          context,
                        ).expansionTileTheme.expansionAnimationStyle?.duration,
                        Duration.zero,
                      );
                    }
                    return const Scaffold(body: Text('Detail'));
                  },
                ),
              );
            },
            child: const Text('Open'),
          ),
        );
        await t.pumpWidget(
          MaterialApp(
            key: ValueKey(staff),
            theme: AppTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: Scaffold(
              body: staff ? StaffAppearance(child: trigger) : trigger,
            ),
          ),
        );
        await t.tap(find.text('Open'));
        await t.pumpAndSettle();
        expect(find.text('Detail'), findsOneWidget);
        expect(scoped, staff);
      }
    },
  );
}
