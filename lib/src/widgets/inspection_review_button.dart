import 'package:flutter/material.dart';
import '../screens/customer/collection_review_page.dart';
import '../services/onsite_collection_store.dart';
import '../theme/app_icons.dart';

/// The server checks active staff role and task assignment on every read.
class InspectionReviewButton extends StatelessWidget {
  const InspectionReviewButton({
    super.key,
    required this.bookingId,
    this.store,
  });
  final String bookingId;
  final OnsiteCollectionStore? store;
  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CollectionReviewPage(
          bookingId: bookingId,
          store: store,
          staffView: true,
        ),
      ),
    ),
    icon: const Icon(AppIcons.clipboard),
    label: const Text('Inspection, price & photo'),
  );
}
