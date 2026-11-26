import 'package:flutter/material.dart';
import '../../widgets/staff_interactions.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/collection_planning.dart';
import '../../models/collector_schedule.dart';
import '../../models/home_collection_data.dart';
import '../../services/collection_planning_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/app_widgets.dart';
import '../customer/pickup_map_picker.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

class CollectionPlanningPage extends StatefulWidget {
  const CollectionPlanningPage({
    super.key,
    required this.collectors,
    this.store,
    this.initialCollectorId,
    this.initialDate,
    this.initialMode = 'template',
  });
  final List<CollectorAccount> collectors;
  final CollectionPlanningStore? store;
  final String? initialCollectorId;
  final DateTime? initialDate;
  final String initialMode;
  @override
  State<CollectionPlanningPage> createState() => _CollectionPlanningPageState();
}

class _CollectionPlanningPageState extends State<CollectionPlanningPage> {
  late final store =
      widget.store ?? SupabaseCollectionPlanningStore(Supabase.instance.client);
  CollectionPlanningData? data;
  bool busy = false;
  String? pendingAction;
  String? error, collectorId, areaId;
  int tab = 1;
  late String mode = widget.initialMode;
  late DateTime from =
      widget.initialDate ?? kualaLumpurToday().add(const Duration(days: 1));
  late DateTime to =
      widget.initialDate ?? kualaLumpurToday().add(const Duration(days: 30));
  late DateTime effectiveFrom = kualaLumpurToday().add(const Duration(days: 1));
  DateTime? effectiveTo;
  bool fillOnly = true,
      autoExtend = false,
      active = true,
      templateDirty = false;
  Map<int, List<String>> week = {for (var d = 1; d <= 7; d++) d: <String>[]};
  Set<int> selectedDays = {1, 2, 3, 4, 5};
  List<String> batchSlots = List.of(scheduleSlots);
  final note = TextEditingController();
  CollectionPlanPreview? plan;
  Map<String, dynamic>? plannedRequest;
  CollectorWeeklyTemplate? get savedTemplate =>
      data?.templates.where((t) => t.collectorId == collectorId).firstOrNull;
  DateTime get today => data?.today ?? kualaLumpurToday();
  @override
  void initState() {
    super.initState();
    collectorId =
        widget.initialCollectorId ??
        widget.collectors
            .where((c) => c.accountStatus == 'active')
            .firstOrNull
            ?.collectorId;
    tab = mode == 'template' ? 1 : 2;
    if (widget.initialDate != null) selectedDays = {1, 2, 3, 4, 5, 6, 7};
    if (mode == 'copy') {
      to = from.add(const Duration(days: 6));
      final limit = kualaLumpurToday().add(const Duration(days: 30));
      if (to.isAfter(limit)) to = limit;
    }
    if (mode == 'batch' && widget.initialDate != null) fillOnly = false;
    load();
  }

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  void clearPreview() {
    plan = null;
    plannedRequest = null;
  }

  void selectTemplate() {
    final t = savedTemplate;
    week = {
      for (var d = 1; d <= 7; d++) d: List.of(t?.weeklySlots[d] ?? <String>[]),
    };
    areaId = t?.areaId ?? data?.areas.where((a) => a.active).firstOrNull?.id;
    active = t?.active ?? true;
    autoExtend = t?.autoExtend ?? false;
    effectiveFrom = t?.effectiveFrom ?? from;
    effectiveTo = t?.effectiveTo;
    templateDirty = false;
    clearPreview();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await store.load();
      if (!mounted) return;
      setState(() {
        data = result;
        final limit = result.today.add(const Duration(days: 30));
        from = from.isBefore(result.today)
            ? result.today
            : from.isAfter(limit)
            ? limit
            : from;
        to = to.isAfter(limit)
            ? limit
            : to.isBefore(from)
            ? from
            : to;
        selectTemplate();
      });
    } catch (e) {
      if (mounted) setState(() => error = collectionPlanningError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> act(
    Future<void> Function() action,
    String message, {
    bool reload = false,
    String? actionName,
  }) async {
    if (busy) return;
    setState(() {
      busy = true;
      pendingAction = actionName;
      error = null;
    });
    try {
      await action();
      if (!mounted) return;
      AppNotice.show(context, message);
      if (reload) await load();
    } catch (e) {
      if (mounted) {
        AppNotice.show(
          context,
          collectionPlanningError(e),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          pendingAction = null;
        });
      }
    }
  }

  Future<void> editArea([CollectionServiceArea? area]) async {
    final result = await showEcoDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _AreaEditor(area: area),
    );
    if (result != null && mounted) {
      await act(
        () => store.saveArea(result),
        'Service area saved.',
        reload: true,
      );
    }
  }

