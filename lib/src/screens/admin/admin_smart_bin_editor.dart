import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../models/smart_bin_disposal_data.dart';
import '../../services/smart_bin_admin_store.dart';
import '../../services/bin_location_search_service.dart';
import '../../services/reverse_geocoding_service.dart';
import '../../services/smart_bin_distance.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/staff_interactions.dart';
import '../../theme/app_icons.dart';
import '../customer/pickup_map_picker.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_notice.dart';

Future<String?> showAdminBinEditor(
  BuildContext context,
  SmartBinAdminStore store, {
  DisposalBin? record,
  BinLocationSearchService? locationSearch,
  ReverseGeocodingService? geocoder,
  TileProvider? tileProvider,
}) => showEcoDialog<String>(
  context: context,
  builder: (_) => _BinEditor(
    store: store,
    record: record,
    locationSearch: locationSearch,
    geocoder: geocoder,
    tileProvider: tileProvider,
  ),
);

class _BinEditor extends StatefulWidget {
  const _BinEditor({
    required this.store,
    this.record,
    this.locationSearch,
    this.geocoder,
    this.tileProvider,
  });
  final SmartBinAdminStore store;
  final DisposalBin? record;
  final BinLocationSearchService? locationSearch;
  final ReverseGeocodingService? geocoder;
  final TileProvider? tileProvider;
  @override
  State<_BinEditor> createState() => _BinEditorState();
}

class _BinEditorState extends State<_BinEditor> {
  final form = GlobalKey<FormState>();
  final _errorKey = GlobalKey();
  final registrationRequest = const Uuid().v4();
  bool registrationPending = false;
  late final String? owner;
  late final StreamSubscription<String?> auth;
  late final TextEditingController code, name, address, latitude, longitude;
  bool accepting = false;
  String? error;
  bool saving = false, accessChanged = false;
  bool picking = false;
  String? suggestedAddress;
  bool get editingAllowed => !saving && !registrationPending;
  @override
  void initState() {
    super.initState();
    final bin = widget.record;
    owner = widget.store.userId;
    code = TextEditingController(text: bin?.binCode ?? '');
    name = TextEditingController(text: bin?.location.locationName ?? '');
    address = TextEditingController(text: bin?.location.address ?? '');
    latitude = TextEditingController(
      text: bin?.location.latitude.toString() ?? '',
    );
    longitude = TextEditingController(
      text: bin?.location.longitude.toString() ?? '',
    );
    accepting = bin != null && bin.status != 'unavailable';
    auth = widget.store.accountChanges.listen((_) {
      if (mounted && widget.store.userId != owner) {
        setState(() => accessChanged = true);
      }
    });
  }

  @override
  void dispose() {
    auth.cancel();
    code.dispose();
    name.dispose();
    address.dispose();
    latitude.dispose();
    longitude.dispose();
    super.dispose();
  }

  String? requiredText(String? value) =>
      value == null || value.trim().isEmpty ? 'Required' : null;
  String? coordinate(String? value, double max) {
    final number = double.tryParse(value?.trim() ?? '');
    return number == null || !number.isFinite || number < -max || number > max
        ? 'Enter a number from -$max to $max'
        : null;
  }

