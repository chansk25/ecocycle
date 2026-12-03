import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/supabase_config.dart';
import '../models/app_models.dart';
import 'session_policy.dart';

enum VerificationPurpose { registration, passwordRecovery }

class AuthFlowException implements Exception {
  const AuthFlowException(this.message, {this.code});
  final String message;
  final String? code;
}

enum SessionRestoreFailure { connection, expired, access, service }

bool _accessTokenRejected(Object error) =>
    error is AuthInvalidJwtException ||
    error is AuthException &&
        (error.code == 'bad_jwt' ||
            error.code == 'invalid_jwt' ||
            (error.statusCode == '401' &&
                error.code == null &&
                error is! AuthRetryableFetchException)) ||
    error is PostgrestException &&
        const {'PGRST301', 'PGRST303'}.contains(error.code);

SessionRestoreFailure sessionRestoreFailure(Object error) {
  if (error is AuthFlowException ||
      error is AuthException && error.code == 'user_banned') {
    return SessionRestoreFailure.access;
  }
  if (error is AuthSessionMissingException ||
      error is AuthException &&
          const {
            'session_expired',
            'session_not_found',
            'refresh_token_not_found',
            'refresh_token_already_used',
            'session_missing',
          }.contains(error.code)) {
    return SessionRestoreFailure.expired;
  }
  if (error is TimeoutException ||
      error is http.ClientException ||
      error is AuthRetryableFetchException ||
      error is PostgrestException &&
          (const {
                '502',
                '503',
                '504',
                'PGRST000',
                'PGRST001',
                'PGRST002',
                'PGRST003',
              }.contains(error.code) ||
              error.code?.startsWith('08') == true)) {
    return SessionRestoreFailure.connection;
  }
  return SessionRestoreFailure.service;
}

abstract class AuthService {
  Future<UserProfile?> currentProfile();

  /// Signs in. The device stays signed in while the app keeps being used
  /// (see session_policy.dart).
  Future<UserProfile> signIn(String email, String password);

  /// The email of the last sign-in on this device, to fill the login form.
  Future<String?> rememberedEmail();

  /// Why the app signed this device out on its own, if it did.
  String? get sessionNotice;

  /// The display name of the account signed in on this device, once its
  /// profile has been read. Shown when asking the user to confirm a logout.
  String? get signedInName;

  /// Called when the app is opened or left. Moves the idle window forward,
  /// or signs out and returns true when the window has already passed.
  Future<bool> recordAppActivity();

  Future<UserProfile?> register({
    required String name,
    required String email,
    required String password,
    String? phone,
  });
  Future<void> sendRecoveryCode(String email);
  Future<void> resendRegistrationCode(String email);
  Future<UserProfile?> verifyCode({
    required String email,
    required String code,
    required VerificationPurpose purpose,
  });
  Future<void> updateRecoveredPassword(String password);
  Future<void> cancelRecovery();
  Future<void> signOut();

  /// Records agreement to the current privacy notice and returns the
  /// refreshed profile.
  Future<UserProfile> acceptPrivacyNotice();
}

class SupabaseAuthService implements AuthService {
  SupabaseAuthService(
    this._client, {
    SupabaseClient Function()? recoveryClientFactory,
    SessionPrefs sessionPrefs = const SharedSessionPrefs(),
    DateTime Function()? clock,
  }) : _createRecoveryClient = recoveryClientFactory ?? _newRecoveryClient,
       _prefs = sessionPrefs,
       _now = clock ?? DateTime.now;

  static SupabaseClient _newRecoveryClient() => SupabaseClient(
    SupabaseConfig.url,
    SupabaseConfig.publishableKey,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );

  static SupabaseAuthService get instance =>
      _instance ??= SupabaseAuthService(Supabase.instance.client);
  static SupabaseAuthService? _instance;

