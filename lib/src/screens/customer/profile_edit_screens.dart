import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../models/account_data.dart';
import '../../screens/auth/auth_validators.dart';
import '../../services/account_store.dart';
import '../../services/reverse_geocoding_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import 'pickup_map_picker.dart';

class EditPersonalDetailsScreen extends StatefulWidget {
  const EditPersonalDetailsScreen({
    super.key,
    required this.details,
    required this.store,
  });

  final AccountDetails details;
  final AccountStore store;

  @override
  State<EditPersonalDetailsScreen> createState() =>
      _EditPersonalDetailsScreenState();
}

class _EditPersonalDetailsScreenState extends State<EditPersonalDetailsScreen> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.details.user.fullName);
    _phone = TextEditingController(text: widget.details.user.phoneNo ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (_phone.text.trim().isEmpty &&
        widget.details.customer.preferredContact == 'phone') {
      setState(
        () => _error =
            'Change preferred contact to email before removing your phone number.',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final updated = await widget.store.savePersonalInfo(
        fullName: _name.text,
        phoneNo: _phone.text,
      );
      if (mounted) Navigator.of(context).pop(updated);
    } catch (error) {
      if (mounted) setState(() => _error = accountErrorMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Edit personal details')),
    body: AppPage(
      children: [
        const ScreenTitle(
          title: 'Personal details',
          subtitle: 'Your contact information',
        ),
        const SizedBox(height: 18),
        SurfaceCard(
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _name,
                  enabled: !_saving,
                  maxLength: 255,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.name],
                  decoration: const InputDecoration(
                    labelText: 'Full name',
                    prefixIcon: Icon(AppIcons.user),
                  ),
                  validator: AuthValidators.name,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  initialValue: widget.details.user.email,
                  readOnly: true,
                  decoration: const InputDecoration(
                    labelText: 'Email address',
                    prefixIcon: Icon(AppIcons.envelope),
                  ),
                ),
                const SizedBox(height: 18),
                TextFormField(
                  controller: _phone,
                  enabled: !_saving,
                  maxLength: 20,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  decoration: const InputDecoration(
                    labelText: 'Phone number (optional)',
                    prefixIcon: Icon(AppIcons.phone),
                  ),
                  validator: AuthValidators.phone,
                  onFieldSubmitted: (_) => _save(),
                ),
              ],
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 14),
          Text(_error!, style: TextStyle(color: context.colors.red)),
        ],
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(AppIcons.save),
          label: Text(_saving ? 'Saving...' : 'Save changes'),
        ),
      ],
    ),
  );
}

class EditPickupAddressScreen extends StatefulWidget {
  const EditPickupAddressScreen({
    super.key,
    required this.details,
    required this.store,
    this.geocoder,
  });

  final AccountDetails details;
  final AccountStore store;
  final ReverseGeocodingService? geocoder;

  @override
  State<EditPickupAddressScreen> createState() =>
      _EditPickupAddressScreenState();
}

