import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme.dart';

/// A device preference, deliberately separate from account/business data.
class AppearanceController extends ChangeNotifier {
  AppearanceController({ThemeMode initialMode = ThemeMode.system})
    : _mode = initialMode;

  static const preferenceKey = 'ecocycle.appearance.v1';
  ThemeMode _mode;
  ThemeMode get mode => _mode;
  int _revision = 0;
  bool _disposed = false;
  Future<void> _writes = Future.value();

  Future<void> load() async {
    final revision = _revision;
    try {
      final saved = (await SharedPreferences.getInstance()).getString(
        preferenceKey,
      );
      if (_disposed || revision != _revision) return;
      _mode = ThemeMode.values.firstWhere(
        (v) => v.name == saved,
        orElse: () => ThemeMode.system,
      );
      notifyListeners();
    } catch (_) {
      // Platform storage may be unavailable. System appearance remains usable.
    }
  }

  Future<void> select(ThemeMode value) {
    _revision++;
    _mode = value;
    notifyListeners();
    // Preserve the order of rapid taps even when platform writes are delayed.
    return _writes = _writes.then((_) async {
      try {
        await (await SharedPreferences.getInstance()).setString(
          preferenceKey,
          value.name,
        );
      } catch (_) {
        // Keep the selected appearance for the current session.
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class AppearanceScope extends InheritedNotifier<AppearanceController> {
  const AppearanceScope({
    super.key,
    required AppearanceController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppearanceController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}

class ThemeToggleButton extends StatelessWidget {
  const ThemeToggleButton({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppearanceScope.maybeOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      key: const Key('theme-toggle'),
      tooltip: dark ? 'Switch to light mode' : 'Switch to dark mode',
      onPressed: controller == null
          ? null
          : () => controller.select(dark ? ThemeMode.light : ThemeMode.dark),
      icon: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.medium),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: animation, child: child),
        ),
        child: Icon(
          dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
          key: ValueKey(dark),
        ),
      ),
    );
  }
}

class AppearanceSettings extends StatelessWidget {
  const AppearanceSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppearanceScope.maybeOf(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.contrast, color: context.colors.green),
                const SizedBox(width: 10),
                Text(
                  'Appearance',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Choose a look for this device.',
              style: TextStyle(color: context.colors.muted),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final entry in const [
                  (ThemeMode.system, 'System', Icons.brightness_auto_outlined),
                  (ThemeMode.light, 'Light', Icons.light_mode_outlined),
                  (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
                ])
                  ChoiceChip(
                    key: ValueKey('appearance-${entry.$1.name}'),
                    showCheckmark: false,
                    avatar: Icon(entry.$3, size: 18),
                    label: Text(entry.$2),
                    selected:
                        (controller?.mode ?? ThemeMode.system) == entry.$1,
                    onSelected: controller == null
                        ? null
                        : (_) => controller.select(entry.$1),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
