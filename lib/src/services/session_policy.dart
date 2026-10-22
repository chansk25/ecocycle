import 'package:shared_preferences/shared_preferences.dart';

/// Remember me on the login screen.
///
/// * Remembered: the device stays signed in until EcoCycle has not been
///   opened for [rememberWindow]. Every launch, resume and page load moves
///   the window forward, so someone who keeps using the app stays signed in.
/// * Not remembered: the session ends the next time the app starts.
///
/// Supabase keeps the refresh token valid on its side; this policy signs the
/// device out (which also revokes the token) when the window has passed.
const rememberWindow = Duration(days: 30);

const rememberWindowExpiredMessage =
    'You were signed out because EcoCycle was not used for 30 days. '
    'Please log in again.';

enum LaunchDecision { keep, expired, notRemembered }

/// What to do with a saved session when the app starts. [remember] is null
/// for a session saved before Remember me existed; it is kept.
LaunchDecision launchDecision({
  required bool? remember,
  required DateTime? lastActive,
  required DateTime now,
}) {
  if (remember == false) return LaunchDecision.notRemembered;
  if (remember == null || lastActive == null) return LaunchDecision.keep;
  return now.difference(lastActive) >= rememberWindow
      ? LaunchDecision.expired
      : LaunchDecision.keep;
}

/// Device storage for the Remember me choice.
abstract class SessionPrefs {
  Future<bool?> remember();
  Future<DateTime?> lastActive();

  /// The email of the last remembered sign-in, used to fill the login form.
  Future<String?> rememberedEmail();

  /// Saves the choice made at sign-in and starts the window at [now].
  Future<void> startSession({
    required bool remember,
    required String email,
    required DateTime now,
  });

  /// Moves the window forward for a remembered session.
  Future<void> touch(DateTime now);

  /// Clears the window after signing out. The remembered email stays.
  Future<void> endSession();
}

class SharedSessionPrefs implements SessionPrefs {
  const SharedSessionPrefs();

  static const _rememberKey = 'ecocycle.remember_me';
  static const _lastActiveKey = 'ecocycle.last_active_ms';
  static const _emailKey = 'ecocycle.remembered_email';

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  @override
  Future<bool?> remember() async => (await _prefs).getBool(_rememberKey);

  @override
  Future<DateTime?> lastActive() async {
    final ms = (await _prefs).getInt(_lastActiveKey);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  @override
  Future<String?> rememberedEmail() async =>
      (await _prefs).getString(_emailKey);

  @override
  Future<void> startSession({
    required bool remember,
    required String email,
    required DateTime now,
  }) async {
    final prefs = await _prefs;
    await prefs.setBool(_rememberKey, remember);
    await prefs.setInt(_lastActiveKey, now.millisecondsSinceEpoch);
    if (remember) {
      await prefs.setString(_emailKey, email);
    } else {
      await prefs.remove(_emailKey);
    }
  }

  @override
  Future<void> touch(DateTime now) async {
    final prefs = await _prefs;
    if (prefs.getBool(_rememberKey) == false) return;
    // A session from before Remember me is treated as remembered.
    await prefs.setBool(_rememberKey, true);
    await prefs.setInt(_lastActiveKey, now.millisecondsSinceEpoch);
  }

  @override
  Future<void> endSession() async {
    await (await _prefs).remove(_lastActiveKey);
  }
}
