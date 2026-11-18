import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/admin_data.dart';
import '../../models/app_models.dart';
import '../../models/service_flow_data.dart';
import '../../services/admin_store.dart';
import '../../services/document_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import 'admin_widgets.dart';

/// Operational report for a period, CSV exports and the audit trail of
/// admin and system actions (Project 1 section 4.3, Reports).
class AdminReportsPage extends StatefulWidget {
  const AdminReportsPage({super.key, this.store, this.documents, this.today});

  final AdminStore? store;
  final DocumentStore? documents;

  /// Fixed date for tests; defaults to the device's today.
  final DateTime? today;

  @override
  State<AdminReportsPage> createState() => _AdminReportsPageState();
}

class _AdminReportsPageState extends State<AdminReportsPage> {
  late final AdminStore _store =
      widget.store ?? SupabaseAdminStore(Supabase.instance.client);
  late final DocumentStore _documents =
      widget.documents ?? SupabaseDocumentStore(Supabase.instance.client);
  late final DateTime _today = DateUtils.dateOnly(
    widget.today ?? DateTime.now(),
  );
  late DateTimeRange _period = _preset('30d');
  String _presetKey = '30d';
  Future<ReportSummary>? _summary;
  Future<List<AuditEntry>>? _audit;
  String _auditFilter = 'all';
  String? _busyExport;

  static const _presets = <String, String>{
    '7d': 'Last 7 days',
    '30d': 'Last 30 days',
    'month': 'This month',
    'year': 'This year',
  };

  DateTimeRange _preset(String key) => switch (key) {
    '7d' => DateTimeRange(
      start: _today.subtract(const Duration(days: 6)),
      end: _today,
    ),
    'month' => DateTimeRange(
      start: DateTime(_today.year, _today.month),
      end: _today,
    ),
    'year' => DateTimeRange(start: DateTime(_today.year), end: _today),
    _ => DateTimeRange(
      start: _today.subtract(const Duration(days: 29)),
      end: _today,
    ),
  };

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() => setState(() {
    _summary = _store.reportSummary(_period.start, _period.end);
    _audit = _store.loadAudit();
  });

  void _message(String text) => AppNotice.show(context, text);

  void _choosePreset(String key) => setState(() {
    _presetKey = key;
    _period = _preset(key);
    _summary = _store.reportSummary(_period.start, _period.end);
  });

