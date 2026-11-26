import 'dart:async';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import '../../widgets/staff_interactions.dart';
import 'bin_clearance_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/collector_schedule.dart';
import '../../models/service_flow_data.dart' show formatDay;
import '../admin/collection_planning_page.dart';
import '../../services/collection_planning_store.dart';
import '../../models/home_collection_data.dart';
import '../../services/collector_schedule_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

class CollectorTimetablePage extends StatefulWidget {
  const CollectorTimetablePage({
    super.key,
    required this.admin,
    this.store,
    this.initialDate,
    this.showDay = false,
    this.initialCollectorId,
    this.onOpenTasks,
    this.planningStore,
    this.viewSwitcher,
    this.collectorActions,
    this.refreshRevision = 0,
  });
  final bool admin;
  final Widget? collectorActions;
  final int refreshRevision;
  final Widget? viewSwitcher;
  final CollectionPlanningStore? planningStore;
  final CollectorScheduleStore? store;
  final DateTime? initialDate;
  final bool showDay;
  final String? initialCollectorId;
  final VoidCallback? onOpenTasks;
  @override
  State<CollectorTimetablePage> createState() => _CollectorTimetablePageState();
}

class _CollectorTimetablePageState extends State<CollectorTimetablePage> {
  late final _store =
      widget.store ?? SupabaseCollectorScheduleStore(Supabase.instance.client);
  late DateTime _date = widget.initialDate ?? kualaLumpurToday();
  late String? _collector = widget.initialCollectorId;
  late bool _week = !widget.admin && !widget.showDay;
  CollectorTimetable? _data;
  bool _loading = false;
  String? _error;
  int _request = 0;
  Timer? _boundary;
  DateTime get _start =>
      _week ? _date.subtract(Duration(days: _date.weekday - 1)) : _date;
  DateTime get _end => _week ? _start.add(const Duration(days: 6)) : _date;
  DateTime get _today => _data?.today ?? kualaLumpurToday();
  DateTime get _firstDate => _today.subtract(const Duration(days: 365));
  DateTime get _lastDate => _today.add(const Duration(days: 30));
  void _moveDate(int days) {
    final next = _date.add(Duration(days: days));
    setState(
      () => _date = next.isBefore(_firstDate)
          ? _firstDate
          : next.isAfter(_lastDate)
          ? _lastDate
          : next,
    );
    _reload();
  }

  @override
  void initState() {
    super.initState();
    _scheduleBoundary();
    _reload();
  }

