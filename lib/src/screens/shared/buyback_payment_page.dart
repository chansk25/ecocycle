import '../../widgets/history_preview.dart';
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

Future<bool> confirmCashHandover(BuildContext context, String amount) async =>
    await showEcoDialog<bool>(
      context: context,
      builder: (c) => EcoDialog(
        title: const Text('Confirm cash received?'),
        content: Text(
          'Count the $amount from your collector. Confirming closes this collection and lets you rate the visit.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('I received the cash'),
          ),
        ],
      ),
    ) ??
    false;

class BuybackReceiptActions extends StatelessWidget {
  const BuybackReceiptActions({
    super.key,
    required this.payment,
    required this.busy,
    required this.respond,
    this.collectionReview = false,
  });
  final BuybackPayment payment;
  final bool busy, collectionReview;
  final Future<void> Function(String action, String? note) respond;

  @override
  Widget build(BuildContext context) {
    final p = payment;
    if (!p.paid || p.issueOpen) return const SizedBox.shrink();
    final missing = !p.received;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (missing && !p.automaticallyConfirmed) ...[
          FilledButton.icon(
            onPressed: busy
                ? null
                : () async {
                    final yes = p.cash
                        ? await confirmCashHandover(context, p.amountLabel)
                        : await showEcoDialog<bool>(
                            context: context,
                            builder: (c) => EcoDialog(
                              title: const Text('Confirm money received?'),
                              content: const Text(
                                'Confirm only after checking your bank account. This records your acknowledgement.',
                              ),
                              actions: [
                                FilledButton(
                                  onPressed: () => Navigator.pop(c, true),
                                  child: const Text(
                                    'I have received the money',
                                  ),
                                ),
                              ],
                            ),
                          );

                    if (yes == true && context.mounted) {
                      await respond('received', null);
                    }
                  },
            icon: const Icon(Icons.check_circle_outline),
            label: Text(
              p.cash
                  ? (collectionReview
                        ? 'Cash received · Complete collection'
                        : 'Confirm cash received')
                  : 'Confirm received',
            ),
          ),
          const SizedBox(height: 12),
        ],
        OutlinedButton.icon(
          onPressed: busy
              ? null
              : () async {
                  final note = await showEcoDialog<String>(
                    context: context,
                    builder: (_) => _PaymentNoteDialog(
                      title: missing
                          ? 'Payment not received'
                          : 'Report payment issue',
                      initial: missing
                          ? (p.cash
                                ? 'I have not received the cash.'
                                : 'I have not received this transfer.')
                          : '',
                    ),
                  );
                  if (note != null && context.mounted) {
                    await respond('issue', note);
                  }
                },
          icon: const Icon(Icons.support_agent_outlined),
          label: Text(
            missing ? 'I haven’t received the payment' : 'Report payment issue',
          ),
        ),
      ],
    );
  }
}

