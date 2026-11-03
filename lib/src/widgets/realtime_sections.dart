
import 'package:flutter/material.dart';

import '../models/app_models.dart';
import '../services/eco_repository.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';
import 'eco_map.dart';

class SmartBinRealtimeMap extends StatefulWidget {
  const SmartBinRealtimeMap({super.key, this.height = 230});

  final double height;

  @override
  State<SmartBinRealtimeMap> createState() =>
      _SmartBinRealtimeMapState();
}

class _SmartBinRealtimeMapState
    extends State<SmartBinRealtimeMap> {
  late final Stream<List<SmartBinRecord>> _bins =
  EcoRepository.instance.smartBinsStream();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<SmartBinRecord>>(
      stream: _bins,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const _RealtimeError();
        }

        if (!snapshot.hasData) {
          return SizedBox(
            height: widget.height,
            child: const Center(
              child: CircularProgressIndicator(),
            ),
          );
        }

        final bins = snapshot.data!;

        if (bins.isEmpty) {
          return SizedBox(
            height: widget.height,
            child: const Center(
              child: Text('No Smart Bins registered yet.'),
            ),
          );
        }

        return EcoMap(
          key: ValueKey(
            '${bins.first.id}-'
                '${bins.first.latitude}-'
                '${bins.first.longitude}',
          ),
          center: bins.first.point,
          pins: bins.map((bin) => bin.mapPin).toList(),
          height: widget.height,
        );
      },
    );
  }
}

class SmartBinRealtimeList extends StatefulWidget {
  const SmartBinRealtimeList({super.key});

  @override
  State<SmartBinRealtimeList> createState() =>
      _SmartBinRealtimeListState();
}

class _SmartBinRealtimeListState
    extends State<SmartBinRealtimeList> {
  late final Stream<List<SmartBinRecord>> _bins =
  EcoRepository.instance.smartBinsStream();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<SmartBinRecord>>(
      stream: _bins,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const _RealtimeError();
        }

        if (!snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(),
          );
        }

        final bins = snapshot.data!;

        if (bins.isEmpty) {
          return const Center(
            child: Text('No Smart Bins registered yet.'),
          );
        }

        return Column(
          children: bins.map((bin) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: BinStatusCard(bin: bin.binData),
            );
          }).toList(),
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
        border: Border.all(
          color: AppColors.amber.withValues(alpha: 0.35),
        ),
      ),
      child: Text(
        'Unable to load Smart Bin data from Supabase.',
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
