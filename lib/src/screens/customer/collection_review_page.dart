import '../../widgets/inspection_gallery.dart';
import '../../widgets/inspection_photo_picker.dart';
import '../../widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import '../shared/buyback_payment_page.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/onsite_collection_data.dart';
import '../../models/service_flow_data.dart' show formatMalaysiaDayTime;
import '../../services/onsite_collection_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/collection_rating.dart';
import '../../widgets/inspection_price_actions.dart';
import '../../widgets/inspection_pricing_summary.dart';
import '../../widgets/appraisal_evidence_button.dart';

class CollectionReviewPage extends StatefulWidget {
  const CollectionReviewPage({
    super.key,
    required this.bookingId,
    this.store,
    this.staffView = false,
    this.canApprovePrice = false,
    this.canRevisePrice = false,
  });

  final String bookingId;
  final OnsiteCollectionStore? store;
  final bool staffView;
  final bool canApprovePrice;
  final bool canRevisePrice;

  @override
  State<CollectionReviewPage> createState() => _CollectionReviewPageState();
}

class _CollectionReviewPageState extends State<CollectionReviewPage> {
  OnsiteCollectionStore get store =>
      widget.store ?? SupabaseOnsiteCollectionStore(Supabase.instance.client);

  Future<CollectionReview?>? _review;

  bool _busy = false;
  int _processRating = 0;
  int _collectorRating = 0;
  final _comment = TextEditingController();

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _refresh() {
    setState(() {
      _review = widget.staffView
          ? store.loadStaffReview(widget.bookingId)
          : store.loadReview(widget.bookingId);
    });
    return waitForPageRead(_review!);
  }

