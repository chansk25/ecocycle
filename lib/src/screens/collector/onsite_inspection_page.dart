import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/appraisal_data.dart';
import '../../models/home_collection_data.dart';
import '../../models/onsite_collection_data.dart';
import '../../services/home_collection_store.dart';
import '../../services/onsite_collection_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/appraisal_evidence_button.dart';

class OnsiteInspectionPage extends StatefulWidget {
  const OnsiteInspectionPage({
    super.key,
    required this.job,
    required this.store,
    required this.chooseProof,
  });

  final CollectionJob job;
  final OnsiteCollectionStore store;
  final Future<Uint8List?> Function() chooseProof;

  @override
  State<OnsiteInspectionPage> createState() => _OnsiteInspectionPageState();
}

class _OnsiteInspectionPageState extends State<OnsiteInspectionPage> {
  final _formKey = GlobalKey<FormState>();
  final _answers = <String, String>{};
  final _issues = <String>{};
  final _report = TextEditingController();
  final _price = TextEditingController();
  final _batteryHealth = TextEditingController();
  Uint8List? _proof;
  bool _issuesAnswered = false;
  bool _busy = false;

  @override
  void dispose() {
    _report.dispose();
    _price.dispose();
    _batteryHealth.dispose();
    super.dispose();
  }

