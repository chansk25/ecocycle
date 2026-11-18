import 'smart_bin_disposal_data.dart';

/// Administrator read projection. Extra values are joins/ledger totals, not
/// attributes stored on disposal_record; the complete disposal model is retained.
class SmartBinAdminDisposal extends SmartBinDisposal {
  SmartBinAdminDisposal.fromMap(super.row)
    : customerName = row['customer_name'] as String?,
      locationName = row['location_name'] as String?,
      awardedPoints = (row['awarded_points'] as num).toInt(),
      reversedPoints = (row['reversed_points'] as num).toInt(),
      super.fromMap();

  final String? customerName, locationName;
  final int awardedPoints, reversedPoints;
  int get netPoints => awardedPoints - reversedPoints;
  String get pointsLabel => awardedPoints == 0
      ? 'No points awarded'
      : reversedPoints == 0
      ? '$awardedPoints points awarded'
      : '$netPoints points ($reversedPoints reversed)';
}
