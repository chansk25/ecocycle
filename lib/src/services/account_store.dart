import 'dart:typed_data';

import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/account_data.dart';
import 'error_messages.dart';

abstract class AccountStore {
  Future<AccountDetails> load();
  Future<AccountDetails> savePersonalInfo({
    required String fullName,
    String? phoneNo,
  });
  Future<AccountDetails> savePickupAddress({
    required String address,
    required LatLng point,
    required String preferredContact,
  });
  Future<AccountDetails> saveAvatar(Uint8List pngBytes);
  Future<AccountDetails> removeAvatar();

  /// Erases the customer's personal details (PDPA right to erasure) after the
  /// server confirms nothing is still open. Bookings, orders and payouts stay
  /// as anonymous records. The caller signs out afterwards. Returns whether
  /// the sign-in record was closed too (see admin_operations_setup.sql).
  Future<bool> deleteAccount();
}

class SupabaseAccountStore implements AccountStore {
  const SupabaseAccountStore(this._client);

  final SupabaseClient _client;

  String get _userId {
    final id = _client.auth.currentUser?.id;
    if (id == null) throw const AccountDataException('Please log in again.');
    return id;
  }

  @override
  Future<AccountDetails> load() async {
    final id = _userId;
    final profile = await _client
        .from('profiles')
        .select(
          'id,display_name,email,phone,address,role,status,created_at,reward_points,avatar_path',
        )
        .eq('id', id)
        .maybeSingle();
    if (profile == null ||
        profile['status'] != 'active' ||
        profile['role'] != 'customer') {
      throw const AccountDataException('Your customer profile is unavailable.');
    }

    final customer = await _client
        .from('customer')
        .select(
          'customer_id,user_id,default_address,preferred_contact,customer_status,created_at,pickup_lat,pickup_lng',
        )
        .eq('user_id', id)
        .maybeSingle();
    if (customer == null || customer['customer_status'] != 'active') {
      throw const AccountDataException('Your customer profile is unavailable.');
    }
    final avatarPath = profile['avatar_path'] as String?;
    final avatarUrl = avatarPath == null
        ? null
        : await _client.storage
              .from('ecocycle-avatars')
              .createSignedUrl(avatarPath, 3600);
    return AccountDetails(
      user: UserAccountData.fromMap(profile),
      customer: CustomerAccountData.fromMap(customer),
      avatarUrl: avatarUrl,
    );
  }

  @override
  Future<AccountDetails> savePersonalInfo({
    required String fullName,
    String? phoneNo,
  }) async {
    final id = _userId;
    final updated = await _client
        .from('profiles')
        .update({
          'display_name': fullName.trim(),
          'phone': phoneNo?.trim().isEmpty == true ? null : phoneNo?.trim(),
        })
        .eq('id', id)
        .select('id')
        .maybeSingle();
    if (updated == null) {
      throw const AccountDataException('Unable to save your profile.');
    }
    return load();
  }

  @override
  Future<AccountDetails> savePickupAddress({
    required String address,
    required LatLng point,
    required String preferredContact,
  }) async {
    _userId;
    await _client.rpc(
      'set_customer_pickup_address',
      params: {
        'new_address': address.trim(),
        'new_lat': point.latitude,
        'new_lng': point.longitude,
        'new_preferred_contact': preferredContact,
      },
    );
    return load();
  }

  @override
  Future<AccountDetails> saveAvatar(Uint8List pngBytes) async {
    if (pngBytes.lengthInBytes > 2097152 ||
        pngBytes.lengthInBytes < 8 ||
        pngBytes[0] != 0x89 ||
        pngBytes[1] != 0x50 ||
        pngBytes[2] != 0x4e ||
        pngBytes[3] != 0x47) {
      throw const AccountDataException('Select a PNG photo smaller than 2 MB.');
    }
    final id = _userId;
    final oldProfile = await _client
        .from('profiles')
        .select('avatar_path')
        .eq('id', id)
        .maybeSingle();
    if (oldProfile == null) {
      throw const AccountDataException('Your customer profile is unavailable.');
    }
    final oldPath = oldProfile['avatar_path'] as String?;
    final path = '$id/${const Uuid().v4()}.png';
    final bucket = _client.storage.from('ecocycle-avatars');
    await bucket.uploadBinary(
      path,
      pngBytes,
      fileOptions: const FileOptions(contentType: 'image/png', upsert: false),
    );
    try {
      await _client.rpc('set_customer_avatar_path', params: {'new_path': path});
    } catch (_) {
      try {
        await bucket.remove([path]);
      } catch (_) {}
      rethrow;
    }
    if (oldPath != null) {
      try {
        await bucket.remove([oldPath]);
      } catch (_) {}
    }
    return load();
  }

  @override
  Future<AccountDetails> removeAvatar() async {
    final id = _userId;
    final profile = await _client
        .from('profiles')
        .select('avatar_path')
        .eq('id', id)
        .maybeSingle();
    final path = profile?['avatar_path'] as String?;
    if (path == null) return load();
    await _client.rpc('set_customer_avatar_path', params: {'new_path': null});
    try {
      await _client.storage.from('ecocycle-avatars').remove([path]);
    } catch (_) {}
    return load();
  }

  @override
  Future<bool> deleteAccount() async {
    final id = _userId;
    final blocker = await _client.rpc('my_account_deletion_blocker');
    if (blocker is String && blocker.isNotEmpty) {
      throw AccountDataException(blocker);
    }
    // Files are removed while the account can still reach its folders.
    try {
      await removeAvatar();
    } catch (_) {}
    try {
      final documents = _client.storage.from('ecocycle-documents');
      for (final folder in const ['receipts', 'reports']) {
        final files = await documents.list(path: '$id/$folder');
        if (files.isNotEmpty) {
          await documents.remove([
            for (final file in files) '$id/$folder/${file.name}',
          ]);
        }
      }
    } catch (_) {}
    return await _client.rpc('delete_my_account') != false;
  }
}

class AccountDataException implements Exception {
  const AccountDataException(this.message);
  final String message;
}

String accountErrorMessage(Object error) {
  if (error is AccountDataException) return error.message;
  if (error is AuthException) {
    return 'Your session has expired. Please log in again.';
  }
  if (error is PostgrestException) {
    if (error.code == 'PGRST202') {
      return setupMessage('Account deletion', 'admin_operations_setup.sql');
    }
    // Messages raised by delete_my_account() are written for customers.
    if (error.code == 'P0001') return error.message;
    return 'Account data is unavailable. Please try again.';
  }
  if (error is StorageException) {
    return 'Unable to save the photo. Please try again.';
  }
  return 'Unable to connect. Check your internet connection and try again.';
}
