import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../models/app_models.dart';
import '../theme/app_theme.dart';

class MockData {
  const MockData._();

  static const segamatCenter = LatLng(2.5149, 102.8158);
  static const tamanYayasan = LatLng(2.5037, 102.8287);
  static const campusBlockB = LatLng(2.5215, 102.7984);
  static const collectorNow = LatLng(2.5095, 102.8197);

  static const products = [
    ProductData(
      title: 'Certified iPhone 13',
      subtitle: 'Grade A - 128GB - 6-month warranty',
      price: 'RM 899',
      color: AppColors.blue,
      icon: Icons.phone_iphone,
    ),
    ProductData(
      title: 'Lenovo ThinkPad T480',
      subtitle: 'Grade B - office-ready laptop',
      price: 'RM 760',
      color: AppColors.green,
      icon: Icons.laptop_mac_outlined,
    ),
    ProductData(
      title: 'Samsung Tablet S6',
      subtitle: 'Grade A - stylus included',
      price: 'RM 680',
      color: AppColors.amber,
      icon: Icons.tablet_mac_outlined,
    ),
  ];

  static const bins = [
    BinData(
      name: 'Segamat Central',
      status: 'Available',
      fillLevel: 0.42,
      location: '1.2 km away',
      color: AppColors.green,
    ),
    BinData(
      name: 'Campus Block B',
      status: 'Almost full',
      fillLevel: 0.84,
      location: '2.8 km away',
      color: AppColors.amber,
    ),
    BinData(
      name: 'Taman Yayasan',
      status: 'Maintenance',
      fillLevel: 0.18,
      location: '3.4 km away',
      color: AppColors.red,
    ),
  ];

  static const smartBinPins = [
    MapPinData(
      title: 'Segamat Central',
      subtitle: '42% full - available',
      point: segamatCenter,
      icon: Icons.delete_outline,
      color: AppColors.green,
    ),
    MapPinData(
      title: 'Campus Block B',
      subtitle: '84% full - almost full',
      point: campusBlockB,
      icon: Icons.delete_outline,
      color: AppColors.amber,
    ),
    MapPinData(
      title: 'Taman Yayasan',
      subtitle: 'Maintenance required',
      point: tamanYayasan,
      icon: Icons.build_outlined,
      color: AppColors.red,
    ),
  ];

  static const pickupPins = [
    MapPinData(
      title: 'Collector Amir H.',
      subtitle: 'Van EC-22 - 18 min ETA',
      point: collectorNow,
      icon: Icons.local_shipping_outlined,
      color: AppColors.green,
    ),
    MapPinData(
      title: 'Customer pickup',
      subtitle: 'Jalan Maju, Segamat',
      point: segamatCenter,
      icon: Icons.home_outlined,
      color: AppColors.blue,
    ),
    MapPinData(
      title: 'Next pickup',
      subtitle: 'Taman Yayasan',
      point: tamanYayasan,
      icon: Icons.flag_outlined,
      color: AppColors.amber,
    ),
  ];

  static const pickupRoute = [
    collectorNow,
    LatLng(2.5115, 102.8175),
    segamatCenter,
    LatLng(2.5094, 102.8226),
    tamanYayasan,
  ];
}
