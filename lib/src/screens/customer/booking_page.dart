import '../../models/collector_schedule.dart'
    show CustomerPickupWindow, kualaLumpurToday;
import '../../widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:latlong2/latlong.dart';

import '../../models/account_data.dart';
import '../../models/appraisal_data.dart';
import '../../models/service_flow_data.dart';
import '../../services/account_store.dart';
import '../../services/appraisal_store.dart';
import '../../services/booking_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/motion.dart';
import 'appraisal_page.dart';
import 'booking_confirmation_page.dart';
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
  Widget build(BuildContext context) => TabSwitchTransition(
    index: _quote == null ? 0 : 1,
    child: IndexedStack(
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
    ),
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
  final _payoutFormKey = GlobalKey<FormState>();
  final _address = TextEditingController();
  final _accountName = TextEditingController();
  final _accountRef = TextEditingController();
  DateTime? _date;
  String? _slot;
  String? _accountError;
  bool _pickupEdited = false;
  LatLng? _pickupPoint;
  String? _suggestedAddress;
  bool _loadingAccount = true;
  bool _acknowledged = false;
  bool _saving = false;
  // Project 1 Figure 4.8 data-wipe consent.
  bool _dataRemoved = false;
  bool _resetAllowed = false;
  bool _wantsCertificate = false;
  PayoutMethod _payoutMethod = PayoutMethod.cash;
  String? _bank;
  Map<String, SlotAvailability> _slots = const {};
  bool _loadingSlots = false;
  String? _slotsError;
  int _slotRequest = 0;

  bool get _quoteExpired => quoteExpired(widget.quote.appraisedAt);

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
    _accountName.dispose();
    _accountRef.dispose();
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
      if (!_pickupEdited) {
        _address.text = savedAddress;
        _pickupPoint = account.customer.pickupPoint;
      }
      if (_accountName.text.trim().isEmpty) {
        _accountName.text = account.user.fullName;
      }
    } catch (error) {
      if (mounted) setState(() => _accountError = accountErrorMessage(error));
    } finally {
      if (mounted) {
        setState(() => _loadingAccount = false);
        if (_date != null) await _loadSlots(_date!);
      }
    }
  }

  Future<void> _pickDate() async {
    final window = CustomerPickupWindow(kualaLumpurToday());
    final date = await showDatePicker(
      context: context,
      initialDate: window.clamp(_date),
      firstDate: window.first,
      lastDate: window.last,
      helpText: 'Preferred pickup date',
    );
    if (!mounted || date == null) return;
    setState(() => _date = date);
    await _loadSlots(date);
  }

  /// Availability is advisory: the server checks capacity again on booking.
  Future<void> _loadSlots(DateTime date, {bool keepSelection = false}) async {
    final previous = keepSelection ? _slot : null;
    final request = ++_slotRequest;
    final point = _pickupPoint;
    setState(() {
      _loadingSlots = true;
      _slots = const {};
      _slot = previous;
      _slotsError = null;
    });
    try {
      final rows = await store.slotAvailability(date, pickupPoint: point);
      if (!mounted || request != _slotRequest || _date != date) return;
      setState(() {
        _slots = {for (final row in rows) row.slot: row};
        if (_slots[previous]?.full != false) _slot = null;
      });
    } catch (error) {
      if (mounted && request == _slotRequest) {
        setState(
          () => _slotsError =
              'Unable to check service in this area. Refresh availability and try again.',
        );
      }
    } finally {
      if (mounted && request == _slotRequest) {
        setState(() => _loadingSlots = false);
      }
    }
  }

  PayoutDetails _payoutDetails() => switch (_payoutMethod) {
    PayoutMethod.cash => const PayoutDetails.cash(),
    PayoutMethod.duitnow => PayoutDetails.duitnow(
      accountName: _accountName.text.trim(),
      accountRef: _normalizedAccountRef(_accountRef.text).toUpperCase(),
    ),
    PayoutMethod.bankTransfer => PayoutDetails.bank(
      accountName: _accountName.text.trim(),
      accountRef: _normalizedAccountRef(_accountRef.text),
      bankName: _bank!,
    ),
  };

  Future<void> _pickPoint() async {
    final selection = await Navigator.of(context).push<PickupMapSelection>(
      MaterialPageRoute(
        builder: (_) => PickupMapPicker(initialPoint: _pickupPoint),
      ),
    );
    if (mounted && selection != null) {
      setState(() {
        _pickupEdited = true;
        _pickupPoint = selection.point;
        _suggestedAddress = pinAddressSuggestion(
          _address,
          selection.suggestedAddress,
        );
      });
      if (_date != null) await _loadSlots(_date!);
      final warning = selection.lookupWarning;
      if (warning != null) _showMessage(warning);
    }
  }

  /// Checked without the form state: the page builds lazily, so a field
  /// scrolled far off-screen may not be mounted when Request is tapped.
  String? _addressError(String? value) => (value?.trim().length ?? 0) < 10
      ? 'Enter a complete pickup address.'
      : null;

  String? _accountNameError(String? value) {
    final length = value?.trim().length ?? 0;
    return length < 3 || length > 100
        ? 'Enter the account holder name (3-100 characters).'
        : null;
  }

  String? _bankError(String? value) {
    final length = value?.trim().length ?? 0;
    return length < 2 || length > 60 ? 'Choose your bank.' : null;
  }

  String _normalizedAccountRef(String value) =>
      value.replaceAll(RegExp(r'[\s-]'), '');

  String? _accountRefError(String? value) {
    // Match the server's whitespace/hyphen normalization. Arbitrary
    // punctuation must not silently become a different account ID.
    final cleaned = _normalizedAccountRef(value ?? '');
    if (_payoutMethod == PayoutMethod.bankTransfer) {
      return RegExp(r'^[0-9]{6,20}$').hasMatch(cleaned)
          ? null
          : 'Enter a bank account number with 6-20 digits; spaces and hyphens only.';
    }
    return RegExp(r'^[A-Za-z0-9]{6,20}$').hasMatch(cleaned)
        ? null
        : 'Enter a DuitNow ID with 6-20 letters or digits; spaces and hyphens only.';
  }

  String? _payoutError() => switch (_payoutMethod) {
    PayoutMethod.cash => null,
    PayoutMethod.duitnow =>
      _accountNameError(_accountName.text) ??
          _accountRefError(_accountRef.text),
    PayoutMethod.bankTransfer =>
      _bankError(_bank) ??
          _accountNameError(_accountName.text) ??
          _accountRefError(_accountRef.text),
  };

  Future<void> _submit() async {
    _formKey.currentState?.validate();
    final addressError = _addressError(_address.text);
    if (addressError != null) {
      _showMessage(addressError);
      return;
    }
    if (_quoteExpired) {
      _showMessage('This estimate has expired. Get a new estimate to book.');
      return;
    }
    if (_slot != null && (_loadingSlots || _slotsError != null)) {
      _showMessage('Check pickup availability before submitting this booking.');
      return;
    }
    if (_date == null || _slot == null) {
      _showMessage('Choose a pickup date and time slot.');
      return;
    }
    if (!CustomerPickupWindow(kualaLumpurToday()).contains(_date!)) {
      setState(() {
        _date = null;
        _slot = null;
        _slots = const {};
        _slotsError = null;
        ++_slotRequest;
        _loadingSlots = false;
      });
      _showMessage(
        'Choose a new date. The earliest pickup is tomorrow (Malaysia time).',
      );
      return;
    }
    if (_pickupPoint == null) {
      _showMessage('Select the pickup point on the map.');
      return;
    }
    if (!_dataRemoved || !_resetAllowed) {
      _showMessage('Confirm the data wipe consent to book a pickup.');
      return;
    }
    _payoutFormKey.currentState?.validate();
    final payoutError = _payoutError();
    if (payoutError != null) {
      _showMessage(payoutError);
      return;
    }
    if (!_acknowledged) {
      _showMessage('Confirm that the quote is provisional.');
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
      final payout = _payoutDetails();
      final bookingId = await store.create(
        itemId: widget.quote.itemId!,
        pickupAddress: _address.text,
        pickupPoint: _pickupPoint!,
        pickupDate: _date!,
        pickupTime: _slot!,
        dataRemovalConfirmed: _dataRemoved,
        factoryResetAllowed: _resetAllowed,
        wipeCertificateRequested: _wantsCertificate,
        payout: payout,
      );
      if (!mounted) return;
      // The confirmation sits above the shell, which moves to Activity.
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => BookingConfirmationPage(
            bookingId: bookingId,
            deviceName: widget.quote.deviceName,
            estimatedPrice: widget.quote.estimatedPrice,
            pickupAddress: _address.text.trim(),
            pickupDate: _date!,
            pickupTime: _slot!,
            payout: payout,
            certificateRequested: _wantsCertificate,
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

  void _showMessage(String message) => AppNotice.show(context, message);

  @override
  Widget build(BuildContext context) => AppPage(
    onRefresh: () async {
      final date = _date;
      if (_saving || _loadingAccount || _loadingSlots) return;
      if (date == null) {
        await _loadAddress();
      } else {
        await _loadSlots(date, keepSelection: true);
      }
    },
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
              style: TextStyle(
                color: context.colors.green,
                fontSize: 18,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              'Indicative amount only. The final offer follows an in-person inspection.',
              style: TextStyle(color: context.colors.muted, height: 1.35),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  AppIcons.time,
                  size: 16,
                  color: _quoteExpired
                      ? context.colors.red
                      : context.colors.muted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _quoteExpired
                        ? 'Expired ${formatDayTime(quoteValidUntil(widget.quote.appraisedAt))}'
                        : 'Valid until ${formatDayTime(quoteValidUntil(widget.quote.appraisedAt))}',
                    style: TextStyle(
                      color: _quoteExpired
                          ? context.colors.red
                          : context.colors.muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      if (_quoteExpired) ...[
        const SizedBox(height: 12),
        SurfaceCard(
          color: context.colors.amberSoft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Estimates are valid for 7 days because trade-in prices '
                'change. Get a new estimate for this device to book a pickup.',
                style: TextStyle(color: context.colors.ink, height: 1.35),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: widget.onBack,
                icon: const Icon(AppIcons.refresh),
                label: const Text('Get a new estimate'),
              ),
            ],
          ),
        ),
      ],
      if (widget.quote.cautions.isNotEmpty) ...[
        const SizedBox(height: 12),
        SurfaceCard(
          color: context.colors.amberSoft,
          child: Text(
            widget.quote.cautions.join('\n\n'),
            style: TextStyle(color: context.colors.ink, height: 1.35),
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
          validator: _addressError,
          onChanged: (_) => setState(() => _pickupEdited = true),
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
      if (_loadingAccount) const Center(child: AppLoadingIndicator()),
      if (_accountError != null) ...[
        Text(_accountError!, style: TextStyle(color: context.colors.red)),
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
        Padding(
          padding: EdgeInsets.only(top: 7),
          child: Text(
            'A map point is required for collector navigation and live tracking.',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
        ),
      const SizedBox(height: 14),
      OutlinedButton.icon(
        key: const Key('booking-date'),
        onPressed: _pickDate,
        icon: const Icon(AppIcons.calendar),
        label: Text(_date == null ? 'Choose pickup date' : formatDay(_date!)),
      ),
      const SizedBox(height: 6),
      const Text('Earliest pickup is tomorrow (Malaysia time).'),
      const SizedBox(height: 18),
      const Text(
        'Preferred time slot',
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      if (_loadingSlots) const Center(child: AppLoadingIndicator()),
      if (_slotsError != null) ...[
        Text(_slotsError!, style: TextStyle(color: context.colors.red)),
        TextButton.icon(
          onPressed: _date == null
              ? null
              : () => _loadSlots(_date!, keepSelection: true),
          icon: const Icon(Icons.refresh),
          label: const Text('Retry availability'),
        ),
      ],
      if (_slots.values.firstOrNull?.areaName != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            'Service area: ${_slots.values.first.areaName}',
            style: TextStyle(color: context.colors.green),
          ),
        ),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final slot in pickupSlots)
            ChoiceChip(
              label: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                children: [
                  Text(slot.replaceAll('-', ' - ')),
                  if (_slots[slot] case final availability?) ...[
                    Text(
                      availability.reason ??
                          (availability.capacity == 0
                              ? 'No service'
                              : availability.full
                              ? 'Full'
                              : '${availability.available} left'),
                      style: TextStyle(
                        fontSize: 11,
                        color: availability.full
                            ? context.colors.red
                            : context.colors.muted,
                      ),
                    ),
                  ],
                ],
              ),
              selected: _slot == slot,
              onSelected: _loadingSlots || (_slots[slot]?.full ?? true)
                  ? null
                  : (_) => setState(() => _slot = slot),
            ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        _date == null
            ? 'Choose a date to see which slots are still open.'
            : 'The selected slot is a request until EcoCycle confirms it.',
        style: TextStyle(color: context.colors.muted, fontSize: 12),
      ),
      const SizedBox(height: 22),
      _WipeConsentCard(
        dataRemoved: _dataRemoved,
        resetAllowed: _resetAllowed,
        wantsCertificate: _wantsCertificate,
        onDataRemoved: (value) => setState(() => _dataRemoved = value),
        onResetAllowed: (value) => setState(() => _resetAllowed = value),
        onCertificate: (value) => setState(() => _wantsCertificate = value),
      ),
      const SizedBox(height: 22),
      _payoutSection(),
      const SizedBox(height: 14),
      CheckboxListTile(
        key: const Key('booking-acknowledge'),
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
        onPressed: _saving || _quoteExpired ? null : _submit,
        icon: _saving
            ? SizedBox(
                width: 18,
                height: 18,
                child: AppLoadingIndicator(
                  strokeWidth: 2,
                  color: context.colors.muted,
                ),
              )
            : const Icon(AppIcons.checkCircle),
        label: Text(_saving ? 'Requesting...' : 'Request home pickup'),
      ),
    ],
  );

  Widget _payoutSection() => Form(
    key: _payoutFormKey,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Buyback payment',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        Text(
          'How should we pay you after you accept the final offer?',
          style: TextStyle(color: context.colors.muted),
        ),
        const SizedBox(height: 12),
        SegmentedButton<PayoutMethod>(
          key: const Key('payout-method'),
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: PayoutMethod.cash,
              icon: Icon(AppIcons.wallet),
              label: Text('Cash'),
            ),
            ButtonSegment(
              value: PayoutMethod.duitnow,
              icon: Icon(AppIcons.mobile),
              label: Text('DuitNow'),
            ),
            ButtonSegment(
              value: PayoutMethod.bankTransfer,
              icon: Icon(AppIcons.transfer),
              label: Text('Bank'),
            ),
          ],
          selected: {_payoutMethod},
          onSelectionChanged: (value) =>
              setState(() => _payoutMethod = value.first),
        ),
        const SizedBox(height: 8),
        Text(
          _payoutMethod.description,
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
        if (_payoutMethod == PayoutMethod.bankTransfer) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const Key('payout-bank'),
            initialValue: _bank,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Bank',
              prefixIcon: Icon(AppIcons.store),
            ),
            items: [
              for (final bank in malaysianBanks)
                DropdownMenuItem(value: bank, child: Text(bank)),
            ],
            onChanged: (value) => setState(() => _bank = value),
            validator: _bankError,
          ),
        ],
        if (_payoutMethod != PayoutMethod.cash) ...[
          const SizedBox(height: 12),
          TextFormField(
            key: const Key('payout-name'),
            controller: _accountName,
            maxLength: 100,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Account holder name',
              prefixIcon: Icon(AppIcons.user),
            ),
            validator: _accountNameError,
          ),
          const SizedBox(height: 20),
          TextFormField(
            key: const Key('payout-account'),
            controller: _accountRef,
            keyboardType: _payoutMethod == PayoutMethod.bankTransfer
                ? TextInputType.number
                : TextInputType.text,
            decoration: InputDecoration(
              labelText: _payoutMethod == PayoutMethod.bankTransfer
                  ? 'Bank account number'
                  : 'DuitNow ID',
              helperText: _payoutMethod == PayoutMethod.bankTransfer
                  ? '6-20 digits. Use your bank account number, not a card number.'
                  : 'Registered mobile, NRIC or business ID. Use 6-20 letters or digits.',
              helperMaxLines: 3,
              errorMaxLines: 3,
              prefixIcon: const Icon(AppIcons.idCard),
            ),
            validator: _accountRefError,
          ),
          const SizedBox(height: 16),
          Text(
            'Only EcoCycle administrators can see these details. Collectors '
            'never see them.',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
        ],
      ],
    ),
  );
}

