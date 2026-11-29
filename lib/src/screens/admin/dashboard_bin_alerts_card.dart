import 'dart:async';

import 'package:flutter/material.dart';
import '../../widgets/staff_interactions.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/service_flow_data.dart' show formatDayTime;
import '../../services/bin_clearance_store.dart';
import '../../services/dashboard_bin_alerts.dart';
import '../../services/error_messages.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/app_widgets.dart';
import '../shared/bin_clearance_page.dart';

enum _Display { preview, all, setup }

class DashboardBinAlertsCard extends StatefulWidget {
  const DashboardBinAlertsCard({
    super.key,
    required this.revision,
    this.load = DashboardBinAlert.load,
    this.clearances,
  }) : _display = _Display.preview;

  const DashboardBinAlertsCard._list(
    this._display, {
    required this.load,
    required this.clearances,
  }) : revision = 0;
  final int revision;
  final Future<List<DashboardBinAlert>> Function() load;
  final ClearanceStore? clearances;
  final _Display _display;

  @override
  State<DashboardBinAlertsCard> createState() => _DashboardBinAlertsCardState();
}

class _DashboardBinAlertsCardState extends State<DashboardBinAlertsCard> {
  List<DashboardBinAlert>? alerts;
  bool failed = false, acting = false;
  int request = 0;
  late final Timer poll;
  @override
  void initState() {
    super.initState();
    refresh();
    poll = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!acting &&
          ModalRoute.of(context)?.isCurrent == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        refresh();
      }
    });
  }

  @override
  void didUpdateWidget(DashboardBinAlertsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        oldWidget.load != widget.load) {
      refresh();
    }
  }

  @override
  void dispose() {
    poll.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    final version = ++request;
    try {
      final rows = await widget.load();
      if (mounted && request == version) {
        setState(() {
          alerts = rows;
          failed = false;
        });
      }
    } catch (_) {
      if (mounted && request == version) {
        setState(() {
          alerts = null;
          failed = true;
        });
      }
    }
  }

  Future<void> openList(_Display display) async {
    await Navigator.of(context).push(
      StaffAppearance.route<void>(
        context,
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: Text(
              display == _Display.setup
                  ? 'Bins awaiting setup'
                  : 'All Smart Bin alerts',
            ),
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: DashboardBinAlertsCard._list(
                  display,
                  load: widget.load,
                  clearances: widget.clearances,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (mounted) await refresh();
  }

  Future<void> assign(DashboardBinAlert alert) async {
    if (acting) return;
    setState(() => acting = true);
    late final String message;
    var kind = NoticeKind.success;
    try {
      final store =
          widget.clearances ?? SupabaseClearanceStore(Supabase.instance.client);
      final rows = await store.list(alert.code);
      final task = rows
          .where((t) => t.id == alert.task?.id && t.status == 'queued')
          .firstOrNull;
      if (!mounted) return;
      if (task == null) {
        throw StateError('This bin is no longer waiting for assignment.');
      }
      final shift = await Navigator.of(context).push<String>(
        StaffAppearance.route(
          context,
          builder: (_) => ClearanceAssignmentPage(task: task, store: store),
        ),
      );
      if (shift == null || !mounted) return;
      await store.assign(task, shift);
      message = 'Collector assigned to ${alert.location}.';
    } catch (e) {
      message = friendlyErrorMessage(e);
      kind = NoticeKind.error;
    } finally {
      if (mounted) {
        await refresh();
        if (mounted) setState(() => acting = false);
      }
    }
    if (mounted) await AppNotice.show(context, message, kind: kind);
  }

  Future<void> details(DashboardBinAlert alert) async {
    await showEcoDialog<void>(
      context: context,
      builder: (_) => EcoDialog(
        title: Text(alert.location),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InfoRow(label: 'Bin code', value: alert.code),
              InfoRow(label: 'Location', value: alert.address),
              InfoRow(label: 'Last reported fill', value: alert.fillLabel),
              InfoRow(
                label: 'Reading updated',
                value: formatDayTime(alert.updated),
              ),
              InfoRow(label: 'Device connection', value: alert.connectionLabel),
              InfoRow(
                label: 'Last device contact',
                value: alert.lastContact == null
                    ? (alert.connection == 'never'
                          ? 'No contact recorded'
                          : 'Time not recorded')
                    : formatDayTime(alert.lastContact!),
              ),
              if (alert.task case final task?)
                InfoRow(label: 'Clearance', value: task.label),
            ],
          ),
        ),
      ),
    );
    if (mounted) await refresh();
  }

  Widget row(DashboardBinAlert alert) {
    final dispatch = alert.reason == BinAlertReason.dispatch;
    final (icon, tone) = switch (alert.reason) {
      BinAlertReason.dispatch => (
        Icons.local_shipping_outlined,
        context.colors.green,
      ),
      BinAlertReason.offline => (Icons.wifi_off_outlined, context.colors.red),
      BinAlertReason.almostFull => (Icons.delete_outline, context.colors.amber),
      BinAlertReason.setup => (
        Icons.settings_input_antenna,
        context.colors.muted,
      ),
    };
    final actions = Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        if (dispatch)
          FilledButton.tonal(
            onPressed: acting ? null : () => assign(alert),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            child: const Text('Assign collector'),
          ),
        TextButton(
          onPressed: acting ? null : () => details(alert),
          child: const Text('View bin'),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >=
            680 * MediaQuery.textScalerOf(context).scale(14) / 14;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            crossAxisAlignment: wide
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              SoftIcon(icon: icon, color: tone, size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      alert.location,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: context.colors.ink,
                      ),
                    ),
                    Text(
                      '${alert.code} · Last reading ${alert.fillLabel}',
                      style: TextStyle(color: context.colors.muted),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          alert.reason.label,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: tone,
                          ),
                        ),
                        if (alert.reason.label != alert.connectionLabel &&
                            alert.connection != 'connected')
                          Text(
                            alert.connectionLabel,
                            style: TextStyle(color: context.colors.muted),
                          ),
                      ],
                    ),
                    if (alert.reason == BinAlertReason.offline &&
                        alert.lastContact != null)
                      Text(
                        'Last contact ${formatDayTime(alert.lastContact!)}',
                        style: TextStyle(
                          color: context.colors.muted,
                          fontSize: 13,
                        ),
                      ),
                    if (!wide) ...[const SizedBox(height: 4), actions],
                  ],
                ),
              ),
              if (wide) ...[const SizedBox(width: 16), actions],
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = alerts;
    final primary = rows
        ?.where((a) => a.reason != BinAlertReason.setup)
        .toList();
    final setup = rows?.where((a) => a.reason == BinAlertReason.setup).toList();
    final message = failed
        ? 'Unable to load Smart Bin alerts.'
        : (setup?.isNotEmpty == true
              ? 'No operational alerts.'
              : 'No bins need attention.');
    Widget stateMessage() => failed
        ? Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(message),
              OutlinedButton(
                style: ecoActionOutline(context),
                onPressed: refresh,
                child: const Text('Retry'),
              ),
            ],
          )
        : rows == null
        ? const LinearProgressIndicator()
        : Text(message);
    if (widget._display != _Display.preview) {
      final list = widget._display == _Display.setup ? setup : rows;
      return list == null || list.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(20),
              child: rows != null && widget._display == _Display.setup
                  ? const Text('No bins awaiting setup.')
                  : stateMessage(),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(20),
              itemCount: list.length,
              itemBuilder: (_, i) => row(list[i]),
              separatorBuilder: (_, _) => const Divider(height: 1),
            );
    }
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Smart Bin alerts',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
              if (primary != null)
                StatusBadge(
                  '${primary.length} to review',
                  color: primary.isEmpty
                      ? context.colors.muted
                      : context.colors.amber,
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (primary == null || primary.isEmpty) stateMessage(),
          if (primary != null)
            for (final alert in primary.take(3)) ...[
              const Divider(height: 1),
              row(alert),
            ],
          if (setup != null && setup.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.settings_input_antenna, size: 18),
                onPressed: () => openList(_Display.setup),
                label: Text(
                  '${setup.length} ${setup.length == 1 ? "bin" : "bins"} awaiting setup',
                ),
              ),
            ),
          if (rows != null && rows.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => openList(_Display.all),
                child: const Text('View all alerts'),
              ),
            ),
        ],
      ),
    );
  }
}