  Future<void> saveTemplate() async {
    if (collectorId == null || areaId == null) {
      AppNotice.show(context, 'Choose a collector and service area.');
      return;
    }
    await act(
      () => store.saveTemplate({
        'collector_id': collectorId,
        'service_area_id': areaId,
        'weekly_slots': {
          for (final e in week.entries) e.key.toString(): e.value,
        },
        'effective_from': scheduleDate(effectiveFrom),
        'effective_to': effectiveTo == null ? null : scheduleDate(effectiveTo!),
        'is_active': active,
        'auto_extend': autoExtend,
      }),
      'Template saved. Preview before publishing working hours.',
      actionName: 'template',
      reload: true,
    );
  }

  Future<void> range() async {
    final result = await showDateRangePicker(
      context: context,
      firstDate: today,
      lastDate: today.add(const Duration(days: 30)),
      initialDateRange: DateTimeRange(start: from, end: to),
      helpText: 'Dates to publish',
    );
    if (result != null && mounted) {
      setState(() {
        from = result.start;
        to = result.end;
        clearPreview();
      });
    }
  }

  Future<void> preview() async {
    if (collectorId == null) return;
    if (mode == 'batch' &&
        (selectedDays.isEmpty || (batchSlots.isNotEmpty && areaId == null))) {
      AppNotice.show(context, 'Choose weekdays and a service area.');
      return;
    }
    final request = collectionPlanRequest(
      collectorId: collectorId!,
      from: from,
      to: to,
      mode: mode,
      areaId: areaId,
      weekdays: selectedDays,
      slots: batchSlots,
      fillOnly: fillOnly,
      note: note.text.trim(),
    );
    setState(() {
      busy = true;
      error = null;
      clearPreview();
    });
    try {
      final result = await store.preview(request);
      if (mounted) {
        setState(() {
          plan = result;
          plannedRequest = request;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = collectionPlanningError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> publish() async {
    if (plan?.canPublish != true || plannedRequest == null) return;
    final request = Map<String, dynamic>.from(plannedRequest!);
    final token = plan!.token;
    await act(
      () async {
        await store.publish(request, token);
        if (mounted) setState(clearPreview);
      },
      'Schedule published. Collector notified once for this batch.',
      actionName: 'publish',
    );
  }

  Widget section(String title, String subtitle) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 5),
        Text(subtitle, style: TextStyle(color: context.colors.muted)),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Collection planning')),
    body: AppPage(
      maxWidth: 1100,
      children: [
        ScreenTitle(
          title: 'Collector schedules',
          subtitle:
              'Weekly hours, service areas and protected booking capacity.',
          trailing: IconButton(
            onPressed: busy ? null : load,
            tooltip: 'Refresh planning',
            icon: const Icon(Icons.refresh),
          ),
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in {
              0: 'Service areas',
              1: 'Weekly templates',
              2: 'Publish schedule',
            }.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: tab == e.key,
                onSelected: busy ? null : (_) => setState(() => tab = e.key),
              ),
          ],
        ),
        const SizedBox(height: 18),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(error!, style: TextStyle(color: context.colors.red)),
          ),
        if (data != null) ...[
          if (data!.legacySlots > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: SurfaceCard(
                child: Text(
                  '${data!.legacySlots} existing working slots have no mapped service area. They remain preserved. Add new area-based slots for new bookings; reassign booked work before changing an old slot.',
                ),
              ),
            ),
          if (tab == 0) ...[
            section(
              'Service coverage',
              'Customers are matched using their pickup map point. Each area has a centre and a radius.',
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: busy ? null : () => editArea(),
                icon: const Icon(Icons.add_location_alt_outlined),
                label: const Text('Add service area'),
              ),
            ),
            if (data!.areas.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No areas yet. Add the places EcoCycle can actually serve.',
                ),
              ),
            for (final a in data!.areas)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: SurfaceCard(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.location_on_outlined,
                      color: context.colors.green,
                    ),
                    title: Text(
                      a.name,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      '${a.radiusKm.toStringAsFixed(1)} km radius · ${a.active ? 'Active' : 'Inactive'}\n${a.latitude.toStringAsFixed(5)}, ${a.longitude.toStringAsFixed(5)}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Edit area',
                      onPressed: busy ? null : () => editArea(a),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                  ),
                ),
              ),
          ] else ...[
            ecoSelectField<String>(
              context,
              key: ValueKey('planning-collector-$collectorId'),
              initialValue: collectorId,
              decoration: const InputDecoration(labelText: 'Collector'),
              items: [
                for (final c in widget.collectors)
                  DropdownMenuItem(
                    value: c.collectorId,
                    child: Text('${c.name} · ${c.vehicleNo ?? 'No vehicle'}'),
                  ),
              ],
              onChanged: busy
                  ? null
                  : (v) => setState(() {
                      collectorId = v;
                      selectTemplate();
                    }),
            ),
            const SizedBox(height: 16),
            if (tab == 1) ...[
              section(
                'A regular week',
                'Save a repeatable pattern. Existing published days stay unchanged.',
              ),
              _areaChoice(),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            for (var d = 1; d <= 5; d++) {
                              week[d] = List.of(scheduleSlots);
                            }
                            templateDirty = true;
                            clearPreview();
                          }),
                    child: const Text('Mon–Fri · Full day'),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            week = {for (var d = 1; d <= 7; d++) d: <String>[]};
                            templateDirty = true;
                            clearPreview();
                          }),
                    child: const Text('Clear week'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              for (var d = 1; d <= 7; d++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: SurfaceCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _weekdays[d - 1],
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 8),
                        _SlotChoices(
                          slots: week[d]!,
                          enabled: !busy,
                          onChanged: (v) => setState(() {
                            week[d] = v;
                            templateDirty = true;
                            clearPreview();
                          }),
                        ),
                      ],
                    ),
                  ),
                ),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    onPressed: busy
                        ? null
                        : () async {
                            final date = await showDatePicker(
                              context: context,
                              currentDate: today,
                              initialDate: effectiveFrom,
                              firstDate: DateTime(2020),
                              lastDate: today.add(const Duration(days: 365)),
                            );
                            if (date != null && mounted) {
                              setState(() {
                                effectiveFrom = date;
                                if (effectiveTo != null &&
                                    effectiveTo!.isBefore(date)) {
                                  effectiveTo = null;
                                }
                                templateDirty = true;
                                clearPreview();
                              });
                            }
                          },
                    icon: const Icon(Icons.event),
                    label: Text('Starts ${scheduleDate(effectiveFrom)}'),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    onPressed: busy
                        ? null
                        : () async {
                            final date = await showDatePicker(
                              context: context,
                              currentDate: today,
                              initialDate:
                                  effectiveTo ??
                                  (effectiveFrom.isAfter(
                                        today.add(const Duration(days: 30)),
                                      )
                                      ? effectiveFrom
                                      : today.add(const Duration(days: 30))),
                              firstDate: effectiveFrom,
                              lastDate: today.add(const Duration(days: 730)),
                            );
                            if (date != null && mounted) {
                              setState(() {
                                effectiveTo = date;
                                templateDirty = true;
                                clearPreview();
                              });
                            }
                          },
                    child: Text(
                      effectiveTo == null
                          ? 'No end date'
                          : 'Ends ${scheduleDate(effectiveTo!)}',
                    ),
                  ),
                  if (effectiveTo != null)
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                              effectiveTo = null;
                              templateDirty = true;
                              clearPreview();
                            }),
                      child: const Text('Remove end date'),
                    ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Template active'),
                value: active,
                onChanged: busy
                    ? null
                    : (v) => setState(() {
                        active = v;
                        templateDirty = true;
                        clearPreview();
                      }),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Keep the next 30 days scheduled'),
                subtitle: const Text(
                  'Adds missing days only. Requires the daily Supabase job. Manual days and holidays are preserved.',
                ),
                value: autoExtend,
                onChanged: busy
                    ? null
                    : (v) => setState(() {
                        autoExtend = v;
                        templateDirty = true;
                        clearPreview();
                      }),
              ),
              if (savedTemplate?.lastGeneratedAt != null)
                Text(
                  'Last extension checked: ${scheduleDate(savedTemplate!.lastGeneratedAt!.toUtc().add(const Duration(hours: 8)))} (Malaysia time)',
                ),
              if (savedTemplate?.lastError != null)
                Text(
                  savedTemplate!.lastError!,
                  style: TextStyle(color: context.colors.red),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: busy ? null : saveTemplate,
                    icon: pendingAction == 'template'
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: const Text('Save weekly template'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    onPressed: busy || templateDirty || savedTemplate == null
                        ? null
                        : () => setState(() {
                            mode = 'template';
                            tab = 2;
                            clearPreview();
                          }),
                    icon: const Icon(Icons.preview_outlined),
                    label: const Text('Preview publication'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: busy
                    ? null
                    : () => act(
                        () async {
                          await store.extend();
                        },
                        'Automatic extension checked.',
                        reload: true,
                      ),
                icon: const Icon(Icons.update),
                label: const Text('Run enabled extensions now'),
              ),
            ] else ...[
              section(
                'Preview, then publish',
                'A conflict blocks the entire batch. No customer booking is moved or cancelled.',
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in {
                    'template': 'Weekly template',
                    'batch': 'Choose days',
                    'copy': 'Copy previous week',
                  }.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: mode == e.key,
                      onSelected: busy
                          ? null
                          : (_) => setState(() {
                              mode = e.key;
                              clearPreview();
                            }),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: busy ? null : range,
                icon: const Icon(Icons.date_range),
                label: Text('${scheduleDate(from)} to ${scheduleDate(to)}'),
              ),
              if (mode == 'batch') ...[
                const SizedBox(height: 14),
                _areaChoice(),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var d = 1; d <= 7; d++)
                      FilterChip(
                        label: Text(_weekdays[d - 1]),
                        selected: selectedDays.contains(d),
                        onSelected: busy
                            ? null
                            : (v) => setState(() {
                                v
                                    ? selectedDays.add(d)
                                    : selectedDays.remove(d);
                                clearPreview();
                              }),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                _SlotChoices(
                  slots: batchSlots,
                  enabled: !busy,
                  onChanged: (v) => setState(() {
                    batchSlots = v;
                    clearPreview();
                  }),
                ),
              ],
              const SizedBox(height: 14),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Fill unconfigured dates only'),
                subtitle: Text(
                  fillOnly
                      ? 'Keeps every existing day, including off days.'
                      : 'Replace selected days after checking bookings. Use this for planned holidays or one-off changes.',
                ),
                value: fillOnly,
                onChanged: busy
                    ? null
                    : (v) => setState(() {
                        fillOnly = v;
                        clearPreview();
                      }),
              ),
              TextField(
                controller: note,
                enabled: !busy,
                maxLength: 500,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Schedule note (optional)',
                ),
                onChanged: (_) => setState(clearPreview),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: busy || collectorId == null ? null : preview,
                icon: const Icon(Icons.preview_outlined),
                label: const Text('Preview changes'),
              ),
              if (plan != null) ...[
                const SizedBox(height: 20),
                section(
                  '${plan!.days} ${plan!.days == 1 ? 'day' : 'days'} ready to publish',
                  'Preserved dates will not be changed.',
                ),
                for (final row in plan!.rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SurfaceCard(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            row['action'] == 'conflict'
                                ? Icons.error_outline
                                : row['action'] == 'preserved'
                                ? Icons.lock_outline
                                : Icons.check_circle_outline,
                            color: row['action'] == 'conflict'
                                ? context.colors.red
                                : context.colors.green,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${row['date']} · ${row['action']}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(row['message'] as String),
                                if (row['slots'] != null)
                                  Text(
                                    '${row['area_name'] ?? 'Off duty'} · ${(row['slots'] as List).isEmpty ? 'Off duty' : (row['slots'] as List).join(' / ')}',
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                FilledButton.icon(
                  onPressed: busy || !plan!.canPublish ? null : publish,
                  icon: pendingAction == 'publish'
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.publish_outlined),
                  label: const Text('Publish reviewed schedule'),
                ),
              ],
            ],
          ],
        ],
      ],
    ),
  );
  Widget _areaChoice() => ecoSelectField<String>(
    context,
    key: ValueKey('planning-area-$areaId-$tab'),
    initialValue: areaId,
    decoration: const InputDecoration(labelText: 'Service area'),
    items: [
      for (final a in data!.areas)
        DropdownMenuItem(
          value: a.id,
          child: Text('${a.name}${a.active ? '' : ' · Inactive'}'),
        ),
    ],
    onChanged: busy
        ? null
        : (v) => setState(() {
            areaId = v;
            templateDirty = true;
            clearPreview();
          }),
  );
}