/// Project 1 Figure 4.8: the customer's data-wipe consent before handover.
class _WipeConsentCard extends StatelessWidget {
  const _WipeConsentCard({
    required this.dataRemoved,
    required this.resetAllowed,
    required this.wantsCertificate,
    required this.onDataRemoved,
    required this.onResetAllowed,
    required this.onCertificate,
  });

  final bool dataRemoved;
  final bool resetAllowed;
  final bool wantsCertificate;
  final ValueChanged<bool> onDataRemoved;
  final ValueChanged<bool> onResetAllowed;
  final ValueChanged<bool> onCertificate;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    // List tiles paint their ink on the nearest Material, not on the card.
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Expanded(
                child: Text(
                  'Data wipe consent',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                ),
              ),
              StatusBadge('Required', color: AppColors.amber),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Your personal data must not reach the next owner.',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
          const SizedBox(height: 6),
          _ConsentTile(
            tileKey: const Key('wipe-removal'),
            icon: AppIcons.check,
            title: 'I will remove photos, contacts and apps',
            subtitle:
                'Back up first, then sign out of iCloud or Google before handover.',
            value: dataRemoved,
            onChanged: onDataRemoved,
          ),
          _ConsentTile(
            tileKey: const Key('wipe-reset'),
            icon: AppIcons.shield,
            title: 'Allow factory reset',
            subtitle:
                'EcoCycle erases the device before refurbishment or resale.',
            value: resetAllowed,
            onChanged: onResetAllowed,
          ),
          _ConsentTile(
            tileKey: const Key('wipe-certificate'),
            icon: AppIcons.receipt,
            title: 'Send me a wipe certificate (optional)',
            subtitle: 'Issued in Activity after the device is erased.',
            value: wantsCertificate,
            onChanged: onCertificate,
          ),
        ],
      ),
    ),
  );
}

class _ConsentTile extends StatelessWidget {
  const _ConsentTile({
    required this.tileKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final Key tileKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => CheckboxListTile(
    key: tileKey,
    value: value,
    onChanged: (checked) => onChanged(checked ?? false),
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    secondary: Icon(icon, color: context.colors.muted, size: 20),
    title: Text(
      title,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
    ),
    subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
  );
}

class _StepBanner extends StatelessWidget {
  const _StepBanner();
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final step in ['Device', 'Condition', 'Quote', 'Pickup'])
        Expanded(
          child: Column(
            children: [
              if (step != 'Pickup')
                Icon(
                  AppIcons.checkCircleSolid,
                  color: context.colors.green,
                  size: 22,
                )
              else
                CircleAvatar(
                  radius: 11,
                  backgroundColor: context.colors.green,
                  child: Text(
                    '4',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onPrimary,
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              const SizedBox(height: 6),
              Text(
                step,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
    ],
  );
}
