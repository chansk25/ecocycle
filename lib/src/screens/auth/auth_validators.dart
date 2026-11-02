class AuthValidators {
  const AuthValidators._();

  static String? email(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) return 'Enter your email address.';
    if (email.length > 254 ||
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  static String? name(String? value) {
    final name = value?.trim() ?? '';
    if (name.length < 2) return 'Enter your full name.';
    if (name.length > 255) return 'Use 255 characters or fewer.';
    return null;
  }

  static String? phone(String? value) {
    final phone = value?.trim() ?? '';
    if (phone.isEmpty) return null;
    if (!RegExp(r'^\+?[\d\s()-]{7,20}$').hasMatch(phone) ||
        phone.replaceAll(RegExp(r'\D'), '').length < 7) {
      return 'Enter a valid phone number.';
    }
    return null;
  }

  static String? loginPassword(String? value) =>
      value == null || value.isEmpty ? 'Enter your password.' : null;

  static String? newPassword(String? value) {
    final password = value ?? '';
    if (password.length < 8) return 'Use at least 8 characters.';
    if (password.length > 72) return 'Use 72 characters or fewer.';
    if (!RegExp(r'[A-Za-z]').hasMatch(password) ||
        !RegExp(r'\d').hasMatch(password)) {
      return 'Include at least one letter and one number.';
    }
    return null;
  }

  static String? code(String? value) =>
      value != null &&
          value.length == 6 &&
          RegExp(r'^[0-9]{6}$').hasMatch(value)
      ? null
      : 'Enter the 6-digit verification code from the email.';
}
