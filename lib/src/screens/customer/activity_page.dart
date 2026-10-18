import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/appraisal_data.dart';
import '../../models/booking_data.dart';
import '../../services/appraisal_store.dart';
import '../../services/booking_store.dart';
import '../../services/pickup_exception_store.dart';
import '../../services/pickup_tracking_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import 'collection_review_page.dart';
import 'live_tracking_page.dart';
import 'pickup_exception_page.dart';

class ActivityPage extends StatefulWidget {
  const ActivityPage({
    super.key,
    required this.active,
    required this.onBook,
    this.bookingStore,
    this.appraisalStore,
    this.trackingStore,
    this.exceptionStore,
  });

  final bool active;
  final ValueChanged<AppraisalRecord?> onBook;
  final BookingStore? bookingStore;
  final AppraisalStore? appraisalStore;
  final PickupTrackingStore? trackingStore;
  final PickupExceptionStore? exceptionStore;

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  int _tab = 0;
  String? _busyId;
  Stream<List<BookingAppointment>>? _bookings;
  Future<List<AppraisalRecord>>? _quotes;

  BookingStore get bookingStore =>
      widget.bookingStore ?? SupabaseBookingStore(Supabase.instance.client);
  AppraisalStore get appraisalStore =>
      widget.appraisalStore ?? SupabaseAppraisalStore(Supabase.instance.client);
  PickupExceptionStore get exceptionStore =>
      widget.exceptionStore ??
      SupabasePickupExceptionStore(Supabase.instance.client);

  @override
  void initState() {
    super.initState();
    if (widget.active) _refresh();
  }

  @override
  void didUpdateWidget(covariant ActivityPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _refresh();
  }

  void _refresh() {
    setState(() {
      _bookings = bookingStore.watch();
      _quotes = appraisalStore.recent(limit: 50);
    });
  }

