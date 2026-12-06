import '../models/screen_photo_check.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/inspection_pricing_data.dart';
import '../theme/app_icons.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';
import '../models/service_flow_data.dart';

class InspectionPricingSummary extends StatelessWidget {
  const InspectionPricingSummary({
    super.key,
    required this.price,
    required this.snapshot,
    required this.breakdown,
    required this.originalAnswers,
    required this.answers,
    this.adjustmentReason,
    this.batteryHealthPct,
  });
  final double price;
  final Map<String, dynamic> snapshot, breakdown, originalAnswers, answers;
  final String? adjustmentReason;
  final int? batteryHealthPct;

  @override
  Widget build(BuildContext context) {
    final legacy = snapshot['source'] == 'legacy_current_rules';
    final components = Map<String, dynamic>.from(
      breakdown['components'] as Map? ?? {},
    );
    final customerPercent = originalAnswers['battery_health_pct'];
    final compareBattery =
        customerPercent is int && customerPercent != batteryHealthPct;
    final changes = inspectionConditionLabels.entries.where((e) {
      if (!originalAnswers.containsKey(e.key)) return false;
      final a = originalAnswers[e.key], b = answers[e.key];
      return a is List && b is List ? !setEquals(a.toSet(), b.toSet()) : a != b;
    }).toList();
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Rule-based suggested price',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            formatRm(price),
            style: TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.w800,
              color: context.colors.green,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            legacy
                ? 'Earlier rules were not saved. This review uses the original reference price and current rules.'
                : 'Uses the reference price and pricing rules saved with the original estimate.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (adjustmentReason?.trim().isNotEmpty == true)
            InfoRow(
              label: 'Collector price adjustment',
              value: adjustmentReason!,
            ),
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: Material(
              type: MaterialType.transparency,
              child: ExpansionTile(
                title: const Text(
                  'Price explanation',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                children: [
                  InfoRow(
                    label: 'Reference value',
                    value: switch (snapshot['reference_price']) {
                      final num price => formatRm(price.toDouble()),
                      _ => 'RM —',
                    },
                  ),
                  for (final entry in components.entries)
                    if (entry.value is num && (entry.value as num) < .999)
                      InfoRow(
                        label:
                            inspectionConditionLabels[entry.key] ?? entry.key,
                        value: '× ${(entry.value as num).toStringAsFixed(3)}',
                      ),
                  if (components['issues'] is Map)
                    for (final entry in (components['issues'] as Map).entries)
                      InfoRow(
                        label: inspectionConditionName(entry.key),
                        value: '× ${(entry.value as num).toStringAsFixed(3)}',
                      ),
                  const Text(
                    'Each factor reduces the remaining value. Overlapping faults are counted once, and a minimum salvage value applies.',
                  ),
                ],
              ),
            ),
          ),
          if (originalAnswers.isNotEmpty) ...[
            const Divider(height: 24),
            Text(
              changes.isEmpty && !compareBattery
                  ? 'No condition changes from the customer answers.'
                  : 'Changes found during inspection',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (compareBattery)
              InfoRow(
                label: 'Battery health',
                value:
                    'Customer: $customerPercent%\nInspection: '
                    '${batteryHealthPct == null ? "Reading unavailable" : "$batteryHealthPct%"}',
              ),
            for (final change in changes)
              InfoRow(
                label: change.value,
                value:
                    'Customer: ${inspectionConditionName(originalAnswers[change.key])}\nInspection: ${inspectionConditionName(answers[change.key])}',
              ),
          ],
        ],
      ),
    );
  }
}

class InspectionPhotoSummary extends StatelessWidget {
  const InspectionPhotoSummary({super.key, required this.check});
  final Map<String, dynamic> check;
  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Row(
          children: [
            Icon(AppIcons.camera, size: 20),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'On-site photo check',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          photoCheckTitle(
            check['prediction'],
            check['model_version'],
            check['reason'],
          ),
        ),
        if (check['model_version'] != 'unavailable' &&
            check['consistency_status'] != 'inconclusive')
          InfoRow(
            label: 'Compared with inspection',
            value: switch (check['consistency_status']) {
              'consistent' => 'Matches the condition used for pricing',
              'possible_mismatch' =>
                'Possible difference from the condition used for pricing',
              'not_applicable' =>
                'Photo cannot confirm display or touch function',
              _ => 'No conclusive visual comparison',
            },
          ),
        if (check['declared_screen_condition'] != null &&
            check['confirmed_screen_condition'] != null &&
            check['declared_screen_condition'] !=
                check['confirmed_screen_condition']) ...[
          InfoRow(
            label: 'Questionnaire screen answer',
            value: inspectionConditionName(check['declared_screen_condition']),
          ),
        ],
        if (check['confirmed_screen_condition'] != null)
          InfoRow(
            label: 'Screen used for pricing',
            value: inspectionConditionName(check['confirmed_screen_condition']),
          ),
        if (check['resolution_note'] case final String note
            when note.isNotEmpty)
          InfoRow(label: 'Inspection note', value: note),
        if (check['reason'] case final String reason
            when reason.isNotEmpty && check['model_version'] != 'unavailable')
          Text(reason, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 10),
        Text(
          'Photo AI is advisory. Pricing uses the confirmed condition answers; it does not add another deduction.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
}
