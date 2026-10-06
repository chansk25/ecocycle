import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

enum LoginRole { customer, collector, admin }

enum Subsystem { homeCollection, smartBin }

class EcoNavItem {
  const EcoNavItem({
    required this.label,
    required this.icon,
    required this.activeIcon,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
}

class StatData {
  const StatData(this.value, this.label, this.icon, {this.color});

  final String value;
  final String label;
  final IconData icon;
  final Color? color;
}

class ActionData {
  const ActionData({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
}

class ProductData {
  const ProductData({
    required this.title,
    required this.subtitle,
    required this.price,
    required this.color,
    required this.icon,
  });

  final String title;
  final String subtitle;
  final String price;
  final Color color;
  final IconData icon;
}

class BinData {
  const BinData({
    required this.name,
    required this.status,
    required this.fillLevel,
    required this.location,
    required this.color,
  });

  final String name;
  final String status;
  final double fillLevel;
  final String location;
  final Color color;
}

class MapPinData {
  const MapPinData({
    required this.title,
    required this.subtitle,
    required this.point,
    required this.icon,
    required this.color,
  });

  final String title;
  final String subtitle;
  final LatLng point;
  final IconData icon;
  final Color color;
}

class AdminNavData {
  const AdminNavData(this.label, this.icon);

  final String label;
  final IconData icon;
}

class UserProfile {
  const UserProfile({
    required this.id,
    required this.email,
    required this.displayName,
    required this.role,
    required this.rewardPoints,
  });

  final String id;
  final String? email;
  final String displayName;
  final LoginRole role;
  final int rewardPoints;

  factory UserProfile.fromMap(Map<String, dynamic> map) {
    return UserProfile(
      id: map['id'] as String,
      email: map['email'] as String?,
      displayName: (map['display_name'] as String?) ?? 'EcoCycle User',
      role: _roleFromString(map['role'] as String?),
      rewardPoints: (map['reward_points'] as num?)?.toInt() ?? 0,
    );
  }

  static LoginRole _roleFromString(String? value) {
    return switch (value) {
      'collector' => LoginRole.collector,
      'admin' => LoginRole.admin,
      _ => LoginRole.customer,
    };
  }
}

class BookingRecord {
  const BookingRecord({
    required this.id,
    required this.bookingNo,
    required this.itemSummary,
    required this.pickupAddress,
    required this.pickupDate,
    required this.pickupTimeSlot,
    required this.status,
    this.estimatedValue,
    this.finalValue,
  });

  final String id;
  final String bookingNo;
  final String itemSummary;
  final String pickupAddress;
  final DateTime pickupDate;
  final String pickupTimeSlot;
  final String status;
  final double? estimatedValue;
  final double? finalValue;

  factory BookingRecord.fromMap(Map<String, dynamic> map) {
    return BookingRecord(
      id: map['id'] as String,
      bookingNo: map['booking_no'] as String,
      itemSummary: map['item_summary'] as String,
      pickupAddress: map['pickup_address'] as String,
      pickupDate: DateTime.parse(map['pickup_date'] as String),
      pickupTimeSlot: map['pickup_time_slot'] as String,
      status: map['status'] as String,
      estimatedValue: (map['estimated_value'] as num?)?.toDouble(),
      finalValue: (map['final_value'] as num?)?.toDouble(),
    );
  }
}

class SmartBinRecord {
  const SmartBinRecord({
    required this.id,
    required this.binCode,
    required this.name,
    required this.locationName,
    required this.latitude,
    required this.longitude,
    required this.fillLevel,
    required this.status,
    required this.sensorBattery,
  });

  final String id;
  final String binCode;
  final String name;
  final String locationName;
  final double latitude;
  final double longitude;
  final int fillLevel;
  final String status;
  final int sensorBattery;

  double get fillRatio => fillLevel / 100;

  Color get color {
    return switch (status) {
      'almost_full' => const Color(0xFFFFB84D),
      'full' || 'maintenance' || 'offline' => const Color(0xFFD95757),
      _ => const Color(0xFF0F8F68),
    };
  }

  String get statusLabel {
    return switch (status) {
      'almost_full' => 'Almost full',
      'full' => 'Full',
      'maintenance' => 'Maintenance',
      'offline' => 'Offline',
      _ => 'Available',
    };
  }

  LatLng get point => LatLng(latitude, longitude);

  MapPinData get mapPin {
    return MapPinData(
      title: name,
      subtitle: '$fillLevel% full - $statusLabel',
      point: point,
      icon: Icons.delete_outline,
      color: color,
    );
  }

  BinData get binData {
    return BinData(
      name: name,
      status: statusLabel,
      fillLevel: fillRatio,
      location: locationName,
      color: color,
    );
  }

  factory SmartBinRecord.fromMap(Map<String, dynamic> map) {
    return SmartBinRecord(
      id: map['id'] as String,
      binCode: map['bin_code'] as String,
      name: map['name'] as String,
      locationName: map['location_name'] as String,
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      fillLevel: (map['fill_level'] as num).toInt(),
      status: map['status'] as String,
      sensorBattery: (map['sensor_battery'] as num?)?.toInt() ?? 0,
    );
  }
}
