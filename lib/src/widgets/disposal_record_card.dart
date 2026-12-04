import 'package:flutter/material.dart';
import '../theme/app_icons.dart';
import '../models/smart_bin_disposal_data.dart';
import '../services/smart_bin_disposal_store.dart';
import '../theme/app_theme.dart';
import 'app_loading_indicator.dart';
import 'app_widgets.dart';

String disposalItemTitle(SmartBinDisposal record) =>
    (record.timedOut || record.endedByCustomer) &&
        record.itemType == 'unclassified'
    ? 'Disposal attempt'
    : disposalItemTypeTitle(record.itemType);

Color disposalStatusColor(SmartBinDisposal record) =>
    switch (record.disposalStatus) {
      'accepted' => AppColors.green,
      'rejected' => AppColors.red,
      'pending' => AppColors.amber,
      _ => AppColors.blue,
    };

String _rewardPointsLabel(SmartBinDisposal record) {
  final awarded = record.rewardPointsAwarded;
  final reversed = record.rewardPointsReversed;
  if (awarded == null || reversed == null) return 'Points unavailable';
  if (reversed > 0) return '${awarded - reversed} points ($reversed reversed)';
  if (awarded > 0) return '+$awarded ${awarded == 1 ? 'point' : 'points'}';
  if (record.disposalStatus == 'pending') return 'Points pending verification';
  return 'No points awarded';
}

class DisposalDemoLabel extends StatelessWidget {
  const DisposalDemoLabel({super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: context.colors.field,
      border: Border.all(color: context.colors.lineSoft),
      borderRadius: BorderRadius.circular(AppRadii.pill),
    ),
    child: Text(
      'Demo',
      style: TextStyle(fontSize: 12, color: context.colors.muted),
    ),
  );
}

class DisposalHistoryCard extends StatelessWidget {
  const DisposalHistoryCard({
    super.key,
    required this.record,
    required this.recordedAt,
    required this.onTap,
  });
  final SmartBinDisposal record;
  final String recordedAt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final detailStyle = TextStyle(fontSize: 12, color: colors.muted);
    final hasPoints =
        (record.rewardPointsAwarded ?? 0) > (record.rewardPointsReversed ?? 0);
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      onTap: onTap,
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ItemIcon(record: record),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            disposalItemTitle(record),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          Icons.chevron_right,
                          color: colors.muted,
                          size: 22,
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: Text(record.binCode, style: detailStyle),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(end: 12),
                            child: Text(
                              _rewardPointsLabel(record),
                              textAlign: TextAlign.end,
                              style: detailStyle.copyWith(
                                color: hasPoints ? colors.green : colors.muted,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.schedule_outlined, size: 15, color: colors.muted),
              const SizedBox(width: 6),
              Expanded(flex: 5, child: Text(recordedAt, style: detailStyle)),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    StatusBadge(
                      record.customerStatusLabel,
                      color: disposalStatusColor(record),
                    ),
                    if (record.isDemo) const DisposalDemoLabel(),
                  ],
                ),
              ),
            ],
          ),
          if (record.timedOut || record.endedByCustomer) ...[
            const SizedBox(height: 6),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                record.endedByCustomer
                    ? 'Cancelled by you'
                    : 'Session timed out',
                style: detailStyle,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class StationDisposalReceipt extends StatelessWidget {
  const StationDisposalReceipt({
    super.key,
    required this.result,
    this.onViewRewards,
    this.store,
    this.onRefresh,
  });

  final DisposalStationState result;
  final VoidCallback? onViewRewards;
  final SmartBinDisposalStore? store;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final rewarded = (result.points ?? 0) > 0;
    final approvedCharger = result.stage == StationStage.reviewApproved;
    final rejected =
        result.stage == StationStage.mouseRejected ||
        result.stage == StationStage.reviewRejected;
    final message = rejected
        ? (result.reviewNote?.trim().isNotEmpty == true
              ? result.reviewNote!
              : 'The administrator declined this disposal. No points were added.')
        : rewarded
        ? switch (result.creditedBasis) {
            'admin_review' =>
              'An administrator approved this disposal. Your points are in Rewards.',
            'demo_cycle' =>
              'The tray completed its cycle. Your points are in Rewards.',
            'tray_empty' =>
              'Disposal complete. The bin confirmed the tray was empty and your points are in Rewards.',
            _ => 'Disposal complete. Your points are in Rewards.',
          }
        : approvedCharger
        ? 'An administrator approved your charger disposal. No points were added for this disposal.'
        : switch (result.pendingReason) {
            'tray_result_missing' =>
              'Your item photo has been sent to an administrator to review the missing tray result.',
            'object_present' =>
              'The bin still saw an object on the tray. No points have been added.',
            'reward_unavailable' || 'account_unavailable' =>
              'Your mouse disposal was recorded. The reward needs review before points can be added.',
            _ =>
              'The bin could not confirm an empty tray. No points have been added.',
          };
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusBadge(
            rewarded
                ? '+${result.points} points'
                : approvedCharger
                ? 'Disposal approved'
                : rejected
                ? 'Review declined'
                : 'Pending confirmation',
            color: rewarded || approvedCharger
                ? AppColors.green
                : rejected
                ? AppColors.red
                : AppColors.amber,
          ),
          const SizedBox(height: 10),
          if (rejected && result.reviewNote?.trim().isNotEmpty == true)
            const Text(
              'Reason from the administrator',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          Text(message),
          if (result.stage == StationStage.mousePending &&
              result.pendingReason != 'tray_result_missing') ...[
            const SizedBox(height: 8),
            const Text(
              'An administrator can review the photos for this disposal.',
            ),
            if (result.recheckStatus != null)
              switch (result.recheckStatus) {
                'requested' || 'capturing' => Row(
                  children: [
                    AppLoadingIndicator(
                      color: context.colors.green,
                      size: 16,
                      semanticsLabel: null,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'The bin is taking the additional tray photo…',
                      ),
                    ),
                  ],
                ),
                'available' => const Text(
                  'The additional photo is available for review.',
                ),
                'failed' || 'expired' => const Text(
                  'The additional photo was unavailable. The original disposal is still under review.',
                ),
                _ => const SizedBox.shrink(),
              },
            if (result.canRecheck && store != null && onRefresh != null)
              _MouseRecheckButton(
                store: store!,
                disposalId: result.disposalId!,
                onRefresh: onRefresh!,
              ),
          ],
          if (rewarded && onViewRewards != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: onViewRewards,
              icon: const Icon(Icons.account_balance_wallet_outlined),
              label: const Text('View rewards'),
            ),
          ],
        ],
      ),
    );
  }
}

