import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/smart_bin_disposal_data.dart';
import '../../services/smart_bin_admin_store.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_notice.dart';

Future<bool?> showAdminBinEditor(
  BuildContext context,
  SmartBinAdminStore store, {
  DisposalBin? record,
}) => showEcoDialog<bool>(
  context: context,
  builder: (_) => _BinEditor(store: store, record: record),
);

class _BinEditor extends StatefulWidget {
  const _BinEditor({required this.store, this.record});
  final SmartBinAdminStore store;
  final DisposalBin? record;
  @override
  State<_BinEditor> createState() => _BinEditorState();
}

class _BinEditorState extends State<_BinEditor> {
  final form = GlobalKey<FormState>();
  final _errorKey = GlobalKey();
  String? submittedCode;
  late final String? owner;
  late final StreamSubscription<String?> auth;
  late final TextEditingController code, name, address, latitude, longitude;
  bool accepting = false;
  String? error;
  bool saving = false, accessChanged = false;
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

  Future<void> save() async {
    if (saving ||
        accessChanged ||
        owner == null ||
        !form.currentState!.validate()) {
      return;
    }
    setState(() {
      submittedCode ??= code.text.trim().toUpperCase();
      code.text = submittedCode!;
      saving = true;
      error = null;
    });
    try {
      await widget.store.saveBin(
        code: code.text,
        locationName: name.text,
        address: address.text,
        latitude: double.parse(latitude.text.trim()),
        longitude: double.parse(longitude.text.trim()),
        acceptingDisposals: accepting,
        expected: widget.record,
      );
      if (!mounted) return;
      if (widget.store.userId != owner) {
        setState(() => accessChanged = true);
        return;
      }
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = smartBinAdminError(e);
          // Only definite SQL transaction rejections release the entered code.
          // Gateway/network timeouts may follow a commit: retry the same key.
          if (e is PostgrestException &&
              RegExp(r'^(22|23|40|42|55)[0-9A-Z]{3}$').hasMatch(e.code ?? '')) {
            submittedCode = null;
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
    title: Text(
      widget.record == null ? 'Register Smart Bin' : 'Edit Smart Bin',
    ),
    cancelAction: TextButton(
      onPressed: saving ? null : () => Navigator.pop(context, false),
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
                  TextFormField(
                    controller: code,
                    enabled:
                        !saving &&
                        widget.record == null &&
                        submittedCode == null,
                    textCapitalization: TextCapitalization.characters,
                    maxLength: 50,
                    decoration: const InputDecoration(
                      labelText: 'Permanent bin code',
                      helperText:
                          'Unique and cannot be changed after registration.',
                    ),
                    validator: (value) =>
                        RegExp(
                          r'^[A-Z0-9][A-Z0-9_-]{0,49}$',
                        ).hasMatch((value ?? '').trim().toUpperCase())
                        ? null
                        : 'Use 1-50 letters, numbers, hyphens or underscores.',
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: name,
                    enabled: !saving,
                    maxLength: 255,
                    decoration: const InputDecoration(
                      labelText: 'Location name',
                    ),
                    validator: requiredText,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: address,
                    enabled: !saving,
                    maxLength: 65535,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Address',
                      counterText: '',
                    ),
                    validator: requiredText,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: latitude,
                    enabled: !saving,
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
                    enabled: !saving,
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