  Future<void> _addPhoto() async {
    final photo = await widget.chooseProof();
    if (photo != null && mounted) setState(() => _proof = photo);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate() ||
        _answers.length != 8 ||
        !_issuesAnswered ||
        _proof == null) {
      AppNotice.show(
        context,
        'Answer every check and add an on-site device photo.',
      );
      return;
    }
    final price = double.parse(_price.text.trim());
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (dialogContext) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Review'),
        ),
        title: const Text('Send inspected offer?'),
        content: Text(
          'Offer RM ${price.toStringAsFixed(2)} to the customer. '
          'The booking stays open until the customer accepts or declines. '
          'Do not take the device before acceptance.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Send offer'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.store.submitInspection(
        OnsiteInspectionSubmission(
          taskId: widget.job.pickupTaskId!,
          answers: AppraisalAnswers(
            unlocked: _answers['unlocked'] == 'yes',
            screenCondition: _answers['screen']!,
            bodyCondition: _answers['body']!,
            battery: _answers['battery']!,
            biometricOk: _answers['biometric'] == 'yes',
            coreFunctionsOk: _answers['functions'] == 'yes',
            camerasOk: _answers['cameras'] == 'yes',
            issues: _issues.toList()..sort(),
          ),
          batteryHealthPct: _batteryHealth.text.trim().isEmpty
              ? null
              : int.parse(_batteryHealth.text.trim()),
          report: _report.text.trim(),
          proposedPrice: price,
          proofJpeg: _proof!,
          dataRemoval: _answers['data_removal']!,
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        AppNotice.show(
          context,
          collectionErrorMessage(error),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('On-site inspection')),
    body: AppPage(
      maxWidth: 560,
      children: [
        Text(
          widget.job.deviceName,
          style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        Text(
          'Customer estimate: RM ${widget.job.estimatedPrice?.toStringAsFixed(2) ?? '—'}',
          style: TextStyle(color: context.colors.muted),
        ),
        AppraisalEvidenceButton(itemId: widget.job.itemId),
        const SizedBox(height: 18),
        Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Device checks',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 6),
              Text(
                'Record the condition observed at the doorstep.',
                style: TextStyle(color: context.colors.muted),
              ),
              const SizedBox(height: 14),
              _select('Account and activation locks', 'unlocked', const [
                ('Unlocked', 'yes'),
                ('Locked', 'no'),
              ]),
              _select('Screen condition', 'screen', const [
                ('Flawless', 'flawless'),
                ('Light scratches', 'minor_scratches'),
                ('Heavy scratches', 'heavy_scratches'),
                ('Cracked', 'cracked'),
                ('Not working', 'not_working'),
              ]),
              _select('Body condition', 'body', const [
                ('Flawless', 'flawless'),
                ('Light scratches', 'minor_scratches'),
                ('Heavy scratches', 'heavy_scratches'),
                ('Dented', 'dented'),
                ('Cracked', 'cracked'),
              ]),
              _select('Fingerprint / face unlock', 'biometric', const [
                ('Works', 'yes'),
                ('Does not work', 'no'),
              ]),
              _select(
                'Sound, buttons, Wi-Fi and Bluetooth',
                'functions',
                const [('Work', 'yes'), ('Issues found', 'no')],
              ),
              _select('Cameras', 'cameras', const [
                ('Work', 'yes'),
                ('Issues found', 'no'),
              ]),
              _select('Battery condition', 'battery', const [
                ('Healthy', 'healthy'),
                ('Reduced capacity', 'reduced'),
                ('Weak', 'weak'),
              ]),
              _select('Personal data on the device', 'data_removal', const [
                ('Customer removed it before handover', 'customer_removed'),
                (
                  'Still on device: factory reset at facility',
                  'reset_at_facility',
                ),
              ]),
              TextFormField(
                controller: _batteryHealth,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                maxLength: 3,
                decoration: const InputDecoration(
                  labelText: 'Battery health % (optional)',
                  helperText:
                      'Enter only if the device displays a measured value.',
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) return null;
                  final number = int.tryParse(value.trim());
                  return number == null || number < 0 || number > 100
                      ? 'Enter 0 to 100.'
                      : null;
                },
              ),
              const SizedBox(height: 12),
              const Text(
                'Other issues',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 7),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final issue in const [
                    ('Swollen battery', 'swollen_battery'),
                    ('Liquid damage', 'liquid_damage'),
                    ('Does not power on', 'no_power'),
                    ('Non-genuine parts', 'non_genuine_parts'),
                    ('Rooted / jailbroken', 'rooted'),
                  ])
                    FilterChip(
                      label: Text(issue.$1),
                      selected: _issues.contains(issue.$2),
                      onSelected: (selected) => setState(() {
                        _issuesAnswered = true;
                        if (selected) {
                          _issues.add(issue.$2);
                        } else {
                          _issues.remove(issue.$2);
                        }
                      }),
                    ),
                  ChoiceChip(
                    label: const Text('None'),
                    selected: _issuesAnswered && _issues.isEmpty,
                    onSelected: (_) => setState(() {
                      _issuesAnswered = true;
                      _issues.clear();
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              const Text(
                'Inspection report',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _report,
                minLines: 3,
                maxLines: 6,
                maxLength: 2000,
                decoration: const InputDecoration(
                  labelText: 'Findings and reason for final offer',
                  alignLabelWithHint: true,
                ),
                validator: (value) => (value?.trim().length ?? 0) < 20
                    ? 'Write at least 20 characters.'
                    : null,
              ),
              TextFormField(
                controller: _price,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Final buyback offer (RM)',
                  prefixIcon: Padding(
                    padding: EdgeInsets.only(left: 16, right: 10),
                    child: Text('RM'),
                  ),
                  prefixIconConstraints: BoxConstraints(
                    minWidth: 0,
                    minHeight: 0,
                  ),
                ),
                validator: (value) {
                  final price = double.tryParse(value?.trim() ?? '');
                  return price == null ||
                          !price.isFinite ||
                          price <= 0 ||
                          price > 99999999.99
                      ? 'Enter an amount above RM 0.'
                      : null;
                },
              ),
              const SizedBox(height: 18),
              OutlinedButton.icon(
                onPressed: _busy ? null : _addPhoto,
                icon: const Icon(AppIcons.camera),
                label: Text(
                  _proof == null ? 'Add device photo' : 'Change photo',
                ),
              ),
              if (_proof != null) ...[
                const SizedBox(height: 8),
                Image.memory(_proof!, height: 170, fit: BoxFit.contain),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _submit,
                  icon: const Icon(AppIcons.send),
                  label: Text(_busy ? 'Sending...' : 'Send offer to customer'),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'The customer must accept the inspected price before collection is completed.',
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _select(String title, String key, List<(String, String)> options) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<String>(
          initialValue: _answers[key],
          decoration: InputDecoration(labelText: title),
          isExpanded: true,
          items: [
            for (final option in options)
              DropdownMenuItem(value: option.$2, child: Text(option.$1)),
          ],
          onChanged: (value) => setState(() {
            if (value != null) _answers[key] = value;
          }),
          validator: (value) => value == null ? 'Required' : null,
        ),
      );
}
