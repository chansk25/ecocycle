import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/services.dart';
import '../models/marketplace_order.dart';
import '../models/service_flow_data.dart';
import '../services/marketplace_store.dart';
import '../theme/app_theme.dart';
import 'app_notice.dart';

class ReturnParcelDetails extends StatelessWidget {
  const ReturnParcelDetails({
    super.key,
    required this.request,
    required this.store,
    this.onChanged,
  });
  final ReturnRequest request;
  final MarketplaceStore Function() store;
  // Only the customer's order provides this callback.
  final VoidCallback? onChanged;
  Future<void> showProof(BuildContext context) async {
    try {
      final url = await store().returnProofUrl(request.shippingProofPath!);
      if (!context.mounted) return;
      await showEcoDialog<void>(
        context: context,
        builder: (_) => EcoDialog(
          title: const Text('Postage receipt'),
          content: Image.network(
            url,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) =>
                const Text('Could not load this image. Reopen to try again.'),
          ),
        ),
      );
    } catch (e) {
      if (context.mounted) AppNotice.show(context, marketplaceErrorMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = request;
    if (r.isCancel || !{'approved', 'refunded'}.contains(r.status)) {
      return const SizedBox.shrink();
    }
    final heading = TextStyle(
      color: context.colors.ink,
      fontSize: 15,
      fontWeight: FontWeight.w800,
    );
    final note = TextStyle(
      color: context.colors.muted,
      fontSize: 13,
      height: 1.4,
    );
    final showInstructions = r.returnAddress != null && r.receivedAt == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 28),
        if (showInstructions) ...[
          Text('Return instructions', style: heading),
          const SizedBox(height: 8),
          SelectableText(r.returnAddress!),
          if (r.shipBy != null && r.returnSentAt == null) ...[
            const SizedBox(height: 10),
            Text(
              'Post by ${formatMalaysiaDayTime(r.shipBy!)}',
              style: TextStyle(
                color: context.colors.ink,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          if (r.returnSentAt == null) ...[
            const SizedBox(height: 4),
            Text(
              'Pack all devices and accessories securely. Keep the postage receipt.',
              style: note,
            ),
          ],
          if (r.adminNote != null && onChanged != null) ...[
            const SizedBox(height: 6),
            Text(r.adminNote!),
          ],
        ],
        if (r.returnSentAt != null) ...[
          if (showInstructions) const SizedBox(height: 18),
          Row(
            children: [
              Icon(
                Icons.local_shipping_outlined,
                size: 20,
                color: context.colors.blue,
              ),
              const SizedBox(width: 8),
              Text('Return parcel', style: heading),
            ],
          ),
          const SizedBox(height: 10),
          Material(
            color: context.colors.blueSoft,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 3,
              ),
              title: Text(r.returnCourier ?? 'Courier'),
              subtitle: SelectableText(r.returnTracking ?? ''),
              trailing: IconButton(
                tooltip: 'Copy return tracking',
                icon: const Icon(Icons.copy_outlined),
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: r.returnTracking ?? ''),
                  );
                  if (context.mounted) {
                    AppNotice.show(context, 'Return tracking number copied.');
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Posted · ${formatMalaysiaDayTime(r.returnSentAt!)}',
            style: note,
          ),
          if (r.shippingProofPath != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => showProof(context),
                icon: const Icon(Icons.photo_outlined),
                label: const Text('View postage receipt'),
              ),
            ),
        ],
        if (r.receivedAt != null) ...[
          const SizedBox(height: 6),
          Text(
            'Received by EcoCycle · ${formatMalaysiaDayTime(r.receivedAt!)}',
          ),
        ],
        if (r.inspectedAt != null) ...[
          const SizedBox(height: 6),
          Text(
            '${r.inspectionPassed == true ? 'Inspection passed' : 'Inspection needs follow-up'} · ${formatMalaysiaDayTime(r.inspectedAt!)}',
          ),
          if (r.inspectionNote != null) ...[
            const SizedBox(height: 2),
            Text(r.inspectionNote!, style: note),
          ],
        ],
        if (onChanged != null &&
            r.status == 'approved' &&
            r.receivedAt == null) ...[
          if (r.needsInstructions)
            Text(
              r.postingExpired
                  ? 'The posting deadline passed. Contact EcoCycle for renewed instructions.'
                  : 'EcoCycle will provide the return address here.',
            ),
          if (r.returnAddress != null && !r.postingExpired)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: OutlinedButton.icon(
                key: const Key('add-return-tracking'),
                onPressed: () async {
                  final saved = await showEcoDialog<bool>(
                    context: context,
                    builder: (_) =>
                        ReturnShipmentDialog(request: r, store: store()),
                  );
                  if (saved == true && context.mounted) onChanged!();
                },
                icon: const Icon(Icons.local_shipping_outlined),
                label: Text(
                  r.returnSentAt == null
                      ? 'Add return tracking'
                      : 'Edit return tracking',
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class ReturnShipmentDialog extends StatefulWidget {
  const ReturnShipmentDialog({
    super.key,
    required this.request,
    required this.store,
  });
  final ReturnRequest request;
  final MarketplaceStore store;
  @override
  State<ReturnShipmentDialog> createState() => _ReturnShipmentDialogState();
}

class _ReturnShipmentDialogState extends State<ReturnShipmentDialog> {
  late final courier = TextEditingController(
    text: widget.request.returnCourier,
  );
  late final tracking = TextEditingController(
    text: widget.request.returnTracking,
  );
  Uint8List? proof;
  String? uploaded, error;
  bool busy = false;
  @override
  void dispose() {
    courier.dispose();
    tracking.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (mounted) {
        setState(() {
          proof = bytes;
          uploaded = null;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = marketplaceErrorMessage(e));
    }
  }

  Future<void> save() async {
    final company = courier.text.trim(), number = tracking.text.trim();
    if (company.length < 2 ||
        company.length > 60 ||
        !RegExp(
          r'^[a-zA-Z0-9][a-zA-Z0-9-]{2,58}[a-zA-Z0-9]$',
        ).hasMatch(number)) {
      setState(
        () => error =
            'Enter a courier and a tracking number of 4–60 letters, digits or hyphens.',
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (proof != null) {
        uploaded ??= await widget.store.uploadReturnProof(
          widget.request.returnId,
          proof!,
        );
      }
      await widget.store.submitReturnShipment(
        widget.request,
        company,
        number,
        uploaded,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => error = marketplaceErrorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    scrollable: true,
    title: const Text('Return tracking'),
    cancelAction: TextButton(
      onPressed: busy ? null : () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Use the details on your return postage receipt.'),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final name in malaysianCouriers)
              ChoiceChip(
                label: Text(name),
                selected: courier.text == name,
                onSelected: busy
                    ? null
                    : (_) => setState(() => courier.text = name),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('return-courier'),
          controller: courier,
          enabled: !busy,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Return courier'),
        ),
        const SizedBox(height: 14),
        TextField(
          key: const Key('return-number'),
          controller: tracking,
          enabled: !busy,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(
            labelText: 'Return tracking number',
          ),
        ),
        const SizedBox(height: 12),
        if (proof != null)
          Image.memory(
            proof!,
            height: 90,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Text('Check the selected photo.'),
          ),
        OutlinedButton.icon(
          onPressed: busy ? null : pick,
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: Text(
            proof != null || widget.request.shippingProofPath != null
                ? 'Replace postage receipt'
                : 'Attach receipt (optional)',
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(error!, style: TextStyle(color: context.colors.red)),
          ),
      ],
    ),
    actions: [
      FilledButton(
        key: const Key('submit-return-shipment'),
        onPressed: busy ? null : save,
        child: Text(busy ? 'Saving…' : 'Save return tracking'),
      ),
    ],
  );
}