  Future<void> _pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(_today.year - 3),
      lastDate: _today,
      initialDateRange: _period,
    );
    if (picked == null || !mounted) return;
    if (picked.end.difference(picked.start).inDays > 366) {
      _message('Choose a period of at most one year.');
      return;
    }
    setState(() {
      _presetKey = 'custom';
      _period = picked;
      _summary = _store.reportSummary(_period.start, _period.end);
    });
  }

  String get _periodLabel =>
      '${formatDay(_period.start)} – ${formatDay(_period.end)}';

  String _fileName(String kind) {
    String day(DateTime d) =>
        '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
    return 'reports/ecocycle_${kind}_${day(_period.start)}-${day(_period.end)}.csv';
  }

  Future<String?> _csv(String kind) async {
    final rows = await _store.reportRows(kind, _period.start, _period.end);
    if (rows.isEmpty) {
      if (mounted) {
        _message('No ${reportKinds[kind]!.toLowerCase()} in this period.');
      }
      return null;
    }
    return toCsv(reportColumns[kind]!, rows);
  }

  Future<void> _download(String kind) async {
    setState(() => _busyExport = kind);
    try {
      final csv = await _csv(kind);
      if (csv == null) return;
      await _documents.saveAndOpen(_fileName(kind), csvBytes(csv), 'text/csv');
    } catch (error) {
      if (mounted) _message(documentErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busyExport = null);
    }
  }

  Future<void> _copy(String kind) async {
    setState(() => _busyExport = kind);
    try {
      final csv = await _csv(kind);
      if (csv == null) return;
      await Clipboard.setData(ClipboardData(text: csv));
      if (mounted) {
        _message('${reportKinds[kind]} copied. Paste into a spreadsheet.');
      }
    } catch (error) {
      if (mounted) _message(adminErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busyExport = null);
    }
  }

  @override
  Widget build(BuildContext context) => AppPage(
    maxWidth: 1240,
    padding: const EdgeInsets.fromLTRB(26, 25, 26, 36),
    children: [
      Row(
        children: [
          const Expanded(
            child: AdminHeader(
              title: 'Reports & Audit',
              subtitle: 'Operational summary, CSV exports and audit trail',
              owner: 'Analytics',
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _reload,
            icon: Icon(AppIcons.refresh, color: context.colors.green),
          ),
        ],
      ),
      const SizedBox(height: 18),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final entry in _presets.entries)
            ChoiceChip(
              label: Text(entry.value),
              selected: _presetKey == entry.key,
              onSelected: (_) => _choosePreset(entry.key),
            ),
          ActionChip(
            key: const Key('custom-period'),
            avatar: const Icon(AppIcons.calendar, size: 16),
            label: Text(_presetKey == 'custom' ? _periodLabel : 'Custom'),
            onPressed: _pickRange,
          ),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        '$_periodLabel · Malaysia time',
        style: TextStyle(color: context.colors.muted, fontSize: 12),
      ),
      const SizedBox(height: 14),
      FutureBuilder<ReportSummary>(
        future: _summary,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return SurfaceCard(child: Text(adminErrorMessage(snapshot.error!)));
          }
          if (!snapshot.hasData) return const AdminLoading();
          return _SummaryView(summary: snapshot.data!);
        },
      ),
      const SizedBox(height: 18),
      _exportCard(),
      const SizedBox(height: 18),
      _auditCard(),
    ],
  );

  Widget _exportCard() => SurfaceCard(
    padding: EdgeInsets.zero,
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AdminCardTitle(
            'Export CSV',
            subtitle:
                'For the selected period. Bank and DuitNow account numbers '
                'are never exported.',
          ),
          Divider(height: 1, color: context.colors.line),
          for (final entry in reportKinds.entries)
            ListTile(
              key: ValueKey('export-${entry.key}'),
              leading: const SoftIcon(
                icon: AppIcons.download,
                color: AppColors.blue,
                size: 38,
              ),
              title: Text(
                entry.value,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              subtitle: Text(
                '${reportColumns[entry.key]!.length} columns · '
                '${_fileName(entry.key).split('/').last}',
              ),
              trailing: _busyExport == entry.key
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: ValueKey('copy-${entry.key}'),
                          tooltip: 'Copy CSV',
                          onPressed: _busyExport == null
                              ? () => _copy(entry.key)
                              : null,
                          icon: const Icon(AppIcons.clipboard),
                        ),
                        IconButton(
                          key: ValueKey('download-${entry.key}'),
                          tooltip: 'Download CSV',
                          onPressed: _busyExport == null
                              ? () => _download(entry.key)
                              : null,
                          icon: Icon(
                            AppIcons.download,
                            color: context.colors.green,
                          ),
                        ),
                      ],
                    ),
            ),
          const SizedBox(height: 6),
        ],
      ),
    ),
  );

  Widget _auditCard() => SurfaceCard(
    padding: EdgeInsets.zero,
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AdminCardTitle(
            'Audit trail',
            subtitle: 'Who changed what. Newest first, last 300 entries.',
            trailing: SizedBox(
              width: 190,
              child: DropdownButtonFormField<String>(
                key: const Key('audit-filter'),
                initialValue: _auditFilter,
                isExpanded: true,
                decoration: const InputDecoration(isDense: true),
                items: [
                  for (final entry in auditFilters.entries)
                    DropdownMenuItem(
                      value: entry.key,
                      child: Text(entry.value),
                    ),
                ],
                onChanged: (value) =>
                    setState(() => _auditFilter = value ?? 'all'),
              ),
            ),
          ),
          Divider(height: 1, color: context.colors.line),
          FutureBuilder<List<AuditEntry>>(
            future: _audit,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return AdminPanelMessage(adminErrorMessage(snapshot.error!));
              }
              if (!snapshot.hasData) return const AdminLoading();
              final entries = snapshot.data!
                  .where((entry) => auditMatches(_auditFilter, entry))
                  .toList();
              if (entries.isEmpty) {
                return const AdminPanelMessage('No activity recorded yet.');
              }
              return Column(
                children: [
                  for (final entry in entries)
                    ListTile(
                      dense: true,
                      leading: SoftIcon(
                        icon: _auditIcon(entry),
                        color: _auditColor(entry),
                        size: 34,
                      ),
                      title: Text(
                        entry.summary,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '${entry.actorLabel} · ${formatDayTime(entry.createdAt)}',
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );
}

IconData _auditIcon(AuditEntry entry) => switch (entry.targetType) {
  'user' => AppIcons.user,
  'booking' => AppIcons.truck,
  'order' => AppIcons.receipt,
  'announcement' => AppIcons.broadcast,
  'setting' => AppIcons.tune,
  _ => AppIcons.priceCheck,
};

Color _auditColor(AuditEntry entry) {
  if (entry.action.endsWith('refunded') ||
      entry.action.endsWith('rejected') ||
      entry.action.endsWith('cancelled') ||
      entry.action == 'user.account_deleted') {
    return AppColors.red;
  }
  return switch (entry.targetType) {
    'user' => AppColors.purple,
    'order' => AppColors.blue,
    'setting' || 'announcement' => AppColors.amber,
    _ => AppColors.green,
  };
}

/// `1 refund`, `3 refunds`, `1 payout paid`.
String _count(int n, String noun, [String suffix = '']) =>
    '$n $noun${n == 1 ? '' : 's'}${suffix.isEmpty ? '' : ' $suffix'}';

class _SummaryView extends StatelessWidget {
  const _SummaryView({required this.summary});

  final ReportSummary summary;

  String _rating(double? value) =>
      value == null ? '—' : '${value.toStringAsFixed(1)} / 5';

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      StatsRow(
        stats: [
          StatData('${summary.bookings}', 'Pickup bookings', AppIcons.calendar),
          StatData(
            '${summary.collectionsCompleted}',
            'Collections completed',
            AppIcons.taskDone,
            color: AppColors.blue,
          ),
          StatData(
            formatRm(summary.buybackValue),
            'Buyback offers accepted',
            AppIcons.wallet,
            color: AppColors.purple,
          ),
          StatData(
            '${summary.visitExceptions}',
            'Visit exceptions',
            AppIcons.warning,
            color: AppColors.amber,
          ),
        ],
      ),
      const SizedBox(height: 10),
      StatsRow(
        stats: [
          StatData(
            formatRm(summary.payoutsPaidAmount),
            _count(summary.payoutsPaidCount, 'payout', 'paid'),
            AppIcons.checkCircle,
          ),
          StatData(
            formatRm(summary.payoutsPendingAmount),
            '${_count(summary.payoutsPendingCount, 'payout', 'waiting')} (all time)',
            AppIcons.time,
            color: AppColors.amber,
          ),
          StatData(
            formatRm(summary.revenue),
            _count(summary.orders, 'marketplace order'),
            AppIcons.shoppingBag,
            color: AppColors.blue,
          ),
          StatData(
            formatRm(summary.refundsAmount),
            _count(summary.refundsCount, 'refund'),
            AppIcons.undo,
            color: AppColors.red,
          ),
        ],
      ),
      const SizedBox(height: 10),
      SurfaceCard(
        child: Wrap(
          spacing: 22,
          runSpacing: 12,
          children: [
            _Figure('New customers', '${summary.newCustomers}'),
            _Figure('Process rating', _rating(summary.avgProcessRating)),
            _Figure('Collector rating', _rating(summary.avgCollectorRating)),
            for (final entry in summary.bookingsByStatus.entries)
              _Figure(
                'Bookings ${entry.key.replaceAll('_', ' ')}',
                '${entry.value}',
              ),
          ],
        ),
      ),
    ],
  );
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        value,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
      ),
      Text(label, style: TextStyle(color: context.colors.muted, fontSize: 12)),
    ],
  );
}