class _EditPickupAddressScreenState extends State<EditPickupAddressScreen> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _address;
  late LatLng? _point;
  String? _suggestedAddress;
  late String _preferredContact;
  bool _saving = false;
  bool _reviewing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _address = TextEditingController(
      text:
          widget.details.customer.defaultAddress ??
          widget.details.user.address ??
          '',
    );
    _point = widget.details.customer.pickupPoint;
    _preferredContact = widget.details.customer.preferredContact ?? 'email';
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _pickPoint() async {
    final selection = await Navigator.of(context).push<PickupMapSelection>(
      MaterialPageRoute(
        builder: (_) =>
            PickupMapPicker(initialPoint: _point, geocoder: widget.geocoder),
      ),
    );
    if (mounted && selection != null) {
      setState(() {
        _point = selection.point;
        _suggestedAddress = pinAddressSuggestion(
          _address,
          selection.suggestedAddress,
        );
        _error = null;
      });
      final warning = selection.lookupWarning;
      if (warning != null) {
        AppNotice.show(context, warning);
      }
    }
  }

  Future<void> _save() async {
    if (_saving || _reviewing || !_form.currentState!.validate()) return;
    if (_point == null) {
      setState(() => _error = 'Select the pickup point on the map.');
      return;
    }
    if (_preferredContact == 'phone' &&
        widget.details.user.phoneNo?.isNotEmpty != true) {
      setState(() => _error = 'Add a phone number to use phone contact.');
      return;
    }
    FocusScope.of(context).unfocus();
    final address = _address.text.trim();
    final point = _point!;
    final contact = _preferredContact;
    setState(() => _reviewing = true);
    String? action;
    try {
      action = await showEcoDialog<String>(
        context: context,
        builder: (dialogContext) => EcoDialog(
          title: const Text('Confirm pickup address'),
          scrollable: true,
          content: SizedBox(
            width: 420,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Check that the map point and written address refer to the same entrance.',
                ),
                const SizedBox(height: 16),
                _PickupPointSummary(point: point),
                const SizedBox(height: 12),
                InfoRow(
                  stacked: true,
                  label: 'Detailed address',
                  value: address,
                ),
                InfoRow(
                  label: 'Preferred contact',
                  value: contact == 'phone' ? 'Phone' : 'Email',
                ),
                const SizedBox(height: 8),
                Text(
                  'The collector navigates to the map point and uses the address to find the correct door or unit.',
                  style: TextStyle(
                    color: dialogContext.colors.muted,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            FilledButton.icon(
              key: const Key('confirm-pickup-address'),
              onPressed: () => Navigator.pop(dialogContext, 'save'),
              icon: const Icon(AppIcons.check),
              label: const Text('Confirm and save'),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(dialogContext, 'map'),
              icon: const Icon(AppIcons.mapPin),
              label: const Text('Check map point'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _reviewing = false);
    }
    if (!mounted) return;
    if (action == 'map') {
      await _pickPoint();
      return;
    }
    if (action != 'save') return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final updated = await widget.store.savePickupAddress(
        address: address,
        point: point,
        preferredContact: contact,
      );
      if (mounted) Navigator.of(context).pop(updated);
    } catch (error) {
      if (mounted) setState(() => _error = accountErrorMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      appBar: AppBar(title: const Text('Pickup address')),
      body: AppPage(
        children: [
          Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ScreenTitle(
                  title: 'Where should we collect?',
                  subtitle:
                      'Set the arrival point, then add the details for your door.',
                ),
                const SizedBox(height: 18),
                SurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _AddressStepHeading(
                        number: '01',
                        title: 'Map pickup point',
                        subtitle: "Used for the collector's navigation",
                      ),
                      const SizedBox(height: 16),
                      if (_point != null)
                        _PickupPointSummary(point: _point!)
                      else
                        Text(
                          'Choose the entrance or meeting point on the map.',
                          style: TextStyle(
                            color: context.colors.muted,
                            height: 1.45,
                          ),
                        ),
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                        onPressed: _saving || _reviewing ? null : _pickPoint,
                        icon: const Icon(AppIcons.mapPin),
                        label: Text(
                          _point == null
                              ? 'Choose point on map'
                              : 'Change map point',
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'GPS not exact? Zoom in and tap your entrance to place the pin manually.',
                        style: TextStyle(
                          color: context.colors.muted,
                          fontSize: 13,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _AddressStepHeading(
                        number: '02',
                        title: 'Detailed address',
                        subtitle: 'Help the collector find the right door',
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const Key('pickup-address-text'),
                        controller: _address,
                        enabled: !_saving && !_reviewing,
                        maxLength: 255,
                        minLines: 3,
                        maxLines: 5,
                        keyboardType: TextInputType.streetAddress,
                        autofillHints: const [AutofillHints.fullStreetAddress],
                        decoration: const InputDecoration(
                          labelText: 'Full pickup address',
                          hintText:
                              'House / unit, floor, street, town and postcode',
                          alignLabelWithHint: true,
                        ),
                        onChanged: (_) => setState(() => _error = null),
                        validator: (value) {
                          final trimmed = value?.trim() ?? '';
                          if (trimmed.length < 10) {
                            return 'Enter a full pickup address.';
                          }
                          if (trimmed.length > 255) {
                            return 'Use 255 characters or fewer.';
                          }
                          return null;
                        },
                      ),
                      if (_suggestedAddress != null)
                        AddressSuggestion(
                          address: _suggestedAddress!,
                          onUse: () => setState(() {
                            _address.text = _suggestedAddress!;
                            _suggestedAddress = null;
                            _error = null;
                          }),
                          onDismiss: () =>
                              setState(() => _suggestedAddress = null),
                        ),
                      Text(
                        'Map suggestions may show a nearby street or building. Check the house number, floor and unit yourself.',
                        style: TextStyle(
                          color: context.colors.muted,
                          fontSize: 13,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline,
                            color: context.colors.green,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Editing this address does not move the map pin.',
                              style: TextStyle(
                                color: context.colors.ink,
                                fontSize: 13,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SurfaceCard(
                  child: DropdownButtonFormField<String>(
                    initialValue: _preferredContact,
                    decoration: const InputDecoration(
                      labelText: 'Preferred contact',
                      prefixIcon: Icon(AppIcons.phoneCall),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'email', child: Text('Email')),
                      DropdownMenuItem(value: 'phone', child: Text('Phone')),
                    ],
                    onChanged: _saving || _reviewing
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() {
                                _preferredContact = value;
                                _error = null;
                              });
                            }
                          },
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  Text(_error!, style: TextStyle(color: context.colors.red)),
                ],
                const SizedBox(height: 22),
                Text(
                  'Review the map point and address together before saving.',
                  style: TextStyle(
                    color: context.colors.muted,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _saving || _reviewing ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(AppIcons.save),
                  label: Text(_saving ? 'Saving...' : 'Save pickup address'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _AddressStepHeading extends StatelessWidget {
  const _AddressStepHeading({
    required this.number,
    required this.title,
    required this.subtitle,
  });
  final String number;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 34,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.colors.greenSoft,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          number,
          style: TextStyle(
            color: context.colors.green,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                color: context.colors.ink,
                fontSize: 17,
                fontWeight: FontWeight.w800,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                color: context.colors.muted,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _PickupPointSummary extends StatelessWidget {
  const _PickupPointSummary({required this.point});
  final LatLng point;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: context.colors.greenSoft.withValues(alpha: .45),
      border: Border.all(color: context.colors.lineSoft),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(AppIcons.mapPin, color: context.colors.green, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Selected arrival point',
                style: TextStyle(
                  color: context.colors.ink,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
                style: TextStyle(
                  color: context.colors.muted,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
