import 'package:flutter/material.dart';
import '../models/onsite_collection_data.dart';
import '../services/onsite_collection_store.dart';
import 'app_notice.dart';
import 'app_widgets.dart';
import '../models/service_flow_data.dart';

/// These controls are explicit to the staff surface. Every write is also
/// role-, assignment-, state- and quote-version-checked by the database.
class InspectionPriceActions extends StatelessWidget {
  const InspectionPriceActions({
    super.key,
    required this.review,
    required this.store,
    required this.onChanged,
    this.admin = false,
    this.collector = false,
  });
  final CollectionReview review;
  final InspectionPriceReviewStore store;
  final VoidCallback onChanged;
  final bool admin;
  final bool collector;

  Future<void> _open(BuildContext context, String action) async {
    final saved = await showEcoDialog<bool>(
      context: context,
      builder: (_) =>
          _PriceDecisionDialog(review: review, store: store, action: action),
    );
    if (saved == true) onChanged();
  }

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          review.offerStatus == 'pending_admin'
              ? 'Awaiting administrator price approval'
              : 'Price revision requested',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        const Text(
          'Manual changes must stay within both 10% of the on-site recommendation and RM 100. Larger changes need approval before the customer can decide.',
        ),
        if (review.priceReviewNote?.isNotEmpty == true) ...[
          const SizedBox(height: 12),
          InfoRow(
            label: 'Administrator feedback',
            value: review.priceReviewNote!,
          ),
        ],
        if (admin && review.offerStatus == 'pending_admin') ...[
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => _open(context, 'approve'),
            child: const Text('Approve and send to customer'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => _open(context, 'reject'),
            child: const Text('Return for price revision'),
          ),
        ],
        if (collector && review.offerStatus == 'revision_required') ...[
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => _open(context, 'revise'),
            child: const Text('Revise price and resubmit'),
          ),
        ],
      ],
    ),
  );
}

class _PriceDecisionDialog extends StatefulWidget {
  const _PriceDecisionDialog({
    required this.review,
    required this.store,
    required this.action,
  });
  final CollectionReview review;
  final InspectionPriceReviewStore store;
  final String action;
  @override
  State<_PriceDecisionDialog> createState() => _PriceDecisionDialogState();
}

class _PriceDecisionDialogState extends State<_PriceDecisionDialog> {
  final _form = GlobalKey<FormState>();
  late final _price = TextEditingController(
    text: widget.review.proposedPrice.toStringAsFixed(2),
  );
  final _reason = TextEditingController();
  bool _busy = false;
  String? _error;
  bool get revise => widget.action == 'revise';
  bool get approve => widget.action == 'approve';
  @override
  void dispose() {
    _price.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (revise) {
        await widget.store.revisePrice(
          widget.review.bookingId,
          widget.review.quoteVersion,
          double.parse(_price.text.trim()),
          _reason.text,
        );
      } else {
        await widget.store.reviewPrice(
          widget.review.bookingId,
          widget.review.quoteVersion,
          approve: approve,
          note: _reason.text,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() => _error = inspectionPriceReviewErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    title: Text(
      revise
          ? 'Revise inspected price'
          : approve
          ? 'Approve this offer?'
          : 'Return for revision',
    ),
    cancelAction: TextButton(
      onPressed: _busy ? null : () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    content: SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.review.deviceName),
            const SizedBox(height: 12),
            Text(
              'Suggested ${widget.review.recommendedPrice == null ? 'RM —' : formatRm(widget.review.recommendedPrice!)} · Proposed ${formatRm(widget.review.proposedPrice)}',
            ),
            const SizedBox(height: 16),
            if (revise) ...[
              const Text('Your saved checks, report and photo are retained.'),
              const SizedBox(height: 16),
              TextFormField(
                controller: _price,
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Revised buyback offer',
                  prefixText: 'RM  ',
                ),
                validator: (s) {
                  final value = double.tryParse(s?.trim() ?? '');
                  return value == null ||
                          !value.isFinite ||
                          value <= 0 ||
                          value > 99999999.99 ||
                          !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(s!.trim())
                      ? 'Enter a positive price with up to 2 decimals.'
                      : null;
                },
              ),
              const SizedBox(height: 20),
            ],
            if (approve) ...[
              const Text(
                'Approval sends this amount to the customer. The customer must still accept before collection and payout.',
              ),
              const SizedBox(height: 16),
            ],
            TextFormField(
              controller: _reason,
              enabled: !_busy,
              minLines: 2,
              maxLines: 4,
              maxLength: 1000,
              decoration: InputDecoration(
                labelText: approve
                    ? 'Approval note (optional)'
                    : revise
                    ? 'Reason for revised price'
                    : 'Required correction',
              ),
              validator: (s) => !approve && (s?.trim().length ?? 0) < 10
                  ? 'Explain in at least 10 characters.'
                  : null,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      FilledButton(
        onPressed: _busy ? null : _save,
        child: Text(
          _busy
              ? 'Saving…'
              : revise
              ? 'Resubmit price'
              : approve
              ? 'Approve offer'
              : 'Return to collector',
        ),
      ),
    ],
  );
}