class _SlotChoices extends StatelessWidget {
  const _SlotChoices({
    required this.slots,
    required this.onChanged,
    this.enabled = true,
  });
  final List<String> slots;
  final ValueChanged<List<String>> onChanged;
  final bool enabled;
  @override
  Widget build(BuildContext context) {
    final presets = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final e in {
          'Full day': scheduleSlots,
          'Morning': scheduleSlots.take(2).toList(),
          'Afternoon': scheduleSlots.skip(2).toList(),
          'Off': <String>[],
        }.entries)
          ActionChip(
            label: Text(e.key),
            onPressed: enabled ? () => onChanged(List.of(e.value)) : null,
          ),
      ],
    );
    final choices = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final slot in scheduleSlots)
          FilterChip(
            label: Text(slot),
            selected: slots.contains(slot),
            onSelected: !enabled
                ? null
                : (v) {
                    final next = List<String>.of(slots);
                    v ? next.add(slot) : next.remove(slot);
                    next.sort();
                    onChanged(next);
                  },
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 900
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                presets,
                const SizedBox(width: 24),
                Expanded(child: choices),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [presets, const SizedBox(height: 6), choices],
            ),
    );
  }
}

class _AreaEditor extends StatefulWidget {
  const _AreaEditor({this.area});
  final CollectionServiceArea? area;
  @override
  State<_AreaEditor> createState() => _AreaEditorState();
}

