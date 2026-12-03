import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/services/session_policy.dart';

class FakeAuthService implements AuthService {
  UserProfile? profile;
  Object? signInError;
  Object? verifyError;
  Object? profileError;
  int loginCount = 0;
  int registrationCount = 0;
  int recoverySendCount = 0;
  int verificationCount = 0;
  int registrationResendCount = 0;
  int passwordUpdateCount = 0;
  int signOutCount = 0;
  String? lastEmail;
  String? lastPassword;
  String? lastCode;
  VerificationPurpose? lastPurpose;
  bool recoveryVerified = false;
  int privacyAcceptCount = 0;
  String? savedEmail;
  int activityCount = 0;
  bool expireOnActivity = false;

  @override
  String? sessionNotice;

  @override
  String? get signedInName => profile?.displayName;

  /// Profiles made by [makeProfile] have not yet agreed to the notice.
  bool privacyConsentPending = false;

  UserProfile makeProfile([LoginRole role = LoginRole.customer]) => UserProfile(
    id: 'test-user-id',
    email: lastEmail ?? 'customer@example.com',
    displayName: 'Test Customer',
    role: role,
    rewardPoints: 0,
    privacyNoticeVersion: privacyConsentPending
        ? null
        : currentPrivacyNoticeVersion,
  );

  @override
  Future<UserProfile?> currentProfile() async {
    if (profileError != null) throw profileError!;
    return profile;
  }

  @override
  Future<String?> rememberedEmail() async => savedEmail;

  @override
  Future<bool> recordAppActivity() async {
    activityCount++;
    if (!expireOnActivity || profile == null) return false;
    profile = null;
    sessionNotice = sessionExpiredMessage(customerSessionWindow);
    return true;
  }

  @override
  Future<UserProfile> signIn(String email, String password) async {
    loginCount++;
    lastEmail = email;
    lastPassword = password;
    if (signInError != null) throw signInError!;
    return profile ??= makeProfile();
  }

  @override
  Future<UserProfile?> register({
    required String name,
    required String email,
    required String password,
    String? phone,
  }) async {
    registrationCount++;
    lastEmail = email;
    return null;
  }

  @override
  Future<void> sendRecoveryCode(String email) async {
    recoverySendCount++;
    lastEmail = email;
  }

  @override
  Future<void> resendRegistrationCode(String email) async {
    registrationResendCount++;
    lastEmail = email;
  }

  @override
  Future<UserProfile?> verifyCode({
    required String email,
    required String code,
    required VerificationPurpose purpose,
  }) async {
    verificationCount++;
    lastCode = code;
    lastEmail = email;
    lastPurpose = purpose;
    if (verifyError != null) throw verifyError!;
    if (purpose == VerificationPurpose.passwordRecovery) {
      recoveryVerified = true;
      return null;
    }
    return profile = makeProfile();
  }

  @override
  Future<void> updateRecoveredPassword(String password) async {
    if (!recoveryVerified) {
      throw const AuthFlowException('Verification required.');
    }
    passwordUpdateCount++;
    lastPassword = password;
    recoveryVerified = false;
  }

  @override
  Future<void> cancelRecovery() async {
    recoveryVerified = false;
  }

  @override
  Future<void> signOut() async {
    signOutCount++;
    profile = null;
  }

  @override
  Future<UserProfile> acceptPrivacyNotice() async {
    privacyAcceptCount++;
    final current = profile ?? makeProfile();
    return profile = UserProfile(
      id: current.id,
      email: current.email,
      displayName: current.displayName,
      role: current.role,
      rewardPoints: current.rewardPoints,
      privacyNoticeVersion: currentPrivacyNoticeVersion,
    );
  }
}
