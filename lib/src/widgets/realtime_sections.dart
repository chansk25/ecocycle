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

class BookingRealtimePanel extends StatelessWidget {
  const BookingRealtimePanel({super.key, this.showCreateButton = false});

  final bool showCreateButton;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CardHeader(
            icon: Icons.history_outlined,
            title: 'Realtime Booking Records',
            subtitle: 'Updates when booking status changes in Supabase',
          ),
          const SizedBox(height: 12),
          StreamBuilder<List<BookingRecord>>(
            stream: EcoRepository.instance.bookingsStream(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _RealtimeError(message: snapshot.error.toString());
              }

              final rows = snapshot.data;
              if (rows == null) {
                return const _RealtimeLoading(
                  label: 'Connecting booking realtime...',
                );
              }

              if (rows.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    'No booking records yet. Create a booking to test realtime updates.',
                    style: TextStyle(color: AppColors.muted, height: 1.35),
                  ),
                );
              }

              return Column(
                children: rows
                    .take(4)
                    .map(
                      (row) => HistoryRow(
                        title: '${row.bookingNo} - ${_statusLabel(row.status)}',
                        subtitle:
                            '${row.itemSummary} - ${row.pickupTimeSlot} - ${row.pickupAddress}',
                        color: _statusColor(row.status),
                      ),
                    )
                    .toList(),
              );
            },
          ),
          if (showCreateButton) ...[
            const SizedBox(height: 12),
            const CreateBookingButton(),
          ],
        ],
      ),
    );
  }
}

class CreateBookingButton extends StatefulWidget {
  const CreateBookingButton({
    super.key,
    this.label = 'Create demo booking',
    this.icon = Icons.add_circle_outline,
  });

  final String label;
  final IconData icon;

  @override
  State<CreateBookingButton> createState() => _CreateBookingButtonState();
}

class _CreateBookingButtonState extends State<CreateBookingButton> {
  bool loading = false;

  Future<void> _create() async {
    setState(() => loading = true);
    try {
      await EcoRepository.instance.createDemoBooking();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Booking created in Supabase.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: loading ? null : _create,
      icon: loading
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(widget.icon),
      label: Text(loading ? 'Creating...' : widget.label),
    );
  }
}

class _RealtimeLoading extends StatelessWidget {
  const _RealtimeLoading({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(label, style: const TextStyle(color: AppColors.muted)),
        ),
      ],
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
        borderRadius: BorderRadius.circular(8),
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

String _statusLabel(String status) {
  return switch (status) {
    'confirmed' => 'Confirmed',
    'collector_assigned' => 'Collector assigned',
    'in_progress' => 'In progress',
    'completed' => 'Completed',
    'cancelled' => 'Cancelled',
    'disputed' => 'Disputed',
    _ => 'Pending',
  };
}

Color _statusColor(String status) {
  return switch (status) {
    'completed' => AppColors.green,
    'confirmed' || 'collector_assigned' || 'in_progress' => AppColors.blue,
    'cancelled' || 'disputed' => AppColors.red,
    _ => AppColors.amber,
  };
}