  final SupabaseClient _client;
  final SupabaseClient Function() _createRecoveryClient;
  SupabaseClient? _recoveryClient;
  String? _recoveryEmail;
  final SessionPrefs _prefs;
  final DateTime Function() _now;

  /// The saved session is checked against its idle window once per app start.
  Future<bool>? _launchPolicy;
  String? _sessionNotice;

  @override
  String? get sessionNotice => _sessionNotice;

  @override
  Future<String?> rememberedEmail() async {
    try {
      return await _prefs.rememberedEmail();
    } catch (_) {
      return null;
    }
  }

  /// Signs out when the saved session has been idle for its whole window.
  Future<bool> _signOutIfIdle() async {
    Duration window;
    bool expired;
    try {
      window = sessionWindowFor(await _prefs.role());
      expired = sessionExpired(
        lastActive: await _prefs.lastActive(),
        window: window,
        now: _now(),
      );
    } catch (_) {
      // Unreadable device storage keeps the session rather than locking out.
      return false;
    }
    if (!expired) return false;
    await signOut();
    _sessionNotice = sessionExpiredMessage(window);
    return true;
  }

  Future<bool> _applyLaunchPolicy() => _launchPolicy ??= _signOutIfIdle();

  Future<void> _touch({String? role}) async {
    try {
      await _prefs.touch(_now(), role: role);
    } catch (_) {
      // Staying signed in is a convenience; storage errors never block use.
    }
  }

  @override
  Future<bool> recordAppActivity() async {
    if (_client.auth.currentSession == null) return false;
    if (_launchPolicy == null) return _applyLaunchPolicy();
    if (await _launchPolicy!) return true;
    if (await _signOutIfIdle()) return true;
    await _touch();
    return false;
  }

  @override
  Future<UserProfile?> currentProfile() async {
    if (_client.auth.currentSession == null || await _applyLaunchPolicy()) {
      return null;
    }
    // Cold start restores cached tokens before the SDK's background refresh
    // finishes. getSession joins that refresh; getUser alone uses the old JWT.
    final auth = _client.auth;
    final session = await auth.getSession();
    if (session == null || auth.currentUser?.id != session.user.id) return null;
    try {
      return await _readProfile(session);
    } catch (error) {
      // The server clock can reject a token that still looks valid locally.
      // Reuse a concurrent rotation, or refresh once and revalidate the user.
      if (!_accessTokenRejected(error)) rethrow;
      final current = auth.currentSession;
      if (current == null || current.user.id != session.user.id) return null;
      if (current.accessToken == session.accessToken) {
        await auth.refreshSession();
      }
      final renewed = auth.currentSession;
      if (renewed == null || renewed.user.id != session.user.id) return null;
      return _readProfile(renewed);
    }
  }

  Future<UserProfile?> _readProfile(Session session) async {
    final user = (await _client.auth.getUser(session.accessToken)).user;
    if (user == null ||
        user.id != session.user.id ||
        _client.auth.currentUser?.id != user.id) {
      return null;
    }
    const columns = 'id,email,display_name,role,reward_points,status';
    var consentTracked = true;
    Map<String, dynamic>? row;
    try {
      row = await _client
          .from('profiles')
          .select('$columns,privacy_notice_version')
          .eq('id', user.id)
          .maybeSingle();
    } on PostgrestException catch (error) {
      // 42703: the consent column is not installed yet
      // (service_flow_setup.sql), so sign in without the consent step.
      // maybeSingle() reports it as code 400 with the code in the message.
      if (error.code != '42703' && !error.message.contains('42703')) rethrow;
      consentTracked = false;
      row = await _client
          .from('profiles')
          .select(columns)
          .eq('id', user.id)
          .maybeSingle();
    }
    if (_client.auth.currentUser?.id != user.id) return null;
    if (row == null) {
      throw const AuthFlowException(
        'Account setup is incomplete. Please contact EcoCycle support.',
        code: 'profile_missing',
      );
    }
    if (row['status'] == 'invited') {
      throw const AuthFlowException(
        'Activate your Collector invitation first. Open Staff → Activate collector account.',
      );
    }
    if (row['status'] != 'active') {
      throw const AuthFlowException(
        'This account is inactive. Please contact EcoCycle support.',
        code: 'account_inactive',
      );
    }
    if (!['customer', 'collector', 'admin'].contains(row['role'])) {
      throw const AuthFlowException('This account has no valid access role.');
    }
    await _touch(role: row['role'] as String);
    final profile = UserProfile.fromMap(
      row,
      privacyConsentTracked: consentTracked,
    );
    _signedInName = profile.displayName;
    return profile;
  }