class _MouseRecheckButton extends StatefulWidget {
  const _MouseRecheckButton({
    required this.store,
    required this.disposalId,
    required this.onRefresh,
  });
  final SmartBinDisposalStore store;
  final String disposalId;
  final Future<void> Function() onRefresh;
  @override
  State<_MouseRecheckButton> createState() => _MouseRecheckButtonState();
}

class _MouseRecheckButtonState extends State<_MouseRecheckButton> {
  bool _busy = false;
  String? _error;
  Future<void> _request() async {
    if (_busy) return;
    final owner = widget.store.userId;
    if (owner == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.store
          .requestMouseRecheck(widget.disposalId)
          .timeout(const Duration(seconds: 12));
    } catch (_) {
      if (mounted && widget.store.userId == owner) {
        setState(
          () => _error =
              'Could not confirm the photo request. Checking the latest status…',
        );
      }
    } finally {
      if (mounted && widget.store.userId == owner) {
        await widget.onRefresh();
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 10),
      OutlinedButton.icon(
        onPressed: _busy ? null : _request,
        icon: _busy
            ? const AppLoadingIndicator(size: 16, semanticsLabel: null)
            : const Icon(Icons.add_a_photo_outlined),
        label: Text(_busy ? 'Requesting photo…' : 'Take one more tray photo'),
      ),
      if (_error case final message?)
        Padding(padding: const EdgeInsets.only(top: 6), child: Text(message)),
    ],
  );
}

class DisposalRecordDetails extends StatelessWidget {
  const DisposalRecordDetails({
    super.key,
    required this.record,
    required this.recordedAt,
    this.verifiedAt,
    this.receipt,
    this.store,
    this.onRefresh,
  });
  final SmartBinDisposal record;
  final String recordedAt;
  final String? verifiedAt;
  final DisposalStationState? receipt;
  final SmartBinDisposalStore? store;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final tone = context.colors.tone(disposalStatusColor(record));
    final message = switch (record.disposalStatus) {
      'rejected' when record.timedOut =>
        'The session timed out before the deposit was completed.',
      'rejected' when record.endedByCustomer =>
        'You cancelled this attempt before completing the deposit.',
      'rejected' => 'This item was not accepted. No points were awarded.',
      'accepted' => 'This item was accepted.',
      'reviewed' => 'The original review did not record a final outcome.',
      _ =>
        record.hardwareMouse
            ? 'Your mouse disposal is waiting for confirmation.'
            : 'Your item is waiting for a recognition result.',
    };
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _ItemIcon(record: record),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  disposalItemTitle(record),
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              StatusBadge(
                record.customerStatusLabel,
                color: disposalStatusColor(record),
              ),
              if (record.isDemo) const DisposalDemoLabel(),
            ],
          ),
          Divider(height: 32, color: context.colors.lineSoft),
          InfoRow(label: 'Smart Bin code', value: record.binCode),
          const SizedBox(height: 16),
          InfoRow(label: 'Reward points', value: _rewardPointsLabel(record)),
          const SizedBox(height: 16),
          InfoRow(label: 'Recorded', value: recordedAt),
          if (verifiedAt != null) ...[
            const SizedBox(height: 16),
            InfoRow(label: 'Verified', value: verifiedAt!),
          ],
          const SizedBox(height: 22),
          if (receipt case final result?)
            StationDisposalReceipt(
              result: result,
              store: store,
              onRefresh: onRefresh,
            )
          else
            Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: tone.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    record.disposalStatus == 'accepted'
                        ? Icons.check_circle_outline
                        : record.disposalStatus == 'rejected'
                        ? Icons.cancel_outlined
                        : Icons.info_outline,
                    color: tone,
                    size: 21,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurface,
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: Material(
              color: Colors.transparent,
              child: ExpansionTile(
                title: const Text(
                  'Reference details',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                children: [
                  _Reference(label: 'Disposal ID', value: record.disposalId),
                  const SizedBox(height: 14),
                  _Reference(label: 'QR session ID', value: record.qrSessionId),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemIcon extends StatelessWidget {
  const _ItemIcon({required this.record});
  final SmartBinDisposal record;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(11),
    decoration: BoxDecoration(
      color: context.accentSoft,
      borderRadius: BorderRadius.circular(AppRadii.sm),
    ),
    child: Icon(
      smartBinItemIcon(record.itemType),
      size: 23,
      color: context.accentDeep,
    ),
  );
}

class _Reference extends StatelessWidget {
  const _Reference({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) => DetailField(
    label: label,
    child: SelectableText(value, style: const TextStyle(fontSize: 13)),
  );
}
