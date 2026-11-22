import 'package:flutter/material.dart';

import '../models/smart_bin_disposal_data.dart';
import '../theme/app_icons.dart';
import '../theme/app_theme.dart';
import 'app_notice.dart';

class SmartBinAcceptedItems extends StatelessWidget {
  const SmartBinAcceptedItems({super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Accepted items',
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final category in DisposalItemCategory.values)
            Chip(
              avatar: Icon(
                smartBinItemIcon(category.code),
                size: 17,
                color: context.colors.green,
              ),
              label: Text(category.label, style: const TextStyle(fontSize: 12)),
              backgroundColor: context.colors.field,
              side: BorderSide(color: context.colors.lineSoft),
            ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        'Choose one item per QR. For a phone charger, use the wall adapter.',
        style: TextStyle(fontSize: 12, color: context.colors.muted),
      ),
    ],
  );
}

Future<void> showSmartBinAcceptedItems(BuildContext context) =>
    showEcoDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        constraints: const BoxConstraints.tightFor(width: 560),
        title: const Text('What can I dispose of?'),
        content: const SingleChildScrollView(child: SmartBinAcceptedItems()),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
