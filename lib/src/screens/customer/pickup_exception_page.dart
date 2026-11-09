import '../../widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/pickup_exception_data.dart';
import '../../models/service_flow_data.dart';
import '../../services/booking_store.dart';
import '../../services/onsite_collection_store.dart';
import '../../services/pickup_exception_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import 'pickup_map_picker.dart';

class PickupExceptionPage extends StatefulWidget {
  const PickupExceptionPage({
    super.key,
    required this.bookingId,
    this.store,
    this.ratingStore,
  });

  final String bookingId;
  final PickupExceptionStore? store;
  final OnsiteCollectionStore? ratingStore;

  @override
  State<PickupExceptionPage> createState() => _PickupExceptionPageState();
}

class _PickupExceptionPageState extends State<PickupExceptionPage> {
  PickupExceptionStore get store =>
      widget.store ?? SupabasePickupExceptionStore(Supabase.instance.client);
  OnsiteCollectionStore get ratingStore =>
      widget.ratingStore ??
      SupabaseOnsiteCollectionStore(Supabase.instance.client);

  Future<PickupExceptionCase?>? _case;
  bool _busy = false;
  int _processRating = 0;
  int _collectorRating = 0;
  String _comment = '';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() => setState(() {
    _case = store.customerDetails(widget.bookingId);
  });

