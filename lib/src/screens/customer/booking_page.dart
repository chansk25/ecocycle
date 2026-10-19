import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:latlong2/latlong.dart';

import '../../models/account_data.dart';
import '../../models/appraisal_data.dart';
import '../../services/account_store.dart';
import '../../services/appraisal_store.dart';
import '../../services/booking_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import 'appraisal_page.dart';
import 'pickup_map_picker.dart';

class BookingPage extends StatefulWidget {
  const BookingPage({
    super.key,
    required this.active,
    required this.onBooked,
    required this.onOpenProfile,
    this.requestedQuote,
    this.requestVersion = 0,
    this.accountStore,
    this.appraisalStore,
    this.bookingStore,
  });

  final bool active;
  final ValueChanged<String> onBooked;
  final VoidCallback onOpenProfile;
  final AppraisalRecord? requestedQuote;
  final int requestVersion;
  final AccountStore? accountStore;
  final AppraisalStore? appraisalStore;
  final BookingStore? bookingStore;

  @override
  State<BookingPage> createState() => _BookingPageState();
}

class _BookingPageState extends State<BookingPage> {
  AppraisalRecord? _quote;
  int _flowVersion = 0;

  @override
  void initState() {
    super.initState();
    _quote = widget.requestedQuote;
  }

  @override
  void didUpdateWidget(covariant BookingPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A request without a quote only opens the estimate step; it must not
    // wipe an estimate the customer is still filling in.
    if (widget.requestVersion != oldWidget.requestVersion) {
      _quote = widget.requestedQuote;
    }
  }

  void _booked(String bookingId) {
    setState(() {
      _quote = null;
      _flowVersion++;
    });
    widget.onBooked(bookingId);
  }

  @override
  Widget build(BuildContext context) => IndexedStack(
    index: _quote == null ? 0 : 1,
    children: [
      AppraisalPage(
        key: ValueKey(_flowVersion),
        active: widget.active && _quote == null,
        store: widget.appraisalStore,
        onContinue: (record) => setState(() => _quote = record),
      ),
      if (_quote == null)
        const SizedBox.shrink()
      else
        _AppointmentForm(
          key: ValueKey(_quote!.appraisalId),
          quote: _quote!,
          active: widget.active,
          store: widget.bookingStore,
          accountStore: widget.accountStore,
          onBack: () => setState(() => _quote = null),
          onBooked: _booked,
          onOpenProfile: widget.onOpenProfile,
        ),
    ],
  );
}

class _AppointmentForm extends StatefulWidget {
  const _AppointmentForm({
    super.key,
    required this.quote,
    required this.active,
    required this.store,
    required this.accountStore,
    required this.onBack,
    required this.onBooked,
    required this.onOpenProfile,
  });

  final AppraisalRecord quote;
  final bool active;
  final BookingStore? store;
  final AccountStore? accountStore;
  final VoidCallback onBack;
  final ValueChanged<String> onBooked;
  final VoidCallback onOpenProfile;

  @override
  State<_AppointmentForm> createState() => _AppointmentFormState();
}

class _AppointmentFormState extends State<_AppointmentForm> {
  final _formKey = GlobalKey<FormState>();
  final _address = TextEditingController();
  DateTime? _date;
  String? _slot;
  String? _accountError;
  String? _savedAddress;
  LatLng? _pickupPoint;
  String? _suggestedAddress;
  bool _loadingAccount = true;
  bool _acknowledged = false;
  bool _saving = false;

  BookingStore get store =>
      widget.store ?? SupabaseBookingStore(Supabase.instance.client);

  @override
  void initState() {
    super.initState();
    _loadAddress();
  }

