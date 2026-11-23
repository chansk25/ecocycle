import 'package:ecocycle/src/widgets/app_notice.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../models/home_collection_data.dart';
import '../../models/pickup_exception_data.dart';
import '../../models/pickup_tracking_data.dart';
import '../../services/collector_position_source.dart';
import '../../services/pickup_exception_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

const _maxReportAccuracyMeters = 100.0;
const _maxPresenceDistanceMeters = 250.0;
const _noShowWait = Duration(minutes: 10);
const _contactSpread = Duration(minutes: 3);

// Same switch as "Demo: mark arrival": debug builds only, and the server must
// also have its demo switch on.
const _demoReportEnabled = kDebugMode;

/// Why [reason] cannot be reported yet, or null when it can. Mirrors the
/// server rules in `collector_report_pickup_exception` so the Collector sees
/// them before submitting instead of after.
String? pickupExceptionBlocker(
  String reason, {
  required LatLng? pickupPoint,
  required PositionSample? reading,
  required DateTime? arrivedAt,
  required List<PickupContactAttempt> attempts,
  required DateTime now,
}) {
  if (reason == 'address_unreachable') return null;
  if (pickupPoint == null) {
    return 'Needs a booked map point, which this pickup does not have.';
  }
  if (reading == null) return 'Waiting for your GPS position.';
  if (reading.accuracyMeters > _maxReportAccuracyMeters) {
    return 'GPS accuracy is +/-${reading.accuracyMeters.round()} m; '
        '${_maxReportAccuracyMeters.round()} m or better is needed.';
  }
  final distance = const Distance().as(
    LengthUnit.Meter,
    reading.point,
    pickupPoint,
  );
  if (distance > _maxPresenceDistanceMeters) {
    return 'You are ${distance.round()} m from the pickup point; '
        'be within ${_maxPresenceDistanceMeters.round()} m.';
  }
  if (reason != 'no_show') return null;
  if (arrivedAt == null) return 'Mark arrival first.';
  final allowedFrom = arrivedAt.add(_noShowWait);
  if (now.isBefore(allowedFrom)) {
    return 'Available from ${_clock(allowedFrom)}, 10 minutes after arrival.';
  }
  if (attempts.length < 2) {
    return 'Log 2 contact attempts at least 3 minutes apart '
        '(${attempts.length} logged).';
  }
  final times = attempts.map((a) => a.attemptedAt).toList()..sort();
  if (times.last.difference(times.first) < _contactSpread) {
    return 'Contact attempts must be at least 3 minutes apart.';
  }
  return null;
}

