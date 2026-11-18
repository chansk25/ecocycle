import 'package:flutter/material.dart';
import 'staff_interactions.dart';
import '../screens/customer/collection_review_page.dart';
import '../services/onsite_collection_store.dart';
import '../theme/app_icons.dart';

/// The server checks active staff role and task assignment on every read.
class InspectionReviewButton extends StatelessWidget {
  const InspectionReviewButton({
    super.key,
    required this.bookingId,
    this.store,
    this.canApprovePrice = false,
    this.canRevisePrice = false,
    this.onClosed,
    this.label,
  });
  final String bookingId;
  final bool canApprovePrice;
  final bool canRevisePrice;
  final VoidCallback? onClosed;
  final String? label;
  final OnsiteCollectionStore? store;
  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: () async {
      await Navigator.of(context).push(
        StaffAppearance.route<void>(
          context,
          builder: (_) => CollectionReviewPage(
            bookingId: bookingId,
            store: store,
            staffView: true,
            canApprovePrice: canApprovePrice,
            canRevisePrice: canRevisePrice,
          ),
        ),
      );
      onClosed?.call();
    },
    icon: const Icon(AppIcons.clipboard),
    label: Text(label ?? 'Inspection, price & photo'),
  );
}