class _AreaEditorState extends State<_AreaEditor> {
  final form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.area?.name);
  late final lat = TextEditingController(
    text: widget.area?.latitude.toString(),
  );
  late final lng = TextEditingController(
    text: widget.area?.longitude.toString(),
  );
  late final radius = TextEditingController(
    text: widget.area?.radiusKm.toString() ?? '10',
  );
  late bool active = widget.area?.active ?? true;
  @override
  void dispose() {
    name.dispose();
    lat.dispose();
    lng.dispose();
    radius.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    final a = double.tryParse(lat.text), b = double.tryParse(lng.text);
    final selection = await Navigator.of(context).push<PickupMapSelection>(
      StaffAppearance.route(
        context,
        builder: (_) => PickupMapPicker(
          initialPoint: a == null || b == null ? null : LatLng(a, b),
        ),
      ),
    );
    if (selection != null && mounted) {
      setState(() {
        lat.text = selection.point.latitude.toString();
        lng.text = selection.point.longitude.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    title: Text(widget.area == null ? 'Add service area' : 'Edit service area'),
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Choose the centre of the area EcoCycle serves. Coverage uses straight-line distance from this centre, not road distance.',
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: name,
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'Area name'),
                validator: (v) =>
                    v!.trim().isEmpty ? 'Enter an area name' : null,
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: pick,
                icon: const Icon(Icons.map_outlined),
                label: const Text('Choose centre on map'),
              ),
              const SizedBox(height: 12),
              for (final e in [
                (lat, 'Latitude', -90.0, 90.0),
                (lng, 'Longitude', -180.0, 180.0),
                (radius, 'Coverage radius (km)', 0.1, 100.0),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextFormField(
                    controller: e.$1,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration: InputDecoration(labelText: e.$2),
                    validator: (v) {
                      final n = double.tryParse(v!);
                      return n == null || !n.isFinite || n < e.$3 || n > e.$4
                          ? 'Enter ${e.$3} to ${e.$4}'
                          : null;
                    },
                  ),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: active,
                onChanged: (v) => setState(() => active = v),
                title: const Text('Active service area'),
              ),
              const Text(
                'Published working slots protect an area from boundary changes. A new area does not automatically create collector shifts.',
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () {
          if (form.currentState!.validate()) {
            Navigator.pop(context, <String, dynamic>{
              'service_area_id': widget.area?.id,
              'name': name.text.trim(),
              'latitude': double.parse(lat.text),
              'longitude': double.parse(lng.text),
              'radius_km': double.parse(radius.text),
              'is_active': active,
            });
          }
        },
        child: const Text('Save area'),
      ),
    ],
  );
}
