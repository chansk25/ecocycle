import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import '../theme/app_icons.dart';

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
  const AdminNavData(this.label, this.icon, {this.live = true});

  final String label;
  final IconData icon;

  /// False for sections that are planned but not connected to data yet.
  final bool live;
}

/// Version of the privacy notice in lib/src/screens/auth/privacy_notice.dart.
/// Changing the notice text means raising this, so everyone agrees again.
const currentPrivacyNoticeVersion = '2026-10';

class UserProfile {
  const UserProfile({
    required this.id,
    required this.email,
    required this.displayName,
    required this.role,
    required this.rewardPoints,
    this.privacyNoticeVersion,
    this.privacyConsentTracked = true,
  });

  final String id;
  final String? email;
  final String displayName;
  final LoginRole role;
  final int rewardPoints;

  /// Privacy notice version this person last agreed to, if any.
  final String? privacyNoticeVersion;

  /// False until service_flow_setup.sql adds the consent columns; the app
  /// then cannot record consent and does not ask for it.
  final bool privacyConsentTracked;

  bool get needsPrivacyConsent =>
      privacyConsentTracked &&
      privacyNoticeVersion != currentPrivacyNoticeVersion;

  factory UserProfile.fromMap(
    Map<String, dynamic> map, {
    bool privacyConsentTracked = true,
  }) {
    return UserProfile(
      id: map['id'] as String,
      email: map['email'] as String?,
      displayName: (map['display_name'] as String?) ?? 'EcoCycle User',
      role: _roleFromString(map['role'] as String?),
      rewardPoints: (map['reward_points'] as num?)?.toInt() ?? 0,
      privacyNoticeVersion: map['privacy_notice_version'] as String?,
      privacyConsentTracked: privacyConsentTracked,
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

class SmartBinRecord {
  const SmartBinRecord({
    required this.id,
    required this.binCode,
    required this.name,
    required this.locationName,
    this.address = '',
    required this.latitude,
    required this.longitude,
    required this.fillLevel,
    required this.status,
    required this.sensorBattery,
    this.lastUpdated,
  });

  final String id;
  final String binCode;
  final String name;
  final String locationName;
  final String address;
  final double latitude;
  final double longitude;
  final int fillLevel;
  final String status;
  final int sensorBattery;
  final DateTime? lastUpdated;

  double get fillRatio => fillLevel / 100;

  Color get color {
    return switch (status) {
      'almost_full' => const Color(0xFFFFB84D),
      'full' ||
      'unavailable' ||
      'maintenance' ||
      'offline' => const Color(0xFFD95757),
      _ => const Color(0xFF0F8F68),
    };
  }

  String get statusLabel {
    return switch (status) {
      'almost_full' => 'Almost full',
      'full' => 'Full',
      'normal' => 'Normal',
      _ => 'Unavailable',
    };
  }

  LatLng get point => LatLng(latitude, longitude);

  MapPinData get mapPin {
    return MapPinData(
      title: name,
      subtitle: '$fillLevel% full - $statusLabel',
      point: point,
      icon: AppIcons.trash,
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
      address: map['address'] as String? ?? '',
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      fillLevel: (map['fill_level'] as num).toInt(),
      status: map['status'] as String,
      sensorBattery: (map['sensor_battery'] as num?)?.toInt() ?? 0,
      lastUpdated: map['last_updated'] == null
          ? null
          : DateTime.parse(map['last_updated'] as String),
    );
  }
}
