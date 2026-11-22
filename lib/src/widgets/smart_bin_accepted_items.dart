import 'dart:async';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../services/smart_bin_disposal_store.dart';
import 'app_notice.dart';
import 'app_loading_indicator.dart';

// Display labels only. The server supplies the currently accepted item keys.
const _itemDisplay = {
  'usb_cable': ('USB cables', Icons.usb),
  'phone_charger': ('Phone chargers', Icons.power_outlined),
  'wired_earphones': ('Wired earphones', Icons.headphones_outlined),
  'computer_mouse': ('Computer mice', Icons.mouse_outlined),
};

class SmartBinAcceptedItems extends StatelessWidget {
  const SmartBinAcceptedItems({super.key, required this.items});
  final List<String> items;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Accepted items',
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 10),
      if (items.isEmpty)
        const Text('No items are currently available for disposal.')
      else
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in items)
              Chip(
                avatar: Icon(
                  _itemDisplay[item]?.$2 ?? Icons.devices_other,
                  size: 17,
                  color: context.colors.green,
                ),
                label: Text(
                  _itemDisplay[item]?.$1 ?? item.replaceAll('_', ' '),
                  style: const TextStyle(fontSize: 12),
                ),
                backgroundColor: context.colors.field,
                side: BorderSide(color: context.colors.lineSoft),
              ),
          ],
        ),
      if (items.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(
          'Available at all Smart Bins.',
          style: TextStyle(fontSize: 12, color: context.colors.muted),
        ),
      ],
    ],
  );
}

Future<void> showSmartBinAcceptedItems(
  BuildContext context, {
  required SmartBinDisposalStore store,
}) => showEcoDialog<void>(
  context: context,
  builder: (_) => _AcceptedItemsDialog(store: store),
);

class _AcceptedItemsDialog extends StatefulWidget {
  const _AcceptedItemsDialog({required this.store});
  final SmartBinDisposalStore store;
  @override
  State<_AcceptedItemsDialog> createState() => _AcceptedItemsDialogState();
}

class _AcceptedItemsDialogState extends State<_AcceptedItemsDialog>
    with WidgetsBindingObserver {
  late final String? owner;
  late final StreamSubscription<String?> auth;
  Timer? poll;
  List<String>? items;
  String? error;
  bool loading = false, foreground = true;
  int epoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    owner = widget.store.userId;
    auth = widget.store.accountChanges.listen((id) {
      if (mounted && id != owner) Navigator.of(context).pop();
    });
    load();
    poll = Timer.periodic(const Duration(seconds: 10), (_) {
      if (foreground) unawaited(load());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) unawaited(load());
  }

  Future<void> load() async {
    if (loading || !mounted) return;
    if (owner == null || widget.store.userId != owner) {
      setState(() => error = 'Sign in to view accepted items.');
      return;
    }
    final request = ++epoch;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await widget.store.acceptedItems().timeout(
        const Duration(seconds: 15),
      );
      if (!mounted || epoch != request || widget.store.userId != owner) return;
      setState(() => items = result);
    } catch (_) {
      if (!mounted || epoch != request || widget.store.userId != owner) return;
      setState(() {
        items = null;
        error = 'Accepted items could not be loaded. Please try again.';
      });
    } finally {
      if (mounted && epoch == request) setState(() => loading = false);
    }
  }

  @override
  void dispose() {
    epoch++;
    poll?.cancel();
    auth.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    constraints: const BoxConstraints.tightFor(width: 560),
    title: Row(
      children: [
        const Expanded(child: Text('What can I dispose of?')),
        IconButton(
          tooltip: 'Refresh accepted items',
          onPressed: loading ? null : load,
          icon: loading
              ? const AppLoadingIndicator(size: 20)
              : const Icon(Icons.refresh),
        ),
      ],
    ),
    content: SingleChildScrollView(
      child: error != null
          ? Text(error!)
          : items == null
          ? const Center(child: AppLoadingIndicator())
          : SmartBinAcceptedItems(items: items!),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Close'),
      ),
    ],
  );
}
