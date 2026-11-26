import '../models/screen_photo_check.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/appraisal_evidence_service.dart';
import '../services/error_messages.dart';
import '../theme/app_icons.dart';
import 'app_notice.dart';
import 'app_widgets.dart';

/// Opens stored customer evidence on demand. Safe to build in offline fixtures
/// and before Supabase initialization; the default client is accessed on tap.
class AppraisalEvidenceButton extends StatelessWidget {
  const AppraisalEvidenceButton({
    super.key,
    required this.itemId,
    this.service,
  });

  final String itemId;
  final AppraisalEvidenceService? service;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: () => showEcoDialog<void>(
        context: context,
        builder: (_) => _EvidenceDialog(itemId: itemId, service: service),
      ),
      icon: const Icon(AppIcons.image),
      label: const Text('Customer photo & check'),
    ),
  );
}

class _EvidenceDialog extends StatefulWidget {
  const _EvidenceDialog({required this.itemId, this.service});

  final String itemId;
  final AppraisalEvidenceService? service;

  @override
  State<_EvidenceDialog> createState() => _EvidenceDialogState();
}

class _EvidenceDialogState extends State<_EvidenceDialog> {
  AppraisalEvidenceService? _service;
  AppraisalEvidence? _evidence;
  String? _photoUrl;
  String? _error;
  bool _loading = true;
  bool _photoUnavailable = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _photoUrl = null;
      _evidence = null;
      _photoUnavailable = false;
    });
    try {
      // This dialog is constructed only after tapping the evidence button.
      final service = _service ??=
          widget.service ??
          SupabaseAppraisalEvidenceService(Supabase.instance.client);
      final evidence = await service.load(widget.itemId);
      if (!mounted) return;
      String? photoUrl;
      var photoUnavailable = false;
      if (evidence?.photoPath case final path? when path.isNotEmpty) {
        try {
          photoUrl = await service.signedPhotoUrl(path);
        } catch (_) {
          // A removed photo/failed signature must not hide the saved answers.
          photoUnavailable = true;
        }
      }
      if (!mounted) return;
      setState(() {
        _evidence = evidence;
        _photoUrl = photoUrl;
        _photoUnavailable = photoUnavailable;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = isMissingDatabaseSetup(error)
            ? 'Appraisal evidence is not available yet. Please try again later.'
            : error is PostgrestException && error.code == 'P0001'
            ? error.message
            : 'Could not load the customer evidence. Check your connection and try again.';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    title: const Text('Customer appraisal evidence'),
    scrollable: true,
    content: SizedBox(
      width: 480,
      child: _loading
          ? const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          : _error != null
          ? Text(_error!)
          : _evidence == null
          ? const Text(
              'No saved appraisal evidence is available for this device.',
            )
          : _details(_evidence!),
    ),
    actions: [
      if (!_loading)
        TextButton.icon(
          onPressed: _load,
          icon: const Icon(AppIcons.refresh),
          label: Text(_error == null ? 'Refresh evidence' : 'Try again'),
        ),
    ],
  );

  Widget _details(AppraisalEvidence evidence) {
    final check = evidence.imageCheck;
    final confidence = check?['confidence'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Customer answers and any model check are client-reported/advisory. '
          'They are not a verified inspection. Confirm the device condition in person.',
        ),
        const SizedBox(height: 16),
        if (_photoUrl != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: InteractiveViewer(
              maxScale: 4,
              child: Image.network(
                _photoUrl!,
                height: 240,
                fit: BoxFit.contain,
                semanticLabel: 'Customer-submitted device photo',
                errorBuilder: (_, _, _) => const _UnavailablePhoto(),
                loadingBuilder: (context, child, progress) => progress == null
                    ? child
                    : const SizedBox(
                        height: 160,
                        child: Center(child: CircularProgressIndicator()),
                      ),
              ),
            ),
          )
        else if (_photoUnavailable)
          const _UnavailablePhoto()
        else
          const Text('No customer photo was saved with this appraisal.'),
        const SizedBox(height: 16),
        InfoRow(
          label: 'Initial screen answer',
          value: _label(evidence.declaredScreenCondition),
        ),
        const SizedBox(height: 8),
        InfoRow(
          label: 'Confirmed screen answer',
          value: _label(evidence.confirmedScreenCondition),
        ),
        const SizedBox(height: 16),
        if (check == null)
          const Text(
            'No image check was saved. Older appraisals and appraisals without '
            'a check can still have a customer photo and saved answers.',
          )
        else ...[
          InfoRow(
            label: 'Reported prediction',
            value: check['model_version'] == 'unavailable'
                ? photoCheckTitle(
                    check['prediction'],
                    check['model_version'],
                    check['reason'],
                  )
                : _label(check['prediction']),
          ),
          if (check['model_version'] != 'unavailable')
            InfoRow(
              label: 'Reported consistency',
              value: _label(check['consistency_status']),
            ),
          InfoRow(
            label: 'Customer decision',
            value: _label(check['user_decision']),
          ),
          InfoRow(
            label: 'Reported model version',
            value: check['model_version'] as String? ?? 'Not recorded',
          ),
          if (confidence is num && confidence.isFinite)
            InfoRow(
              label: 'Reported model confidence',
              value: '${confidence.toStringAsFixed(2)} (not measured accuracy)',
            ),
          if (check['reason'] case final String reason
              when reason.isNotEmpty && check['model_version'] != 'unavailable')
            InfoRow(label: 'Advisory reason', value: reason),
          const SizedBox(height: 12),
          const Text(
            'The model result did not set the price. The saved estimate uses the customer-confirmed answers.',
          ),
        ],
      ],
    );
  }
}

class _UnavailablePhoto extends StatelessWidget {
  const _UnavailablePhoto();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 20),
    child: Text('The customer photo is unavailable. Refresh to try again.'),
  );
}

String _label(Object? value) => switch (value) {
  'flawless' => 'Flawless',
  'minor_scratches' => 'Light scratches',
  'heavy_scratches' => 'Heavy scratches',
  'cracked' => 'Cracked',
  'not_working' => 'Not working',
  'scratches' => 'Visible scratches',
  'no_obvious_crack' => 'No obvious crack',
  'inconclusive' => 'Inconclusive',
  'consistent' => 'Consistent',
  'possible_mismatch' => 'Possible mismatch',
  'not_applicable' => 'Not applicable',
  'acknowledged' => 'Acknowledged',
  'kept_answer' => 'Kept answer',
  'changed_answer' => 'Changed answer',
  'not_needed' => 'Not needed',
  _ => 'Not recorded',
};
