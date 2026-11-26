import 'dart:async';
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
    final owner = _client.auth.currentUser?.id;
    return projectSmartBinDirectory(
      reconcileSmartBinDirectory(
        _client
            .from('smart_bin')
            .stream(primaryKey: ['bin_code'])
            .order('bin_code'),
        fetch: () async {
          final rows = await _client
              .from('smart_bin')
              .select()
              .order('bin_code')
              .timeout(const Duration(seconds: 20));
          if (_client.auth.currentUser?.id != owner) {
            throw const AuthException(
              'Your account changed. Please sign in again.',
            );
          }
          return rows;
        },
      ),
    );
  }
}

/// RLS can hide an archived row without sending its UPDATE to customers.
/// Re-read on events and periodically to evict hidden/deleted cached rows.
/// Values go through the existing seamless stream UI, without a loading reset.
Stream<List<Map<String, dynamic>>> reconcileSmartBinDirectory(
  Stream<List<Map<String, dynamic>>> events, {
  required Future<List<Map<String, dynamic>>> Function() fetch,
  Duration interval = const Duration(seconds: 30),
}) {
  late StreamController<List<Map<String, dynamic>>> output;
  StreamSubscription<List<Map<String, dynamic>>>? subscription;
  Timer? timer;
  bool cancelled = false, reading = false, pending = false;
  Future<void> refresh() async {
    if (cancelled) return;
    if (reading) {
      pending = true;
      return;
    }
    reading = true;
    try {
      final rows = await fetch();
      if (!cancelled) output.add(rows);
    } catch (error, stack) {
      if (!cancelled) output.addError(error, stack);
    } finally {
      reading = false;
      if (pending && !cancelled) {
        pending = false;
        unawaited(refresh());
      }
    }
  }

  output = StreamController(
    onListen: () {
      unawaited(refresh());
      subscription = events.listen(
        (_) => unawaited(refresh()),
        // Live updates trigger extra reads. The direct reads report failures
        // and continue on the timer if the live connection drops.
        onError: (Object _, StackTrace _) {},
      );
      timer = Timer.periodic(interval, (_) => unawaited(refresh()));
    },
    onCancel: () async {
      cancelled = true;
      timer?.cancel();
      await subscription?.cancel();
    },
  );
  return output.stream;
}

/// Display the stored status and update time; QR readiness is checked by the
/// server when a customer requests a code, not inferred by this directory.
Stream<List<SmartBinRecord>> projectSmartBinDirectory(
  Stream<List<Map<String, dynamic>>> bins,
) => bins.map(
  (snapshot) => snapshot.where((b) => b['archived_at'] == null).map((b) {
    if (const [
      'bin_code',
      'location_name',
      'address',
      'latitude',
      'longitude',
      'status',
      'last_updated',
    ].any((field) => b[field] == null)) {
      throw StateError('Smart Bin information is temporarily unavailable.');
    }
    return SmartBinRecord.fromMap({
      'id': b['bin_code'],
      'bin_code': b['bin_code'],
      'name': b['bin_code'],
      'location_name': b['location_name'],
      'address': b['address'],
      'latitude': b['latitude'],
      'longitude': b['longitude'],
      'fill_level': b['fill_level'],
      'status': b['status'],
      'last_updated': b['last_updated'],
    });
  }).toList(),
);
