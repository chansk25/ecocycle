import 'reward_data.dart';
import 'smart_bin_disposal_data.dart';

const smartBinDemoItems = {
  'usb_cable': 'USB cable',
  'phone_charger': 'Phone charger',
  'wired_earphones': 'Wired earphones',
  'computer_mouse': 'Computer mouse',
};

/// Connected demo response. Existing dictionary models retain their attributes.
class SmartBinDemoData {
  SmartBinDemoData.fromMap(Map<String, dynamic> row)
    : connected = row['storage_mode'] == 'normal',
      itemTypeRewards = row['reward_basis'] == 'item_type',
      enabled = row['enabled'] as bool,
      allowed = row['allowed'] as bool,
      isAdmin = row['is_admin'] as bool,
      customerId = row['customer_id'] as String?,
      serverTime = DateTime.parse(row['server_time'] as String),
      accounts = _maps(row['accounts']),
      bins = _maps(row['bins']),
      rules = _maps(row['rules']),
      state = row['state'] == null
          ? null
          : Map<String, dynamic>.from(row['state'] as Map),
      qrPayload = row['qr_payload'] as String?;

  final bool enabled, allowed, isAdmin;
  final bool connected;
  final bool itemTypeRewards;
  final String? customerId, qrPayload;
  final DateTime serverTime;
  final List<Map<String, dynamic>> accounts, bins, rules;
  final Map<String, dynamic>? state;
  bool get canUse => enabled && allowed && !isAdmin;
  DisposalQrSession? get session => state?['session'] == null
      ? null
      : DisposalQrSession.fromMap(
          Map<String, dynamic>.from(state!['session'] as Map),
        );
  List<Map<String, dynamic>> get recordRows => _maps(state?['records']);
  List<SmartBinDisposal> get records =>
      recordRows.map(SmartBinDisposal.fromMap).toList();
  List<RewardTransaction> get transactions =>
      _maps(state?['transactions']).map(RewardTransaction.fromMap).toList();
  RewardAccount? get wallet => state?['wallet'] == null
      ? null
      : RewardAccount.fromMap(
          Map<String, dynamic>.from(state!['wallet'] as Map),
        );
  static List<Map<String, dynamic>> _maps(dynamic value) =>
      (value as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
}
