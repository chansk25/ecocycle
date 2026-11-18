import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/buyback_payment.dart';
import '../../models/service_flow_data.dart';
import '../../services/buyback_payment_store.dart';
import '../../services/buyback_receipt_pdf.dart';
import '../../services/document_store.dart';
import '../../services/error_messages.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/app_widgets.dart';

class BuybackPaymentPage extends StatefulWidget {
  const BuybackPaymentPage({
    super.key,
    required this.bookingId,
    this.admin = false,
    this.readOnly = false,
    this.store,
    this.documents,
  });
  final String bookingId;
  final bool admin, readOnly;
  final BuybackPaymentStore? store;
  final DocumentStore? documents;
  @override
  State<BuybackPaymentPage> createState() => _BuybackPaymentPageState();
}

class _BuybackPaymentPageState extends State<BuybackPaymentPage> {
  late final store =
      widget.store ?? SupabaseBuybackPaymentStore(Supabase.instance.client);
  late Future<List<BuybackPayment>> rows = store.load(
    bookingId: widget.bookingId,
  );
  bool busy = false;
  void refresh() => setState(() {
    rows = store.load(bookingId: widget.bookingId);
  });
  Future<void> run(Future<void> Function() action, String message) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
      if (mounted) {
        refresh();
        AppNotice.show(context, message);
      }
    } catch (e) {
      if (mounted) {
        AppNotice.show(
          context,
          friendlyErrorMessage(e),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> note({required String title, required String action}) async {
    final value = await showEcoDialog<String>(
      context: context,
      builder: (_) => _PaymentNoteDialog(title: title),
    );
    if (value == null || !mounted) return;
    await run(
      () => switch (action) {
        'failure' => store.noteFailure(widget.bookingId, value),
        'resolve' => store.resolve(widget.bookingId, value),
        _ => store.respond(widget.bookingId, 'issue', note: value),
      },
      action == 'issue'
          ? 'Payment issue sent to EcoCycle.'
          : 'Payment record updated.',
    );
  }

  Future<void> record(BuybackPayment p) async {
    final saved = await showEcoDialog<bool>(
      context: context,
      builder: (_) => RecordBuybackTransferDialog(payment: p, store: store),
    );
    if (saved == true && mounted) {
      refresh();
      AppNotice.show(
        context,
        'Transfer recorded. The customer receipt is ready.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Buyback payment'),
      actions: [
        IconButton(
          tooltip: 'Refresh payment',
          onPressed: busy ? null : refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<List<BuybackPayment>>(
      future: rows,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(friendlyErrorMessage(snapshot.error!)),
            ),
          );
        }
        if (snapshot.data!.isEmpty) {
          return const Center(child: Text('This payment is unavailable.'));
        }
        final p = snapshot.data!.first;
        return AppPage(
          maxWidth: 650,
          children: [
            Text(
              p.text('device_name'),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(bookingRef(p.bookingId)),
            const SizedBox(height: 20),
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.amountLabel,
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: context.colors.green,
                    ),
                  ),
                  const SizedBox(height: 12),
                  StatusBadge(
                    p.statusLabel,
                    color: p.paid ? context.colors.green : context.colors.amber,
                  ),
                  const SizedBox(height: 12),
                  InfoRow(
                    stacked: true,
                    label: 'Collection',
                    value: p.text('collection_status') == 'completed'
                        ? 'Collection completed'
                        : p.text('collection_status'),
                  ),
                  InfoRow(
                    stacked: true,
                    label: 'Payment method',
                    value: p.methodLabel,
                  ),
                  if (!p.paid)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'Collection progress and payment progress are tracked separately. A completed pickup does not mean a transfer has been sent.',
                      ),
                    ),
                  if (p.paid)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'Payment recorded by EcoCycle. This is not independent bank confirmation.',
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (widget.admin && p.status == 'pending' && !p.cash) ...[
              FilledButton.icon(
                onPressed: busy ? null : () => record(p),
                icon: const Icon(Icons.account_balance_outlined),
                label: const Text('Record successful transfer'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: busy
                    ? null
                    : () => note(
                        title: 'Record failed transfer attempt',
                        action: 'failure',
                      ),
                icon: const Icon(Icons.error_outline),
                label: const Text('Record failed attempt'),
              ),
              const SizedBox(height: 16),
            ],
            if (widget.admin && p.text('proof_path').isNotEmpty) ...[
              OutlinedButton.icon(
                onPressed: busy
                    ? null
                    : () => run(() async {
                        final url = await store.proofUrl(p.text('proof_path'));
                        if (!await launchUrl(
                          Uri.parse(url),
                          mode: LaunchMode.externalApplication,
                        )) {
                          throw StateError('Could not open proof.');
                        }
                      }, 'Transfer proof opened.'),
                icon: const Icon(Icons.image_outlined),
                label: const Text('View transfer proof'),
              ),
              const SizedBox(height: 16),
            ],
            if (p.receipt case final receipt?) ...[
              SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Buyback payout receipt',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    for (final line in buybackReceiptLines(receipt))
                      InfoRow(stacked: true, label: line.$1, value: line.$2),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: busy
                    ? null
                    : () => run(() async {
                        final bytes = await buildBuybackReceiptPdf(receipt);
                        await (widget.documents ??
                                SupabaseDocumentStore(Supabase.instance.client))
                            .saveAndOpen(
                              'receipts/${receipt['receipt_number']}.pdf',
                              bytes,
                              'application/pdf',
                            );
                      }, 'Receipt PDF prepared.'),
                icon: const Icon(Icons.download_outlined),
                label: const Text('Download payout receipt'),
              ),
              const SizedBox(height: 16),
            ],
            if (!widget.admin && !widget.readOnly && p.paid && !p.received) ...[
              OutlinedButton.icon(
                onPressed: busy
                    ? null
                    : () async {
                        final yes = await showEcoDialog<bool>(
                          context: context,
                          builder: (c) => EcoDialog(
                            title: const Text('Confirm money received?'),
                            content: const Text(
                              'Confirm only after checking your bank account or receiving the cash. This records your acknowledgement.',
                            ),
                            actions: [
                              FilledButton(
                                onPressed: () => Navigator.pop(c, true),
                                child: const Text('I have received the money'),
                              ),
                            ],
                          ),
                        );
                        if (yes == true && mounted) {
                          await run(
                            () => store.respond(p.bookingId, 'received'),
                            'Thank you. Receipt of payment confirmed.',
                          );
                        }
                      },
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Confirm received'),
              ),
              const SizedBox(height: 12),
            ],
            if (p.text('issue_status') != 'none') ...[
              SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.issueOpen
                          ? 'Payment issue · Open'
                          : 'Payment issue · Resolved',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    Text(p.text('issue_note')),
                    if (p.text('resolution_note').isNotEmpty) ...[
                      const SizedBox(height: 12),
                      InfoRow(
                        stacked: true,
                        label: 'EcoCycle response',
                        value: p.text('resolution_note'),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (!widget.admin &&
                !widget.readOnly &&
                ['pending', 'paid'].contains(p.status) &&
                !p.issueOpen)
              OutlinedButton.icon(
                onPressed: busy
                    ? null
                    : () =>
                          note(title: 'Report payment issue', action: 'issue'),
                icon: const Icon(Icons.help_outline),
                label: const Text('Report payment issue'),
              ),
            if (widget.admin && p.issueOpen)
              FilledButton.icon(
                onPressed: busy
                    ? null
                    : () => note(
                        title: 'Resolve payment issue',
                        action: 'resolve',
                      ),
                icon: const Icon(Icons.task_alt),
                label: const Text('Record resolution'),
              ),
            if (widget.admin && p.events.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text(
                'Payment history',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              for (final event in p.events)
                InfoRow(
                  stacked: true,
                  label: '${event['action']}'.replaceAll('_', ' '),
                  value: '${event['note'] ?? ''}\n${event['at'] ?? ''}'.trim(),
                ),
            ],
          ],
        );
      },
    ),
  );
}

class RecordBuybackTransferDialog extends StatefulWidget {
  const RecordBuybackTransferDialog({
    super.key,
    required this.payment,
    required this.store,
    this.pickProof,
  });
  final BuybackPayment payment;
  final BuybackPaymentStore store;
  final Future<Uint8List?> Function()? pickProof;
  @override
  State<RecordBuybackTransferDialog> createState() =>
      _RecordBuybackTransferDialogState();
}

class _RecordBuybackTransferDialogState
    extends State<RecordBuybackTransferDialog> {
  final reference = TextEditingController();
  DateTime when = DateTime.now();
  Uint8List? proof;
  String? path, error;
  bool busy = false, confirmed = false;
  @override
  void dispose() {
    reference.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    try {
      if (widget.pickProof != null) {
        final bytes = await widget.pickProof!();
        if (bytes != null && mounted) {
          setState(() {
            proof = bytes;
            path = null;
          });
        }
        return;
      }
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1800,
        imageQuality: 90,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > 5 * 1024 * 1024) {
        throw StateError('Choose a proof image smaller than 5 MB.');
      }
      if (mounted) {
        setState(() {
          proof = bytes;
          path = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = friendlyErrorMessage(e));
    }
  }

  Future<void> date() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: when,
      firstDate: DateTime(2020),
      lastDate: now,
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(when),
    );
    if (t != null && mounted) {
      setState(() => when = DateTime(d.year, d.month, d.day, t.hour, t.minute));
    }
  }

  Future<void> save() async {
    if (busy) return;
    if (reference.text.trim().length < 4 ||
        reference.text.trim().length > 60 ||
        proof == null ||
        !confirmed) {
      setState(
        () => error =
            'Enter the bank reference, attach proof and confirm that the transfer succeeded.',
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      path ??= await widget.store.uploadProof(widget.payment.bookingId, proof!);
      await widget.store.recordTransfer(
        widget.payment.bookingId,
        reference.text.trim(),
        when,
        path!,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => error = friendlyErrorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: EcoDialog(
      title: const Text('Record successful transfer'),
      form: true,
      cancelAction: TextButton(
        onPressed: busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                formatRm(widget.payment.amount),
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: context.colors.green,
                ),
              ),
              const SizedBox(height: 12),
              InfoRow(
                stacked: true,
                label: 'Recipient',
                value: widget.payment.text('account_name'),
              ),
              InfoRow(
                stacked: true,
                label: widget.payment.methodLabel,
                value:
                    '${widget.payment.text('bank_name')} ${widget.payment.text('account_ref')}'
                        .trim(),
              ),
              const Text(
                'Transfer using your banking app first. Saving this form does not send money.',
              ),
              const SizedBox(height: 20),
              TextField(
                controller: reference,
                enabled: !busy,
                maxLength: 60,
                decoration: const InputDecoration(
                  labelText: 'Bank transaction reference',
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: busy ? null : date,
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text('Transferred: ${formatDayTime(when)}'),
              ),
              const SizedBox(height: 16),
              if (proof != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(proof!, height: 150, fit: BoxFit.contain),
                ),
                const SizedBox(height: 12),
              ],
              OutlinedButton.icon(
                onPressed: busy ? null : pick,
                icon: const Icon(Icons.upload_file),
                label: Text(
                  proof == null
                      ? 'Upload transfer proof'
                      : 'Change transfer proof',
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: confirmed,
                onChanged: busy
                    ? null
                    : (v) => setState(() => confirmed = v ?? false),
                title: const Text(
                  'I checked that this bank transfer succeeded.',
                ),
              ),
              if (error != null)
                Text(error!, style: TextStyle(color: context.colors.red)),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: busy ? null : save,
          child: Text(busy ? 'Saving…' : 'Record payment & issue receipt'),
        ),
      ],
    ),
  );
}

class _PaymentNoteDialog extends StatefulWidget {
  const _PaymentNoteDialog({required this.title});
  final String title;
  @override
  State<_PaymentNoteDialog> createState() => _PaymentNoteDialogState();
}

class _PaymentNoteDialogState extends State<_PaymentNoteDialog> {
  final note = TextEditingController();
  String? error;
  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 450,
      child: TextField(
        controller: note,
        minLines: 3,
        maxLines: 6,
        maxLength: 1000,
        decoration: InputDecoration(
          labelText: 'Explanation',
          helperText: 'Please provide at least 10 characters.',
          errorText: error,
        ),
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () {
          if (note.text.trim().length < 10) {
            setState(() => error = 'Use at least 10 characters.');
            return;
          }
          Navigator.pop(context, note.text.trim());
        },
        child: const Text('Submit'),
      ),
    ],
  );
}
