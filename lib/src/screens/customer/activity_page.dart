import '../../widgets/collector_work_photo.dart';
import '../../models/collector_schedule.dart'
    show CustomerPickupWindow, kualaLumpurToday;
import 'package:ecocycle/src/widgets/app_notice.dart';
import '../shared/buyback_payment_page.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/appraisal_data.dart';
import '../../models/booking_data.dart';
import '../../models/service_flow_data.dart';
import '../../services/appraisal_store.dart';
import '../../services/booking_store.dart';
import '../../services/document_store.dart';
import '../../services/wipe_certificate_pdf.dart';
import '../../services/handover_qr.dart';
import '../../services/pickup_exception_store.dart';
import '../../services/pickup_tracking_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/moments.dart';
import '../../widgets/qr_code_view.dart';
import 'collection_review_page.dart';
import 'live_tracking_page.dart';
import 'pickup_exception_page.dart';

enum BookingDetailView { overview, handover, certificate }

class ActivityPage extends StatefulWidget {
  const ActivityPage({
    super.key,
    required this.active,
    required ValueChanged<AppraisalRecord?> this.onBook,
    this.bookingStore,
    this.appraisalStore,
    this.trackingStore,
    this.exceptionStore,
    this.documentStore,
  }) : focusedBookingId = null,
       detailView = BookingDetailView.overview;

  const ActivityPage.booking({
    super.key,
    required String bookingId,
    this.detailView = BookingDetailView.overview,
    this.bookingStore,
    this.trackingStore,
    this.exceptionStore,
    this.documentStore,
  }) : focusedBookingId = bookingId,
       active = true,
       onBook = null,
       appraisalStore = null;

