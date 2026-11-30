import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../widgets/staff_interactions.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/collector_schedule.dart';
import '../../models/service_flow_data.dart' show formatDay;
import '../../theme/app_theme.dart';
import '../../services/bin_clearance_store.dart';
import '../../services/error_messages.dart';
import '../../widgets/app_confirmation.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/glass.dart';
import '../customer/smart_bin_navigation_page.dart';
import '../admin/collector_badges_page.dart';
import '../collector/clearance_door_panel.dart';

class BinClearanceLink extends StatelessWidget {
  const BinClearanceLink({
    super.key,
    required this.admin,
    this.bin,
    this.history = false,
    this.store,
    this.hasPending = false,
    this.onReturn,
  });
  final bool admin, history, hasPending;
  final String? bin;
  final ClearanceStore? store;
  final VoidCallback? onReturn;

  @override
  Widget build(BuildContext context) {
    // The administrator console keeps its inset card.
    final classic = StaffAppearance.classic(context);
    return Card(
      margin: classic ? null : EdgeInsets.zero,
      color: classic ? null : GlassStyle.of(context).fillTop,
      shape: classic
          ? null
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.xl),
              side: BorderSide(color: GlassStyle.of(context).edge),
            ),
      child: _tile(context),
    );
  }

  Widget _tile(BuildContext context) => Stack(
    children: [
      ListTile(
        shape: const RoundedRectangleBorder(),
        leading: Icon(Icons.delete_outline, color: context.colors.green),
        title: Text(
          'Smart Bin clearances',
          semanticsLabel: hasPending
              ? 'Smart Bin clearances, unfinished tasks'
              : null,
          style: TextStyle(
            color: context.colors.ink,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          admin
              ? 'Assign a bin to a free collection shift'
              : 'View bin stops and reports',
          style: TextStyle(color: context.colors.muted),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          await Navigator.push(
            context,
            StaffAppearance.route<void>(
              context,
              builder: (_) => BinClearancePage(
                admin: admin,
                bin: bin,
                history: history,
                store: store,
              ),
            ),
          );
          if (context.mounted) onReturn?.call();
        },
      ),
      if (hasPending)
        PositionedDirectional(
          top: 8,
          end: 10,
          child: IgnorePointer(
            child: DecoratedBox(
              key: const Key('pending-clearance-dot'),
              decoration: BoxDecoration(
                color: Theme.of(context).brightness == Brightness.dark
                    ? AppColors.red
                    : context.colors.red,
                shape: BoxShape.circle,
              ),
              child: const SizedBox.square(dimension: 10),
            ),
          ),
        ),
    ],
  );
}

enum DispatchView {
  unassigned('Needs assignment'),
  working('In progress'),
  history('History');

  const DispatchView(this.label);
  final String label;
  bool includes(BinClearance task) => switch (this) {
    DispatchView.unassigned => task.status == 'queued',
    DispatchView.working => task.pendingForCollector,
    DispatchView.history => task.history,
  };
}

bool canStartClearance(BinClearance task) =>
    task.status == 'assigned' &&
    (task.canStartAnytime ||
        task.row['work_date'] == scheduleDate(kualaLumpurToday()));

class BinClearancePage extends StatefulWidget {
  const BinClearancePage({
    super.key,
    required this.admin,
    this.bin,
    this.taskId,
    this.store,
    this.history = false,
    this.pickPhoto,
    this.initialView = DispatchView.unassigned,
  });
  final bool admin, history;
  final String? bin, taskId;
  final DispatchView initialView;
  final ClearanceStore? store;
  final Future<XFile?> Function(ImageSource)? pickPhoto;
  @override
  State<BinClearancePage> createState() => _BinClearancePageState();
}

