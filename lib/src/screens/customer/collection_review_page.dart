import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/onsite_collection_data.dart';
import '../../services/home_collection_store.dart';
import '../../services/onsite_collection_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

class CollectionReviewPage extends StatefulWidget {
  const CollectionReviewPage({super.key, required this.bookingId, this.store});

  final String bookingId;
  final OnsiteCollectionStore? store;

  @override
  State<CollectionReviewPage> createState() => _CollectionReviewPageState();
}

class _CollectionReviewPageState extends State<CollectionReviewPage> {
  OnsiteCollectionStore get store =>
      widget.store ?? SupabaseOnsiteCollectionStore(Supabase.instance.client);

  Future<CollectionReview?>? _review;
  Future<String>? _photoUrl;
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

  void _refresh() => setState(() {
    _review = store.loadReview(widget.bookingId);
  });

  Future<void> _respond({required bool accept}) async {
    String? reason;
    if (accept) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Accept final buyback offer?'),
          content: const Text(
            'Confirm only after checking the inspection report, price and '
            'device handover with the collector. This records the final price.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Review again'),
            ),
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              accept
                  ? 'Offer accepted. The final price has been recorded.'
                  : 'Offer declined. No device handover was recorded.',
            ),
          ),
        );
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _declineReason() async {
    return showDialog<String>(
      context: context,
      builder: (_) => const _DeclineReasonDialog(),
    );
  }

  Future<void> _rate() async {
    if (_processRating == 0 || _collectorRating == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Rate both the collection process and collector.'),
        ),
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Thanks for your feedback.')),
        );
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(collectionErrorMessage(error))));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Collection review')),
    body: FutureBuilder<CollectionReview?>(
      future: _review,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return AppPage(
            maxWidth: 540,
            children: [
              SurfaceCard(
                child: Column(
                  children: [
                    Text(collectionErrorMessage(snapshot.error!)),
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
            return const Center(child: CircularProgressIndicator());
          }
          return AppPage(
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
    final pending = review.offerStatus == 'pending_customer';
    return AppPage(
      maxWidth: 540,
      children: [
        ScreenTitle(
          title: review.deviceName,
          subtitle: pending
              ? 'Final inspected offer'
              : 'On-site inspection record',
        ),
        const SizedBox(height: 15),
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'RM ${review.proposedPrice.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontSize: 29,
                  fontWeight: FontWeight.w900,
                  color: AppColors.green,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                pending
                    ? 'Awaiting your decision'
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
                  label: 'Personal data',
                  value:
                      review.conditionAnswers['data_removal'] ==
                          'customer_removed'
                      ? 'Removed by you'
                      : 'Factory reset by EcoCycle',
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
        SurfaceCard(child: Text(review.inspectionReport)),
        const SizedBox(height: 12),
        _photo(review.proofImageUrl),
        const SizedBox(height: 16),
        if (pending) ...[
          const Text(
            'The estimate was indicative. Only accept after agreeing to the '
            'inspected price and physical handover. Declining does not record a sale.',
            style: TextStyle(color: AppColors.muted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy ? null : () => _respond(accept: true),
              icon: const Icon(AppIcons.checkCircle),
              label: const Text('Confirm collection at this price'),
            ),
          ),
          const SizedBox(height: 7),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : () => _respond(accept: false),
              icon: const Icon(AppIcons.close),
              label: const Text('Decline offer'),
            ),
          ),
        ] else if (review.processRating == null) ...[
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
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy ? null : _rate,
              icon: const Icon(AppIcons.star),
              label: const Text('Submit ratings'),
            ),
          ),
        ] else
          SurfaceCard(
            child: Column(
              children: [
                InfoRow(
                  label: 'Process rating',
                  value: '${review.processRating}/5',
                ),
                InfoRow(
                  label: 'Collector rating',
                  value: '${review.collectorRating}/5',
                ),
                if (review.ratingComment?.isNotEmpty == true)
                  Text(review.ratingComment!),
              ],
            ),
          ),
      ],
    );
  }

  Widget _photo(String path) {
    if (path.startsWith('demo://')) {
      return const Text(
        'Demo collection record: no real pickup photo exists.',
        style: TextStyle(color: AppColors.muted),
      );
    }
    _photoUrl ??= store.signedProofUrl(path);
    return FutureBuilder<String>(
      future: _photoUrl,
      builder: (context, snapshot) {
        if (!snapshot.hasData) return const SizedBox.shrink();
        return ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: Image.network(
            snapshot.data!,
            height: 190,
            width: double.infinity,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const Text('Photo unavailable.'),
          ),
        );
      },
    );
  }

  Widget _ratingRow(String label, int selected, ValueChanged<int> onSelected) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
            Row(
              children: [
                for (var value = 1; value <= 5; value++)
                  IconButton(
                    tooltip: '$label: $value stars',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => onSelected(value),
                    icon: Icon(
                      value <= selected ? AppIcons.starSolid : AppIcons.star,
                      color: AppColors.amber,
                    ),
                  ),
              ],
            ),
          ],
        ),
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
  Widget build(BuildContext context) => AlertDialog(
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
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Keep reviewing'),
      ),
      FilledButton(
        onPressed: () {
          if (_controller.text.trim().length < 10) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Write at least 10 characters.')),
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
