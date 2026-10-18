import 'package:flutter/material.dart';

import '../../models/home_collection_data.dart';
import '../../models/pickup_exception_data.dart';
import '../../services/collector_position_source.dart';
import '../../services/pickup_exception_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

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
  Future<List<PickupContactAttempt>>? _attempts;
  Future<DateTime?>? _arrivedAt;
  String _reason = 'customer_refused';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _reload() => setState(() {
    _attempts = widget.store.contactAttempts(widget.job.pickupTaskId!);
    _arrivedAt = widget.store.arrivalTime(widget.job.pickupTaskId!);
  });

  Future<void> _logAttempt(String method) async {
    setState(() => _busy = true);
    try {
      await widget.store.logContact(widget.job.pickupTaskId!, method);
      if (mounted) _reload();
    } catch (error) {
      _error(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_note.text.trim().length < 10) {
      _error(const PickupExceptionError('Write at least 10 characters.'));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Report visit exception?'),
        content: const Text(
          'No device inspection or sale will be recorded. The customer can '
          'confirm or dispute this report. A no-show is not decided by GPS alone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Review'),
          ),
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
      if (position.accuracyMeters > 100) {
        throw const PickupExceptionError(
          'GPS accuracy is over 100 m. Move outdoors and try again.',
        );
      }
      await widget.store.report(
        taskId: widget.job.pickupTaskId!,
        reasonCode: _reason,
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

  void _error(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(pickupExceptionErrorMessage(error))));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Unable to inspect')),
    body: AppPage(
      maxWidth: 560,
      children: [
        ScreenTitle(
          title: widget.job.deviceName,
          subtitle: widget.job.pickupAddress,
        ),
        const SizedBox(height: 18),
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
                groupValue: _reason,
                onChanged: _busy
                    ? (_) {}
                    : (value) => setState(() => _reason = value ?? _reason),
                child: Column(
                  children: [
                    for (final reason in const [
                      'customer_refused',
                      'no_show',
                      'address_unreachable',
                    ])
                      Material(
                        type: MaterialType.transparency,
                        child: RadioListTile<String>(
                          contentPadding: EdgeInsets.zero,
                          title: Text(pickupExceptionReason(reason)),
                          value: reason,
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
        if (_reason == 'no_show') ...[
          FutureBuilder<DateTime?>(
            future: _arrivedAt,
            builder: (context, snapshot) => SurfaceCard(
              child: Text(
                snapshot.hasError
                    ? pickupExceptionErrorMessage(snapshot.error!)
                    : snapshot.data == null
                    ? 'Arrival time unavailable. Mark arrival first.'
                    : 'Arrival recorded at ${TimeOfDay.fromDateTime(snapshot.data!).format(context)}. '
                          'Wait 10 minutes and log two contact attempts at least 3 minutes apart.',
                style: const TextStyle(color: AppColors.muted),
              ),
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
              FutureBuilder<List<PickupContactAttempt>>(
                future: _attempts,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Text(pickupExceptionErrorMessage(snapshot.error!));
                  }
                  if (!snapshot.hasData) {
                    return const LinearProgressIndicator();
                  }
                  if (snapshot.data!.isEmpty) {
                    return const Text('No contact attempts logged.');
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final attempt in snapshot.data!)
                        Text(
                          '${attempt.method} · '
                          '${TimeOfDay.fromDateTime(attempt.attemptedAt).format(context)}',
                        ),
                    ],
                  );
                },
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
                  style: const TextStyle(color: AppColors.muted),
                ),
              ],
              const SizedBox(height: 6),
              const Text(
                'Log an attempt only after making it. These entries are manually recorded.',
                style: TextStyle(color: AppColors.muted, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy ? null : _submit,
            icon: const Icon(AppIcons.report),
            label: Text(_busy ? 'Submitting...' : 'Submit exception report'),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'GPS and contact records support review but do not prove absence. '
          'The customer keeps the device until a separate inspected offer is accepted.',
          style: TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      ],
    ),
  );
}
