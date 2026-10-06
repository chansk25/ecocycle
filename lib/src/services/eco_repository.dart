import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/app_models.dart';
import 'auth_service.dart';

class EcoRepository {
  EcoRepository._();

  static final instance = EcoRepository._();

  SupabaseClient get _client => Supabase.instance.client;

  User? get currentUser => _client.auth.currentUser;

  Future<UserProfile?> signIn({
    required String email,
    required String password,
  }) async {
    return SupabaseAuthService.instance.signIn(email, password);
  }

  Future<UserProfile?> signUp({
    required String email,
    required String password,
    required String displayName,
  }) async {
    return SupabaseAuthService.instance.register(
      name: displayName,
      email: email,
      password: password,
    );
  }

  Future<void> resetPassword(String email) {
    return _client.auth.resetPasswordForEmail(email);
  }

  Future<void> signOut() {
    return SupabaseAuthService.instance.signOut();
  }

  Future<UserProfile?> currentProfile() async {
    return SupabaseAuthService.instance.currentProfile();
  }

  Stream<List<SmartBinRecord>> smartBinsStream() {
    return _client
        .from('smart_bins')
        .stream(primaryKey: ['id'])
        .order('name')
        .map((rows) => rows.map(SmartBinRecord.fromMap).toList());
  }

  Stream<List<BookingRecord>> bookingsStream() {
    return _client
        .from('bookings')
        .stream(primaryKey: ['id'])
        .order('pickup_date')
        .map((rows) => rows.map(BookingRecord.fromMap).toList());
  }

  Future<void> createDemoBooking() async {
    final user = currentUser;
    if (user == null) {
      throw const AuthException('Please log in before creating a booking.');
    }

    final now = DateTime.now();
    final pickupDate = now.add(const Duration(days: 1));
    await _client.from('bookings').insert({
      'customer_id': user.id,
      'booking_no': 'BK-${now.millisecondsSinceEpoch}',
      'item_summary': 'Laptop and smartphone',
      'estimated_value': 520,
      'pickup_address': 'No. 21, Jalan Maju, Segamat',
      'pickup_lat': 2.5149,
      'pickup_lng': 102.8158,
      'pickup_date': pickupDate.toIso8601String().substring(0, 10),
      'pickup_time_slot': '10:00 AM - 12:00 PM',
      'status': 'pending',
      'notes': 'Created from Flutter prototype',
    });
  }
}