String _clock(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:'
    '${time.minute.toString().padLeft(2, '0')}';

class PickupExceptionReportPage extends StatefulWidget {
  const PickupExceptionReportPage({
    super.key,
    required this.job,
    required this.store,
    required this.positionSource,
  });

  final CollectionJob job;
  final PickupExceptionStore store;
  final CollectorPositionSource positionSource;

  @override
  State<PickupExceptionReportPage> createState() =>
      _PickupExceptionReportPageState();
}

class _PickupExceptionReportPageState extends State<PickupExceptionReportPage> {
  final _note = TextEditingController();
  List<PickupContactAttempt> _attempts = const [];
  DateTime? _arrivedAt;
  Object? _loadError;
  bool _loading = true;
  PositionSample? _reading;
  String? _gpsError;
  bool _locating = false;
  String? _reason;
  bool _busy = false;
  Timer? _noShowTimer;

  @override
  void initState() {
    super.initState();
    _reload();
    _locate();
  }

  @override
  void dispose() {
    _noShowTimer?.cancel();
    _note.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final taskId = widget.job.pickupTaskId!;
    setState(() => _loading = true);
    try {
      final attempts = await widget.store.contactAttempts(taskId);
      final arrivedAt = await widget.store.arrivalTime(taskId);
      if (!mounted) return;
      setState(() {
        _attempts = attempts;
        _arrivedAt = arrivedAt;
        _loadError = null;
      });
      _scheduleNoShowRefresh();
    } catch (error) {
      if (mounted) setState(() => _loadError = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Rebuild once when the 10-minute no-show wait ends.
  void _scheduleNoShowRefresh() {
    _noShowTimer?.cancel();
    final arrivedAt = _arrivedAt;
    if (arrivedAt == null) return;
    final remaining = arrivedAt.add(_noShowWait).difference(DateTime.now());
    if (remaining.isNegative) return;
    _noShowTimer = Timer(remaining + const Duration(seconds: 1), () {
      if (mounted) setState(() {});
    });
  }

  Future<void> _locate() async {
    setState(() => _locating = true);
    try {
      final reading = await widget.positionSource.current();
      if (mounted) {
        setState(() {
          _reading = reading;
          _gpsError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _gpsError = error is PositionSourceException
              ? error.message
              : 'Unable to read your GPS position.',
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  String? _blocker(String reason, {PositionSample? reading}) =>
      pickupExceptionBlocker(
        reason,
        pickupPoint: widget.job.pickupPoint,
        reading: reading ?? _reading,
        arrivedAt: _arrivedAt,
        attempts: _attempts,
        now: DateTime.now(),
      );

  Future<void> _logAttempt(String method) async {
    setState(() => _busy = true);
    try {
      await widget.store.logContact(widget.job.pickupTaskId!, method);
      if (mounted) await _reload();
    } catch (error) {
      _error(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    final reason = _reason;
    if (reason == null) return;
    if (_note.text.trim().length < 10) {
      _error(const PickupExceptionError('Write at least 10 characters.'));
      return;
    }
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (dialogContext) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Review'),
        ),
        title: const Text('Report visit exception?'),
        content: const Text(
          'No device inspection or sale will be recorded. The customer can '
          'confirm or dispute this report. A no-show is not decided by GPS alone.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Submit report'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final position = await widget.positionSource.current();
      if (mounted) setState(() => _reading = position);
      if (position.accuracyMeters > _maxReportAccuracyMeters) {
        throw const PickupExceptionError(
          'GPS accuracy is over 100 m. Move outdoors and try again.',
        );
      }
      final blocker = _blocker(reason, reading: position);
      if (blocker != null) throw PickupExceptionError(blocker);
      await widget.store.report(
        taskId: widget.job.pickupTaskId!,
        reasonCode: reason,
        note: _note.text.trim(),
        position: position,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      _error(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitDemo() async {
    final reason = _reason;
    if (reason == null) return;
    if (_note.text.trim().length < 10) {
      _error(const PickupExceptionError('Write at least 10 characters.'));
      return;
    }
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (dialogContext) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        title: const Text('Demo report'),
        content: const Text(
          'This skips the GPS, distance, 10-minute and contact-attempt checks '
          'and is recorded as a demo report in Supabase. Use only for a demo.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Submit demo report'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      // Attach GPS when the phone has it; the server keeps only precise fixes.
      PositionSample? position;
      try {
        position = await widget.positionSource.current();
      } catch (_) {
        position = null;
      }
      await widget.store.report(
        taskId: widget.job.pickupTaskId!,
        reasonCode: reason,
        note: _note.text.trim(),
        position: position,
        demo: true,
      );
      if (mounted) Navigator.pop(context, true);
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

  Widget _gpsCard() {
    final reading = _reading;
    final pin = widget.job.pickupPoint;
    final String text;
    if (_gpsError != null) {
      text = _gpsError!;
    } else if (reading == null) {
      text = 'Reading your GPS position...';
    } else if (pin == null) {
      text =
          'GPS +/-${reading.accuracyMeters.round()} m. '
          'This pickup has no booked map point.';
    } else {
      final distance = const Distance().as(
        LengthUnit.Meter,
        reading.point,
        pin,
      );
      text =
          '${distance.round()} m from the pickup point · '
          'GPS +/-${reading.accuracyMeters.round()} m at '
          '${_clock(reading.sampledAt.toLocal())}.';
    }
    return SurfaceCard(
      child: Row(
        children: [
          const SoftIcon(
            icon: AppIcons.currentLocation,
            color: AppColors.green,
            size: 40,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: TextStyle(color: context.colors.muted)),
          ),
          IconButton(
            tooltip: 'Refresh GPS',
            onPressed: _locating || _busy ? null : _locate,
            icon: _locating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(AppIcons.refresh),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reason = _reason;
    final selectedBlocker = reason == null ? null : _blocker(reason);
    return Scaffold(
      appBar: AppBar(title: const Text('Unable to inspect')),
      body: AppPage(
        onRefresh: () async {
          if (!_loading && !_busy) await _reload();
        },
        maxWidth: 560,
        children: [
          ScreenTitle(
            title: widget.job.deviceName,
            subtitle: widget.job.pickupAddress,
          ),
          const SizedBox(height: 18),
          _gpsCard(),
          const SizedBox(height: 14),
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'What happened?',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 9),
                RadioGroup<String>(
                  groupValue: reason,
                  onChanged: _busy
                      ? (_) {}
                      : (value) => setState(() => _reason = value ?? _reason),
                  child: Column(
                    children: [
                      for (final option in const [
                        'customer_refused',
                        'no_show',
                        'address_unreachable',
                      ])
                        Material(
                          type: MaterialType.transparency,
                          child: RadioListTile<String>(
                            contentPadding: EdgeInsets.zero,
                            title: Text(pickupExceptionReason(option)),
                            subtitle: switch (_blocker(option)) {
                              null => null,
                              final blocker => Text(
                                blocker,
                                style: TextStyle(
                                  color: context.colors.amber,
                                  fontSize: 12,
                                ),
                              ),
                            },
                            value: option,
                            enabled: !_busy,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 7),
                TextField(
                  controller: _note,
                  minLines: 3,
                  maxLines: 5,
                  maxLength: 1000,
                  decoration: const InputDecoration(
                    labelText: 'Visit notes',
                    alignLabelWithHint: true,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (reason == 'no_show') ...[
            SurfaceCard(
              child: Text(
                _loadError != null
                    ? pickupExceptionErrorMessage(_loadError!)
                    : _arrivedAt == null
                    ? 'Arrival time unavailable. Mark arrival first.'
                    : 'Arrival recorded at ${_clock(_arrivedAt!)}. '
                          'Wait 10 minutes and log two contact attempts at least 3 minutes apart.',
                style: TextStyle(color: context.colors.muted),
              ),
            ),
            const SizedBox(height: 12),
          ],
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Contact attempts',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 8),
                if (_loadError != null)
                  Text(pickupExceptionErrorMessage(_loadError!))
                else if (_loading && _attempts.isEmpty)
                  const LinearProgressIndicator()
                else if (_attempts.isEmpty)
                  const Text('No contact attempts logged.')
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final attempt in _attempts)
                        Text(
                          '${attempt.method} · ${_clock(attempt.attemptedAt)}',
                        ),
                    ],
                  ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final method in const [
                      ('Log call', 'call', AppIcons.phoneCall),
                      ('Log message', 'message', AppIcons.message),
                      ('Log doorbell', 'doorbell', AppIcons.door),
                    ])
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _logAttempt(method.$2),
                        icon: Icon(method.$3, size: 17),
                        label: Text(method.$1),
                      ),
                  ],
                ),
                if (widget.job.customerPhone?.isNotEmpty == true) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Customer phone: ${widget.job.customerPhone}',
                    style: TextStyle(color: context.colors.muted),
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  'Log an attempt only after making it. These entries are manually recorded.',
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy || reason == null || selectedBlocker != null
                  ? null
                  : _submit,
              icon: const Icon(AppIcons.report),
              label: Text(_busy ? 'Submitting...' : 'Submit exception report'),
            ),
          ),
          if (_demoReportEnabled) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _busy || reason == null ? null : _submitDemo,
                icon: const Icon(AppIcons.science),
                label: const Text('Demo: submit report'),
              ),
            ),
          ],
          if (reason == null) ...[
            const SizedBox(height: 8),
            Text(
              'Choose what happened to continue.',
              style: TextStyle(color: context.colors.muted, fontSize: 12),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            'GPS and contact records support review but do not prove absence. '
            'The customer keeps the device until a separate inspected offer is accepted.',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