  String? _signedInName;

  @override
  String? get signedInName =>
      _client.auth.currentSession == null ? null : _signedInName;

  @override
  Future<UserProfile> acceptPrivacyNotice() async {
    await _client.rpc(
      'accept_privacy_notice',
      params: {'p_version': currentPrivacyNoticeVersion},
    );
    final profile = await currentProfile();
    if (profile == null) {
      throw const AuthFlowException('Please sign in again.');
    }
    return profile;
  }

  @override
  Future<UserProfile> signIn(String email, String password) async {
    await _client.auth.signInWithPassword(email: email, password: password);
    await _startSession(email);
    return _finishAuthentication('login');
  }

  Future<void> _startSession(String email) async {
    _launchPolicy = Future.value(false);
    _sessionNotice = null;
    try {
      await _prefs.startSession(email: email, now: _now());
    } catch (_) {}
  }

  @override
  Future<UserProfile?> register({
    required String name,
    required String email,
    required String password,
    String? phone,
  }) async {
    // The registration form requires agreeing to the privacy notice; the
    // version is recorded on the profile once the email is verified.
    final response = await _client.auth.signUp(
      email: email,
      password: password,
      data: {
        'display_name': name,
        'phone': phone,
        'privacy_notice_version': currentPrivacyNoticeVersion,
      },
    );
    if (response.session == null) return null;
    await _startSession(email);
    return _finishAuthentication('registration_verified');
  }

