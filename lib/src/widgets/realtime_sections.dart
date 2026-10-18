import 'package:flutter/material.dart';

import '../data/mock_data.dart';
import '../models/app_models.dart';
import '../services/eco_repository.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';
import 'eco_map.dart';

class SmartBinRealtimeMap extends StatelessWidget {
  const SmartBinRealtimeMap({super.key, this.height = 230});

  final double height;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<SmartBinRecord>>(
      stream: EcoRepository.instance.smartBinsStream(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Column(
            children: [
              _RealtimeError(message: snapshot.error.toString()),
              const SizedBox(height: 12),
              EcoMap(
                center: MockData.segamatCenter,
                pins: MockData.smartBinPins,
                height: height,
              ),
            ],
          );
        }

        final bins = snapshot.data;
        if (bins == null || bins.isEmpty) {
          return EcoMap(
            center: MockData.segamatCenter,
            pins: MockData.smartBinPins,
            height: height,
          );
        }

        return EcoMap(
          center: bins.first.point,
          pins: bins.map((bin) => bin.mapPin).toList(),
          height: height,
        );
      },
    );
  }
}

class SmartBinRealtimeList extends StatelessWidget {
  const SmartBinRealtimeList({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<SmartBinRecord>>(
      stream: EcoRepository.instance.smartBinsStream(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Column(
            children: [
              _RealtimeError(message: snapshot.error.toString()),
              ...MockData.bins.map(
                (bin) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: BinStatusCard(bin: bin),
                ),
              ),
            ],
          );
        }

        final rows = snapshot.data;
        final bins = rows == null || rows.isEmpty
            ? MockData.bins
            : rows.map((bin) => bin.binData).toList();

        return Column(
          children: bins
              .map(
                (bin) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: BinStatusCard(bin: bin),
                ),
              )
              .toList(),
        );
      },
    );
  }
}

class _RealtimeError extends StatelessWidget {
  const _RealtimeError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.amberSoft,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.amber.withValues(alpha: 0.35)),
      ),
      child: Text(
        'Supabase setup needed: run supabase/schema.sql first.\n$message',
        style: const TextStyle(
          color: Color(0xFF7A5208),
          fontSize: 12,
          height: 1.35,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