  Future<void> _respond(CollectionReview review, {required bool accept}) async {
    String? reason;
    if (accept) {
      final confirm = await showEcoDialog<bool>(
        context: context,
        builder: (dialogContext) => EcoDialog(
          cancelAction: TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Review again'),
          ),
          title: const Text('Accept final buyback offer?'),
          content: Text(
            review.payoutMethod == 'cash'
                ? 'Accept this price so the collector can pay you in cash. You will confirm completion after you receive it.'
                : 'Confirm only after checking the inspection report, price and '
                      'device handover with the collector. This records the final price.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Accept offer'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
    } else {
      reason = await _declineReason();
      if (reason == null || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await store.respond(widget.bookingId, accept: accept, reason: reason);
      _refresh();
      if (mounted) {
        AppNotice.show(
          context,
          accept
              ? 'Offer accepted. The final price has been recorded.'
              : 'Offer declined. No device handover was recorded.',
        );
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _respondToPayout(String action, String? note) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await store.respondToPayout(widget.bookingId, action, note: note);
      if (mounted) await _refresh();
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _declineReason() async {
    return showEcoDialog<String>(
      context: context,
      builder: (_) => const _DeclineReasonDialog(),
    );
  }

  Future<void> _rate() async {
    if (_processRating == 0 || _collectorRating == 0) {
      AppNotice.show(
        context,
        'Rate both the collection process and collector.',
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await store.rate(
        widget.bookingId,
        processRating: _processRating,
        collectorRating: _collectorRating,
        comment: _comment.text,
      );
      _refresh();
      if (mounted) {
        AppNotice.show(context, 'Thanks for your feedback.');
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(Object error) {
    if (!mounted) return;
    AppNotice.show(
      context,
      inspectionErrorMessage(error),
      kind: NoticeKind.error,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Collection review'),
      actions: [
        IconButton(
          tooltip: 'Refresh review',
          onPressed: _busy ? null : _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<CollectionReview?>(
      future: _review,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return AppPage(
            onRefresh: widget.canApprovePrice ? null : _refresh,
            maxWidth: 540,
            children: [
              SurfaceCard(
                child: Column(
                  children: [
                    Text(inspectionErrorMessage(snapshot.error!)),
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: _refresh,
                      icon: const Icon(AppIcons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ],
          );
        }
        if (!snapshot.hasData) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: AppLoadingIndicator());
          }
          return AppPage(
            onRefresh: widget.canApprovePrice ? null : _refresh,
            maxWidth: 540,
            children: const [
              SurfaceCard(child: Text('No on-site report is available yet.')),
            ],
          );
        }
        return _content(snapshot.data!);
      },
    ),
  );

  Widget _content(CollectionReview review) {
    final payment = review.payment;
    final pending = review.offerStatus == 'pending_customer';
    final priceWaiting = review.awaitingPriceApproval;
    if (priceWaiting && !widget.staffView) {
      return AppPage(
        onRefresh: widget.canApprovePrice ? null : _refresh,
        maxWidth: 540,
        children: [
          ScreenTitle(
            title: review.deviceName,
            subtitle: 'Inspection price under review',
          ),
          const SizedBox(height: 16),
          const SurfaceCard(
            child: Text(
              'EcoCycle is confirming the inspected offer. We will notify you when it is ready to accept or decline. Please keep your device until you have accepted the final price.',
            ),
          ),
        ],
      );
    }
    return AppPage(
      onRefresh: widget.canApprovePrice ? null : _refresh,
      maxWidth: 540,
      children: [
        ScreenTitle(
          title: review.deviceName,
          subtitle: pending
              ? 'Final inspected offer'
              : 'On-site inspection record',
        ),
        const SizedBox(height: 15),
        if (review.offerStatus == 'accepted') ...[
          OutlinedButton.icon(
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => BuybackPaymentPage(
                    bookingId: widget.bookingId,
                    readOnly: widget.staffView,
                  ),
                ),
              );
              if (mounted) await _refresh();
            },
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('Payment progress & receipt'),
          ),
          const SizedBox(height: 16),
        ],
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'RM ${review.proposedPrice.toStringAsFixed(2)}',
                style: TextStyle(
                  fontSize: 29,
                  fontWeight: FontWeight.w900,
                  color: context.colors.green,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                pending
                    ? widget.staffView
                          ? 'Awaiting customer decision'
                          : 'Awaiting your decision'
                    : priceWaiting
                    ? (review.offerStatus == 'pending_admin'
                          ? 'Awaiting administrator approval'
                          : 'Price revision requested')
                    : review.offerStatus == 'accepted'
                    ? 'Accepted final price'
                    : 'Offer declined',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              if (review.estimatedPrice != null)
                InfoRow(
                  label: 'Earlier estimate',
                  value: 'RM ${review.estimatedPrice!.toStringAsFixed(2)}',
                ),
              InfoRow(
                label: 'Collector',
                value: review.collectorName ?? 'Assigned collector',
              ),
              if (review.declineReason?.isNotEmpty == true)
                InfoRow(label: 'Decline reason', value: review.declineReason!),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (priceWaiting && store is InspectionPriceReviewStore) ...[
          InspectionPriceActions(
            review: review,
            store: store as InspectionPriceReviewStore,
            admin: widget.canApprovePrice,
            collector: widget.canRevisePrice,
            onChanged: _refresh,
          ),
          const SizedBox(height: 16),
        ],
        if (review.recommendedPrice case final recommended?) ...[
          InspectionPricingSummary(
            price: recommended,
            snapshot: review.pricingSnapshot,
            breakdown: review.calculationBreakdown,
            originalAnswers: review.originalAnswers,
            batteryHealthPct: review.batteryHealthPct,
            answers: review.conditionAnswers,
            adjustmentReason: review.priceAdjustmentReason,
          ),
          const SizedBox(height: 16),
        ],
        if (widget.staffView && review.itemId != null) ...[
          AppraisalEvidenceButton(itemId: review.itemId!),
          const SizedBox(height: 16),
        ],
        const Text(
          'On-site condition',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 9),
        SurfaceCard(
          child: Column(
            children: [
              InfoRow(
                label: 'Account unlocked',
                value: _yesNo(review.conditionAnswers['unlocked']),
              ),
              InfoRow(
                label: 'Screen',
                value: _name(review.conditionAnswers['screen_condition']),
              ),
              InfoRow(
                label: 'Body',
                value: _name(review.conditionAnswers['body_condition']),
              ),
              InfoRow(
                label: 'Battery',
                value: _name(review.conditionAnswers['battery']),
              ),
              if (review.batteryHealthPct != null)
                InfoRow(
                  label: 'Battery health',
                  value: '${review.batteryHealthPct}%',
                ),
              InfoRow(
                label: 'Fingerprint / face unlock',
                value: _yesNo(review.conditionAnswers['biometric_ok']),
              ),
              InfoRow(
                label: 'Sound, buttons, Wi-Fi, Bluetooth',
                value: _yesNo(review.conditionAnswers['core_functions_ok']),
              ),
              InfoRow(
                label: 'Cameras',
                value: _yesNo(review.conditionAnswers['cameras_ok']),
              ),
              InfoRow(
                label: 'Other issues',
                value: _issuesName(review.conditionAnswers['issues']),
              ),
              if (review.conditionAnswers['data_removal'] != null)
                InfoRow(
                  label: 'Data handling',
                  value:
                      review.conditionAnswers['data_removal'] ==
                          'customer_removed'
                      ? (widget.staffView
                            ? 'Removed by customer'
                            : 'Removed by you')
                      : 'Reset requested at EcoCycle facility',
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Collector report',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 9),
        SurfaceCard(
          child: SizedBox(
            width: double.infinity,
            child: Text(review.inspectionReport, textAlign: TextAlign.start),
          ),
        ),
        const SizedBox(height: 12),
        if (review.proofImageUrl.startsWith('demo://'))
          const Text('Demo collection record: no real pickup photo exists.')
        else
          InspectionGallery(
            key: ValueKey((review.bookingId, review.evidencePhotos.length)),
            paths: [
              if (review.proofImageUrl.isNotEmpty) review.proofImageUrl,
              for (final e in review.evidencePhotos)
                if (e['path'] case final String path) path,
            ],
            evidence: review.evidencePhotos,
            resolve: store.signedProofUrl,
          ),
        if (widget.canRevisePrice &&
            review.bookingStatus == 'completed' &&
            review.offerStatus == 'accepted' &&
            review.pickupTaskId != null &&
            review.evidencePhotos.length < 5 &&
            store is HandoverPhotoStore) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _addHandover(review),
            icon: const Icon(Icons.add_a_photo_outlined),
            label: const Text('Add handover photos'),
          ),
        ],
        const SizedBox(height: 16),
        if (review.imageCheck case final check?) ...[
          InspectionPhotoSummary(check: check),
          const SizedBox(height: 16),
        ],
        if (pending && !widget.staffView) ...[
          Text(
            review.payoutMethod == 'cash'
                ? 'Check the inspected price first. After the collector pays you, confirm receipt to complete the collection.'
                : 'The estimate was indicative. Only accept after agreeing to the '
                      'inspected price and physical handover. Declining does not record a sale.',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy ? null : () => _respond(review, accept: true),
              icon: const Icon(AppIcons.checkCircle),
              label: Text(
                review.payoutMethod == 'cash'
                    ? 'Accept cash offer'
                    : 'Confirm collection at this price',
              ),
            ),
          ),
          const SizedBox(height: 7),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : () => _respond(review, accept: false),
              icon: const Icon(AppIcons.close),
              label: const Text('Decline offer'),
            ),
          ),
        ],
        if (review.offerStatus == 'accepted' &&
            payment.paid &&
            !widget.staffView) ...[
          if (payment.issueOpen)
            const Text(
              'EcoCycle support is checking your payment. See Payment progress & receipt for updates.',
            )
          else ...[
            if (payment.automaticallyConfirmed)
              const Text('Payment automatically confirmed after 3 days.')
            else if (!payment.received) ...[
              Text(
                payment.cash
                    ? 'Your collector recorded the cash payment. Count the cash before confirming.'
                    : 'Your transfer was recorded. Check your bank account before confirming.',
              ),
              if (payment.receiptDeadline case final due?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Automatic confirmation after 3 days: ${formatMalaysiaDayTime(due)}. Report a missing payment to pause confirmation.',
                  ),
                ),
            ],
            const SizedBox(height: 12),
            BuybackReceiptActions(
              payment: payment,
              busy: _busy,
              collectionReview: true,
              respond: _respondToPayout,
            ),
          ],
          const SizedBox(height: 16),
        ],
        if (review.awaitingCashReceipt &&
            !widget.staffView &&
            review.payoutStatus != 'paid') ...[
          const Text(
            'Your price is accepted. Wait for the collector to hand you the cash and record payment.',
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh payment status'),
          ),
        ] else if (const {
              'accepted',
              'declined',
            }.contains(review.offerStatus) &&
            !review.awaitingCashReceipt &&
            (review.bookingStatus == 'completed' ||
                review.offerStatus == 'declined') &&
            review.processRating == null &&
            !widget.staffView) ...[
          const Text(
            'Rate your visit',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          _ratingRow(
            'Collection process',
            _processRating,
            (value) => setState(() => _processRating = value),
          ),
          _ratingRow(
            'Collector',
            _collectorRating,
            (value) => setState(() => _collectorRating = value),
          ),
          TextField(
            controller: _comment,
            maxLength: 1000,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Comments (optional)'),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy ? null : _rate,
              icon: const Icon(AppIcons.star),
              label: const Text('Submit ratings'),
            ),
          ),
        ] else if (review.processRating != null)
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CollectionRating(
                  label: 'Process rating',
                  value: review.processRating,
                ),
                const Divider(height: 20),
                CollectionRating(
                  label: 'Collector rating',
                  value: review.collectorRating,
                ),
                if (review.ratingComment?.isNotEmpty == true)
                  InfoRow(
                    label: widget.staffView
                        ? 'Customer comments'
                        : 'Your comments',
                    value: review.ratingComment!,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _addHandover(CollectionReview review) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final photos = await pickInspectionPhotos(
        context,
        5 - review.evidencePhotos.length,
      );
      if (photos.isEmpty || !mounted) return;
      await (store as HandoverPhotoStore).addHandoverPhotos(
        review.pickupTaskId!,
        photos,
      );
      if (mounted) await _refresh();
    } catch (e) {
      if (mounted) {
        AppNotice.show(
          context,
          inspectionErrorMessage(e),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _ratingRow(String label, int selected, ValueChanged<int> onSelected) =>
      CollectionRating(
        label: label,
        value: selected,
        onChanged: onSelected,
        enabled: !_busy,
      );
}

String _yesNo(Object? value) => value == true ? 'Yes' : 'No';

String _name(Object? value) => switch (value) {
  'minor_scratches' => 'Light scratches',
  'heavy_scratches' => 'Heavy scratches',
  'not_working' => 'Not working',
  'reduced' => 'Reduced capacity',
  'non_genuine_parts' => 'Non-genuine parts',
  'no_power' => 'Does not power on',
  'liquid_damage' => 'Liquid damage',
  'swollen_battery' => 'Swollen battery',
  'rooted' => 'Rooted / jailbroken',
  String text => text[0].toUpperCase() + text.substring(1),
  _ => 'Not recorded',
};

String _issuesName(Object? issues) => issues is List && issues.isNotEmpty
    ? issues.map(_name).join(', ')
    : 'None reported';

class _DeclineReasonDialog extends StatefulWidget {
  const _DeclineReasonDialog();

  @override
  State<_DeclineReasonDialog> createState() => _DeclineReasonDialogState();
}

class _DeclineReasonDialogState extends State<_DeclineReasonDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Keep reviewing'),
    ),
    title: const Text('Decline this offer?'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'The pickup will close without a sale. Your device stays with you.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            maxLines: 3,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Reason for declining',
            ),
          ),
        ],
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () {
          if (_controller.text.trim().length < 10) {
            AppNotice.show(
              context,
              'Write at least 10 characters.',
              kind: NoticeKind.error,
            );
            return;
          }
          Navigator.pop(context, _controller.text.trim());
        },
        child: const Text('Decline offer'),
      ),
    ],
  );
}
