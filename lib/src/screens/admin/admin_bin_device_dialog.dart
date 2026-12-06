import 'dart:async';
import 'package:flutter/material.dart';
import '../../services/smart_bin_device_store.dart';
import '../../services/smart_bin_admin_store.dart';
import '../../widgets/app_confirmation.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/app_widgets.dart' show ecoActionOutline;

String _connectionTime(DateTime value) {
  final t = value.toLocal();
  String two(int n) => '$n'.padLeft(2, '0');
  return '${two(t.day)}/${two(t.month)}/${t.year} ${two(t.hour)}:${two(t.minute)}';
}

Future<bool?> showAdminBinDeviceDialog(
  BuildContext context,
  SmartBinDeviceStore store, {
  required String code,
  required String name,
}) => showEcoDialog<bool>(
  context: context,
  builder: (_) => AdminBinDeviceDialog(store: store, code: code, name: name),
);

class AdminBinDeviceDialog extends StatefulWidget {
  const AdminBinDeviceDialog({
    super.key,
    required this.store,
    required this.code,
    required this.name,
  });
  final SmartBinDeviceStore store;
  final String code, name;
  @override
  State<AdminBinDeviceDialog> createState() => _AdminBinDeviceDialogState();
}

class _AdminBinDeviceDialogState extends State<AdminBinDeviceDialog> {
  final search = TextEditingController();
  late final String? owner = widget.store.userId;
  late final StreamSubscription<String?> auth;
  BinDeviceAssignment? data;
  BinDeviceTarget? selected;
  bool busy = false, review = false, changed = false;
  bool stationStopped = false;
  String? error;
  int offset = 0, request = 0;
  @override
  void initState() {
    super.initState();
    auth = widget.store.accountChanges.listen((id) {
      if (id != owner && mounted) {
        setState(() {
          changed = true;
          busy = false;
          data = null;
          selected = null;
          request++;
        });
      }
    });
    unawaited(load());
  }

  bool get allowed => !changed && owner != null && owner == widget.store.userId;
  Future<void> load() async {
    final epoch = ++request;
    setState(() {
      busy = true;
      error = null;
      selected = null;
      review = false;
      stationStopped = false;
    });
    try {
      final result = await widget.store.load(
        widget.code,
        search: search.text,
        offset: offset,
      );
      if (mounted && allowed && epoch == request) setState(() => data = result);
    } catch (e) {
      if (mounted && allowed && epoch == request) {
        setState(() {
          error = smartBinAdminError(e);
          data = null;
        });
      }
    } finally {
      if (mounted && epoch == request) setState(() => busy = false);
    }
  }

