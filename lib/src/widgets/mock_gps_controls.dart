import 'package:flutter/material.dart';
import '../services/mock_gps_demo_launcher.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart' show ecoActionOutline;

class MockGpsControls extends StatelessWidget {
  const MockGpsControls({
    super.key,
    required this.state,
    required this.busy,
    required this.canPlay,
    required this.onAction,
  });
  final MockGpsDemoState state;
  final bool busy, canPlay;
  final void Function(String action, {double? speedKmh, int? multiplier})
  onAction;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: context.accentSoft,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.gps_fixed, color: context.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                state.finished
                    ? 'Mock GPS · Road endpoint reached'
                    : state.playing
                    ? 'Mock GPS · Moving'
                    : 'Mock GPS · Paused',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            Text('${(state.progress * 100).round()}%'),
          ],
        ),
        const SizedBox(height: 12),
        LinearProgressIndicator(value: state.progress),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const ValueKey('mock-gps-play'),
              onPressed:
                  busy || (!state.playing && (!canPlay || state.finished))
                  ? null
                  : () => onAction(state.playing ? 'pause' : 'play'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              icon: Icon(state.playing ? Icons.pause : Icons.play_arrow),
              label: Text(state.playing ? 'Pause' : 'Start movement'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('mock-gps-restart'),
              onPressed: busy ? null : () => onAction('restart'),
              style: ecoActionOutline(context).copyWith(
                minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
              ),
              icon: const Icon(Icons.restart_alt),
              label: const Text('Restart'),
            ),
            OutlinedButton(
              key: const ValueKey('mock-gps-end'),
              onPressed: busy ? null : () => onAction('finish'),
              style: ecoActionOutline(context).copyWith(
                minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
              ),
              child: const Text('End demo'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 210,
              child: DropdownButton<double>(
                isExpanded: true,
                value: [5.0, 30.0, 60.0].contains(state.speedKmh)
                    ? state.speedKmh
                    : 30,
                items: const [
                  DropdownMenuItem(value: 5, child: Text('5 km/h')),
                  DropdownMenuItem(value: 30, child: Text('30 km/h')),
                  DropdownMenuItem(value: 60, child: Text('60 km/h')),
                ],
                onChanged: busy
                    ? null
                    : (value) {
                        if (value != null) {
                          onAction(
                            'speed',
                            speedKmh: value,
                            multiplier: state.multiplier,
                          );
                        }
                      },
              ),
            ),
            SizedBox(
              width: 210,
              child: DropdownButton<int>(
                isExpanded: true,
                value: state.multiplier,
                items: [
                  for (final value in [1, 5, 10, 20])
                    DropdownMenuItem(
                      value: value,
                      child: Text('$value× playback'),
                    ),
                ],
                onChanged: busy
                    ? null
                    : (value) {
                        if (value != null) {
                          onAction(
                            'speed',
                            speedKmh: state.speedKmh,
                            multiplier: value,
                          );
                        }
                      },
              ),
            ),
          ],
        ),
        if (state.point case final point?)
          Text(
            'Browser GPS: ${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
            style: const TextStyle(fontSize: 12),
          ),
        const SizedBox(height: 6),
        const Text(
          'Simulated browser location. Directions and ETA use normal navigation.',
          style: TextStyle(fontSize: 12),
        ),
      ],
    ),
  );
}