  @override
  void didUpdateWidget(covariant _AppointmentForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _loadAddress();
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _loadAddress() async {
    setState(() {
      _loadingAccount = true;
      _accountError = null;
    });
    try {
      final AccountDetails account =
          await (widget.accountStore ??
                  SupabaseAccountStore(Supabase.instance.client))
              .load();
      if (!mounted) return;
      final savedAddress =
          account.customer.defaultAddress ?? account.user.address ?? '';
      if (_address.text.trim().isEmpty || _address.text == _savedAddress) {
        _address.text = savedAddress;
        _pickupPoint = account.customer.pickupPoint;
      }
      _savedAddress = savedAddress;
    } catch (error) {
      if (mounted) setState(() => _accountError = accountErrorMessage(error));
    } finally {
      if (mounted) setState(() => _loadingAccount = false);
    }
  }

  Future<void> _pickDate() async {
    final tomorrow = DateUtils.dateOnly(
      DateTime.now().add(const Duration(days: 1)),
    );
    final date = await showDatePicker(
      context: context,
      initialDate: _date ?? tomorrow,
      firstDate: tomorrow,
      lastDate: DateUtils.dateOnly(
        DateTime.now().add(const Duration(days: 30)),
      ),
      helpText: 'Preferred pickup date',
    );
    if (mounted && date != null) setState(() => _date = date);
  }

  Future<void> _pickPoint() async {
    final selection = await Navigator.of(context).push<PickupMapSelection>(
      MaterialPageRoute(
        builder: (_) => PickupMapPicker(initialPoint: _pickupPoint),
      ),
    );
    if (mounted && selection != null) {
      setState(() {
        _pickupPoint = selection.point;
        _suggestedAddress = pinAddressSuggestion(
          _address,
          selection.suggestedAddress,
        );
      });
      if (selection.lookupFailed || selection.suggestedAddress == null) {
        _showMessage(
          'No address found for this pin. Check the address before booking.',
        );
      }
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_date == null || _slot == null) {
      _showMessage('Choose a pickup date and time slot.');
      return;
    }
    if (!_acknowledged) {
      _showMessage('Confirm that the quote is provisional.');
      return;
    }
    if (_pickupPoint == null) {
      _showMessage('Select the pickup point on the map.');
      return;
    }
    if (widget.quote.itemId == null) {
      _showMessage(
        'This quote cannot be booked. Please create a new estimate.',
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final bookingId = await store.create(
        itemId: widget.quote.itemId!,
        pickupAddress: _address.text,
        pickupPoint: _pickupPoint!,
        pickupDate: _date!,
        pickupTime: _slot!,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Pickup requested. You can follow its status in Activity.',
          ),
        ),
      );
      widget.onBooked(bookingId);
    } catch (error) {
      if (mounted) _showMessage(bookingErrorMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showMessage(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) => AppPage(
    maxWidth: 480,
    children: [
      Row(
        children: [
          IconButton(
            tooltip: 'Back to estimate',
            onPressed: _saving ? null : widget.onBack,
            icon: const Icon(AppIcons.arrowLeft),
          ),
          const SizedBox(width: 4),
          const Expanded(
            child: ScreenTitle(
              title: 'Arrange pickup',
              subtitle: 'Your device estimate is ready',
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      const _StepBanner(),
      const SizedBox(height: 20),
      SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.quote.deviceName,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 8),
            Text(
              widget.quote.estimatedPrice == null
                  ? 'Estimate unavailable'
                  : 'Estimated buyback  RM ${widget.quote.estimatedPrice!.toStringAsFixed(0)}',
              style: const TextStyle(
                color: AppColors.green,
                fontSize: 18,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 7),
            const Text(
              'Indicative amount only. The final offer follows an in-person inspection.',
              style: TextStyle(color: AppColors.muted, height: 1.35),
            ),
          ],
        ),
      ),
      if (widget.quote.cautions.isNotEmpty) ...[
        const SizedBox(height: 12),
        SurfaceCard(
          color: AppColors.amberSoft,
          child: Text(
            widget.quote.cautions.join('\n\n'),
            style: const TextStyle(color: AppColors.ink, height: 1.35),
          ),
        ),
      ],
      const SizedBox(height: 24),
      const Text(
        'Pickup details',
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
      ),
      const SizedBox(height: 12),
      Form(
        key: _formKey,
        child: TextFormField(
          key: const Key('booking-address'),
          controller: _address,
          maxLength: 255,
          minLines: 2,
          maxLines: 3,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Pickup address',
            hintText: 'House number, street, postcode and city',
            prefixIcon: Icon(AppIcons.mapPin),
            alignLabelWithHint: true,
          ),
          validator: (value) => (value?.trim().length ?? 0) < 10
              ? 'Enter a complete pickup address.'
              : null,
          onChanged: (_) => setState(() {}),
        ),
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
      if (_loadingAccount) const LinearProgressIndicator(),
      if (_accountError != null) ...[
        Text(_accountError!, style: const TextStyle(color: AppColors.red)),
        TextButton.icon(
          onPressed: _loadAddress,
          icon: const Icon(AppIcons.refresh),
          label: const Text('Retry saved address'),
        ),
      ],
      TextButton.icon(
        onPressed: widget.onOpenProfile,
        icon: const Icon(AppIcons.editLocation),
        label: const Text('Manage default address in Me'),
      ),
      OutlinedButton.icon(
        key: const Key('booking-pickup-point'),
        onPressed: _pickPoint,
        icon: const Icon(AppIcons.mapPin),
        label: Text(
          _pickupPoint == null
              ? 'Select pickup point on map'
              : 'Pickup point selected · Edit',
        ),
      ),
      if (_pickupPoint == null)
        const Padding(
          padding: EdgeInsets.only(top: 7),
          child: Text(
            'A map point is required for collector navigation and live tracking.',
            style: TextStyle(color: AppColors.muted, fontSize: 12),
          ),
        ),
      const SizedBox(height: 14),
      OutlinedButton.icon(
        key: const Key('booking-date'),
        onPressed: _pickDate,
        icon: const Icon(AppIcons.calendar),
        label: Text(
          _date == null
              ? 'Choose pickup date'
              : '${_date!.day}/${_date!.month}/${_date!.year}',
        ),
      ),
      const SizedBox(height: 18),
      const Text(
        'Preferred time slot',
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: pickupSlots
            .map(
              (slot) => ChoiceChip(
                label: Text(slot.replaceAll('-', ' - ')),
                selected: _slot == slot,
                onSelected: (_) => setState(() => _slot = slot),
              ),
            )
            .toList(),
      ),
      const SizedBox(height: 8),
      const Text(
        'The selected slot is a request until EcoCycle confirms it.',
        style: TextStyle(color: AppColors.muted, fontSize: 12),
      ),
      const SizedBox(height: 14),
      CheckboxListTile(
        value: _acknowledged,
        onChanged: (value) => setState(() => _acknowledged = value ?? false),
        title: const Text(
          'I understand the estimate may change after inspection.',
        ),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
      ),
      const SizedBox(height: 14),
      FilledButton.icon(
        key: const Key('confirm-booking'),
        onPressed: _saving ? null : _submit,
        icon: _saving
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : const Icon(AppIcons.checkCircle),
        label: Text(_saving ? 'Requesting...' : 'Request home pickup'),
      ),
    ],
  );
}

class _StepBanner extends StatelessWidget {
  const _StepBanner();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Icon(AppIcons.checkCircleSolid, color: AppColors.green, size: 20),
      const SizedBox(width: 6),
      const Text(
        'Device',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
      const Expanded(child: Divider(indent: 8, endIndent: 8)),
      const Icon(AppIcons.checkCircleSolid, color: AppColors.green, size: 20),
      const SizedBox(width: 6),
      const Text(
        'Condition',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
      const Expanded(child: Divider(indent: 8, endIndent: 8)),
      const Icon(AppIcons.checkCircleSolid, color: AppColors.green, size: 20),
      const SizedBox(width: 6),
      const Text(
        'Quote',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
      const Expanded(child: Divider(indent: 8, endIndent: 8)),
      CircleAvatar(
        radius: 11,
        backgroundColor: AppColors.green,
        child: Text(
          '4',
          style: TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
      const SizedBox(width: 6),
      const Text(
        'Pickup',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
      ),
    ],
  );
}