class _BinClearancePageState extends State<BinClearancePage>
    with WidgetsBindingObserver {
  late final store =
      widget.store ?? SupabaseClearanceStore(Supabase.instance.client);
  late Future<List<BinClearance>> result = _load();
  late bool history = widget.history;
  late DispatchView dispatchView = widget.history
      ? DispatchView.history
      : widget.initialView;
  String? busy, error;
  final photos = <String, (Uint8List, String)>{};
  final uploaded = <String, String>{};
  int _refreshVersion = 0, _loadVersion = 0;
  bool _reading = false, _waitingForSensor = false, _foreground = true;
  Timer? _poll;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poll = Timer.periodic(const Duration(seconds: 8), (_) {
      if (_foreground &&
          _waitingForSensor &&
          !_reading &&
          busy == null &&
          ModalRoute.of(context)?.isCurrent == true) {
        unawaited(refresh());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && mounted && busy == null && !_reading) {
      unawaited(refresh());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    super.dispose();
  }

  Future<List<BinClearance>> _load() async {
    final version = ++_loadVersion;
    _reading = true;
    try {
      final rows = await store.list(widget.bin);
      if (mounted && version == _loadVersion) {
        _waitingForSensor = rows.any((t) => t.status == 'awaiting_reading');
      }
      return rows;
    } finally {
      if (mounted && version == _loadVersion) _reading = false;
    }
  }

  Future<void> refresh() async {
    final next = _load();
    setState(() {
      _refreshVersion++;
      result = next;
    });
    try {
      await next;
    } catch (_) {
      /* FutureBuilder displays the read error. */
    }
  }

  Future<void> run(BinClearance t, Future<void> Function() action) async {
    if (busy != null) return;
    setState(() {
      busy = t.id;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = friendlyErrorMessage(e));
    } finally {
      if (mounted) {
        setState(() => busy = null);
        await refresh();
      }
    }
  }

  Future<void> pick(BinClearance t) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const EcoSheetHeader('Empty bin photo'),
            for (final entry in [
              (ImageSource.camera, 'Take a photo', Icons.photo_camera),
              (ImageSource.gallery, 'Choose a photo', Icons.photo_library),
            ])
              ListTile(
                leading: Icon(entry.$3),
                title: Text(entry.$2),
                onTap: () => Navigator.pop(context, entry.$1),
              ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    await run(t, () async {
      final file =
          await (widget.pickPhoto?.call(source) ??
              ImagePicker().pickImage(
                source: source,
                maxWidth: 1600,
                maxHeight: 1600,
                imageQuality: 82,
              ));
      if (file == null) return;
      if (await file.length() > 8 * 1024 * 1024) {
        throw const FormatException('Choose a photo under 8 MB.');
      }
      final bytes = await file.readAsBytes();
      final ext = bytes.length >= 12 && bytes[0] == 255 && bytes[1] == 216
          ? 'jpg'
          : bytes.length >= 8 &&
                bytes[0] == 137 &&
                bytes[1] == 80 &&
                bytes[2] == 78 &&
                bytes[3] == 71
          ? 'png'
          : bytes.length >= 12 &&
                String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP'
          ? 'webp'
          : null;
      if (ext == null) {
        throw const FormatException('Choose a JPEG, PNG or WebP photo.');
      }
      if (mounted) {
        setState(() {
          photos[t.id] = (bytes, ext);
          uploaded.remove(t.id);
        });
      }
    });
  }

  Future<void> choose(BinClearance t) async {
    final choice = await Navigator.push<String>(
      context,
      StaffAppearance.route(
        context,
        builder: (_) => ClearanceAssignmentPage(task: t, store: store),
      ),
    );
    if (choice != null && mounted) await run(t, () => store.assign(t, choice));
  }

  Future<void> release(BinClearance t) async {
    final ok = await showEcoConfirmation(
      context: context,
      title: 'Release this shift?',
      target: t.code,
      message:
          'A bin that still needs emptying will return to the dispatch queue.',
      confirmLabel: 'Release shift',
    );
    if (ok == true && mounted) await run(t, () => store.assign(t, null));
  }

  Future<void> showProof(BinClearance t) => run(t, () async {
    final url = await store.proofUrl(t.row['proof_path'] as String);
    if (mounted) {
      await showEcoDialog<void>(
        context: context,
        builder: (_) => EcoDialog(
          constraints: const BoxConstraints(maxWidth: 560),
          scrollable: true,
          title: const Text('Empty bin photo'),
          content: Image.network(
            url,
            height: 300,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) =>
                const Center(child: Text('Photo could not be loaded.')),
          ),
        ),
      );
    }
  });
  Widget card(BinClearance t) {
    final row = t.row, photo = photos[t.id], admin = widget.admin;
    final controls = <Widget>[];
    void button(
      String title,
      IconData icon,
      VoidCallback action, {
      bool enabled = true,
      bool secondary = false,
      List<Widget>? into,
    }) {
      (into ?? controls).add(
        secondary
            ? OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: busy == null && enabled ? action : null,
                icon: Icon(icon, size: 18),
                label: Text(title),
              )
            : FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: busy == null && enabled ? action : null,
                icon: Icon(icon, size: 18),
                label: Text(title),
              ),
      );
    }

    if (admin && ['queued', 'assigned'].contains(t.status)) {
      button(
        t.status == 'queued' ? 'Assign collector' : 'Change assignment',
        Icons.event_available,
        () => choose(t),
      );
      if (t.status == 'assigned') {
        button(
          'Release shift',
          Icons.event_busy,
          () => release(t),
          secondary: true,
        );
      }
    }
    if (!admin && t.status == 'assigned') {
      button(
        'Start clearance',
        Icons.play_arrow,
        () => run(t, () => store.advance(t, 'start')),
        enabled: canStartClearance(t),
      );
    }
    if (!admin && ['assigned', 'en_route'].contains(t.status)) {
      button(
        'Open map',
        Icons.map_outlined,
        () => Navigator.push<void>(
          context,
          StaffAppearance.route(
            context,
            builder: (_) => SmartBinNavigationPage(bin: t.bin),
          ),
        ),
        secondary: true,
      );
    }
    if (!admin && t.status == 'en_route') {
      button(
        'Mark arrival',
        Icons.location_on_outlined,
        () => run(t, () => store.advance(t, 'arrive')),
      );
    }
    final legacyReport = <Widget>[];
    if (!admin && t.status == 'arrived') {
      button(
        photo == null ? 'Add empty bin photo' : 'Change photo',
        Icons.photo_camera_outlined,
        () => pick(t),
        secondary: photo != null,
        into: legacyReport,
      );
      button(
        'Submit emptying report',
        Icons.check,
        () => run(t, () async {
          final path = uploaded[t.id] ??= await store.upload(
            t.id,
            photo!.$1,
            photo.$2,
          );
          await store.advance(t, 'report', photo: path);
          photos.remove(t.id);
          uploaded.remove(t.id);
        }),
        enabled: photo != null,
        into: legacyReport,
      );
    }
    if (row['proof_path'] != null) {
      button('View proof photo', Icons.image_outlined, () => showProof(t));
    }
    final fill = (row['fill_level'] as num?)?.round();
    final day = DateTime.tryParse(row['work_date']?.toString() ?? '');
    final statusColor = switch (t.status) {
      'queued' || 'awaiting_reading' => context.colors.amber,
      'assigned' || 'en_route' || 'arrived' => context.colors.blue,
      'completed' => context.colors.green,
      _ => context.colors.muted,
    };
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StaffTaskHeading(
            kind: 'Bin clearance',
            icon: Icons.delete_outline_rounded,
            title: t.location,
            reference: t.code,
            status: t.label,
            statusColor: statusColor,
          ),
          const Divider(height: 24),
          if (row['time_slot'] != null)
            InfoRow(
              label: 'Scheduled shift',
              value: [
                if (day != null) formatDay(day),
                row['time_slot'],
              ].join(' · '),
            ),
          InfoRow(label: 'Location', value: row['address'] as String),
          if (row['time_slot'] != null)
            InfoRow(
              label: 'Collector',
              value: row['collector_name'] as String? ?? 'Assigned staff',
            ),
          if (fill != null) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Bin fill level',
                    style: TextStyle(color: context.colors.muted, fontSize: 13),
                  ),
                ),
                Text(
                  '$fill%',
                  style: TextStyle(
                    color: context.colors.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            LinearProgressIndicator(
              value: (fill / 100).clamp(0.0, 1.0),
              minHeight: 6,
              borderRadius: BorderRadius.circular(4),
              backgroundColor: context.colors.lineSoft,
              color: fill >= 90 ? context.colors.amber : context.colors.green,
              semanticsLabel: 'Bin fill level',
              semanticsValue: '$fill%',
            ),
          ],
          if (!admin && t.status == 'assigned')
            if (t.canStartAnytime)
              const Text('Demo bin. You can start this clearance at any time.')
            else if (row['work_date'] != scheduleDate(kualaLumpurToday()))
              const Text('Start on your scheduled day.'),
          if (t.status == 'awaiting_reading')
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                'Photo received. Waiting for a device reading below 70%.',
              ),
            ),
          if (t.status == 'completed')
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                'Sensor confirmed ${row['verified_fill']}% after arrival.',
              ),
            ),
          if (photo != null) ...[
            const SizedBox(height: 8),
            Image.memory(photo.$1, height: 110, fit: BoxFit.contain),
          ],
          if (!admin && t.status == 'arrived') ...[
            const SizedBox(height: 12),
            ClearanceDoorPanel(
              key: ValueKey((t.id, row['collector_id'])),
              task: t,
              store: store,
              pickPhoto: widget.pickPhoto,
              refreshVersion: _refreshVersion,
              onClosed: refresh,
              manualActions: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: legacyReport,
              ),
            ),
          ],
          if (busy == t.id) const LinearProgressIndicator(),
          if (controls.isNotEmpty) ...[
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth < 460 ||
                    MediaQuery.textScalerOf(context).scale(14) > 19.6) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: controls,
                  );
                }
                return Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: controls,
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Smart Bin clearances'),
      actions: [
        IconButton(
          tooltip: 'Refresh clearances',
          onPressed: busy == null ? refresh : null,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: AppPage(
      onRefresh: widget.admin
          ? null
          : () async {
              if (busy == null && !_reading) await refresh();
            },
      maxWidth: 840,
      children: [
        ScreenTitle(
          title: widget.admin ? 'Bin dispatch' : 'My bin stops',
          subtitle: widget.admin
              ? 'Collector shifts shared with home pickups'
              : 'Clear the assigned bin and record your visit',
        ),
        if (widget.admin)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              icon: const Icon(Icons.badge_outlined),
              label: const Text('Collector RFID cards'),
              onPressed: () => Navigator.of(context).push<void>(
                StaffAppearance.route(
                  context,
                  builder: (_) => CollectorBadgesPage(store: store),
                ),
              ),
            ),
          ),
        if (widget.taskId == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Wrap(
              spacing: 8,
              children: [
                if (widget.admin)
                  for (final view in DispatchView.values)
                    ChoiceChip(
                      label: Text(view.label),
                      selected: view == dispatchView,
                      onSelected: (_) => setState(() => dispatchView = view),
                    )
                else
                  for (final v in [false, true])
                    ChoiceChip(
                      label: Text(v ? 'History' : 'Open'),
                      selected: v == history,
                      onSelected: (_) => setState(() => history = v),
                    ),
              ],
            ),
          ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        FutureBuilder<List<BinClearance>>(
          future: result,
          builder: (context, snap) {
            if (snap.hasError) {
              return Column(
                children: [
                  Text(friendlyErrorMessage(snap.error!)),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    style: ecoActionOutline(context),
                    onPressed: refresh,
                    child: const Text('Try again'),
                  ),
                ],
              );
            }
            if (!snap.hasData) return const LinearProgressIndicator();
            final rows = snap.data!.where(
              (t) => widget.taskId != null
                  ? t.id == widget.taskId
                  : widget.admin
                  ? dispatchView.includes(t)
                  : t.history == history,
            );
            if (rows.isEmpty) {
              return const SurfaceCard(
                child: Text('No clearances in this view.'),
              );
            }
            return Column(
              children: [
                for (final t in rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: card(t),
                  ),
              ],
            );
          },
        ),
      ],
    ),
  );
}

