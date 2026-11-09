import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'app_notice.dart';

/// Shared collection scope from the Smart Bin report, section 2.1.5.
/// Informational guidance; this does not configure hardware or AI validation.
const smartBinAcceptedItems = [
  ('USB cables', Icons.usb),
  ('Phone chargers', Icons.power_outlined),
  ('Wired earphones', Icons.headphones_outlined),
  ('Computer mice', Icons.mouse_outlined),
];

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
          for (final (label, icon) in smartBinAcceptedItems)
            Chip(
              avatar: Icon(icon, size: 17, color: context.colors.green),
              label: Text(label, style: const TextStyle(fontSize: 12)),
              backgroundColor: context.colors.field,
              side: BorderSide(color: context.colors.lineSoft),
            ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        'Smart Bin collection is limited to these small electronic accessories.',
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