  Future<void> assign() async {
    if (!allowed ||
        busy ||
        !review ||
        !stationStopped ||
        data?.deviceId == null ||
        selected == null) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.store.assign(
        deviceId: data!.deviceId!,
        from: widget.code,
        to: selected!.code,
      );
      if (mounted && allowed) Navigator.pop(context, true);
    } catch (e) {
      if (mounted && allowed) {
        setState(() {
          error = smartBinAdminError(e);
          data = null;
          selected = null;
          review = false;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> inspectIntake() async {
    final session = data?.intakeRecoverySessionId;
    if (!allowed || busy || session == null) return;
    final confirmed = await showEcoConfirmation(
      context: context,
      title: 'Return this bin to service?',
      target: widget.name,
      subtitle: widget.code,
      message:
          'Check the bin in person. Make sure the tray is empty and the deposit door is fully closed before confirming.',
      confirmLabel: 'Confirm inspection',
    );
    if (confirmed != true ||
        !mounted ||
        !allowed ||
        busy ||
        data?.intakeRecoverySessionId != session) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.store.confirmIntakeInspection(widget.code, session);
      if (mounted && allowed) await load();
    } catch (e) {
      if (mounted && allowed) setState(() => error = smartBinAdminError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    request++;
    auth.cancel();
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    scrollable: true,
    constraints: EcoDialog.wide(560),
    title: const Text('Manage device'),
    cancelAction: TextButton(
      onPressed: busy ? null : () => Navigator.pop(context, false),
      child: const Text('Close'),
    ),
    content: SizedBox(
      width: 560,
      child: !allowed
          ? const Text(
              'Administrator access changed. Close this window and sign in again.',
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.name,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(widget.code),
                const SizedBox(height: 16),
                if (busy) const Center(child: AppLoadingIndicator(size: 24)),
                if (error != null) ...[
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: ecoActionOutline(context),
                    onPressed: busy ? null : load,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Reload device details'),
                  ),
                ],
                if (data != null && !busy) ...[
                  if (data!.intakeRecoverySessionId != null) ...[
                    const Text(
                      'Disposal paused until the deposit door is checked.',
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: inspectIntake,
                      child: const Text('Record door inspection'),
                    ),
                  ] else if (data!.deviceId == null) ...[
                    const Text('No device is assigned to this bin.'),
                    const SizedBox(height: 8),
                    const Text(
                      'Open Manage device on the bin that currently has your station, then choose this bin as its destination.',
                    ),
                  ] else ...[
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.router_outlined),
                      title: Text(data!.label!),
                      subtitle: Text(
                        data!.lastSeenAt == null
                            ? 'No recent connection'
                            : 'Last connected: ${_connectionTime(data!.lastSeenAt!)}',
                      ),
                    ),
                    const Divider(),
                    const SizedBox(height: 8),
                    if (review) ...[
                      const Text(
                        'Confirm device assignment',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 12),
                      Text('From: ${widget.name} (${widget.code})'),
                      Text('To: ${selected!.name} (${selected!.code})'),
                      const SizedBox(height: 12),
                      const Text(
                        'Stop the station first. Both bins must have no active disposal or outstanding collection.',
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Your station setup stays the same. Restart the station afterward, check its fresh readings, then enable the destination bin. Both bins will be marked Unavailable.',
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Disposal and collection history stay with their original bins. Intake-door support moves with this device. Demo reward and collection exceptions stay with their original bin.',
                      ),
                      OutlinedButton(
                        style: ecoActionOutline(context),
                        onPressed: () => setState(() {
                          review = false;
                          stationStopped = false;
                        }),
                        child: const Text('Change destination'),
                      ),
                    ] else ...[
                      const Text(
                        'Assign to another bin',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: search,
                        maxLength: 80,
                        enabled: !busy,
                        onSubmitted: (_) {
                          offset = 0;
                          load();
                        },
                        decoration: InputDecoration(
                          labelText: 'Search bin name, code or address',
                          counterText: '',
                          suffixIcon: IconButton(
                            tooltip: 'Search bins',
                            onPressed: () {
                              offset = 0;
                              load();
                            },
                            icon: const Icon(Icons.search),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (data!.targets.isEmpty)
                        const Text(
                          'No matching bins without an assigned device. Add a bin or change the search.',
                        ),
                      for (final target in data!.targets)
                        ListTile(
                          title: Text(target.name),
                          subtitle: Text('${target.code} · ${target.address}'),
                          selected: selected?.code == target.code,
                          trailing: Icon(
                            selected?.code == target.code
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                          ),
                          onTap: () => setState(() => selected = target),
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          OutlinedButton(
                            style: ecoActionOutline(context),
                            onPressed: offset == 0
                                ? null
                                : () {
                                    offset -= 25;
                                    load();
                                  },
                            child: const Text('Previous'),
                          ),
                          OutlinedButton(
                            style: ecoActionOutline(context),
                            onPressed: !data!.hasMore
                                ? null
                                : () {
                                    offset += 25;
                                    load();
                                  },
                            child: const Text('Next'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ],
              ],
            ),
    ),
    actions: [
      if (allowed && review && data?.deviceId != null)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text(
            'I’ve stopped the station, checked that the doors are closed, and confirmed the tray is empty.',
          ),
          value: stationStopped,
          onChanged: busy
              ? null
              : (value) => setState(() => stationStopped = value == true),
        ),
      if (allowed &&
          data?.deviceId != null &&
          data?.intakeRecoverySessionId == null)
        FilledButton(
          onPressed: busy || selected == null || (review && !stationStopped)
              ? null
              : review
              ? assign
              : () => setState(() => review = true),
          child: Text(review ? 'Confirm assignment' : 'Continue'),
        ),
    ],
  );
}