  Future<void> _respond(String action) async {
    String? note;
    if (action == 'dispute') {
      note = await _askNote(
        title: 'Dispute this visit report',
        description: 'Explain what happened so Admin can review both sides.',
        action: 'Submit dispute',
      );
      if (note == null || !mounted) return;
    } else {
      final confirmed = await showEcoDialog<bool>(
        context: context,
        builder: (dialogContext) => EcoDialog(
          cancelAction: TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Review again'),
          ),
          title: const Text('Confirm no collection?'),
          content: const Text(
            'This booking will close without a sale or a final buyback price. '
            'No fee will be charged. You may book a new pickup afterwards.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Confirm cancellation'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await _run(() => store.customerRespond(widget.bookingId, action, note));
  }

  Future<String?> _askNote({
    required String title,
    required String description,
    required String action,
  }) async {
    var note = '';
    return showEcoDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => EcoDialog(
          form: true,
          cancelAction: TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Back'),
          ),
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(description),
                const SizedBox(height: 12),
                TextField(
                  maxLines: 4,
                  maxLength: 1000,
                  onChanged: (value) => update(() => note = value.trim()),
                  decoration: const InputDecoration(
                    labelText: 'Your explanation',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: note.length < 10
                  ? null
                  : () => Navigator.pop(dialogContext, note),
              child: Text(action),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _rate() async {
    if (_processRating == 0 || _collectorRating == 0) {
      _error(const PickupExceptionError('Rate both the visit and collector.'));
      return;
    }
    await _run(
      () => ratingStore.rate(
        widget.bookingId,
        processRating: _processRating,
        collectorRating: _collectorRating,
        comment: _comment,
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) _refresh();
    } catch (error) {
      _error(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _error(Object error) {
    if (!mounted) return;
    AppNotice.show(
      context,
      pickupExceptionErrorMessage(error),
      kind: NoticeKind.error,
    );
  }

  Future<void> _rebook(PickupExceptionCase visit) async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _RebookExceptionPage(visit: visit, store: store),
      ),
    );
    if (created == true && mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Visit report'),
      actions: [
        IconButton(
          tooltip: 'Refresh visit report',
          onPressed: _refresh,
          icon: const Icon(AppIcons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<PickupExceptionCase?>(
      future: _case,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return AppPage(
            maxWidth: 540,
            children: [
              SurfaceCard(
                child: Text(pickupExceptionErrorMessage(snapshot.error!)),
              ),
              TextButton.icon(
                onPressed: _refresh,
                icon: const Icon(AppIcons.refresh),
                label: const Text('Retry'),
              ),
            ],
          );
        }
        if (!snapshot.hasData) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: AppLoadingIndicator());
          }
          return AppPage(
            maxWidth: 540,
            children: const [
              SurfaceCard(child: Text('No visit exception was found.')),
            ],
          );
        }
        return _content(snapshot.data!);
      },
    ),
  );

  Widget _content(PickupExceptionCase visit) => AppPage(
    maxWidth: 540,
    children: [
      ScreenTitle(
        title: visit.deviceName,
        subtitle: pickupExceptionReason(visit.reasonCode),
      ),
      const SizedBox(height: 17),
      SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              visit.isClosed
                  ? pickupExceptionResolution(visit.resolution)
                  : visit.caseStatus == 'disputed'
                  ? 'Admin review pending'
                  : 'Your response is needed',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 10),
            InfoRow(
              stacked: true,
              label: 'Pickup address',
              value: visit.pickupAddress,
            ),
            InfoRow(label: 'Reported', value: formatDayTime(visit.reportedAt)),
            if (visit.collectorNote?.isNotEmpty == true)
              InfoRow(
                stacked: true,
                label: 'Collector report',
                value: visit.collectorNote!,
              ),
            if (visit.customerNote?.isNotEmpty == true)
              InfoRow(
                stacked: true,
                label: 'Your explanation',
                value: visit.customerNote!,
              ),
            if (visit.distanceToPickupMeters != null)
              InfoRow(
                label: 'Reported GPS distance',
                value:
                    '${visit.distanceToPickupMeters!.round()} m from pickup pin',
              ),
            if (visit.gpsAccuracyMeters != null)
              InfoRow(
                label: 'GPS accuracy',
                value: 'About +/-${visit.gpsAccuracyMeters!.round()} m',
              ),
            if (visit.adminNote?.isNotEmpty == true)
              InfoRow(
                stacked: true,
                label: 'Admin finding',
                value: visit.adminNote!,
              ),
          ],
        ),
      ),
      const SizedBox(height: 13),
      if (visit.contactAttempts.isNotEmpty)
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Logged contact attempts',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              for (final attempt in visit.contactAttempts)
                Text(
                  '${attempt.method} · '
                  '${TimeOfDay.fromDateTime(attempt.attemptedAt).format(context)}',
                ),
            ],
          ),
        ),
      const SizedBox(height: 12),
      Text(
        'A location reading and manually logged contact attempts support review; '
        'neither proves that a customer was absent.',
        style: TextStyle(color: context.colors.muted, fontSize: 12),
      ),
      if (visit.awaitingCustomer) ...[
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy ? null : () => _respond('confirm'),
            icon: const Icon(AppIcons.checkCircle),
            label: const Text('Confirm no collection'),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : () => _respond('dispute'),
            icon: const Icon(AppIcons.report),
            label: const Text('Dispute this report'),
          ),
        ),
      ],
      if (visit.isClosed) ...[
        const SizedBox(height: 17),
        if (visit.rebookedBookingId == null)
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : () => _rebook(visit),
              icon: const Icon(AppIcons.calendarEdit),
              label: const Text('Book a new pickup'),
            ),
          )
        else
          const SurfaceCard(
            child: Text('A replacement pickup has been requested.'),
          ),
        if (visit.reasonCode != 'customer_cancelled') ...[
          const SizedBox(height: 18),
          if (visit.processRating == null) ...[
            const Text(
              'Rate this visit',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
            _rating(
              'Collection process',
              _processRating,
              (value) => setState(() => _processRating = value),
            ),
            _rating(
              'Collector',
              _collectorRating,
              (value) => setState(() => _collectorRating = value),
            ),
            TextField(
              maxLines: 3,
              maxLength: 1000,
              onChanged: (value) => _comment = value,
              decoration: const InputDecoration(
                labelText: 'Comments (optional)',
              ),
            ),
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
                    value: '${visit.processRating}/5',
                  ),
                  InfoRow(
                    label: 'Collector rating',
                    value: '${visit.collectorRating}/5',
                  ),
                  if (visit.ratingComment?.isNotEmpty == true)
                    Text(visit.ratingComment!),
                ],
              ),
            ),
        ],
      ],
    ],
  );

  Widget _rating(String label, int value, ValueChanged<int> onChange) =>
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
            Row(
              children: [
                for (var score = 1; score <= 5; score++)
                  IconButton(
                    tooltip: '$label: $score stars',
                    onPressed: () => onChange(score),
                    icon: Icon(
                      score <= value ? AppIcons.starSolid : AppIcons.star,
                      color: context.colors.amber,
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
}

class _RebookExceptionPage extends StatefulWidget {
  const _RebookExceptionPage({required this.visit, required this.store});
  final PickupExceptionCase visit;
  final PickupExceptionStore store;

  @override
  State<_RebookExceptionPage> createState() => _RebookExceptionPageState();
}

class _RebookExceptionPageState extends State<_RebookExceptionPage> {
  late final TextEditingController _address = TextEditingController(
    text: widget.visit.pickupAddress,
  );
  // The previous visit's pin and address are kept; the customer can change
  // either before rebooking.
  late LatLng? _point = widget.visit.pickupPoint;
  String? _suggestedAddress;
  DateTime? _date;
  String? _slot;
  bool _busy = false;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _pickPoint() async {
    final selection = await Navigator.of(context).push<PickupMapSelection>(
      MaterialPageRoute(
        builder: (_) =>
            PickupMapPicker(initialPoint: _point ?? widget.visit.pickupPoint),
      ),
    );
    if (selection != null && mounted) {
      setState(() {
        _point = selection.point;
        _suggestedAddress = pinAddressSuggestion(
          _address,
          selection.suggestedAddress,
        );
      });
      final warning = selection.lookupWarning;
      if (warning != null) {
        AppNotice.show(context, warning);
      }
    }
  }

  Future<void> _pickDate() async {
    final tomorrow = DateUtils.dateOnly(
      DateTime.now().add(const Duration(days: 1)),
    );
    final date = await showDatePicker(
      context: context,
      initialDate: tomorrow,
      firstDate: tomorrow,
      lastDate: DateUtils.dateOnly(
        DateTime.now().add(const Duration(days: 30)),
      ),
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  Future<void> _submit() async {
    if (_address.text.trim().length < 10 ||
        _point == null ||
        _date == null ||
        _slot == null) {
      AppNotice.show(
        context,
        'Confirm the address, map point, date and time slot.',
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.store.rebook(
        bookingId: widget.visit.bookingId,
        address: _address.text,
        point: _point!,
        date: _date!,
        slot: _slot!,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        AppNotice.show(
          context,
          pickupExceptionErrorMessage(error),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('New pickup')),
    body: AppPage(
      maxWidth: 520,
      children: [
        ScreenTitle(
          title: widget.visit.deviceName,
          subtitle: 'Choose a new home collection appointment',
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _address,
          maxLength: 255,
          maxLines: 2,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Pickup address'),
        ),
        if (_suggestedAddress != null)
          AddressSuggestion(
            address: _suggestedAddress!,
            onUse: () => setState(() {
              _address.text = _suggestedAddress!;
              _suggestedAddress = null;
            }),
            onDismiss: () => setState(() => _suggestedAddress = null),
          ),
        OutlinedButton.icon(
          key: const Key('rebook-pickup-point'),
          onPressed: _pickPoint,
          icon: const Icon(AppIcons.mapPin),
          label: Text(
            _point == null
                ? 'Select pickup point'
                : _point == widget.visit.pickupPoint
                ? 'Previous pickup point · Change'
                : 'New pickup point selected · Change',
          ),
        ),
        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: _pickDate,
          icon: const Icon(AppIcons.calendarEvent),
          label: Text(
            _date == null
                ? 'Select pickup date'
                : '${_date!.day}/${_date!.month}/${_date!.year}',
          ),
        ),
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          initialValue: _slot,
          decoration: const InputDecoration(labelText: 'Pickup time'),
          items: [
            for (final slot in pickupSlots)
              DropdownMenuItem(
                value: slot,
                child: Text(slot.replaceAll('-', ' - ')),
              ),
          ],
          onChanged: (value) => setState(() => _slot = value),
        ),
        const SizedBox(height: 22),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy ? null : _submit,
            icon: const Icon(AppIcons.calendar),
            label: Text(_busy ? 'Requesting...' : 'Request new pickup'),
          ),
        ),
      ],
    ),
  );
}
