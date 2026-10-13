import 'package:latlong2/latlong.dart';

class UserAccountData {
  const UserAccountData({
    required this.userId,
    required this.fullName,
    required this.email,
    required this.phoneNo,
    required this.address,
    required this.userType,
    required this.status,
    required this.createdAt,
    required this.rewardPoints,
    this.avatarPath,
  });

  final String userId;
  final String fullName;
  final String email;
  final String? phoneNo;
  final String? address;
  final String userType;
  final String status;
  final DateTime createdAt;
  final int rewardPoints;
  final String? avatarPath;

  factory UserAccountData.fromMap(Map<String, dynamic> row) => UserAccountData(
    userId: row['id'] as String,
    fullName: row['display_name'] as String,
    email: row['email'] as String? ?? '',
    phoneNo: row['phone'] as String?,
    address: row['address'] as String?,
    userType: row['role'] as String,
    status: row['status'] as String,
    createdAt: DateTime.parse(row['created_at'] as String),
    rewardPoints: (row['reward_points'] as num).toInt(),
    avatarPath: row['avatar_path'] as String?,
  );
}

class CustomerAccountData {
  const CustomerAccountData({
    required this.customerId,
    required this.userId,
    required this.defaultAddress,
    required this.preferredContact,
    required this.customerStatus,
    required this.createdAt,
    required this.pickupLat,
    required this.pickupLng,
  });

  final String customerId;
  final String userId;
  final String? defaultAddress;
  final String? preferredContact;
  final String? customerStatus;
  final DateTime createdAt;
  final double? pickupLat;
  final double? pickupLng;

  LatLng? get pickupPoint => pickupLat != null && pickupLng != null
      ? LatLng(pickupLat!, pickupLng!)
      : null;

  factory CustomerAccountData.fromMap(Map<String, dynamic> row) =>
      CustomerAccountData(
        customerId: row['customer_id'] as String,
        userId: row['user_id'] as String,
        defaultAddress: row['default_address'] as String?,
        preferredContact: row['preferred_contact'] as String?,
        customerStatus: row['customer_status'] as String?,
        createdAt: DateTime.parse(row['created_at'] as String),
        pickupLat: (row['pickup_lat'] as num?)?.toDouble(),
        pickupLng: (row['pickup_lng'] as num?)?.toDouble(),
      );
}

class AccountDetails {
  const AccountDetails({
    required this.user,
    required this.customer,
    this.avatarUrl,
  });

  final UserAccountData user;
  final CustomerAccountData customer;
  final String? avatarUrl;
}