  Future<void> _cancel(BookingAppointment booking) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel pickup?'),
        content: const Text(
          'This pickup request will be cancelled. You can book the device again later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep booking'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancel pickup'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busyId = booking.bookingId);
    try {
      await bookingStore.cancel(booking.bookingId);
      if (mounted) _showMessage('Pickup cancelled.');
    } catch (error) {
      if (mounted) _showMessage(bookingErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _cancelAfterAssignment(BookingAppointment booking) async {
    var reason = '';
    final note = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Cancel this pickup?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'The assigned collector will be notified through the '
                  'booking status. No inspection or sale will be recorded.',
                ),
                const SizedBox(height: 12),
                TextField(
                  maxLines: 3,
                  maxLength: 500,
                  onChanged: (value) => update(() => reason = value.trim()),
                  decoration: const InputDecoration(labelText: 'Reason'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Keep pickup'),
            ),
            FilledButton(
              onPressed: reason.length < 10
                  ? null
                  : () => Navigator.pop(dialogContext, reason),
              child: const Text('Cancel pickup'),
            ),
          ],
        ),
      ),
    );
    if (note == null || !mounted) return;
    setState(() => _busyId = booking.bookingId);
    try {
      await exceptionStore.cancelBeforeInspection(booking.bookingId, note);
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) _showMessage(pickupExceptionErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _reschedule(BookingAppointment booking) async {
    final tomorrow = DateUtils.dateOnly(
      DateTime.now().add(const Duration(days: 1)),
    );
    final date = await showDatePicker(
      context: context,
      initialDate: booking.pickupDate.isBefore(tomorrow)
          ? tomorrow
          : booking.pickupDate,
      firstDate: tomorrow,
      lastDate: DateUtils.dateOnly(
        DateTime.now().add(const Duration(days: 30)),
      ),
      helpText: 'New pickup date',
    );
    if (date == null || !mounted) return;
    final slot = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Choose a new time slot',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
            ...pickupSlots.map(
              (value) => ListTile(
                title: Text(value.replaceAll('-', ' - ')),
                trailing: value == booking.pickupTime
                    ? const Icon(AppIcons.check, color: AppColors.green)
                    : null,
                onTap: () => Navigator.pop(sheetContext, value),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (slot == null || !mounted) return;
    // Rescheduling sends the booking back for confirmation, so an unchanged
    // date and slot must not cost the customer a confirmed booking.
    if (DateUtils.isSameDay(date, booking.pickupDate) &&
        slot == booking.pickupTime) {
      _showMessage('That is already your pickup slot. Nothing changed.');
      return;
    }
    setState(() => _busyId = booking.bookingId);
    try {
      await bookingStore.reschedule(
        bookingId: booking.bookingId,
        pickupDate: date,
        pickupTime: slot,
      );
      if (mounted) {
        _showMessage('New pickup slot requested. Await confirmation.');
      }
    } catch (error) {
      if (mounted) _showMessage(bookingErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  void _showMessage(String value) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(value)));

  void _track(BookingAppointment booking) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => LiveTrackingPage(
        bookingId: booking.bookingId,
        store: widget.trackingStore,
      ),
    ),
  );

  Future<void> _reviewCollection(BookingAppointment booking) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CollectionReviewPage(bookingId: booking.bookingId),
      ),
    );
    if (mounted) _refresh();
  }

  Future<void> _reviewException(BookingAppointment booking) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PickupExceptionPage(
          bookingId: booking.bookingId,
          store: widget.exceptionStore,
        ),
      ),
    );
    if (mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active && _bookings == null) return const SizedBox.shrink();
    return AppPage(
      maxWidth: 480,
      children: [
        ScreenTitle(
          title: 'Activity',
          subtitle: 'Your quotes and home collections',
          trailing: IconButton(
            tooltip: 'Refresh activity',
            onPressed: _refresh,
            icon: const Icon(AppIcons.refresh, color: AppColors.green),
          ),
        ),
        const SizedBox(height: 20),
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: 0,
              icon: Icon(AppIcons.truck),
              label: Text('Pickups'),
            ),
            ButtonSegment(
              value: 1,
              icon: Icon(AppIcons.quote),
              label: Text('Quotes'),
            ),
          ],
          selected: {_tab},
          onSelectionChanged: (value) => setState(() => _tab = value.first),
        ),
        const SizedBox(height: 20),
        StreamBuilder<List<BookingAppointment>>(
          stream: _bookings,
          builder: (context, snapshot) {
            if (_tab == 0) return _bookingList(snapshot);
            final bookedItems =
                snapshot.data
                    ?.where(
                      (booking) =>
                          booking.bookingStatus != 'cancelled' &&
                          booking.bookingStatus != 'rejected',
                    )
                    .map((booking) => booking.itemId)
                    .toSet() ??
                <String>{};
            return _quoteList(bookedItems);
          },
        ),
      ],
    );
  }

  Widget _bookingList(AsyncSnapshot<List<BookingAppointment>> snapshot) {
    if (snapshot.hasError) {
      return _ErrorPanel(
        message: bookingErrorMessage(snapshot.error!),
        onRetry: _refresh,
      );
    }
    if (!snapshot.hasData) {
      return const Center(child: CircularProgressIndicator());
    }
    final rows = snapshot.data!;
    if (rows.isEmpty) {
      return _EmptyActivity(
        icon: AppIcons.calendar,
        title: 'No pickups yet',
        detail: 'Start with a device estimate, then choose a pickup slot.',
        actionLabel: 'Start an estimate',
        onBook: () => widget.onBook(null),
      );
    }
    return Column(
      children: [
        for (final row in rows) ...[
          _BookingCard(
            booking: row,
            busy: _busyId == row.bookingId,
            onCancel: row.canChange
                ? () => _cancel(row)
                : row.canCancelBeforeInspection
                ? () => _cancelAfterAssignment(row)
                : null,
            onReschedule: row.canChange ? () => _reschedule(row) : null,
            onTrack:
                const {
                  'assigned',
                  'en_route',
                  'arrived',
                }.contains(row.bookingStatus)
                ? () => _track(row)
                : null,
            onReview: row.inspectionStatus == null
                ? null
                : () => _reviewCollection(row),
            onException: row.exceptionStatus == null
                ? null
                : () => _reviewException(row),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _quoteList(
    Set<String> bookedItems,
  ) => FutureBuilder<List<AppraisalRecord>>(
    future: _quotes,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _ErrorPanel(
          message: appraisalErrorMessage(snapshot.error!),
          onRetry: _refresh,
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.data!.isEmpty) {
        return _EmptyActivity(
          icon: AppIcons.quote,
          title: 'No estimates yet',
          detail: 'Choose a device to see an indicative buyback amount.',
          actionLabel: 'Get an estimate',
          onBook: () => widget.onBook(null),
        );
      }
      return Column(
        children: [
          for (final quote in snapshot.data!) ...[
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    quote.deviceName,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    quote.estimatedPrice == null
                        ? 'No saved estimate'
                        : 'RM ${quote.estimatedPrice!.toStringAsFixed(0)} estimated',
                    style: const TextStyle(
                      color: AppColors.green,
                      fontWeight: FontWeight.w900,
                      fontSize: 18,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${quote.appraisedAt.day}/${quote.appraisedAt.month}/${quote.appraisedAt.year} · Final price after inspection',
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12,
                    ),
                  ),
                  if (quote.itemId != null &&
                      quote.hasEstimate &&
                      !bookedItems.contains(quote.itemId)) ...[
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: () => widget.onBook(quote),
                      icon: const Icon(AppIcons.calendar),
                      label: const Text('Book this device'),
                    ),
                  ],
                  if (bookedItems.contains(quote.itemId))
                    const Text(
                      'Pickup already requested',
                      style: TextStyle(color: AppColors.muted, fontSize: 12),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
        ],
      );
    },
  );
}

class _BookingCard extends StatelessWidget {
  const _BookingCard({
    required this.booking,
    required this.busy,
    this.onCancel,
    this.onReschedule,
    this.onTrack,
    this.onReview,
    this.onException,
  });

  final BookingAppointment booking;
  final bool busy;
  final VoidCallback? onCancel;
  final VoidCallback? onReschedule;
  final VoidCallback? onTrack;
  final VoidCallback? onReview;
  final VoidCallback? onException;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                booking.deviceName ?? 'Device pickup',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            StatusBadge(
              _statusName(booking.bookingStatus),
              color: _statusColor(booking.bookingStatus),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _DetailLine(
          AppIcons.calendarEvent,
          '${booking.pickupDate.day}/${booking.pickupDate.month}/${booking.pickupDate.year} · ${booking.pickupTime.replaceAll('-', ' - ')}',
        ),
        const SizedBox(height: 6),
        _DetailLine(AppIcons.mapPin, booking.pickupAddress),
        if (booking.estimatedPrice != null) ...[
          const SizedBox(height: 6),
          _DetailLine(
            AppIcons.quote,
            'Estimated RM ${booking.estimatedPrice!.toStringAsFixed(0)}',
          ),
        ],
        if (booking.finalPrice != null) ...[
          const SizedBox(height: 6),
          _DetailLine(
            AppIcons.badgeCheck,
            'Final RM ${booking.finalPrice!.toStringAsFixed(0)}',
          ),
        ],
        if (onTrack != null) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: onTrack,
            icon: const Icon(AppIcons.mapPin),
            label: const Text('Track collector'),
          ),
        ],
        if (onReview != null) ...[
          const SizedBox(height: 9),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: onReview,
              icon: Icon(
                booking.inspectionStatus == 'pending_customer'
                    ? AppIcons.checklist
                    : AppIcons.review,
              ),
              label: Text(
                booking.inspectionStatus == 'pending_customer'
                    ? 'Review final offer'
                    : 'View inspection and rate',
              ),
            ),
          ),
        ],
        if (onException != null) ...[
          const SizedBox(height: 9),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: onException,
              icon: const Icon(AppIcons.report),
              label: Text(
                booking.exceptionStatus == 'awaiting_customer'
                    ? 'Respond to visit report'
                    : 'View visit report',
              ),
            ),
          ),
        ],
        if (onCancel != null || onReschedule != null) ...[
          const Divider(height: 24),
          Row(
            children: [
              if (onReschedule != null)
                TextButton.icon(
                  onPressed: busy ? null : onReschedule,
                  icon: const Icon(AppIcons.calendarEdit),
                  label: const Text('Reschedule'),
                ),
              const Spacer(),
              if (onCancel != null)
                TextButton(
                  onPressed: busy ? null : onCancel,
                  child: const Text('Cancel'),
                ),
            ],
          ),
        ],
      ],
    ),
  );
}

