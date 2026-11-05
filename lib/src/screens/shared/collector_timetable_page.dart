import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/collector_schedule.dart';
import '../../models/home_collection_data.dart';
import '../../services/collector_schedule_store.dart';
import '../../services/home_collection_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

class CollectorTimetablePage extends StatefulWidget {
  const CollectorTimetablePage({
    super.key,
    required this.admin,
    this.store,
    this.initialDate,
    this.initialCollectorId,
    this.onOpenTasks,
  });
  final bool admin;
  final CollectorScheduleStore? store;
  final DateTime? initialDate;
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
  late bool _week = !widget.admin;
  CollectorTimetable? _data;
  bool _loading = false, _copying = false;
  String? _error;
  int _request = 0;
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
    _reload();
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
        setState(() => _error = collectionErrorMessage(e));
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  void _message(String value) => AppNotice.show(context, value);
  Future<void> _pickDate() async {
    final today = _data?.today ?? kualaLumpurToday();
    final date = await showDatePicker(
      context: context,
      initialDate: _date,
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

  Future<void> _edit(CollectorAccount person, DateTime date) async {
    if (!widget.admin || !_editable(date)) return;
    final saved = await showEcoDialog<bool>(
      context: context,
      builder: (_) => _ScheduleEditor(
        person: person,
        date: date,
        timetable: _data!,
        store: _store,
      ),
    );
    if (saved == true && mounted) {
      _message('Schedule saved. Collector notified.');
      await _reload();
    }
  }

  Future<void> _copy() async {
    if (_collector == null) {
      _message('Choose one collector before copying a week.');
      return;
    }
    final start = _date.subtract(Duration(days: _date.weekday - 1));
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (context) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        title: const Text('Copy previous week?'),
        content: Text(
          'Copy working slots into the week of ${scheduleDate(start)}. Existing pickups and booking capacity are protected. A conflict cancels the whole copy.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Copy week'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _copying = true);
    try {
      final days = await _store.copyPreviousWeek(_collector!, start);
      if (mounted) {
        _message('$days days updated.');
        await _reload();
      }
    } catch (e) {
      if (mounted) _message(collectionErrorMessage(e));
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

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
    maxWidth: 1380,
    padding: const EdgeInsets.all(20),
    children: [
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.admin ? 'Collector timetable' : 'My schedule',
                  style: const TextStyle(
                    fontSize: 27,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  widget.admin
                      ? 'Plan working slots and protect every booked pickup.'
                      : 'Working hours and assigned home collections.',
                  style: TextStyle(color: context.colors.muted),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Refresh timetable',
            onPressed: _loading ? null : _reload,
            icon: _loading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      const SizedBox(height: 20),
      Wrap(
        spacing: 8,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            tooltip: 'Previous',
            onPressed: _loading || !_date.isAfter(_firstDate)
                ? null
                : () => _moveDate(_week ? -7 : -1),
            icon: const Icon(Icons.chevron_left),
          ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: _loading ? null : _pickDate,
            icon: const Icon(Icons.calendar_month),
            label: Text(scheduleDate(_date)),
          ),
          IconButton(
            tooltip: 'Next',
            onPressed: _loading || !_date.isBefore(_lastDate)
                ? null
                : () => _moveDate(_week ? 7 : 1),
            icon: const Icon(Icons.chevron_right),
          ),
          SegmentedButton<bool>(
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
          ),
          if (widget.admin && _data != null)
            SizedBox(
              width: 220,
              child: DropdownButtonFormField<String>(
                key: ValueKey('schedule-filter-$_collector'),
                initialValue: _collector ?? '',
                isExpanded: true,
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
              onPressed: _loading || _copying || _collector == null
                  ? null
                  : _copy,
              icon: const Icon(Icons.copy_all),
              label: Text(_copying ? 'Copying…' : 'Copy previous week'),
            ),
        ],
      ),
      const SizedBox(height: 12),
      Text(
        'Malaysia time · Each two-hour slot includes travel and onsite inspection.',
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
        if (_week) ...[
          for (var i = 0; i < 7; i++) _day(_start.add(Duration(days: i))),
        ] else
          _day(_date),
      ],
    ],
  );
  Widget _day(DateTime date) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: SurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][date.weekday - 1]} · ${scheduleDate(date)}',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          for (final person in _data!.collectors.where(
            (p) => _collector == null || p.collectorId == _collector,
          )) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${person.name} · ${person.vehicleNo ?? 'No vehicle'}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                if (widget.admin)
                  TextButton.icon(
                    onPressed:
                        _editable(date) && person.accountStatus == 'active'
                        ? () => _edit(person, date)
                        : null,
                    icon: const Icon(Icons.edit_calendar, size: 18),
                    label: const Text('Edit schedule'),
                  ),
              ],
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final count = constraints.maxWidth > 800
                    ? 4
                    : constraints.maxWidth > 470
                    ? 2
                    : 1;
                final width = (constraints.maxWidth - (count - 1) * 10) / count;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final slot in scheduleSlots)
                      SizedBox(width: width, child: _slot(person, date, slot)),
                  ],
                );
              },
            ),
            const SizedBox(height: 14),
          ],
          if (widget.admin)
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                for (final cap in _data!.capacity.where(
                  (c) => scheduleDate(c.date) == scheduleDate(date),
                ))
                  Text(
                    '${cap.slot}: ${cap.booked}/${cap.capacity} booked',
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
      ),
    ),
  );
  Widget _slot(CollectorAccount person, DateTime date, String slot) {
    final entry = _data!.entry(person.collectorId, date, slot);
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
    final label =
        task?.label ??
        (entry == null
            ? 'Not scheduled'
            : working
            ? unavailable ??
                  (widget.admin ? 'Available to assign' : 'Working · no pickup')
            : 'Off duty');
    final color = task != null
        ? (task.status == 'completed' ? AppColors.green : AppColors.blue)
        : working && unavailable == null
        ? AppColors.green
        : context.colors.muted;
    return Material(
      color: task != null
          ? context.colors.blueSoft
          : working
          ? context.colors.greenSoft
          : context.colors.field,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: task == null ? null : () => _task(task),
        child: Container(
          constraints: const BoxConstraints(minHeight: 104),
          padding: const EdgeInsets.all(13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(slot, style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              Text(
                label,
                style: TextStyle(
                  color: context.colors.tone(color),
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (task != null) ...[
                const SizedBox(height: 5),
                Text(task.reference),
                Text(task.customerName, overflow: TextOverflow.ellipsis),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ScheduleEditor extends StatefulWidget {
  const _ScheduleEditor({
    required this.person,
    required this.date,
    required this.timetable,
    required this.store,
  });
  final CollectorAccount person;
  final DateTime date;
  final CollectorTimetable timetable;
  final CollectorScheduleStore store;
  @override
  State<_ScheduleEditor> createState() => _ScheduleEditorState();
}

class _ScheduleEditorState extends State<_ScheduleEditor> {
  late final _slots = {
    for (final slot in scheduleSlots)
      if (widget.timetable
              .entry(widget.person.collectorId, widget.date, slot)
              ?.working ??
          false)
        slot,
  };
  late final _note = TextEditingController(
    text:
        widget.timetable.entries
            .where(
              (e) =>
                  e.collectorId == widget.person.collectorId &&
                  scheduleDate(e.date) == scheduleDate(widget.date),
            )
            .firstOrNull
            ?.note ??
        '',
  );
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.saveDay(
        widget.person.collectorId,
        widget.date,
        _slots.toList(),
        _note.text,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = collectionErrorMessage(e);
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: EcoDialog(
      form: true,
      cancelAction: TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      title: const Text('Edit collector schedule'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${widget.person.name} · ${scheduleDate(widget.date)}'),
              const SizedBox(height: 12),
              const Text('Working slots'),
              for (final slot in scheduleSlots)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _slots.contains(slot),
                  title: Text(slot),
                  subtitle:
                      (widget.timetable
                              .entry(
                                widget.person.collectorId,
                                widget.date,
                                slot,
                              )
                              ?.tasks
                              .isNotEmpty ??
                          false)
                      ? const Text(
                          'Pickup assigned · reassign before setting off duty',
                        )
                      : null,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() {
                          if (value == true) {
                            _slots.add(slot);
                          } else {
                            _slots.remove(slot);
                          }
                        }),
                ),
              TextField(
                controller: _note,
                enabled: !_saving,
                maxLength: 500,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
              ),
              if (_error != null)
                Text(_error!, style: TextStyle(color: context.colors.red)),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save schedule'),
        ),
      ],
    ),
  );
}
