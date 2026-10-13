import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/appraisal_data.dart';
import '../../models/booking_data.dart';
import '../../services/appraisal_store.dart';
import '../../services/booking_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

class ActivityPage extends StatefulWidget {
  const ActivityPage({
    super.key,
    required this.active,
    required this.onBook,
    this.bookingStore,
    this.appraisalStore,
  });

  final bool active;
  final ValueChanged<AppraisalRecord?> onBook;
  final BookingStore? bookingStore;
  final AppraisalStore? appraisalStore;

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
                    ? const Icon(Icons.check, color: AppColors.green)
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
            icon: const Icon(Icons.refresh, color: AppColors.green),
          ),
        ),
        const SizedBox(height: 20),
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: 0,
              icon: Icon(Icons.local_shipping_outlined),
              label: Text('Pickups'),
            ),
            ButtonSegment(
              value: 1,
              icon: Icon(Icons.request_quote_outlined),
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
        icon: Icons.calendar_month_outlined,
        title: 'No pickups yet',
        detail: 'Start with a device estimate, then choose a pickup slot.',
        onBook: () => widget.onBook(null),
      );
    }
    return Column(
      children: [
        for (final row in rows) ...[
          _BookingCard(
            booking: row,
            busy: _busyId == row.bookingId,
            onCancel: row.canChange ? () => _cancel(row) : null,
            onReschedule: row.canChange ? () => _reschedule(row) : null,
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
          icon: Icons.request_quote_outlined,
          title: 'No estimates yet',
          detail: 'Choose a device to see an indicative buyback amount.',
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
                      icon: const Icon(Icons.calendar_month_outlined),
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
  });

  final BookingAppointment booking;
  final bool busy;
  final VoidCallback? onCancel;
  final VoidCallback? onReschedule;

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
          Icons.event_outlined,
          '${booking.pickupDate.day}/${booking.pickupDate.month}/${booking.pickupDate.year} · ${booking.pickupTime.replaceAll('-', ' - ')}',
        ),
        const SizedBox(height: 6),
        _DetailLine(Icons.location_on_outlined, booking.pickupAddress),
        if (booking.estimatedPrice != null) ...[
          const SizedBox(height: 6),
          _DetailLine(
            Icons.request_quote_outlined,
            'Estimated RM ${booking.estimatedPrice!.toStringAsFixed(0)}',
          ),
        ],
        if (booking.finalPrice != null) ...[
          const SizedBox(height: 6),
          _DetailLine(
            Icons.verified_outlined,
            'Final RM ${booking.finalPrice!.toStringAsFixed(0)}',
          ),
        ],
        if (booking.canChange) ...[
          const Divider(height: 24),
          Row(
            children: [
              TextButton.icon(
                onPressed: busy ? null : onReschedule,
                icon: const Icon(Icons.edit_calendar_outlined),
                label: const Text('Reschedule'),
              ),
              const Spacer(),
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
    required this.onBook,
  });
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onBook;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        Icon(icon, size: 42, color: AppColors.green),
        const SizedBox(height: 12),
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
          icon: const Icon(Icons.add),
          label: const Text('Book a pickup'),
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
          icon: const Icon(Icons.refresh),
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