  Future<void> _pickPoint() async {
    if (saving ||
        registrationPending ||
        picking ||
        accessChanged ||
        owner == null ||
        widget.store.userId != owner) {
      return;
    }
    final lat = double.tryParse(latitude.text.trim()),
        lon = double.tryParse(longitude.text.trim());
    final point = lat != null && lon != null && validMapCoordinates(lat, lon)
        ? LatLng(lat, lon)
        : null;
    setState(() => picking = true);
    try {
      final selection = await Navigator.of(context).push<PickupMapSelection>(
        StaffAppearance.route(
          context,
          builder: (_) => PickupMapPicker(
            initialPoint: point,
            geocoder: widget.geocoder,
            tileProvider: widget.tileProvider,
            searchService:
                widget.locationSearch ??
                SupabaseBinLocationSearchService(Supabase.instance.client),
            title: 'Choose bin location',
            instructions:
                'Search for a place, then zoom in and tap the exact bin location.',
          ),
        ),
      );
      if (!mounted ||
          selection == null ||
          accessChanged ||
          widget.store.userId != owner) {
        return;
      }
      setState(() {
        latitude.text = selection.point.latitude.toString();
        longitude.text = selection.point.longitude.toString();
        suggestedAddress = pinAddressSuggestion(
          address,
          selection.suggestedAddress,
        );
        error = null;
      });
      if (selection.lookupWarning != null) {
        AppNotice.show(context, selection.lookupWarning!);
      }
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> save() async {
    if (saving ||
        picking ||
        accessChanged ||
        owner == null ||
        !form.currentState!.validate()) {
      return;
    }
    setState(() {
      if (widget.record == null) registrationPending = true;
      saving = true;
      error = null;
    });
    try {
      var savedCode = code.text;
      if (widget.record == null) {
        savedCode = await widget.store.registerBin(
          requestId: registrationRequest,
          locationName: name.text,
          address: address.text,
          latitude: double.parse(latitude.text.trim()),
          longitude: double.parse(longitude.text.trim()),
        );
      } else {
        await widget.store.saveBin(
          code: code.text,
          locationName: name.text,
          address: address.text,
          latitude: double.parse(latitude.text.trim()),
          longitude: double.parse(longitude.text.trim()),
          acceptingDisposals: accepting,
          expected: widget.record,
        );
      }
      if (!mounted) return;
      if (widget.store.userId != owner) {
        setState(() => accessChanged = true);
        return;
      }
      Navigator.pop(context, savedCode);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = smartBinAdminError(e);
          // An uncertain response keeps the UUID and all submitted details.
          // Only confirmed transaction rejections allow editing them again.
          if ((e is PostgrestException &&
                  RegExp(
                    r'^(22|23|40|42|55)[0-9A-Z]{3}$',
                  ).hasMatch(e.code ?? '')) ||
              (e is SmartBinAdminException && e.registrationRejected)) {
            registrationPending = false;
          }
        });
        FocusScope.of(context).unfocus();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || accessChanged || error == null) return;
          final errorContext = _errorKey.currentContext;
          if (errorContext == null) return;
          unawaited(
            Scrollable.ensureVisible(
              errorContext,
              duration: const Duration(milliseconds: 250),
              alignment: 1,
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            ),
          );
        });
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    scrollable: true,
    title: Text(widget.record == null ? 'Add Smart Bin' : 'Edit Smart Bin'),
    cancelAction: TextButton(
      onPressed: saving ? null : () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    content: SizedBox(
      width: 520,
      child: accessChanged
          ? const Text(
              'Your account changed. Close this editor and sign in again.',
            )
          : Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.record != null) ...[
                    TextFormField(
                      controller: code,
                      readOnly: true,
                      enabled: !saving,
                      decoration: const InputDecoration(
                        labelText: 'Permanent bin code',
                        helperText:
                            'Unique and cannot be changed after registration.',
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    controller: name,
                    enabled: editingAllowed,
                    maxLength: 255,
                    decoration: const InputDecoration(
                      labelText: 'Location name',
                    ),
                    validator: requiredText,
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('bin-map-picker'),
                    onPressed:
                        !editingAllowed ||
                            picking ||
                            accessChanged ||
                            owner == null
                        ? null
                        : _pickPoint,
                    icon: const Icon(AppIcons.mapPin),
                    label: const Text('Choose location on map'),
                  ),
                  const Padding(
                    padding: EdgeInsets.only(top: 6, bottom: 12),
                    child: Text(
                      'Search or tap the map to fill coordinates automatically.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  TextFormField(
                    controller: address,
                    enabled: editingAllowed,
                    maxLength: 65535,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Address',
                      counterText: '',
                    ),
                    validator: requiredText,
                  ),
                  if (suggestedAddress != null && editingAllowed)
                    AddressSuggestion(
                      address: suggestedAddress!,
                      onUse: () => setState(() {
                        address.text = suggestedAddress!;
                        suggestedAddress = null;
                      }),
                      onDismiss: () => setState(() => suggestedAddress = null),
                    ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: latitude,
                    enabled: editingAllowed,
                    keyboardType: const TextInputType.numberWithOptions(
                      signed: true,
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: 'Latitude'),
                    validator: (v) => coordinate(v, 90),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: longitude,
                    enabled: editingAllowed,
                    keyboardType: const TextInputType.numberWithOptions(
                      signed: true,
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: 'Longitude'),
                    validator: (v) => coordinate(v, 180),
                  ),
                  const SizedBox(height: 16),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Enable bin'),
                    subtitle: Text(
                      widget.record == null
                          ? 'New bins start as Unavailable. Connect the ESP32 before enabling them.'
                          : 'A connected ESP32 is required to enable this bin.',
                    ),
                    value: accepting,
                    onChanged: saving || widget.record == null
                        ? null
                        : (value) => setState(() => accepting = value),
                  ),
                  if (error != null)
                    Padding(
                      key: _errorKey,
                      padding: const EdgeInsets.only(top: 16),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    ),
    actions: [
      FilledButton(
        onPressed: saving || accessChanged || owner == null ? null : save,
        child: saving
            ? const AppLoadingIndicator(size: 22)
            : const Text('Save'),
      ),
    ],
  );
}
