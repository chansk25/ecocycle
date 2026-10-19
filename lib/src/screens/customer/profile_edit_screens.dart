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
                const SizedBox(height: 12),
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
          Text(_error!, style: const TextStyle(color: AppColors.red)),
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
      if (selection.lookupFailed || selection.suggestedAddress == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No address found for this pin. Check the address before saving.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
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
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final updated = await widget.store.savePickupAddress(
        address: _address.text,
        point: _point!,
        preferredContact: _preferredContact,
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
    appBar: AppBar(title: const Text('Pickup address')),
    body: AppPage(
      children: [
        const ScreenTitle(
          title: 'Pickup address',
          subtitle: 'Saved for your home collection appointments',
        ),
        const SizedBox(height: 18),
        SurfaceCard(
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _address,
                  enabled: !_saving,
                  maxLength: 255,
                  maxLines: 3,
                  keyboardType: TextInputType.streetAddress,
                  autofillHints: const [AutofillHints.fullStreetAddress],
                  decoration: const InputDecoration(
                    labelText: 'Full pickup address',
                    hintText: 'House number, street, town and postcode',
                    alignLabelWithHint: true,
                  ),
                  onChanged: (_) => setState(() {}),
                  validator: (value) {
                    final trimmed = value?.trim() ?? '';
                    // Bookings require 10+ characters, so a saved default
                    // address must meet the same rule.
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
                    }),
                    onDismiss: () => setState(() => _suggestedAddress = null),
                  ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _preferredContact,
                  decoration: const InputDecoration(
                    labelText: 'Preferred contact',
                    prefixIcon: Icon(AppIcons.phoneCall),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'email', child: Text('Email')),
                    DropdownMenuItem(value: 'phone', child: Text('Phone')),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) {
                          if (value != null) {
                            setState(() => _preferredContact = value);
                          }
                        },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: _saving ? null : _pickPoint,
          icon: const Icon(AppIcons.mapPin),
          label: Text(
            _point == null ? 'Choose point on map' : 'Change map point',
          ),
        ),
        if (_point != null) ...[
          const SizedBox(height: 10),
          Text(
            'Pickup pin: ${_point!.latitude.toStringAsFixed(5)}, '
            '${_point!.longitude.toStringAsFixed(5)}. Confirm the address matches this point.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.muted, fontSize: 12),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 14),
          Text(_error!, style: const TextStyle(color: AppColors.red)),
        ],
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(AppIcons.save),
          label: Text(_saving ? 'Saving...' : 'Save pickup address'),
        ),
      ],
    ),
  );
}
