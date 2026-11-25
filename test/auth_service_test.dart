import 'dart:convert';

import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const accountId = '12345678-1234-1234-1234-123456789abc';
const email = 'customer@example.com';
final user = <String, dynamic>{
  'id': accountId,
  'email': email,
  'aud': 'authenticated',
  'app_metadata': {},
  'user_metadata': {},
  'created_at': '2026-10-06T00:00:00Z',
};

String jwt({int validSeconds = 3600}) {
  String encode(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${encode({'alg': 'HS256', 'typ': 'JWT'})}.${encode({'sub': accountId, 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + validSeconds})}.test-signature';
}

Map<String, dynamic> session() => {
  'access_token': jwt(),
  'refresh_token': 'test-refresh',
  'token_type': 'bearer',
  'expires_in': 3600,
  'user': user,
};

class AuthHttpFixture {
  final requests = <http.Request>[];
  bool missingProfile = false;
  bool inactive = false;
  bool loggingUnavailable = false;
  bool invalidOtp = false;
  String? rejectedToken;
  int rejectUserReads = 0;
  String? refreshFailure;
  int offlineRefreshes = 0;
  bool signupConfirmation = true;
  bool consentColumnMissing = false;
  String role = 'customer';
  String? privacyVersion = currentPrivacyNoticeVersion;
  Map<String, dynamic> metadata = {};

  Map<String, dynamic> get fixtureUser => {...user, 'user_metadata': metadata};
  Map<String, dynamic> fixtureSession() => {...session(), 'user': fixtureUser};

  late final client = SupabaseClient(
    'https://example.supabase.co',
    'test-key',
    authOptions: const AuthClientOptions(
      autoRefreshToken: false,
      authFlowType: AuthFlowType.implicit,
    ),
    httpClient: MockClient((request) async {
      requests.add(request);
      final path = request.url.path;
      Object? body;
      if (path.endsWith('/signup')) {
        body = signupConfirmation
            ? {'user': fixtureUser, 'session': null}
            : fixtureSession();
      } else if (path.endsWith('/token')) {
        if (offlineRefreshes > 0 &&
            request.url.queryParameters['grant_type'] == 'refresh_token') {
          offlineRefreshes--;
          throw http.ClientException('Simulated network interruption');
        }
        if (refreshFailure != null &&
            request.url.queryParameters['grant_type'] == 'refresh_token') {
          return http.Response(
            jsonEncode({'msg': 'Refresh denied', 'error_code': refreshFailure}),
            400,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        body = fixtureSession();
      } else if (path.endsWith('/verify')) {
        if (invalidOtp) {
          return http.Response(
            jsonEncode({'msg': 'Expired OTP', 'code': 'otp_expired'}),
            403,
            headers: {'content-type': 'application/json'},
          );
        }
        body = fixtureSession();
      } else if (path.endsWith('/user')) {
        if (rejectUserReads > 0 ||
            request.headers['authorization'] ==
                'Bearer ${rejectedToken ?? ''}') {
          if (rejectUserReads > 0) rejectUserReads--;
          return http.Response(
            jsonEncode({'msg': 'JWT expired', 'error_code': 'bad_jwt'}),
            401,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        body = request.method == 'PUT' ? {'user': fixtureUser} : fixtureUser;
      } else if (path.endsWith('/profiles')) {
        final asksConsent = (request.url.queryParameters['select'] ?? '')
            .contains('privacy_notice_version');
        if (consentColumnMissing && asksConsent) {
          return http.Response(
            jsonEncode({
              'code': '42703',
              'message':
                  'column profiles.privacy_notice_version does not exist',
            }),
            400,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        body = missingProfile
            ? <Object>[]
            : [
                {
                  'id': accountId,
                  'email': email,
                  'display_name': 'Customer',
                  'role': role,
                  'status': inactive ? 'inactive' : 'active',
                  'reward_points': 0,
                  if (asksConsent) 'privacy_notice_version': privacyVersion,
                },
              ];
      } else if (path.endsWith('/accept_privacy_notice')) {
        privacyVersion =
            (jsonDecode(request.body) as Map)['p_version'] as String;
        return http.Response('', 204, request: request);
      } else if (path.endsWith('/record_auth_activity')) {
        if (loggingUnavailable) {
          return http.Response(
            jsonEncode({'code': 'PGRST202', 'message': 'RPC unavailable'}),
            404,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('', 204);
      } else if (path.endsWith('/logout') ||
          path.endsWith('/recover') ||
          path.endsWith('/resend')) {
        return http.Response(
          '{}',
          200,
          headers: {'content-type': 'application/json'},
        );
      } else {
        throw StateError('Unexpected auth request: ${request.method} $path');
      }
      return http.Response(
        jsonEncode(body),
        200,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
}

void main() {
  test(
    'cold start refreshes an expired access token before reading the user',
    () async {
      final fixture = AuthHttpFixture();
      addTearDown(fixture.client.dispose);
      final old = jwt(validSeconds: -1800);
      fixture.rejectedToken = old;
      await fixture.client.auth.setInitialSession(
        jsonEncode({...session(), 'access_token': old}),
      );
      final auth = SupabaseAuthService(fixture.client);
      final results = await Future.wait([
        auth.currentProfile(),
        auth.currentProfile(),
      ]);
      expect(results.map((p) => p?.id), [accountId, accountId]);
      expect(
        fixture.requests.first.url.queryParameters['grant_type'],
        'refresh_token',
      );
      expect(
        fixture.requests.where((r) => r.url.path.endsWith('/token')),
        hasLength(1),
      );
      expect(
        fixture.requests.where((r) => r.url.path.endsWith('/logout')),
        isEmpty,
      );
    },
  );

  test(
    'server-side access token rejection refreshes once and revalidates',
    () async {
      final fixture = AuthHttpFixture()..rejectUserReads = 1;
      addTearDown(fixture.client.dispose);
      await fixture.client.auth.setInitialSession(jsonEncode(session()));
      final auth = SupabaseAuthService(fixture.client);
      expect((await auth.currentProfile())?.id, accountId);
      expect(
        fixture.requests.where((r) => r.url.path.endsWith('/user')),
        hasLength(2),
      );
      expect(
        fixture.requests.where((r) => r.url.path.endsWith('/token')),
        hasLength(1),
      );
    },
  );

  test(
    'a saved session recovers when the connection returns during refresh',
    () async {
      final fixture = AuthHttpFixture()..offlineRefreshes = 1;
      addTearDown(fixture.client.dispose);
      await fixture.client.auth.setInitialSession(
        jsonEncode({...session(), 'access_token': jwt(validSeconds: -1800)}),
      );
      final auth = SupabaseAuthService(fixture.client);
      expect((await auth.currentProfile())?.id, accountId);
      expect(
        fixture.requests.where((r) => r.url.path.endsWith('/token')),
        hasLength(2),
      );
      expect(
        fixture.requests.where((r) => r.url.path.endsWith('/logout')),
        isEmpty,
      );
    },
  );

  test('revoked refresh token never opens a saved profile', () async {
    final fixture = AuthHttpFixture()
      ..refreshFailure = 'refresh_token_not_found';
    addTearDown(fixture.client.dispose);
    await fixture.client.auth.setInitialSession(
      jsonEncode({...session(), 'access_token': jwt(validSeconds: -1800)}),
    );
    await expectLater(
      SupabaseAuthService(fixture.client).currentProfile(),
      throwsA(
        predicate(
          (e) =>
              e != null &&
              sessionRestoreFailure(e) == SessionRestoreFailure.expired,
        ),
      ),
    );
    expect(
      fixture.requests.where((r) => r.url.path.endsWith('/profiles')),
      isEmpty,
    );
  });

  test('Login fetches trusted profile and records own login event', () async {
    final fixture = AuthHttpFixture();
    addTearDown(fixture.client.dispose);
    final auth = SupabaseAuthService(fixture.client);
    final profile = await auth.signIn(email, 'GoodPass9');
    expect(profile.role, LoginRole.customer);
    expect(
      fixture.requests
          .where((r) => r.url.path.endsWith('/profiles'))
          .single
          .url
          .queryParameters['id'],
      'eq.$accountId',
    );
    final activity = fixture.requests
        .where((r) => r.url.path.endsWith('/record_auth_activity'))
        .single;
    expect(jsonDecode(activity.body), {'event_name': 'login'});
  });

  test(
    'Missing profile denies account entry and clears authentication session',
    () async {
      final fixture = AuthHttpFixture()..missingProfile = true;
      addTearDown(fixture.client.dispose);
      final auth = SupabaseAuthService(fixture.client);
      await expectLater(
        auth.signIn(email, 'GoodPass9'),
        throwsA(isA<AuthFlowException>()),
      );
      expect(fixture.client.auth.currentSession, isNull);
    },
  );

  test('Inactive profile denies account entry', () async {
    final fixture = AuthHttpFixture()..inactive = true;
    addTearDown(fixture.client.dispose);
    await expectLater(
      SupabaseAuthService(fixture.client).signIn(email, 'GoodPass9'),
      throwsA(
        isA<AuthFlowException>().having(
          (e) => e.code,
          'code',
          'account_inactive',
        ),
      ),
    );
    expect(fixture.client.auth.currentSession, isNull);
  });

  test(
    'Signup keeps passwords in Auth and never accepts a client supplied role',
    () async {
      final fixture = AuthHttpFixture();
      addTearDown(fixture.client.dispose);
      final profile = await SupabaseAuthService(fixture.client).register(
        name: 'Customer',
        email: email,
        password: 'GoodPass9',
        phone: '+60123456789',
      );
      expect(profile, isNull);
      final payload = jsonDecode(fixture.requests.single.body) as Map;
      expect(payload['data'], {
        'display_name': 'Customer',
        'phone': '+60123456789',
        'privacy_notice_version': currentPrivacyNoticeVersion,
      });
      expect(fixture.requests.single.url.path, '/auth/v1/signup');
    },
  );

  test(
    'Recovery uses a separate memory-only session and can update the password',
    () async {
      final main = AuthHttpFixture();
      final recovery = AuthHttpFixture();
      addTearDown(main.client.dispose);
      final auth = SupabaseAuthService(
        main.client,
        recoveryClientFactory: () => recovery.client,
      );
      await auth.verifyCode(
        email: email,
        code: '123456',
        purpose: VerificationPurpose.passwordRecovery,
      );
      expect(main.client.auth.currentSession, isNull);
      expect(recovery.client.auth.currentSession, isNotNull);
      final verify = jsonDecode(recovery.requests.first.body) as Map;
      expect(verify['type'], 'recovery');
      await auth.updateRecoveredPassword('UpdatedPass9');
      final update = recovery.requests.singleWhere((r) => r.method == 'PUT');
      expect(jsonDecode(update.body)['password'], 'UpdatedPass9');
      expect(main.requests, isEmpty);
      await expectLater(
        auth.updateRecoveredPassword('AnotherPass9'),
        throwsA(isA<AuthFlowException>()),
      );
    },
  );

  test('Recovery update is rejected before OTP verification', () async {
    final fixture = AuthHttpFixture();
    addTearDown(fixture.client.dispose);
    await expectLater(
      SupabaseAuthService(
        fixture.client,
      ).updateRecoveredPassword('UpdatedPass9'),
      throwsA(isA<AuthFlowException>()),
    );
    expect(fixture.requests, isEmpty);
  });

  test('Invalid recovery code cannot create an app session', () async {
    final main = AuthHttpFixture();
    final recovery = AuthHttpFixture()..invalidOtp = true;
    addTearDown(main.client.dispose);
    final auth = SupabaseAuthService(
      main.client,
      recoveryClientFactory: () => recovery.client,
    );
    await expectLater(
      auth.verifyCode(
        email: email,
        code: '123456',
        purpose: VerificationPurpose.passwordRecovery,
      ),
      throwsA(isA<AuthException>()),
    );
    expect(main.client.auth.currentSession, isNull);
    await expectLater(
      auth.updateRecoveredPassword('UpdatedPass9'),
      throwsA(isA<AuthFlowException>()),
    );
  });

  test(
    'Optional telemetry failure does not undo successful authentication',
    () async {
      final fixture = AuthHttpFixture()..loggingUnavailable = true;
      addTearDown(fixture.client.dispose);
      final profile = await SupabaseAuthService(
        fixture.client,
      ).signIn(email, 'GoodPass9');
      expect(profile.id, accountId);
      expect(fixture.client.auth.currentSession, isNotNull);
    },
  );

  test(
    'Registration verification records the consent given on the form',
    () async {
      final fixture = AuthHttpFixture()
        ..privacyVersion = null
        ..metadata = {'privacy_notice_version': currentPrivacyNoticeVersion};
      addTearDown(fixture.client.dispose);
      final profile = await SupabaseAuthService(fixture.client).verifyCode(
        email: email,
        code: '123456',
        purpose: VerificationPurpose.registration,
      );
      expect(profile!.needsPrivacyConsent, isFalse);
      final accept = fixture.requests.singleWhere(
        (r) => r.url.path.endsWith('/accept_privacy_notice'),
      );
      expect(jsonDecode(accept.body), {
        'p_version': currentPrivacyNoticeVersion,
      });
    },
  );

  test('A login without recorded consent asks for it in the app', () async {
    final fixture = AuthHttpFixture()..privacyVersion = null;
    addTearDown(fixture.client.dispose);
    final profile = await SupabaseAuthService(
      fixture.client,
    ).signIn(email, 'GoodPass9');
    expect(profile.needsPrivacyConsent, isTrue);
    expect(
      fixture.requests.where(
        (r) => r.url.path.endsWith('/accept_privacy_notice'),
      ),
      isEmpty,
    );
  });

  test('Sign-in still works before the consent columns exist', () async {
    final fixture = AuthHttpFixture()..consentColumnMissing = true;
    addTearDown(fixture.client.dispose);
    final profile = await SupabaseAuthService(
      fixture.client,
    ).signIn(email, 'GoodPass9');
    expect(profile.id, accountId);
    expect(profile.privacyConsentTracked, isFalse);
    expect(profile.needsPrivacyConsent, isFalse);
    expect(
      fixture.requests.where((r) => r.url.path.endsWith('/profiles')),
      hasLength(2),
    );
  });
}