class _DetailLine extends StatelessWidget {
  const _DetailLine(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 17, color: AppColors.muted),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          text,
          style: const TextStyle(color: AppColors.muted, height: 1.3),
        ),
      ),
    ],
  );
}

class _EmptyActivity extends StatelessWidget {
  const _EmptyActivity({
    required this.icon,
    required this.title,
    required this.detail,
    required this.actionLabel,
    required this.onBook,
  });
  final IconData icon;
  final String title;
  final String detail;
  final String actionLabel;
  final VoidCallback onBook;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        SoftIcon(icon: icon, color: AppColors.green, size: 72),
        const SizedBox(height: 14),
        Text(
          title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 5),
        Text(
          detail,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.muted),
        ),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: onBook,
          icon: const Icon(AppIcons.quote),
          label: Text(actionLabel),
        ),
      ],
    ),
  );
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      children: [
        Text(message, style: const TextStyle(color: AppColors.red)),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: onRetry,
          icon: const Icon(AppIcons.refresh),
          label: const Text('Retry'),
        ),
      ],
    ),
  );
}

String _statusName(String status) => switch (status) {
  'pending' => 'Pending',
  'confirmed' => 'Confirmed',
  'assigned' => 'Assigned',
  'en_route' => 'On the way',
  'arrived' => 'Arrived',
  'awaiting_customer' => 'Review offer',
  'exception_review' => 'Visit under review',
  'completed' => 'Completed',
  'cancelled' => 'Cancelled',
  'rejected' => 'Declined',
  _ => status,
};

Color _statusColor(String status) => switch (status) {
  'completed' || 'confirmed' => AppColors.green,
  'assigned' || 'en_route' || 'arrived' => AppColors.blue,
  'cancelled' || 'rejected' => AppColors.red,
  _ => AppColors.amber,
};
