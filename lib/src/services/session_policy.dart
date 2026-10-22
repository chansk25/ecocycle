import 'package:shared_preferences/shared_preferences.dart';

/// Staying signed in.
///
/// A phone stays signed in while EcoCycle keeps being used: every launch,
/// return to the app and page load moves the window forward. A device that
/// has not opened the app for its window is signed out: 30 days for
/// customers and collectors, 7 days for admins, whose access is wider.
///
/// Supabase keeps the refresh token valid on its side; this policy signs the
/// device out (which also revokes the token) when the window has passed.
const customerSessionWindow = Duration(days: 30);
const adminSessionWindow = Duration(days: 7);

/// The idle window for an account role (`customer`, `collector`, `admin`).
/// An unknown role gets the longer window.
Duration sessionWindowFor(String? role) =>
    role == 'admin' ? adminSessionWindow : customerSessionWindow;

String sessionExpiredMessage(Duration window) =>
    'You were signed out because EcoCycle was not used for '
    '${window.inDays} days. Please log in again.';

/// Whether a saved session has been idle for its whole [window]. A session
/// saved before this policy existed has no [lastActive] and is kept.
bool sessionExpired({
  required DateTime? lastActive,
  required Duration window,
  required DateTime now,
}) => lastActive != null && now.difference(lastActive) >= window;

/// Device storage for the idle window and the last signed-in email.
abstract class SessionPrefs {
  Future<DateTime?> lastActive();

  /// Role of the signed-in account, which sets the idle window.
  Future<String?> role();

  /// The email of the last sign-in, used to fill the login form.
  Future<String?> rememberedEmail();

  /// Starts the window at [now] for a new sign-in.
  Future<void> startSession({required String email, required DateTime now});

  /// Moves the window forward; [role] is saved when known.
  Future<void> touch(DateTime now, {String? role});

  /// Clears the window after signing out. The email stays.
  Future<void> endSession();
}

class SharedSessionPrefs implements SessionPrefs {
  const SharedSessionPrefs();

  static const _lastActiveKey = 'ecocycle.last_active_ms';
  static const _roleKey = 'ecocycle.session_role';
  static const _emailKey = 'ecocycle.remembered_email';
  // Written by the earlier Remember me build; no longer used.
  static const _legacyRememberKey = 'ecocycle.remember_me';

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  @override
  Future<DateTime?> lastActive() async {
    final ms = (await _prefs).getInt(_lastActiveKey);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  @override
  Future<String?> role() async => (await _prefs).getString(_roleKey);

  @override
  Future<String?> rememberedEmail() async =>
      (await _prefs).getString(_emailKey);

  @override
  Future<void> startSession({
    required String email,
    required DateTime now,
  }) async {
    final prefs = await _prefs;
    await prefs.setInt(_lastActiveKey, now.millisecondsSinceEpoch);
    await prefs.setString(_emailKey, email);
    await prefs.remove(_roleKey);
    await prefs.remove(_legacyRememberKey);
  }

  @override
  Future<void> touch(DateTime now, {String? role}) async {
    final prefs = await _prefs;
    await prefs.setInt(_lastActiveKey, now.millisecondsSinceEpoch);
    if (role != null) await prefs.setString(_roleKey, role);
    await prefs.remove(_legacyRememberKey);
  }

  @override
  Future<void> endSession() async {
    final prefs = await _prefs;
    await prefs.remove(_lastActiveKey);
    await prefs.remove(_roleKey);
  }
}