  final String? focusedBookingId;
  final BookingDetailView detailView;
  final bool active;
  final ValueChanged<AppraisalRecord?>? onBook;
  final BookingStore? bookingStore;
  final DocumentStore? documentStore;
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
      _bookings = bookingStore.watch(bookingId: widget.focusedBookingId);
      if (widget.focusedBookingId == null) {
        _quotes = appraisalStore.recent(limit: 50);
      }
    });
  }

  Future<void> _pullToRefresh() async {
    if (_busyId != null) return;
    if (_tab == 1 && widget.focusedBookingId == null) {
      setState(() => _quotes = appraisalStore.recent(limit: 50));
      await waitForPageRead(_quotes!);
    } else {
      await refreshPageStream(
        bookingStore.watch(bookingId: widget.focusedBookingId),
        (stream) => setState(() => _bookings = stream),
      );
    }
  }

  Future<void> _cancel(BookingAppointment booking) async {
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (context) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Keep booking'),
        ),
        title: const Text('Cancel pickup?'),
        content: const Text(
          'This pickup request will be cancelled. You can book the device again later.',
        ),
        actions: [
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
    final note = await showEcoDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => EcoDialog(
          form: true,
          cancelAction: TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Keep pickup'),
          ),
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
    final today = kualaLumpurToday();
    final window = CustomerPickupWindow(today);
    final date = await showDatePicker(
      context: context,
      currentDate: today,
      initialDate: window.clamp(booking.pickupDate),
      firstDate: window.first,
      lastDate: window.last,
      helpText: 'New pickup date',
    );
    if (date == null || !mounted) return;
    var availability = const <String, SlotAvailability>{};
    try {
      availability = {
        for (final row in await bookingStore.slotAvailability(
          date,
          pickupPoint: booking.pickupPoint,
        ))
          row.slot: row,
      };
    } catch (_) {
      if (mounted) {
        _showMessage('Unable to check service availability. Please try again.');
      }
      return;
    }
    if (!mounted) return;
    final slot = await showEcoSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const EcoSheetHeader('Choose a new time slot'),
              ...pickupSlots.map((value) {
                final current =
                    value == booking.pickupTime &&
                    DateUtils.isSameDay(date, booking.pickupDate);
                final full = !current && (availability[value]?.full ?? true);
                return ListTile(
                  enabled: !full,
                  title: Text(value.replaceAll('-', ' - ')),
                  subtitle: full
                      ? Text(availability[value]?.reason ?? 'Fully booked')
                      : null,
                  trailing: value == booking.pickupTime
                      ? Icon(AppIcons.check, color: context.colors.green)
                      : null,
                  onTap: () => Navigator.pop(sheetContext, value),
                );
              }),
              const SizedBox(height: 8),
            ],
          ),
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

  void _showMessage(String value) => AppNotice.show(context, value);

  Future<void> _newHandoverCode(BookingAppointment booking) async {
    setState(() => _busyId = booking.bookingId);
    try {
      await bookingStore.refreshHandoverCode(booking.bookingId);
      if (!mounted) return;
      _showMessage('New handover code ready.');
      _refresh();
    } catch (error) {
      if (mounted) _showMessage(bookingErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _showCertificate(BookingAppointment booking) =>
      showEcoDialog<void>(
        context: context,
        builder: (context) => EcoDialog(
          scrollable: true,
          icon: Icon(
            AppIcons.shieldCheck,
            color: context.colors.green,
            size: 34,
          ),
          title: const Text('Data wipe certificate'),
          content: _certificateDetails(booking),
        ),
      );

  Widget _certificateDetails(BookingAppointment booking) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        'EcoCycle confirms this device was factory reset and its user '
        'data erased before refurbishment.',
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 12),
      InfoRow(label: 'Booking', value: booking.reference),
      InfoRow(label: 'Device', value: booking.deviceName ?? 'Device'),
      if (booking.handover?.deviceSerial != null)
        InfoRow(label: 'Serial / IMEI', value: booking.handover!.deviceSerial!),
      InfoRow(
        label: 'Consent given',
        value: formatDayTime(booking.wipeConsent!.consentedAt),
      ),
      InfoRow(
        label: 'Wipe started',
        value: recordedWipeTime(booking.wipeConsent!.wipeStartedAt),
      ),
      InfoRow(
        label: 'Wipe completed',
        value: recordedWipeTime(booking.wipeConsent!.wipeCompletedAt),
      ),
      InfoRow(
        label: 'Certificate issued',
        value: formatDayTime(booking.wipeConsent!.certifiedAt!),
      ),
      if (booking.wipeConsent!.wipeNote case final note? when note.isNotEmpty)
        InfoRow(label: 'Wipe note', value: note),
      const SizedBox(height: 12),
      _CertificateDownload(booking: booking, store: widget.documentStore),
    ],
  );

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
    if (widget.focusedBookingId != null) {
      return AppPage(
        onRefresh: _pullToRefresh,
        maxWidth: 480,
        children: [
          StreamBuilder<List<BookingAppointment>>(
            stream: _bookings,
            builder: (_, snapshot) => _bookingList(snapshot),
          ),
        ],
      );
    }
    return AppPage(
      onRefresh: _pullToRefresh,
      maxWidth: 480,
      children: [
        ScreenTitle(
          title: 'Activity',
          subtitle: 'Your quotes and home collections',
          trailing: IconButton(
            tooltip: 'Refresh activity',
            onPressed: _refresh,
            icon: Icon(AppIcons.refresh, color: context.colors.green),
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
      return const SkeletonCards(count: 2, height: 148);
    }
    final id = widget.focusedBookingId;
    final rows = snapshot.data!
        .where((row) => id == null || row.bookingId == id)
        .toList();
    if (id != null) {
      if (rows.isEmpty) {
        return _ErrorPanel(
          message: 'This booking is no longer available to you.',
          onRetry: _refresh,
        );
      }
      final booking = rows.single;
      if (widget.detailView == BookingDetailView.certificate &&
          booking.wipeConsent?.certificateIssued == true) {
        return SurfaceCard(child: _certificateDetails(booking));
      }
      if (widget.detailView == BookingDetailView.handover &&
          booking.showsHandoverCode &&
          !booking.handover!.verified) {
        return SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                booking.deviceName ?? 'Device',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(booking.reference),
              const SizedBox(height: 12),
              _HandoverCodeBox(
                bookingId: id,
                handover: booking.handover!,
                busy: _busyId == id,
                onNewCode: () => _newHandoverCode(booking),
              ),
            ],
          ),
        );
      }
    }
    if (rows.isEmpty) {
      return _EmptyActivity(
        icon: AppIcons.calendar,
        title: 'No pickups yet',
        detail: 'Start with a device estimate, then choose a pickup slot.',
        actionLabel: 'Start an estimate',
        onBook: () => widget.onBook!(null),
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
            onNewCode: row.showsHandoverCode
                ? () => _newHandoverCode(row)
                : null,
            onCertificate: row.wipeConsent?.certificateIssued != true
                ? null
                : () => _showCertificate(row),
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
        return const SkeletonCards(count: 2, height: 148);
      }
      if (snapshot.data!.isEmpty) {
        return _EmptyActivity(
          icon: AppIcons.quote,
          title: 'No estimates yet',
          detail: 'Choose a device to see an indicative buyback amount.',
          actionLabel: 'Get an estimate',
          onBook: () => widget.onBook!(null),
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
                    style: TextStyle(
                      color: context.colors.green,
                      fontWeight: FontWeight.w900,
                      fontSize: 18,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${formatDay(quote.appraisedAt)} · Final price after inspection',
                    style: TextStyle(color: context.colors.muted, fontSize: 12),
                  ),
                  if (quote.hasEstimate &&
                      !bookedItems.contains(quote.itemId)) ...[
                    const SizedBox(height: 3),
                    Text(
                      quoteExpired(quote.appraisedAt)
                          ? 'Expired ${formatDayTime(quoteValidUntil(quote.appraisedAt))} · get a new estimate to book'
                          : 'Valid until ${formatDayTime(quoteValidUntil(quote.appraisedAt))}',
                      style: TextStyle(
                        color: quoteExpired(quote.appraisedAt)
                            ? context.colors.red
                            : context.colors.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                  if (quote.itemId != null &&
                      quote.hasEstimate &&
                      !quoteExpired(quote.appraisedAt) &&
                      !bookedItems.contains(quote.itemId)) ...[
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: () => widget.onBook!(quote),
                      icon: const Icon(AppIcons.calendar),
                      label: const Text('Book this device'),
                    ),
                  ],
                  if (bookedItems.contains(quote.itemId))
                    Text(
                      'Pickup already requested',
                      style: TextStyle(
                        color: context.colors.muted,
                        fontSize: 12,
                      ),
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
    this.onNewCode,
    this.onCertificate,
  });

  final BookingAppointment booking;
  final bool busy;
  final VoidCallback? onCancel;
  final VoidCallback? onReschedule;
  final VoidCallback? onTrack;
  final VoidCallback? onReview;
  final VoidCallback? onException;
  final VoidCallback? onNewCode;
  final VoidCallback? onCertificate;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  booking.deviceName ?? 'Device pickup',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  booking.reference,
                  style: TextStyle(
                    color: context.colors.muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            StatusBadge(
              booking.inspectionStatus == 'accepted' &&
                      booking.bookingStatus == 'awaiting_customer'
                  ? 'Cash handover'
                  : _statusName(booking.bookingStatus),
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
        InfoRow(label: 'Address', value: booking.pickupAddress),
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
        if (booking.payout case final payout?) ...[
          const SizedBox(height: 6),
          InfoRow(
            label: 'Payout',
            value: payout.paid
                ? 'Payment recorded ${formatRm(payout.amount ?? 0)} · ${payout.destination} · ${payout.payoutRef}'
                : '${payout.destination} · ${payoutStatusLabel(payout.status)}',
          ),
          if (payout.status == 'paid' || payout.status == 'pending')
            OutlinedButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) =>
                      BuybackPaymentPage(bookingId: booking.bookingId),
                ),
              ),
              icon: const Icon(Icons.receipt_long_outlined),
              label: Text(
                payout.paid && payout.method != PayoutMethod.cash
                    ? 'Review transfer & receipt'
                    : payout.paid
                    ? 'View payout receipt'
                    : 'View payment progress',
              ),
            ),
        ],
        if (booking.wipeConsent case final wipe?) ...[
          const SizedBox(height: 6),
          InfoRow(
            label: 'Data wipe',
            value: wipe.statusLabel(bookingStatus: booking.bookingStatus),
          ),
        ],
        if (booking.handover?.verified ?? false) ...[
          const SizedBox(height: 6),
          _DetailLine(
            AppIcons.badgeCheck,
            'Handover verified${booking.handover!.deviceSerial == null ? '' : ' · Serial ${booking.handover!.deviceSerial}'}',
          ),
        ],
        if (booking.collectorName case final name?) ...[
          const SizedBox(height: 12),
          PickupCollectorIdentity(
            name: name,
            vehicle: booking.collectorVehicle,
            photo: booking.collectorPhoto,
            handover: booking.showsHandoverCode && !booking.handover!.verified,
          ),
        ],
        if (booking.showsHandoverCode && !booking.handover!.verified) ...[
          const SizedBox(height: 12),
          _HandoverCodeBox(
            bookingId: booking.bookingId,
            handover: booking.handover!,
            busy: busy,
            onNewCode: onNewCode,
          ),
        ],
        if (onCertificate != null) ...[
          const SizedBox(height: 9),
          OutlinedButton.icon(
            onPressed: onCertificate,
            icon: const Icon(AppIcons.shieldCheck),
            label: const Text('View wipe certificate'),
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
                    : const {
                        'pending_admin',
                        'revision_required',
                      }.contains(booking.inspectionStatus)
                    ? 'Inspection price under review'
                    : booking.payout?.issueOpen == true
                    ? 'View payment enquiry'
                    : booking.inspectionStatus == 'accepted' &&
                          !booking.hasFeedback &&
                          (booking.bookingStatus == 'awaiting_customer' ||
                              (booking.payout?.method == PayoutMethod.cash &&
                                  booking.payout?.paid == true &&
                                  booking.payout?.acknowledged != true))
                    ? (booking.payout?.paid == true
                          ? 'Confirm cash received'
                          : 'View cash handover')
                    : booking.inspectionReviewLabel,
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
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 8,
            children: [
              if (onReschedule != null)
                TextButton.icon(
                  onPressed: busy ? null : onReschedule,
                  icon: const Icon(AppIcons.calendarEdit),
                  label: const Text('Reschedule'),
                ),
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

/// The 6-digit code the customer shows the collector at the door.
class _HandoverCodeBox extends StatelessWidget {
  const _HandoverCodeBox({
    required this.bookingId,
    required this.handover,
    required this.busy,
    this.onNewCode,
  });

  final String bookingId;
  final HandoverStatus handover;
  final bool busy;
  final VoidCallback? onNewCode;

  @override
  Widget build(BuildContext context) {
    final code = handover.code!;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: context.colors.greenSoft.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.green.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Handover code',
                  style: TextStyle(
                    color: context.colors.greenDeep,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${code.substring(0, 3)} ${code.substring(3)}',
                  key: const Key('handover-code'),
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 3,
                    color: context.colors.ink,
                  ),
                ),
                Text(
                  handover.locked
                      ? 'Too many wrong tries. Tap New code and show it again.'
                      : 'Show this to your collector at the door. '
                            'Never share it by phone or message.',
                  style: TextStyle(
                    color: handover.locked
                        ? context.colors.red
                        : context.colors.muted,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton.icon(
                key: const Key('show-handover-qr'),
                onPressed: handover.locked
                    ? null
                    : () => showEcoDialog<void>(
                        context: context,
                        builder: (_) =>
                            _HandoverQrDialog(bookingId: bookingId, code: code),
                      ),
                icon: const Icon(AppIcons.qr, size: 18),
                label: const Text('Show QR'),
              ),
              TextButton(
                onPressed: busy ? null : onNewCode,
                child: const Text('New code'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HandoverQrDialog extends StatelessWidget {
  const _HandoverQrDialog({required this.bookingId, required this.code});

  final String bookingId;
  final String code;

  @override
  Widget build(BuildContext context) => EcoDialog(
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Done'),
    ),
    title: const Text('Handover QR code'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        QrCodeView(data: handoverQrPayload(bookingId, code), size: 230),
        const SizedBox(height: 12),
        Text(
          '${code.substring(0, 3)} ${code.substring(3)}',
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w900,
            letterSpacing: 3,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Let your collector scan this at the door, or read out the code. '
          '${bookingRef(bookingId)}',
          textAlign: TextAlign.center,
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
      ],
    ),
    actions: [],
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
      Icon(icon, size: 17, color: context.colors.muted),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          text,
          style: TextStyle(color: context.colors.muted, height: 1.3),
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
          style: TextStyle(color: context.colors.muted),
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
        Text(message, style: TextStyle(color: context.colors.red)),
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

class _CertificateDownload extends StatefulWidget {
  const _CertificateDownload({required this.booking, this.store});
  final BookingAppointment booking;
  final DocumentStore? store;

  @override
  State<_CertificateDownload> createState() => _CertificateDownloadState();
}

class _CertificateDownloadState extends State<_CertificateDownload> {
  bool _preparing = false;
  String? _feedback;

  Future<void> _download() async {
    if (_preparing) return;
    setState(() {
      _preparing = true;
      _feedback = null;
    });
    String message;
    try {
      final booking = widget.booking;
      final store =
          widget.store ?? SupabaseDocumentStore(Supabase.instance.client);
      await store.saveAndOpen(
        'certificates/EcoCycle-Wipe-${booking.bookingId}.pdf',
        await buildWipeCertificatePdf(booking),
        'application/pdf',
      );
      message = 'PDF opened. You can save a copy in the viewer.';
    } catch (error) {
      message = documentErrorMessage(error);
    }
    if (!mounted) return;
    setState(() {
      _preparing = false;
      _feedback = message;
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FilledButton.icon(
        onPressed: _preparing ? null : _download,
        icon: const Icon(Icons.download_outlined),
        label: Text(_preparing ? 'Preparing PDF…' : 'Download certificate PDF'),
      ),
      if (_feedback case final feedback?) ...[
        const SizedBox(height: 8),
        Semantics(liveRegion: true, child: Text(feedback)),
      ],
    ],
  );
}
