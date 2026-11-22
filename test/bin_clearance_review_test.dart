import 'package:ecocycle/src/models/collector_schedule.dart';
import 'package:ecocycle/src/screens/shared/bin_clearance_page.dart';
import 'package:ecocycle/src/services/bin_clearance_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class ReviewClearanceStore extends Fake implements ClearanceStore {
  ReviewClearanceStore({required this.anytime});
  final bool anytime;
  String status = 'assigned';
  final actions = <String>[];
  @override
  Future<List<BinClearance>> list(String? bin) async => [
    BinClearance({
      'task_id': 'review-task',
      'bin_code': 'QA-REVIEW',
      'status': status,
      'revision': 1,
      'address': 'Test address, Segamat',
      'location_name': 'Review bin',
      'fill_level': 95,
      'work_date': scheduleDate(
        kualaLumpurToday().add(const Duration(days: 1)),
      ),
      'time_slot': '09:00-11:00',
      'collector_name': 'Test collector',
      'clearance_anytime': anytime,
    }),
  ];
  @override
  Future<void> advance(
    BinClearance task,
    String action, {
    String? photo,
  }) async {
    actions.add(action);
    status = 'en_route';
  }
}

void main() {
  for (final anytime in [false, true]) {
    testWidgets(
      'future clearance start respects server anytime flag $anytime',
      (t) async {
        final store = ReviewClearanceStore(anytime: anytime);
        await t.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: BinClearancePage(admin: false, store: store),
          ),
        );
        await t.pumpAndSettle();
        final button = find.widgetWithText(FilledButton, 'Start clearance');
        expect(button, findsOneWidget);
        expect(
          t.widget<FilledButton>(button).onPressed,
          anytime ? isNotNull : isNull,
        );
        if (anytime) {
          await t.ensureVisible(button);
          await t.pumpAndSettle();
          await t.tap(button);
          await t.pumpAndSettle();
          expect(store.actions, ['start']);
          expect(find.text('On the way'), findsOneWidget);
        } else {
          expect(store.actions, isEmpty);
        }
        expect(t.takeException(), isNull);
      },
    );
  }
}
