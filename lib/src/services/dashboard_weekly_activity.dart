import 'package:supabase_flutter/supabase_flutter.dart';

enum WeeklyMetric {
  pickups('Completed pickups'),
  orders('Paid orders'),
  deposits('Accepted deposits');

  const WeeklyMetric(this.label);
  final String label;
}

class ActivityCounts {
  const ActivityCounts({
    required this.real,
    required this.demo,
    required this.unknown,
  });
  ActivityCounts.fromMap(Map row)
    : real = row['real'] as int,
      demo = row['demo'] as int,
      unknown = row['unknown'] as int;
  final int real, demo, unknown;
  int visible(bool includeDemo) => real + (includeDemo ? demo : 0);
}

class ActivityDay {
  ActivityDay.fromMap(Map row)
    : date = DateTime.parse(row['day'] as String),
      metrics = {
        for (final m in WeeklyMetric.values)
          m: ActivityCounts.fromMap(row['metrics'][m.name] as Map),
      };
  final DateTime date;
  final Map<WeeklyMetric, ActivityCounts> metrics;
}

class DashboardWeek {
  DashboardWeek.fromMap(Map row)
    : days = List.unmodifiable(
        (row['days'] as List).map((d) => ActivityDay.fromMap(d as Map)),
      ) {
    if (days.length != 7) {
      throw const FormatException('Incomplete reporting week');
    }
  }
  final List<ActivityDay> days;

  static Future<DashboardWeek> load() async {
    final client = Supabase.instance.client;
    final owner = client.auth.currentUser?.id;
    if (owner == null) throw const AuthException('Sign in to view activity.');
    final row = await client
        .rpc('admin_dashboard_weekly_activity')
        .timeout(const Duration(seconds: 20));
    if (client.auth.currentUser?.id != owner) {
      throw const AuthException('Your account changed.');
    }
    return DashboardWeek.fromMap(row as Map);
  }
}