class BuybackPaymentPage extends StatefulWidget {
  const BuybackPaymentPage({
    super.key,
    required this.bookingId,
    this.admin = false,
    this.readOnly = false,
    this.store,
    this.documents,
    this.pickProof,
  });
  final Future<Uint8List?> Function()? pickProof;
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
  Future<void> refresh() {
    setState(() {
      rows = store.load(bookingId: widget.bookingId);
    });
    return waitForPageRead(rows);
  }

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
      builder: (_) => _PaymentNoteDialog(title: title, initial: ''),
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
      builder: (_) => RecordBuybackTransferDialog(
        payment: p,
        store: store,
        pickProof: widget.pickProof,
      ),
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
        if (snapshot.hasError || snapshot.data!.isEmpty) {
          return AppPage(
            onRefresh: widget.admin ? null : refresh,
            maxWidth: 650,
            children: [
              Text(
                snapshot.hasError
                    ? friendlyErrorMessage(snapshot.error!)
                    : 'This payment is unavailable.',
              ),
            ],
          );
        }
        final p = snapshot.data!.first;
        return AppPage(
          onRefresh: widget.admin
              ? null
              : () async {
                  if (!busy) await refresh();
                },
          maxWidth: 650,
          children: [
            Text(
              p.text('device_name'),
              style: AppType.heading(
                size: 24,
                weight: FontWeight.w800,
                color: context.colors.ink,
                height: 1.2,
              ),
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
                    p.cash
                        ? p.statusLabel
                        : p.paid
                        ? 'Transfer recorded by EcoCycle'
                        : p.status == 'pending'
                        ? 'Awaiting EcoCycle transfer'
                        : p.statusLabel,
                    color: p.paid ? context.colors.green : context.colors.amber,
                  ),
                  const SizedBox(height: 12),
                  InfoRow(
                    label: 'Collection',
                    value: p.text('collection_status') == 'completed'
                        ? 'Collection completed'
                        : p.cash &&
                              p.text('collection_status') ==
                                  'awaiting_customer' &&
                              (p.paid || p.status == 'pending')
                        ? (p.paid
                              ? 'Awaiting customer confirmation'
                              : 'Awaiting cash handover')
                        : p.text('collection_status'),
                  ),
                  InfoRow(label: 'Payment method', value: p.methodLabel),
                  if (!p.paid && !p.cash)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'Collection progress and payment progress are tracked separately. A completed pickup does not mean a transfer has been sent.',
                      ),
                    ),
                  if (p.paid)
                    InfoRow(
                      label: 'Customer acknowledgement',
                      value: p.issueOpen
                          ? 'Under payment review'
                          : p.automaticallyConfirmed
                          ? 'Auto-confirmed after 3 days'
                          : p.received
                          ? 'Customer confirmed receipt'
                          : p.cash && p.text('collection_status') == 'completed'
                          ? 'Not recorded for this past collection'
                          : 'Awaiting customer confirmation',
                    ),
                  if (p.paid &&
                      !p.received &&
                      !p.automaticallyConfirmed &&
                      !p.issueOpen &&
                      p.receiptDeadline != null)
                    InfoRow(
                      label: 'Automatic confirmation',
                      value: formatMalaysiaDayTime(p.receiptDeadline!),
                    ),
                  if (p.paid && !p.cash)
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
            if (!widget.admin && !widget.readOnly && p.paid)
              BuybackReceiptActions(
                payment: p,
                busy: busy,
                respond: (action, note) => run(
                  () => store.respond(p.bookingId, action, note: note),
                  action == 'issue'
                      ? 'Payment issue sent to EcoCycle support.'
                      : 'Thank you. Receipt of payment confirmed.',
                ),
              ),
            if (!widget.admin &&
                !widget.readOnly &&
                p.status == 'pending' &&
                !p.issueOpen)
              OutlinedButton.icon(
                onPressed: busy
                    ? null
                    : () =>
                          note(title: 'Report payment issue', action: 'issue'),
                icon: const Icon(Icons.help_outline),
                label: const Text('Report payment issue'),
              ),
            const SizedBox(height: 8),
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
                      style: AppType.heading(
                        size: 18,
                        weight: FontWeight.w800,
                        color: context.colors.ink,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 16),
                    for (final line in buybackReceiptLines(receipt))
                      InfoRow(label: line.$1, value: line.$2),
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
                        label: 'EcoCycle response',
                        value: p.text('resolution_note'),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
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
              HistoryPreview(
                key: ValueKey(p.bookingId),
                items: p.events.reversed.toList(),
                itemBuilder: (event) => InfoRow(
                  label: '${event['action']}'.replaceAll('_', ' '),
                  value: '${event['note'] ?? ''}\n${event['at'] ?? ''}'.trim(),
                ),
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
  final duplicateWarning = GlobalKey();
  List<String> matches = [];
  bool reviewedMatches = false;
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
      final store = widget.store;
      if (store is CheckedTransferStore) {
        final duplicates = await (store as CheckedTransferStore)
            .recordCheckedTransfer(
              widget.payment.bookingId,
              reference.text.trim(),
              when,
              path!,
              reviewedMatches ? matches : [],
            );
        if (duplicates.isNotEmpty) {
          if (mounted) {
            setState(() {
              matches = duplicates;
              reviewedMatches = false;
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              final warning = duplicateWarning.currentContext;
              if (warning != null) {
                Scrollable.ensureVisible(warning, alignment: 0.1);
              }
            });
          }
          return;
        }
      } else {
        await store.recordTransfer(
          widget.payment.bookingId,
          reference.text.trim(),
          when,
          path!,
        );
      }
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
                label: 'Recipient',
                value: widget.payment.text('account_name'),
              ),
              InfoRow(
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
                onChanged: (_) {
                  if (matches.isNotEmpty) {
                    setState(() {
                      matches = [];
                      reviewedMatches = false;
                    });
                  }
                },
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
              if (matches.isNotEmpty) ...[
                const SizedBox(height: 12),
                SurfaceCard(
                  key: duplicateWarning,
                  color: context.colors.amberSoft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Matching transfer found',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        'The same channel, amount and reference were recorded for ${matches.map(bookingRef).join(', ')}.',
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: reviewedMatches,
                        onChanged: busy
                            ? null
                            : (v) =>
                                  setState(() => reviewedMatches = v ?? false),
                        title: const Text(
                          'I checked the bank record and these are separate transfers.',
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    error!,
                    style: TextStyle(color: context.colors.red),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: busy || (matches.isNotEmpty && !reviewedMatches)
              ? null
              : save,
          child: Text(busy ? 'Saving…' : 'Record payment & issue receipt'),
        ),
      ],
    ),
  );
}

class _PaymentNoteDialog extends StatefulWidget {
  const _PaymentNoteDialog({required this.title, this.initial = ''});
  final String initial;
  final String title;
  @override
  State<_PaymentNoteDialog> createState() => _PaymentNoteDialogState();
}

class _PaymentNoteDialogState extends State<_PaymentNoteDialog> {
  late final note = TextEditingController(text: widget.initial);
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
