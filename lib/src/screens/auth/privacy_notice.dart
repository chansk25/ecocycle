import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../services/auth_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import 'auth_widgets.dart';

/// Sections of the privacy notice. Raise [currentPrivacyNoticeVersion]
/// whenever this text changes.
const privacyNoticeSections = <(String, String)>[
  (
    'What we collect',
    'Your name, email, phone number and address; the devices you ask us to '
        'value, with condition answers and inspection photos; your pickup '
        'address and map pin; the payout account you choose (DuitNow ID or '
        'bank account); marketplace orders and payment references; and the '
        'notifications we send you. Card details are entered on Stripe and '
        'never stored by EcoCycle.',
  ),
  (
    'Why we use it',
    'To value devices, schedule and complete home collections, verify each '
        'handover, pay buyback amounts, deliver marketplace orders, keep '
        'records of transactions, and prevent fraud.',
  ),
  (
    'Location',
    'Collectors share GPS location only from Start journey until the visit '
        'ends. That route is recorded as proof of the visit, and the customer '
        'sees the live position of their own assigned collector only. '
        'Customers share the pickup pin they choose for each booking.',
  ),
  (
    'Who can see it',
    'Your assigned collector sees your name, phone, pickup address and pin '
        'for that visit only. EcoCycle administrators see records needed to '
        'run the service. Stripe processes card payments. Map and address '
        'lookups send coordinates to OpenStreetMap-based services.',
  ),
  (
    'Your devices',
    'Back up your data, remove photos, contacts and apps, and sign out of '
        'iCloud or Google before handover. With your permission EcoCycle '
        'factory-resets every collected device before refurbishment or resale.',
  ),
  (
    'Keeping and your rights',
    'We keep data only as long as needed for these purposes and legal '
        'records. You can view and correct your profile in the app, and you '
        'may ask EcoCycle support to access, correct or delete your data or '
        'withdraw consent. Without this consent we cannot provide the service.',
  ),
];

class PrivacyNoticePage extends StatelessWidget {
  const PrivacyNoticePage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Privacy notice')),
    body: AppPage(
      maxWidth: 640,
      children: [
        const ScreenTitle(
          title: 'Privacy notice',
          subtitle:
              'How EcoCycle handles personal data under the Personal Data '
              'Protection Act 2010 (Malaysia).',
        ),
        const SizedBox(height: 12),
        for (final section in privacyNoticeSections) ...[
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  section.$1,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  section.$2,
                  style: TextStyle(color: context.colors.muted, height: 1.4),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Text(
          'Version $currentPrivacyNoticeVersion',
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
      ],
    ),
  );
}

void openPrivacyNotice(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const PrivacyNoticePage()));

/// Shown once after sign-in until the person agrees to the current notice.
class PrivacyConsentScreen extends StatefulWidget {
  const PrivacyConsentScreen({
    super.key,
    required this.profile,
    required this.onAccepted,
    required this.onDeclined,
  });

  final UserProfile profile;
  final ValueChanged<UserProfile> onAccepted;
  final VoidCallback onDeclined;

  @override
  State<PrivacyConsentScreen> createState() => _PrivacyConsentScreenState();
}

class _PrivacyConsentScreenState extends State<PrivacyConsentScreen> {
  bool _agreed = false;
  bool _saving = false;
  String? _error;

  Future<void> _accept() async {
    if (!_agreed || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final profile = await AuthScope.of(context).acceptPrivacyNotice();
      if (mounted) widget.onAccepted(profile);
    } catch (error) {
      if (mounted) setState(() => _error = authErrorMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final staff = widget.profile.role != LoginRole.customer;
    return AuthLayout(
      title: 'Your privacy',
      subtitle: widget.profile.privacyNoticeVersion == null
          ? 'Please review how EcoCycle uses your data before continuing.'
          : 'Our privacy notice has changed. Please review it to continue.',
      children: [
        if (_error != null) AuthNotice(message: _error!, error: true),
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Point(
                AppIcons.user,
                staff
                    ? 'Your account and work records are used to run pickups.'
                    : 'Your account, pickup address and device details are '
                          'used to value, collect and pay for devices.',
              ),
              _Point(
                AppIcons.mapPin,
                staff
                    ? 'Your GPS is recorded only during an active pickup, '
                          'from Start journey until the visit ends.'
                    : 'Your assigned collector sees your name, phone and '
                          'pickup pin for that visit only.',
              ),
              const _Point(
                AppIcons.wallet,
                'Payout accounts are visible to EcoCycle administrators only. '
                'Card payments are handled by Stripe.',
              ),
              const _Point(
                AppIcons.shieldCheck,
                'You can ask to access, correct or delete your data.',
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => openPrivacyNotice(context),
                  icon: const Icon(AppIcons.openExternal, size: 18),
                  label: const Text('Read the full privacy notice'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        CheckboxListTile(
          key: const Key('privacy-agree'),
          value: _agreed,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          onChanged: _saving
              ? null
              : (value) => setState(() => _agreed = value ?? false),
          title: const Text(
            'I have read and agree to the EcoCycle privacy notice.',
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 54,
          child: FilledButton.icon(
            key: const Key('privacy-continue'),
            onPressed: _agreed && !_saving ? _accept : null,
            icon: const Icon(AppIcons.checkCircle),
            label: Text(_saving ? 'Saving...' : 'Agree and continue'),
          ),
        ),
        const SizedBox(height: 10),
        TextButton(
          onPressed: _saving ? null : widget.onDeclined,
          child: const Text('Decline and sign out'),
        ),
      ],
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 19, color: context.colors.green),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(height: 1.35))),
      ],
    ),
  );
}
