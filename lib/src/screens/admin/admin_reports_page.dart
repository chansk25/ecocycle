import '../../widgets/history_preview.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/admin_data.dart';
import '../../models/service_flow_data.dart';
import '../../models/smart_bin_report_data.dart';
import '../../models/collector_schedule.dart' show kualaLumpurToday;
import '../../services/admin_store.dart';
import '../../services/document_store.dart';
import '../../services/operational_report_pdf.dart';
import '../../services/operational_report_section.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import 'admin_widgets.dart';
import 'admin_smart_bin_report.dart';
import 'admin_collection_market_report.dart';

/// Operational report for a period, CSV exports and the audit trail of
/// admin and system actions (Project 1 section 4.3, Reports).
class AdminReportsPage extends StatefulWidget {
  const AdminReportsPage({super.key, this.store, this.documents, this.today});

  final AdminStore? store;
  final DocumentStore? documents;

  /// Fixed date for tests; defaults to today in Malaysia.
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
    widget.today ?? kualaLumpurToday(),
  );
  late DateTimeRange _period = _preset('30d');
  String _presetKey = '30d';
  Future<ReportSummary>? _summary;
  Future<SmartBinReportSummary>? _smartBinSummary;
  Future<List<AuditEntry>>? _audit;
  String _auditFilter = 'all';
  String? _busyExport;
  bool _includeDemo = false;
  String _view = 'reports';
  String _auditSearch = '';
  final _auditSearchController = TextEditingController();

  @override
  void dispose() {
    _auditSearchController.dispose();
    super.dispose();
  }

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

  void _loadPeriod() {
    // A section can be off-screen or on another tab when its request fails.
    // Attach an error listener immediately; FutureBuilder and export still
    // receive the original result (including its error) when they await it.
    _summary = _store.reportSummary(
      _period.start,
      _period.end,
      includeDemo: _includeDemo,
    )..ignore();
    _smartBinSummary = _store.smartBinReportSummary(_period.start, _period.end)
      ..ignore();
  }

  void _reload() => setState(() {
    _loadPeriod();
    _audit = _store.loadAudit()..ignore();
  });

  void _message(String text) => AppNotice.show(context, text);

  void _choosePreset(String key) => setState(() {
    _presetKey = key;
    _period = _preset(key);
    _loadPeriod();
  });

  Future<void> _pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(_today.year - 3),
      lastDate: _today,
      currentDate: _today,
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
      _loadPeriod();
    });
  }

  String get _periodLabel =>
      '${formatDay(_period.start)} – ${formatDay(_period.end)}';

  String _fileName(String kind, [DateTimeRange? selectedPeriod]) {
    String day(DateTime d) =>
        '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
    final selected = selectedPeriod ?? _period;
    final period = kind == 'smart_bins'
        ? 'current_${day(_today)}'
        : '${day(selected.start)}-${day(selected.end)}';
    return 'reports/ecocycle_${kind}_$period.csv';
  }

  Future<String?> _csv(String kind, DateTimeRange selected) async {
    final rows = await _store.reportRows(
      kind,
      selected.start,
      selected.end,
      includeDemo: _includeDemo,
    );
    if (rows.isEmpty) {
      if (mounted) {
        _message(
          kind == 'smart_bins'
              ? 'No Smart Bins registered.'
              : 'No ${reportKinds[kind]!.toLowerCase()} in this period.',
        );
      }
      return null;
    }
    return toCsv(reportColumns[kind]!, rows);
  }

  Future<void> _download(String kind) async {
    final selected = _period;
    final owner = _store.currentUserId;
    final fileName = _fileName(kind, selected);
    setState(() => _busyExport = kind);
    try {
      final csv = await _csv(kind, selected);
      if (csv == null) return;
      if (!mounted || _store.currentUserId != owner) return;
      await _documents.saveAndOpen(fileName, csvBytes(csv), 'text/csv');
    } catch (error) {
      if (mounted) {
        _message(
          error is AdminException ? error.message : documentErrorMessage(error),
        );
      }
    } finally {
      if (mounted) setState(() => _busyExport = null);
    }
  }

  Future<void> _copy(String kind) async {
    final selected = _period;
    final owner = _store.currentUserId;
    setState(() => _busyExport = kind);
    try {
      final csv = await _csv(kind, selected);
      if (csv == null) return;
      if (!mounted || _store.currentUserId != owner) return;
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

  Future<void> _downloadReport([OperationalReportSection? section]) async {
    if (_busyExport != null) return;
    final selected = _period,
        includeDemo = _includeDemo,
        summary = _summary!,
        smart = _smartBinSummary!,
        owner = _store.currentUserId;
    setState(
      () => _busyExport = section == null ? 'pdf' : 'pdf-${section.slug}',
    );
    try {
      final collection =
          section == null || section.group == ReportGroup.collection
          ? await summary
          : null;
      final bins = section?.group == ReportGroup.collection
          ? null
          : await smart;
      if (!mounted || _store.currentUserId != owner) return;
      final bytes = await buildOperationalReportPdf(
        section: section,
        includeDemo: includeDemo,
        collection: collection,
        smartBins: bins,
        from: selected.start,
        to: selected.end,
        generatedAt: _today,
      );
      if (!mounted || _store.currentUserId != owner) return;
      final name = _fileName(
        section?.slug ?? 'overview',
        selected,
      ).replaceAll('.csv', '.pdf');
      await _documents.saveAndOpen(name, bytes, 'application/pdf');
    } catch (error) {
      if (mounted) {
        _message(
          error is AdminException ? error.message : documentErrorMessage(error),
        );
      }
    } finally {
      if (mounted) setState(() => _busyExport = null);
    }
  }

  Widget _sectionDownload(OperationalReportSection section) => Tooltip(
    message: 'Download ${section.title} (PDF)',
    child: OutlinedButton.icon(
      key: ValueKey('report-pdf-${section.slug}'),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 38),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
      onPressed: _busyExport == null ? () => _downloadReport(section) : null,
      icon: _busyExport == 'pdf-${section.slug}'
          ? const SizedBox.square(
              dimension: 15,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.file_download_outlined, size: 17),
      label: const Text('PDF'),
    ),
  );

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
              subtitle: 'Understand activity, review results and trace changes',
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
        children: [
          for (final entry in {
            'reports': 'Visual reports',
            'exports': 'Export data',
            'audit': 'Audit trail',
          }.entries)
            ChoiceChip(
              key: ValueKey('report-view-${entry.key}'),
              label: Text(entry.value),
              selected: _view == entry.key,
              onSelected: (_) => setState(() => _view = entry.key),
            ),
        ],
      ),
      const SizedBox(height: 18),
      if (_view != 'audit') ...[
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 16,
                runSpacing: 10,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Report period',
                        style: AppType.label(context, size: 12.5),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        _periodLabel,
                        style: AppType.heading(
                          size: 20,
                          weight: FontWeight.w800,
                          color: context.colors.ink,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Malaysia time',
                        style: TextStyle(
                          color: context.colors.muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  if (_view == 'reports')
                    FilledButton.icon(
                      key: const Key('download-visual-report'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                      ),
                      onPressed: _busyExport == null
                          ? () => _downloadReport()
                          : null,
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: Text(
                        _busyExport == 'pdf'
                            ? 'Preparing report…'
                            : 'Download full report (PDF)',
                      ),
                    ),
                ],
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Include Sandbox payments',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  _includeDemo
                      ? 'Marketplace totals and order exports include live and Sandbox transactions.'
                      : 'Marketplace totals and order exports use verified live transactions only.',
                  style: TextStyle(fontSize: 13, color: context.colors.muted),
                ),
                value: _includeDemo,
                onChanged: _busyExport != null
                    ? null
                    : (value) => setState(() {
                        _includeDemo = value;
                        _loadPeriod();
                      }),
              ),
              const SizedBox(height: 12),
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
                    label: Text(
                      _presetKey == 'custom' ? _periodLabel : 'Custom',
                    ),
                    onPressed: _pickRange,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
      ],
      if (_view == 'reports') ...[
        FutureBuilder<ReportSummary>(
          future: _summary,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const AdminLoading();
            }
            if (snapshot.hasError) {
              return SurfaceCard(
                child: Text(adminErrorMessage(snapshot.error!)),
              );
            }
            if (!snapshot.hasData) return const AdminLoading();
            return AdminCollectionMarketReport(
              summary: snapshot.data!,
              download: _sectionDownload,
            );
          },
        ),
        const SizedBox(height: 18),
        FutureBuilder<SmartBinReportSummary>(
          future: _smartBinSummary,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const AdminLoading();
            }
            if (snapshot.hasError) {
              return SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Smart Bins & rewards',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                    Text(adminErrorMessage(snapshot.error!)),
                  ],
                ),
              );
            }
            if (!snapshot.hasData) return const AdminLoading();
            return AdminSmartBinReport(
              summary: snapshot.data!,
              download: _sectionDownload,
            );
          },
        ),
        const SizedBox(height: 18),
      ],
      if (_view == 'exports') _exportCard(),
      if (_view == 'audit') _auditCard(),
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
                'Selected period; bin inventory shows current data. Vouchers are filtered by issue date. '
                'Demo records are labelled. Times in CSV files use UTC.',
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
            'Recent audit activity',
            subtitle:
                'Who changed what. Latest 300 entries, independent of the report period.',
            trailing: SizedBox(
              width: 190,
              child: ecoSelectField<String>(
                context,
                key: const Key('audit-filter'),
                initialValue: _auditFilter,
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
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: TextField(
              key: const Key('audit-search'),
              controller: _auditSearchController,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search person, action or record',
              ),
              onChanged: (value) =>
                  setState(() => _auditSearch = value.trim().toLowerCase()),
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
                  .where(
                    (entry) =>
                        auditMatches(_auditFilter, entry) &&
                        '${entry.summary} ${entry.actorLabel} ${entry.action} ${entry.targetType} ${entry.targetId ?? ''}'
                            .toLowerCase()
                            .contains(_auditSearch),
                  )
                  .toList();
              if (entries.isEmpty) {
                return AdminPanelMessage(
                  _auditSearch.isEmpty && _auditFilter == 'all'
                      ? 'No activity recorded yet.'
                      : 'No recent actions match your filters.',
                );
              }
              return HistoryPreview(
                key: ValueKey((_auditSearch, _auditFilter)),
                items: entries,
                itemBuilder: (entry) => ListTile(
                  onTap: () => showEcoDialog<void>(
                    context: context,
                    builder: (_) => EcoDialog(
                      title: const Text('Audit details'),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            entry.summary,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 16),
                          InfoRow(label: 'Person', value: entry.actorLabel),
                          InfoRow(
                            label: 'Role',
                            value: entry.actorRole ?? 'Not recorded',
                          ),
                          InfoRow(
                            label: 'Recorded',
                            value: formatDayTime(entry.createdAt),
                          ),
                          InfoRow(label: 'Action', value: entry.action),
                          InfoRow(
                            label: 'Record type',
                            value: entry.targetType,
                          ),
                          if (entry.targetId != null)
                            InfoRow(
                              label: 'Record reference',
                              value: entry.targetId!,
                              selectable: true,
                            ),
                        ],
                      ),
                      actions: [
                        FilledButton(
                          onPressed: () =>
                              Navigator.of(context, rootNavigator: true).pop(),
                          child: const Text('Got it'),
                        ),
                      ],
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right),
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
              );
            },
          ),
        ],
      ),
    ),
  );
}

IconData _auditIcon(AuditEntry entry) => switch (entry.targetType) {
  'smart_bin' => AppIcons.trash,
  'reward_rule' || 'reward_transaction' || 'reward_account' => AppIcons.gift,
  'reward_offer' || 'reward_redemption' => AppIcons.coupon,
  'user' => AppIcons.user,
  'booking' => AppIcons.truck,
  'order' => AppIcons.receipt,
  'product' => AppIcons.store,
  'announcement' => AppIcons.broadcast,
  'setting' => AppIcons.tune,
  _ => AppIcons.priceCheck,
};

Color _auditColor(AuditEntry entry) {
  if (entry.action.endsWith('refunded') ||
      entry.action.endsWith('rejected') ||
      entry.action.endsWith('declined') ||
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