class ClearanceAssignmentPage extends StatefulWidget {
  const ClearanceAssignmentPage({
    super.key,
    required this.task,
    required this.store,
  });
  final BinClearance task;
  final ClearanceStore store;
  @override
  State<ClearanceAssignmentPage> createState() =>
      _ClearanceAssignmentPageState();
}

class _ClearanceAssignmentPageState extends State<ClearanceAssignmentPage> {
  late DateTime day = kualaLumpurToday();
  String? selected;
  late Future<List<ClearanceRow>> options = available();
  Future<List<ClearanceRow>> available() => widget.task.canStartAnytime
      ? widget.store.anytimeOptions(widget.task.id)
      : widget.store.options(widget.task.id, day);
  void load(DateTime date) => setState(() {
    day = date;
    selected = null;
    options = available();
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Assign collector')),
    body: AppPage(
      maxWidth: 760,
      children: [
        ScreenTitle(
          title: widget.task.location,
          subtitle: widget.task.canStartAnytime
              ? '${widget.task.code} · Anytime demo clearance'
              : '${widget.task.code} · Available shifts in this service area',
        ),
        const SizedBox(height: 16),
        if (!widget.task.canStartAnytime)
          OutlinedButton.icon(
            icon: const Icon(Icons.calendar_today),
            label: Text(formatDay(day)),
            onPressed: () async {
              final today = kualaLumpurToday();
              final date = await showDatePicker(
                context: context,
                currentDate: today,
                firstDate: today,
                lastDate: today.add(const Duration(days: 30)),
                initialDate: day.isBefore(today) ? today : day,
              );
              if (date != null && mounted) load(date);
            },
          ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline, size: 18, color: context.colors.blue),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.task.canStartAnytime
                    ? 'Choose a collector. Their available shift reserves the assignment, and they can start the demo at any time.'
                    : 'Slots needed for existing home bookings are reserved, including bookings awaiting assignment.',
                style: TextStyle(color: context.colors.muted, height: 1.45),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        FutureBuilder<List<ClearanceRow>>(
          future: options,
          builder: (ctx, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            if (snap.hasError) {
              return Column(
                children: [
                  Text(friendlyErrorMessage(snap.error!)),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    style: ecoActionOutline(context),
                    onPressed: () => load(day),
                    child: const Text('Retry'),
                  ),
                ],
              );
            }
            final rows = snap.data!;
            if (rows.isEmpty) {
              return SurfaceCard(
                child: Text(
                  widget.task.canStartAnytime
                      ? 'No free collector shifts. Publish an available shift for this service area.'
                      : 'No free shifts. Choose another date or publish more collector coverage for this area.',
                ),
              );
            }
            return Column(
              children: [
                for (final row in rows)
                  Card(
                    color: selected == row['schedule_id']
                        ? context.colors.greenSoft
                        : context.colors.panel,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      side: BorderSide(
                        color: selected == row['schedule_id']
                            ? context.colors.green
                            : context.colors.lineSoft,
                      ),
                    ),
                    child: ListTile(
                      selected: selected == row['schedule_id'],
                      leading: Icon(
                        selected == row['schedule_id']
                            ? Icons.check_circle_outline
                            : Icons.radio_button_off,
                      ),
                      title: Text(
                        widget.task.canStartAnytime
                            ? '${row['collector_name']}'
                            : '${row['time_slot']}  ·  ${row['collector_name']}',
                        style: TextStyle(
                          color: context.colors.ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Text(
                        [
                              if (widget.task.canStartAnytime) ...[
                                if (DateTime.tryParse(
                                      row['work_date']?.toString() ?? '',
                                    )
                                    case final date?)
                                  formatDay(date),
                                row['time_slot'],
                              ],
                              row['area_name'],
                              row['vehicle_no'],
                            ]
                            .whereType<String>()
                            .where((part) => part.isNotEmpty)
                            .join(' · '),
                        style: TextStyle(color: context.colors.muted),
                      ),
                      onTap: () => setState(
                        () => selected = row['schedule_id'] as String,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: selected == null
              ? null
              : () => Navigator.pop(context, selected),
          icon: const Icon(Icons.check),
          label: const Text('Confirm assignment'),
        ),
      ],
    ),
  );
}
