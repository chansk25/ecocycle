import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/smart_bin_admin_disposal.dart';
import '../services/smart_bin_admin_store.dart';
import '../theme/app_theme.dart';
import 'app_loading_indicator.dart';
import 'app_widgets.dart';

class AdminMouseReview extends StatefulWidget {
  const AdminMouseReview({
    super.key,
    required this.record,
    required this.store,
    required this.onDecision,
  });
  final SmartBinAdminDisposal record;
  final SmartBinAdminStore store;
  final VoidCallback onDecision;

  @override
  State<AdminMouseReview> createState() => _AdminMouseReviewState();
}

class _AdminMouseReviewState extends State<AdminMouseReview> {
  final _reason = TextEditingController();
  MouseReviewDetail? _detail;
  String? _error;
  bool _working = true, _rejecting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final owner = widget.store.userId;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final detail = await widget.store.mouseReview(widget.record.disposalId);
      if (mounted && widget.store.userId == owner) {
        setState(() {
          _detail = detail;
          _working = false;
        });
      }
    } catch (e) {
      if (mounted && widget.store.userId == owner) {
        setState(() {
          _detail = null;
          _error = smartBinAdminError(e);
          _working = false;
        });
      }
    }
  }

  Future<void> _decide(bool approve) async {
    if (_working || _detail?.status != 'pending') return;
    final reason = _reason.text.trim();
    if (!approve && reason.isEmpty) return;
    final owner = widget.store.userId;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final saved = await widget.store.decideMouseReview(
        widget.record.disposalId,
        approve: approve,
        reason: approve ? null : reason,
      );
      if (!mounted || widget.store.userId != owner) return;
      if (saved.status != (approve ? 'accepted' : 'rejected') ||
          (approve && widget.record.hardwareMouse && saved.points != 100)) {
        throw const SmartBinAdminException(
          'The decision has not been confirmed. Reload this disposal.',
        );
      }
      setState(() {
        _detail = saved;
        _working = false;
        _rejecting = false;
      });
      widget.onDecision();
    } catch (e) {
      if (!mounted || widget.store.userId != owner) return;
      // A decision may already have committed when its response was lost.
      // Re-read the record before permitting a second submission.
      setState(() {
        _working = false;
        _detail = null;
        _error = smartBinAdminError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final record = widget.record;
    final reason = switch (detail?.pendingReason) {
      'object_present' => 'An object remained on the tray.',
      'tray_uncertain' => 'The bin could not confirm an empty tray.',
      'tray_result_missing' =>
        'The customer requested review. The bin received the tray command and the movement result is missing. The item photo was taken before the command.',
      'reward_unavailable' =>
        'The reward was unavailable when the disposal was recorded.',
      'account_unavailable' =>
        'The customer account was unavailable when the disposal was recorded.',
      _ => null,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${record.hardwareMouse ? 'Computer mouse' : 'Phone charger'} · ${record.binCode}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (record.customerName case final name?) ...[
          const SizedBox(height: 4),
          Text(name, style: TextStyle(color: context.colors.muted)),
        ],
        if (_error case final error?) ...[
          const SizedBox(height: 12),
          Text(error, style: TextStyle(color: context.colors.red)),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _working ? null : _load,
            icon: const Icon(Icons.refresh),
            label: const Text('Reload review'),
          ),
        ],
        if (detail == null && _working)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: AppLoadingIndicator()),
          ),
        if (detail != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: StatusBadge(
                switch (detail.status) {
                  'accepted' => 'Accepted · ${detail.points} points awarded',
                  'rejected' => 'Rejected · 0 points',
                  _ => 'Pending confirmation',
                },
                color: switch (detail.status) {
                  'accepted' => context.colors.green,
                  'rejected' => context.colors.red,
                  _ => context.colors.amber,
                },
              ),
            ),
          ),
          if (detail.status == 'pending' && reason != null) ...[
            const SizedBox(height: 8),
            Text(reason),
          ],
          if (detail.reviewNote?.isNotEmpty == true) ...[
            const SizedBox(height: 8),
            Text('Reason: ${detail.reviewNote}'),
          ],
          const SizedBox(height: 16),
          Builder(
            builder: (context) {
              final before = _ReviewPhoto(
                label: detail.pendingReason == 'tray_result_missing'
                    ? 'Item before the tray command'
                    : 'Before the tray opened',
                image: detail.before,
              );
              final after = _ReviewPhoto(
                label: detail.pendingReason == 'tray_result_missing'
                    ? 'After the tray command'
                    : 'After the tray returned',
                image: detail.after,
              );
              return MediaQuery.sizeOf(context).width >= 610 &&
                      MediaQuery.textScalerOf(context).scale(16) <= 22
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: before),
                        const SizedBox(width: 12),
                        Expanded(child: after),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [before, const SizedBox(height: 12), after],
                    );
            },
          ),
          if (detail.recheck != null) ...[
            const SizedBox(height: 12),
            _ReviewPhoto(label: 'Additional tray photo', image: detail.recheck),
          ],
          if (detail.status == 'pending') ...[
            const SizedBox(height: 18),
            if (!_rejecting) ...[
              FilledButton.icon(
                onPressed: _working ? null : () => _decide(true),
                icon: const Icon(Icons.check),
                label: Text(
                  record.hardwareMouse
                      ? 'Approve and award 100 points'
                      : 'Approve disposal',
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _working
                    ? null
                    : () => setState(() => _rejecting = true),
                child: const Text('Reject disposal'),
              ),
            ] else ...[
              TextField(
                controller: _reason,
                enabled: !_working,
                maxLines: 3,
                maxLength: 500,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Reason for rejection',
                  helperText: 'The customer will see this reason.',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _working || _reason.text.trim().isEmpty
                    ? null
                    : () => _decide(false),
                child: const Text('Submit rejection'),
              ),
              TextButton(
                onPressed: _working
                    ? null
                    : () => setState(() => _rejecting = false),
                child: const Text('Cancel rejection'),
              ),
            ],
          ],
        ],
      ],
    );
  }
}

class _ReviewPhoto extends StatelessWidget {
  const _ReviewPhoto({required this.label, required this.image});
  final String label;
  final Uint8List? image;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 5),
      if (image case final bytes?)
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ColoredBox(
            color: context.colors.field,
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: InteractiveViewer(
                child: Image.memory(
                  bytes,
                  fit: BoxFit.contain,
                  semanticLabel: label,
                  errorBuilder: (_, _, _) => const Center(
                    child: Text('Image could not be displayed.'),
                  ),
                ),
              ),
            ),
          ),
        )
      else
        const Text('No photo was received.'),
    ],
  );
}
