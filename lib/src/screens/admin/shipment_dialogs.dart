import 'package:flutter/material.dart';
import '../../models/marketplace_order.dart';
import '../../models/service_flow_data.dart';
import '../../services/marketplace_store.dart';
import '../../widgets/app_notice.dart';

class ShipmentDialog extends StatefulWidget {
  const ShipmentDialog({super.key, required this.order, required this.store});
  final MarketplaceOrder order;
  final MarketplaceStore store;
  @override
  State<ShipmentDialog> createState() => _ShipmentDialogState();
}

class _ShipmentDialogState extends State<ShipmentDialog> {
  late final courier = TextEditingController(text: widget.order.courierName);
  late final tracking = TextEditingController(text: widget.order.trackingNo);
  final reason = TextEditingController();
  bool busy = false, acknowledged = false;
  List<String> duplicates = [];
  String? error;
  bool get correction => widget.order.status == 'shipped';
  @override
  void dispose() {
    courier.dispose();
    tracking.dispose();
    reason.dispose();
    super.dispose();
  }

  void changed() {
    setState(() {
      error = null;
      duplicates = [];
      acknowledged = false;
    });
  }

  Future<void> save() async {
    if (busy) return;
    final company = courier.text.trim(), number = tracking.text.trim();
    if (company.length < 2 || company.length > 60) {
      setState(() => error = 'Choose a courier or enter its name.');
      return;
    }
    if (!RegExp(
      r'^[A-Za-z0-9][A-Za-z0-9-]{2,58}[A-Za-z0-9]$',
    ).hasMatch(number)) {
      setState(
        () => error =
            'Enter 4–60 letters, numbers or hyphens for the tracking number.',
      );
      return;
    }
    if (correction &&
        (reason.text.trim().length < 5 ||
            (company == widget.order.courierName &&
                number.toUpperCase() == widget.order.trackingNo))) {
      setState(
        () => error = 'Change the shipment details and explain the correction.',
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final matches = await widget.store.saveShipment(
        widget.order,
        company,
        number,
        reason: correction ? reason.text.trim() : null,
        checked: acknowledged ? duplicates : [],
      );
      if (!mounted) return;
      if (matches.isEmpty) {
        Navigator.pop(context, true);
        return;
      }
      setState(() {
        duplicates = matches;
        acknowledged = false;
      });
    } catch (e) {
      if (mounted) setState(() => error = marketplaceErrorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    title: Text(
      correction
          ? 'Correct shipment'
          : 'Ship ${orderRef(widget.order.orderId)}',
    ),
    cancelAction: TextButton(
      onPressed: busy ? null : () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (correction)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'Current shipment · ${widget.order.courierName ?? 'Unrecorded'} · ${widget.order.trackingNo ?? 'Unrecorded'}',
            ),
          ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final name in malaysianCouriers)
              ChoiceChip(
                label: Text(name),
                selected: name == courier.text,
                onSelected: busy
                    ? null
                    : (_) {
                        courier.text = name;
                        changed();
                      },
              ),
          ],
        ),
        const SizedBox(height: 14),
        TextField(
          key: const Key('courier-field'),
          controller: courier,
          enabled: !busy,
          onChanged: (_) => changed(),
          decoration: const InputDecoration(labelText: 'Courier'),
        ),
        const SizedBox(height: 14),
        TextField(
          key: const Key('tracking-field'),
          controller: tracking,
          enabled: !busy,
          onChanged: (_) => changed(),
          decoration: const InputDecoration(labelText: 'Tracking number'),
          textCapitalization: TextCapitalization.characters,
        ),
        if (correction) ...[
          const SizedBox(height: 14),
          TextField(
            key: const Key('correction-reason'),
            controller: reason,
            enabled: !busy,
            maxLength: 300,
            decoration: const InputDecoration(
              labelText: 'Reason for correction',
            ),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          correction
              ? 'Saving will notify the customer of the updated tracking details.'
              : 'Check these details against the parcel label before notifying the customer.',
        ),
        if (duplicates.isNotEmpty) ...[
          const Divider(height: 22),
          Text('Tracking also used on ${duplicates.map(orderRef).join(', ')}.'),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: acknowledged,
            onChanged: busy
                ? null
                : (v) => setState(() => acknowledged = v ?? false),
            title: const Text('I checked that these orders share this parcel.'),
          ),
        ],
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    ),
    actions: [
      FilledButton(
        key: const Key('confirm-ship'),
        onPressed: busy || (duplicates.isNotEmpty && !acknowledged)
            ? null
            : save,
        child: Text(
          busy
              ? 'Saving…'
              : correction
              ? 'Save correction'
              : 'Mark shipped',
        ),
      ),
    ],
  );
}

class DeliveryConfirmationDialog extends StatefulWidget {
  const DeliveryConfirmationDialog({super.key, required this.order});
  final MarketplaceOrder order;
  @override
  State<DeliveryConfirmationDialog> createState() =>
      _DeliveryConfirmationDialogState();
}

class _DeliveryConfirmationDialogState
    extends State<DeliveryConfirmationDialog> {
  DateTime when = DateTime.now();
  String? basis;
  Future<void> chooseTime() async {
    final now = malaysiaClock(DateTime.now());
    final date = await showDatePicker(
      context: context,
      initialDate: malaysiaClock(when),
      firstDate: malaysiaClock(
        widget.order.shippedAt ?? widget.order.createdAt,
      ),
      lastDate: now,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(malaysiaClock(when)),
    );
    if (time == null || !mounted) return;
    setState(
      () => when = DateTime.utc(
        date.year,
        date.month,
        date.day,
        time.hour - 8,
        time.minute,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final valid =
        !when.isAfter(DateTime.now()) &&
        !when.isBefore(widget.order.shippedAt ?? widget.order.createdAt);
    return EcoDialog(
      form: true,
      title: const Text('Confirm delivery'),
      cancelAction: TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${orderRef(widget.order.orderId)} · ${widget.order.courierName ?? 'Shipment'}',
          ),
          const SizedBox(height: 16),
          const Text('Actual delivery date and time'),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: chooseTime,
            icon: const Icon(Icons.event_outlined),
            label: Text(formatMalaysiaDayTime(when)),
          ),
          if (!valid)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Choose a time between shipment and now.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 14),
          const Text('How was delivery confirmed?'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final entry in const {
                'courier': 'Courier proof of delivery',
                'customer': 'Customer confirmed',
              }.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: basis == entry.key,
                  onSelected: (_) => setState(() => basis = entry.key),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Return deadline · ${formatMalaysiaDayTime(when.add(returnWindow))}',
          ),
        ],
      ),
      actions: [
        FilledButton(
          key: const Key('confirm-delivery'),
          onPressed: basis == null || !valid
              ? null
              : () => Navigator.pop(context, (when, basis!)),
          child: const Text('Confirm delivery'),
        ),
      ],
    );
  }
}