  Future<UserProfile> _finishAuthentication(String event) async {
    try {
      var profile = await currentProfile();
      if (profile == null) {
        throw const AuthFlowException('Please sign in again.');
      }
      await _recordActivity(_client, event);
      if (event == 'registration_verified' && profile.needsPrivacyConsent) {
        profile = await _recordSignupConsent(profile);
      }
      return profile;
    } catch (_) {
      // An authenticated token must not bypass incomplete account provisioning.
      try {
        await _client.auth.signOut();
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<void> sendRecoveryCode(String email) =>
      _client.auth.resetPasswordForEmail(email);

  @override
  Future<void> resendRegistrationCode(String email) async {
    await _client.auth.resend(type: OtpType.signup, email: email);
  }

  @override
  Future<UserProfile?> verifyCode({
    required String email,
    required String code,
    required VerificationPurpose purpose,
  }) async {
    if (purpose == VerificationPurpose.registration) {
      await _client.auth.verifyOTP(
        type: OtpType.email,
        email: email,
        token: code,
      );
      await _startSession(email);
      return _finishAuthentication('registration_verified');
    }

    await cancelRecovery();
    // Recovery authentication stays in memory, separate from the app session.
    // Back navigation or restarting the app cannot enter a home page with it.
    final recovery = _createRecoveryClient();
    try {
      final response = await recovery.auth.verifyOTP(
        type: OtpType.recovery,
        email: email,
        token: code,
      );
      if (response.session == null || response.user == null) {
        throw const AuthFlowException(
          'Verification failed. Request a new code.',
        );
      }
      _recoveryClient = recovery;
      _recoveryEmail = email.toLowerCase();
      return null;
    } catch (_) {
      await recovery.dispose();
      rethrow;
    }
  }

  @override
  Future<void> updateRecoveredPassword(String password) async {
    final recovery = _recoveryClient;
    if (recovery == null ||
        recovery.auth.currentSession == null ||
        recovery.auth.currentUser?.email?.toLowerCase() != _recoveryEmail) {
      throw const AuthFlowException(
        'Verification has expired. Request a new recovery code.',
        code: 'recovery_expired',
      );
    }
    await recovery.auth.updateUser(UserAttributes(password: password));
    // Password update is authoritative; optional activity logging never blocks it.
    await _recordActivity(recovery, 'password_reset');
    await cancelRecovery();
  }

  @override
  Future<void> cancelRecovery() async {
    final client = _recoveryClient;
    _recoveryClient = null;
    _recoveryEmail = null;
    if (client != null) {
      try {
        await client.auth.signOut();
      } catch (_) {
        // Discard the memory-only client even when the device is offline.
      } finally {
        await client.dispose();
      }
    }
  }

  @override
  Future<void> signOut() async {
    _signedInName = null;
    try {
      await _prefs.endSession();
    } catch (_) {}
    if (_client.auth.currentSession != null) {
      await _recordActivity(_client, 'logout');
    }
    try {
      await _client.auth.signOut();
    } catch (_) {
      // gotrue clears the local session before revoking it on the server.
      // Offline, only the revoke fails and the device is already signed out.
      if (_client.auth.currentSession != null) rethrow;
    }
  }

  /// Saves the consent given on the registration form. If that fails, the
  /// privacy step after sign-in asks again, so sign-up still completes.
  Future<UserProfile> _recordSignupConsent(UserProfile profile) async {
    final agreed =
        _client.auth.currentUser?.userMetadata?['privacy_notice_version'];
    if (agreed != currentPrivacyNoticeVersion) return profile;
    try {
      return await acceptPrivacyNotice();
    } catch (_) {
      return profile;
    }
  }

  Future<void> _recordActivity(SupabaseClient client, String event) async {
    try {
      await client.rpc('record_auth_activity', params: {'event_name': event});
    } on PostgrestException {
      // Supabase Auth still records server-side authentication audit events.
    } catch (_) {
      // A telemetry network failure must not undo successful authentication.
    }
  }
}

class AuthScope extends InheritedWidget {
  const AuthScope({super.key, required this.service, required super.child});
  final AuthService service;
  static AuthService of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AuthScope>()!.service;
  @override
  bool updateShouldNotify(AuthScope oldWidget) => service != oldWidget.service;
}

String authErrorMessage(Object error) {
  if (error is AuthFlowException) return error.message;
  if (error is PostgrestException) {
    return 'Account services are temporarily unavailable. Please try again later.';
  }
  if (error is AuthException) {
    return switch (error.code) {
      'invalid_credentials' => 'Email or password is incorrect.',
      'email_not_confirmed' => 'Verify your email address before signing in.',
      'user_already_exists' || 'email_exists' =>
        'An account already exists. Sign in or reset your password.',
      'otp_expired' || 'otp_disabled' =>
        'This code is invalid or has expired. Please request a new code.',
      'over_email_send_rate_limit' || 'over_request_rate_limit' =>
        'Too many requests. Please wait before trying again.',
      'email_address_not_authorized' =>
        'Email delivery is not available for this address yet. Contact EcoCycle support.',
      'email_address_invalid' ||
      'validation_failed' => 'Please check the email address and try again.',
      'weak_password' => 'Choose a stronger password with letters and numbers.',
      'same_password' =>
        'Choose a password different from the current password.',
      'session_expired' || 'session_not_found' || 'refresh_token_not_found' =>
        'Your session has expired. Please sign in again.',
      'signup_disabled' => 'Registration is currently unavailable.',
      _ =>
        error is AuthRetryableFetchException
            ? 'Unable to connect. Check your internet connection and try again.'
            : 'The request could not be completed. Please try again.',
    };
  }
  return 'Unable to connect. Check your internet connection and try again.';
}
