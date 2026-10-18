import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/supabase_config.dart';
import '../models/app_models.dart';

enum VerificationPurpose { registration, passwordRecovery }

class AuthFlowException implements Exception {
  const AuthFlowException(this.message, {this.code});
  final String message;
  final String? code;
}

abstract class AuthService {
  Future<UserProfile?> currentProfile();
  Future<UserProfile> signIn(String email, String password);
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
}

class SupabaseAuthService implements AuthService {
  SupabaseAuthService(
    this._client, {
    SupabaseClient Function()? recoveryClientFactory,
  }) : _createRecoveryClient = recoveryClientFactory ?? _newRecoveryClient;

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

  @override
  Future<UserProfile?> currentProfile() async {
    if (_client.auth.currentSession == null) return null;
    final user = (await _client.auth.getUser()).user;
    if (user == null) return null;
    final row = await _client
        .from('profiles')
        .select('id,email,display_name,role,reward_points,status')
        .eq('id', user.id)
        .maybeSingle();
    if (row == null) {
      throw const AuthFlowException(
        'Account setup is incomplete. Please contact EcoCycle support.',
        code: 'profile_missing',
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
    return UserProfile.fromMap(row);
  }

  @override
  Future<UserProfile> signIn(String email, String password) async {
    await _client.auth.signInWithPassword(email: email, password: password);
    return _finishAuthentication('login');
  }

  @override
  Future<UserProfile?> register({
    required String name,
    required String email,
    required String password,
    String? phone,
  }) async {
    final response = await _client.auth.signUp(
      email: email,
      password: password,
      data: {'display_name': name, 'phone': phone},
    );
    if (response.session == null) return null;
    return _finishAuthentication('registration_verified');
  }

  Future<UserProfile> _finishAuthentication(String event) async {
    try {
      final profile = await currentProfile();
      if (profile == null) {
        throw const AuthFlowException('Please sign in again.');
      }
      await _recordActivity(_client, event);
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