  @override
  void didUpdateWidget(CollectorTimetablePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshRevision != widget.refreshRevision) _reload();
  }

  void _scheduleBoundary() {
    final now = DateTime.now().toUtc();
    final day = now.add(const Duration(hours: 8));
    final midnight = DateTime.utc(day.year, day.month, day.day + 1, -8);
    final next = scheduleSlots
        .map((slot) => shiftEndUtc(day, slot))
        .firstWhere((end) => end.isAfter(now), orElse: () => midnight);
    _boundary = Timer(next.difference(now), () {
      if (!mounted) return;
      if (next == midnight) {
        _reload();
      } else {
        setState(() {});
      }
      _scheduleBoundary();
    });
  }

  @override
  void dispose() {
    _boundary?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _store.load(
        _start,
        _end,
        collectorId: widget.admin ? null : _collector,
      );
      if (mounted && request == _request) {
        setState(() {
          _data = result;
          if (_collector != null &&
              !result.collectors.any((p) => p.collectorId == _collector)) {
            _collector = null;
          }
        });
      }
    } catch (e) {
      if (mounted && request == _request) {
        setState(() => _error = collectionPlanningError(e));
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _pickDate() async {
    final today = _data?.today ?? kualaLumpurToday();
    final date = await showDatePicker(
      context: context,
      currentDate: today,
      initialDate: _date.isBefore(_firstDate)
          ? _firstDate
          : (_date.isAfter(_lastDate) ? _lastDate : _date),
      firstDate: today.subtract(const Duration(days: 365)),
      lastDate: today.add(const Duration(days: 30)),
    );
    if (date == null || !mounted) return;
    setState(() => _date = date);
    await _reload();
  }

  bool _editable(DateTime date) {
    final today = _data!.today;
    return !date.isBefore(today) &&
        !date.isAfter(today.add(const Duration(days: 30)));
  }

  Future<void> _plan({
    String mode = 'template',
    String? collectorId,
    DateTime? date,
  }) async {
    if (_data == null) return;
    await Navigator.of(context).push(
      StaffAppearance.route<void>(
        context,
        builder: (_) => CollectionPlanningPage(
          collectors: _data!.collectors,
          store: widget.planningStore,
          initialCollectorId: collectorId ?? _collector,
          initialDate: date,
          initialMode: mode,
        ),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _edit(CollectorAccount person, DateTime date) =>
      _plan(mode: 'batch', collectorId: person.collectorId, date: date);
  Future<void> _copy() => _plan(mode: 'copy', date: _date);

  Future<void> _task(ScheduleTask task) => showEcoDialog<void>(
    context: context,
    builder: (context) => EcoDialog(
      cancelAction: TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      title: Text(task.reference),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            task.deviceName,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          Text(task.customerName),
          const SizedBox(height: 6),
          Text(task.address),
          const SizedBox(height: 12),
          StatusBadge(task.label, color: AppColors.blue),
        ],
      ),
      actions: [
        if (widget.onOpenTasks != null)
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              widget.onOpenTasks!();
            },
            child: Text(
              widget.admin ? 'Open Home Collection' : 'Open my tasks',
            ),
          ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => AppPage(
    onRefresh: widget.admin ? null : _reload,
    maxWidth: widget.admin ? 1240 : 960,
    padding: widget.admin
        ? const EdgeInsets.fromLTRB(26, 25, 26, 36)
        : const EdgeInsets.all(20),
    children: [
      if (widget.admin)
        Row(
          children: [
            const Expanded(
              child: AdminHeader(
                title: 'Collector timetable',
                subtitle: 'Plan working slots and protect every booked pickup.',
                owner: 'Schedule',
              ),
            ),
            _refreshButton(),
          ],
        )
      else
        ScreenTitle(
          title: 'My schedule',
          subtitle: 'Home pickups and Smart Bin clearances.',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.collectorActions != null) widget.collectorActions!,
              _refreshButton(),
            ],
          ),
        ),
      if (widget.viewSwitcher case final tabs?) ...[
        const SizedBox(height: 22),
        tabs,
        const SizedBox(height: 16),
      ] else
        const SizedBox(height: 20),
      Wrap(
        spacing: 8,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (widget.admin) ...[
            _dateControl(),
            _modeControl(),
          ] else ...[
            SizedBox(width: double.infinity, child: _modeControl()),
            _dateControl(),
          ],
          if (widget.admin && _data != null)
            SizedBox(
              width: 220,
              child: ecoSelectField<String>(
                context,
                key: ValueKey('schedule-filter-$_collector'),
                initialValue: _collector ?? '',
                decoration: const InputDecoration(
                  labelText: 'Collector',
                  isDense: true,
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('All collectors'),
                  ),
                  ..._data!.collectors.map(
                    (p) => DropdownMenuItem(
                      value: p.collectorId,
                      child: Text(p.name),
                    ),
                  ),
                ],
                onChanged: _loading
                    ? null
                    : (value) {
                        setState(() => _collector = value == '' ? null : value);
                        _reload();
                      },
              ),
            ),
          if (widget.admin)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: _loading || _collector == null ? null : _copy,
              icon: const Icon(Icons.copy_all),
              label: const Text('Copy previous week'),
            ),
        ],
      ),
      if (widget.admin) ...[
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _loading || _data == null ? null : () => _plan(),
          icon: const Icon(Icons.auto_awesome_outlined),
          label: const Text('Weekly templates & service areas'),
        ),
      ],
      const SizedBox(height: 12),
      Text(
        'Malaysia time · Each two-hour shift includes travel.',
        style: TextStyle(fontSize: 12, color: context.colors.muted),
      ),
      if (_loading)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: LinearProgressIndicator(),
        ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(_error!, style: TextStyle(color: context.colors.red)),
        ),
      if (_data != null && !_loading && _error == null) ...[
        const SizedBox(height: 18),
        if (widget.admin &&
            _data!.capacity.any(
              (c) => c.understaffed && !c.date.isBefore(_today),
            ))
          SurfaceCard(
            child: Text(
              'Staffing needed: ${_data!.capacity.where((c) => c.understaffed && !c.date.isBefore(_today)).length} slot(s) have more bookings than scheduled staff. Add working slots or arrange changes before accepting more pickups.',
              style: TextStyle(color: context.colors.red),
            ),
          ),
        if (_data!.collectors.isEmpty)
          const SurfaceCard(
            child: Text(
              'No collector profiles found. Assign the Collector role and complete Work details first.',
            ),
          ),
        if (_week && !widget.admin)
          LayoutBuilder(
            builder: (context, box) {
              if (box.maxWidth >= 680) return _fullWeek();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _weekPicker(),
                  const SizedBox(height: 12),
                  _day(_date),
                ],
              );
            },
          )
        else if (_week) ...[
          for (var i = 0; i < 7; i++) _day(_start.add(Duration(days: i))),
        ] else
          _day(_date),
      ],
    ],
  );

  Widget _refreshButton() => IconButton(
    tooltip: 'Refresh timetable',
    onPressed: _loading ? null : _reload,
    icon: _loading
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.refresh),
  );

  Widget _modeControl() => SegmentedButton<bool>(
    segments: const [
      ButtonSegment(value: false, label: Text('Day')),
      ButtonSegment(value: true, label: Text('Week')),
    ],
    selected: {_week},
    onSelectionChanged: _loading
        ? null
        : (value) {
            setState(() => _week = value.single);
            _reload();
          },
  );

  Widget _dateControl() {
    final previous = IconButton(
      tooltip: 'Previous',
      onPressed: _loading || !_date.isAfter(_firstDate)
          ? null
          : () => _moveDate(_week ? -7 : -1),
      icon: const Icon(Icons.chevron_left),
    );
    final next = IconButton(
      tooltip: 'Next',
      onPressed: _loading || !_date.isBefore(_lastDate)
          ? null
          : () => _moveDate(_week ? 7 : 1),
      icon: const Icon(Icons.chevron_right),
    );
    final picker = OutlinedButton.icon(
      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
      onPressed: _loading ? null : _pickDate,
      icon: const Icon(Icons.calendar_month_outlined, size: 18),
      label: Text(
        widget.admin ? scheduleDate(_date) : formatDay(_date),
        textAlign: TextAlign.center,
      ),
    );
    if (widget.admin) {
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [previous, picker, next],
      );
    }
    return Row(
      children: [
        previous,
        Expanded(child: picker),
        next,
      ],
    );
  }

  Widget _fullWeek() => Column(
    children: [for (var i = 0; i < 7; i++) _day(_start.add(Duration(days: i)))],
  );

  Widget _weekPicker() => LayoutBuilder(
    builder: (context, box) {
      final minWidth = MediaQuery.textScalerOf(
        context,
      ).scale(42).clamp(44.0, 96.0);
      final columns = box.maxWidth >= minWidth * 7 + 18 ? 7 : 4;
      final width = (box.maxWidth - (columns - 1) * 3) / columns;
      return Wrap(
        spacing: 3,
        runSpacing: 4,
        children: [
          for (var i = 0; i < 7; i++)
            SizedBox(
              width: width,
              child: _dayButton(_start.add(Duration(days: i))),
            ),
        ],
      );
    },
  );

  Widget _dayButton(DateTime day) {
    final selected = DateUtils.isSameDay(day, _date);
    final colors = context.colors;
    return Semantics(
      selected: selected,
      child: Tooltip(
        message: MaterialLocalizations.of(context).formatFullDate(day),
        child: TextButton(
          onPressed: day.isBefore(_firstDate) || day.isAfter(_lastDate)
              ? null
              : () => setState(() => _date = day),
          style: TextButton.styleFrom(
            backgroundColor: selected ? colors.greenSoft : colors.field,
            foregroundColor: selected ? colors.green : colors.ink,
            padding: const EdgeInsets.symmetric(vertical: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.sm),
              side: BorderSide(
                color: selected ? colors.green : colors.lineSoft,
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _weekdays[day.weekday - 1],
                style: const TextStyle(fontSize: 12),
              ),
              Text(
                day.day.toString(),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  Widget _day(DateTime date) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: SurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${_weekdays[date.weekday - 1]}, ${formatDay(date)}',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
          for (final person in _data!.collectors.where(
            (p) => _collector == null || p.collectorId == _collector,
          ))
            _personSchedule(person, date),
          if (widget.admin) ...[
            const Text(
              'Service area capacity · all collectors',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                for (final cap
                    in (_data!.areaCapacity.isEmpty
                            ? _data!.capacity
                            : _data!.areaCapacity)
                        .where(
                          (c) => scheduleDate(c.date) == scheduleDate(date),
                        ))
                  Text(
                    '${cap.areaName == null ? '' : '${cap.areaName} · '}${cap.slot}: ${cap.binJobs == 0 ? '${cap.booked}/${cap.capacity} booked' : '${cap.booked} home · ${cap.binJobs} bin · ${cap.remaining} free'}',
                    style: TextStyle(
                      fontSize: 12,
                      color: cap.understaffed
                          ? context.colors.red
                          : context.colors.muted,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
  Widget _personSchedule(CollectorAccount person, DateTime date) {
    final entries = [
      for (final slot in scheduleSlots)
        _data!.entry(person.collectorId, date, slot),
    ];
    final areas = entries.nonNulls
        .where((e) => e.working || e.tasks.isNotEmpty || e.binCode != null)
        .map((e) => e.areaName?.trim())
        .toSet();
    final sharedArea = areas.length == 1 ? areas.single : null;
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              _meta(
                Icons.local_shipping_outlined,
                "${person.name} · ${person.vehicleNo ?? 'No vehicle'}",
              ),
              if (widget.admin)
                TextButton.icon(
                  onPressed: _editable(date) && person.accountStatus == 'active'
                      ? () => _edit(person, date)
                      : null,
                  icon: const Icon(Icons.edit_calendar, size: 18),
                  label: const Text('Edit schedule'),
                ),
            ],
          ),
          if (sharedArea != null && sharedArea.isNotEmpty) ...[
            const SizedBox(height: 5),
            _meta(Icons.place_outlined, sharedArea),
          ],
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, box) {
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final columns = (box.maxWidth + 8) ~/ (224 * scale + 8);
              final count = columns >= 4
                  ? 4
                  : columns >= 2
                  ? 2
                  : 1;
              final width = (box.maxWidth - (count - 1) * 8) / count;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < scheduleSlots.length; i++)
                    SizedBox(
                      width: width,
                      child: _slot(
                        person,
                        date,
                        scheduleSlots[i],
                        entries[i],
                        sharedArea,
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _meta(IconData icon, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 16, color: context.colors.muted),
      const SizedBox(width: 7),
      Flexible(
        child: Text(
          text,
          style: TextStyle(
            color: context.colors.muted,
            fontSize: 13,
            height: 1.35,
          ),
        ),
      ),
    ],
  );

  Widget _slot(
    CollectorAccount person,
    DateTime date,
    String slot,
    CollectorScheduleEntry? entry,
    String? sharedArea,
  ) {
    final task = entry?.tasks.firstOrNull;
    final working = entry?.working ?? false;
    final unavailable = person.accountStatus != 'active'
        ? 'Account inactive'
        : (person.vehicleNo?.trim().isEmpty ?? true) ||
              (person.assignedArea?.trim().isEmpty ?? true)
        ? 'Work details incomplete'
        : date == _today && person.availabilityStatus != 'available'
        ? 'Unavailable today'
        : null;
    final ended =
        working &&
        task == null &&
        entry?.binCode == null &&
        shiftHasEnded(date, slot, DateTime.now());
    final label =
        (entry?.binCode != null ? 'Bin clearance · ${entry!.binCode}' : null) ??
        (task == null ? null : 'Home pickup · ${task.label}') ??
        (entry == null
            ? 'Not scheduled'
            : ended
            ? 'Shift ended'
            : working
            ? unavailable ??
                  (widget.admin ? 'Available to assign' : 'Working · no pickup')
            : 'Off duty');
    final hasBin = entry?.binCode != null;
    final activeShift = working && !ended && unavailable == null;
    final colors = context.colors;
    final color = hasBin
        ? colors.blue
        : task != null || activeShift
        ? colors.green
        : colors.muted;
    final icon = hasBin
        ? Icons.delete_outline
        : task != null
        ? Icons.local_shipping_outlined
        : activeShift
        ? Icons.event_available_outlined
        : Icons.schedule_outlined;
    final radius = BorderRadius.circular(AppRadii.md);
    return Material(
      color: colors.field,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: colors.lineSoft),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: entry?.binCode != null
            ? () => Navigator.push<void>(
                context,
                StaffAppearance.route(
                  context,
                  builder: (_) => BinClearancePage(
                    admin: widget.admin,
                    bin: entry!.binCode,
                    taskId: entry.binTaskId,
                  ),
                ),
              )
            : task == null
            ? null
            : () => _task(task),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SoftIcon(icon: icon, color: color, size: 34),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      slot.replaceAll('-', ' – '),
                      style: TextStyle(
                        color: colors.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      style: TextStyle(
                        color: color,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (ended && unavailable != null)
                      Text(unavailable, style: TextStyle(color: colors.muted)),
                    if (task != null) ...[
                      const SizedBox(height: 4),
                      Text(task.reference),
                      Text(
                        task.customerName,
                        style: TextStyle(color: colors.muted),
                      ),
                    ],
                    if (entry?.areaName case final area?
                        when area.trim().isNotEmpty &&
                            area.trim() != sharedArea) ...[
                      const SizedBox(height: 4),
                      _meta(Icons.place_outlined, area),
                    ],
                  ],
                ),
              ),
              if (task != null || hasBin)
                Icon(Icons.chevron_right, size: 18, color: colors.muted),
            ],
          ),
        ),
      ),
    );
  }
}
