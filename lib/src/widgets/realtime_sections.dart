import 'package:flutter/material.dart';

import '../data/mock_data.dart';
import '../models/app_models.dart';
import '../services/eco_repository.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';
import 'eco_map.dart';

class SmartBinRealtimeMap extends StatefulWidget {
  const SmartBinRealtimeMap({super.key, this.height = 230});

  final double height;

  @override
  State<SmartBinRealtimeMap> createState() => _SmartBinRealtimeMapState();
}

class _SmartBinRealtimeMapState extends State<SmartBinRealtimeMap> {
  // Held in state so a rebuild does not open another realtime channel.
  late final Stream<List<SmartBinRecord>> _bins = EcoRepository.instance
      .smartBinsStream();

  double get height => widget.height;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<SmartBinRecord>>(
      stream: _bins,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Column(
            children: [
              const _RealtimeError(),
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

class SmartBinRealtimeList extends StatefulWidget {
  const SmartBinRealtimeList({super.key});

  @override
  State<SmartBinRealtimeList> createState() => _SmartBinRealtimeListState();
}

class _SmartBinRealtimeListState extends State<SmartBinRealtimeList> {
  late final Stream<List<SmartBinRecord>> _bins = EcoRepository.instance
      .smartBinsStream();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<SmartBinRecord>>(
      stream: _bins,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Column(
            children: [
              const _RealtimeError(),
              const SizedBox(height: 12),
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
  const _RealtimeError();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.colors.amberSoft,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.amber.withValues(alpha: 0.35)),
      ),
      child: Text(
        'Live bin data is unavailable right now. Showing sample bins.',
        style: TextStyle(
          color: context.colors.amber,
          fontSize: 12,
          height: 1.35,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
