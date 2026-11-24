import 'package:ecocycle/src/widgets/app_notice.dart';
import 'dart:async';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../../models/appraisal_data.dart';
import '../../models/home_collection_data.dart';
import '../../models/onsite_collection_data.dart';
import '../../models/inspection_pricing_data.dart';
import '../../models/screen_photo_check.dart';
import '../../services/home_collection_store.dart';
import '../../services/onsite_collection_store.dart';
import '../../services/screen_photo_analyzer.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/appraisal_evidence_button.dart';
import '../../widgets/appraisal_photo_guidance.dart';
import '../../widgets/battery_health_field.dart';
import '../../widgets/inspection_pricing_summary.dart';

class OnsiteInspectionPage extends StatefulWidget {
  const OnsiteInspectionPage({
    super.key,
    required this.job,
    required this.store,
    required this.chooseProof,
    this.photoAnalyzer,
  });

  final CollectionJob job;
  final OnsiteCollectionStore store;
  final Future<Uint8List?> Function() chooseProof;
  final ScreenPhotoAnalyzer? photoAnalyzer;

  @override
  State<OnsiteInspectionPage> createState() => _OnsiteInspectionPageState();
}

class _OnsiteInspectionPageState extends State<OnsiteInspectionPage> {
  final _formKey = GlobalKey<FormState>();
  final _issuesKey = GlobalKey();
  final _previewKey = GlobalKey();
  final _photoKey = GlobalKey();
  final _answers = <String, String>{};
  final _issues = <String>{};
  final _report = TextEditingController();
  final _price = TextEditingController();
  final _batteryHealth = TextEditingController();
  final _adjustmentReason = TextEditingController();
  final _photoResolution = TextEditingController();
  late final ScreenPhotoAnalyzer _analyzer =
      widget.photoAnalyzer ?? createScreenPhotoAnalyzer();
  InspectionPricePreview? _preview;
  ScreenPhotoResult? _photoResult;
  String? _photoDeclaredScreen;
  String? _previewError;
  Timer? _previewTimer;
  int _previewGeneration = 0, _photoGeneration = 0;
  bool _loadingPreview = false, _checkingPhoto = false, _manualPrice = false;
  Uint8List? _proof;
  bool _issuesAnswered = false;
  bool _batteryUnavailable = false;
  bool _busy = false;

  @override
  void dispose() {
    _previewTimer?.cancel();
    _adjustmentReason.dispose();
    _photoResolution.dispose();
    _report.dispose();
    _price.dispose();
    _batteryHealth.dispose();
    super.dispose();
  }

  Future<void> _addPhoto() async {
    final category = _preview?.category;
    if (category == null || _busy) return;
    final generation = ++_photoGeneration;
    setState(() => _checkingPhoto = true);
    try {
      final photo = await widget.chooseProof();
      if (!mounted || generation != _photoGeneration) return;
      if (photo == null) return;
      setState(() {
        _proof = photo;
        _photoResult = null;
        _photoDeclaredScreen = _answers['screen'];
        _photoResolution.clear();
      });
      ScreenPhotoResult result;
      try {
        result = await _analyzer.analyze(photo, category: category);
      } catch (_) {
        result = ScreenPhotoResult(
          prediction: 'inconclusive',
          modelVersion: 'unavailable',
          imageSha256: sha256.convert(photo).toString(),
          reason:
              'Photo analysis could not finish. Record your physical inspection.',
        );
      }
      if (!mounted || generation != _photoGeneration) return;
      if (result.imageSha256 != sha256.convert(photo).toString()) {
        throw const CollectionException(
          'The photo changed during analysis. Select it again.',
        );
      }
      setState(() => _photoResult = result);
    } catch (error) {
      if (mounted) {
        AppNotice.show(
          context,
          inspectionErrorMessage(error),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted && generation == _photoGeneration) {
        setState(() => _checkingPhoto = false);
      }
    }
  }

  AppraisalAnswers get _condition => AppraisalAnswers(
    unlocked: _answers['unlocked'] == 'yes',
    screenCondition: _answers['screen']!,
    bodyCondition: _answers['body']!,
    battery: _answers['battery']!,
    biometricOk: _answers['biometric'] == 'yes',
    coreFunctionsOk: _answers['functions'] == 'yes',
    camerasOk: _answers['cameras'] == 'yes',
    issues: _issues.toList()..sort(),
  );

  Map<String, dynamic> get _conditionMap => {
    'unlocked': _answers['unlocked'] == 'yes',
    'screen_condition': _answers['screen'],
    'body_condition': _answers['body'],
    'battery': _answers['battery'],
    'biometric_ok': _answers['biometric'] == 'yes',
    'core_functions_ok': _answers['functions'] == 'yes',
    'cameras_ok': _answers['cameras'] == 'yes',
    'issues': _issues.toList()..sort(),
    'data_removal': _answers['data_removal'],
  };

  String get _findings {
    final lines = <String>[];
    for (final (key, label) in const [
      ('unlocked', 'Account lock'),
      ('screen', 'Screen'),
      ('body', 'Body'),
      ('biometric', 'Fingerprint / face unlock'),
      ('functions', 'Core functions'),
      ('cameras', 'Cameras'),
      ('battery', 'Battery'),
      ('data_removal', 'Personal data'),
    ]) {
      final answer = _answers[key];
      if (answer == null) continue;
      final description = switch ((key, answer)) {
        ('unlocked', 'yes') => 'Unlocked',
        ('unlocked', 'no') => 'Locked',
        (_, 'yes') => 'Working',
        (_, 'no') => 'Issue found',
        ('data_removal', 'customer_removed') => 'Removed before handover',
        ('data_removal', 'reset_at_facility') => 'Reset requested at EcoCycle',
        _ => inspectionConditionName(answer),
      };
      final reading = key == 'battery' && _batteryHealth.text.isNotEmpty
          ? ' (${_batteryHealth.text}%)'
          : '';
      lines.add('$label: $description$reading');
    }
    if (_issuesAnswered) {
      final issues = _issues.toList()..sort();
      lines.add('Other issues: ${inspectionConditionName(issues)}');
    }
    return lines.join('\n');
  }

  String _fullReport(String notes) => [
    _findings,
    if (notes.trim().isNotEmpty) 'Collector notes: ${notes.trim()}',
  ].join('\n\n');

  void _schedulePreview() {
    _previewTimer?.cancel();
    final generation = ++_previewGeneration;
    setState(() {
      _preview = null;
      _previewError = null;
      _loadingPreview = false;
    });
    if (_answers.length != 8 || !_issuesAnswered) return;
    setState(() => _loadingPreview = true);
    _previewTimer = Timer(
      const Duration(milliseconds: 350),
      () => _fetchPreview(generation),
    );
  }

  Future<void> _fetchPreview(int generation) async {
    try {
      final preview = await widget.store.previewInspection(
        widget.job.pickupTaskId!,
        _conditionMap,
      );
      if (!mounted || generation != _previewGeneration) return;
      setState(() {
        _preview = preview;
        if (!_manualPrice) {
          _price.text = preview.recommendedPrice.toStringAsFixed(2);
        }
      });
    } catch (error) {
      if (mounted && generation == _previewGeneration) {
        setState(() => _previewError = inspectionErrorMessage(error));
      }
    } finally {
      if (mounted && generation == _previewGeneration) {
        setState(() => _loadingPreview = false);
      }
    }
  }

  InspectionPhotoCheck? get _photoCheck =>
      _photoResult == null || _answers['screen'] == null
      ? null
      : InspectionPhotoCheck(
          result: _photoResult!,
          declaredScreen: _photoDeclaredScreen ?? _answers['screen']!,
          confirmedScreen: _answers['screen']!,
          resolutionNote: _photoResolution.text,
        );

  bool get _priceAdjusted {
    final price = double.tryParse(_price.text.trim());
    return _preview != null &&
        price != null &&
        (price - _preview!.recommendedPrice).abs() > .001;
  }

  bool get _requiresApproval {
    final price = double.tryParse(_price.text.trim());
    final recommended = _preview?.recommendedPrice;
    if (price == null || recommended == null) return false;
    final difference = ((price * 100).round() - (recommended * 100).round())
        .abs();
    return difference > 10000 || difference * 10 > (recommended * 100).round();
  }

  Future<void> _validationMessage(
    String text,
    BuildContext? fieldContext,
  ) async {
    await AppNotice.show(context, text, kind: NoticeKind.error);
    if (!mounted || fieldContext == null || !fieldContext.mounted) return;
    await Scrollable.ensureVisible(
      fieldContext,
      alignment: .15,
      duration: const Duration(milliseconds: 300),
    );
  }

  Future<void> _submit() async {
    if (_busy || _checkingPhoto || _loadingPreview) return;
    final invalid = _formKey.currentState!.validateGranularly();
    // Missing condition answers come before the preview/price that depends on them.
    if (_answers.length != 8) {
      if (invalid.isNotEmpty) {
        await _validationMessage(
          invalid.first.errorText!,
          invalid.first.context,
        );
      }
      return;
    }
    if (!_issuesAnswered) {
      await _validationMessage(
        'Select any other issues, or choose None.',
        _issuesKey.currentContext,
      );
      return;
    }
    if (_preview == null) {
      await _validationMessage(
        _previewError ?? 'Refresh the suggested price before submitting.',
        _previewKey.currentContext,
      );
      return;
    }
    if (invalid.isNotEmpty) {
      await _validationMessage(
        invalid.first.errorText ?? 'Check this field.',
        invalid.first.context,
      );
      return;
    }
    if (_proof == null || _photoCheck == null) {
      await _validationMessage(
        'Add a clear on-site screen photo and complete its check.',
        _photoKey.currentContext,
      );
      return;
    }
    final price = double.parse(_price.text.trim());
    final previewToken = _preview!.previewToken;
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (dialogContext) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Review'),
        ),
        title: Text(
          _requiresApproval
              ? 'Submit for price approval?'
              : 'Send inspected offer?',
        ),
        content: Text(
          _requiresApproval
              ? 'RM ${price.toStringAsFixed(2)} differs from the on-site recommendation by more than 10% or RM 100. An administrator must approve it before the customer can decide.'
              : 'Offer RM ${price.toStringAsFixed(2)} to the customer. '
                    'The booking stays open until the customer accepts or declines. '
                    'Do not take the device before acceptance.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              _requiresApproval ? 'Submit for approval' : 'Send offer',
            ),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        _preview?.previewToken != previewToken) {
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.store.submitInspection(
        OnsiteInspectionSubmission(
          taskId: widget.job.pickupTaskId!,
          answers: _condition,
          batteryHealthPct: _batteryHealth.text.trim().isEmpty
              ? null
              : int.parse(_batteryHealth.text.trim()),
          report: _fullReport(_report.text),
          proposedPrice: price,
          proofJpeg: _proof!,
          dataRemoval: _answers['data_removal']!,
          previewToken: previewToken,
          priceAdjustmentReason: _priceAdjusted
              ? _adjustmentReason.text.trim()
              : null,
          imageCheck: _photoCheck,
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        AppNotice.show(
          context,
          inspectionErrorMessage(error),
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
      onRefresh: () async {
        if (!_busy &&
            !_loadingPreview &&
            _answers.length == 8 &&
            _issuesAnswered) {
          await _fetchPreview(++_previewGeneration);
        }
      },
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
          child: AbsorbPointer(
            absorbing: _busy,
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
                  'Core functions',
                  'functions',
                  const [('Work', 'yes'), ('Issues found', 'no')],
                  helper: 'Check sound, buttons, Wi-Fi and Bluetooth.',
                ),
                _select('Cameras', 'cameras', const [
                  ('Work', 'yes'),
                  ('Issues found', 'no'),
                ]),
                if (usesBatteryHealth(widget.job.deviceName))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: BatteryHealthField(
                      controller: _batteryHealth,
                      unavailable: _batteryUnavailable,
                      onUnavailableChanged: (value) {
                        setState(() {
                          _batteryUnavailable = value;
                          _batteryHealth.clear();
                          _answers.remove('battery');
                        });
                        _schedulePreview();
                      },
                      onChanged: (band) {
                        if (band == null) {
                          _answers.remove('battery');
                        } else {
                          _answers['battery'] = band;
                        }
                        _schedulePreview();
                      },
                      conditionPicker: _batteryChoices(),
                    ),
                  )
                else
                  _batteryChoices(),
                _select('Personal data on the device', 'data_removal', const [
                  ('Removed before handover', 'customer_removed'),
                  ('Reset at EcoCycle facility', 'reset_at_facility'),
                ]),
                const SizedBox(height: 16),
                Text(
                  'Other issues',
                  key: _issuesKey,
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
                        onSelected: (selected) {
                          setState(() {
                            _issuesAnswered = true;
                            if (selected) {
                              _issues.add(issue.$2);
                            } else {
                              _issues.remove(issue.$2);
                            }
                          });
                          _schedulePreview();
                        },
                      ),
                    ChoiceChip(
                      label: const Text('None'),
                      selected: _issuesAnswered && _issues.isEmpty,
                      onSelected: (_) {
                        setState(() {
                          _issuesAnswered = true;
                          _issues.clear();
                        });
                        _schedulePreview();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                KeyedSubtree(key: _previewKey, child: _pricePreview()),
                const SizedBox(height: 20),
                const Text(
                  'Inspection report',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 10),
                SurfaceCard(
                  child: SizedBox(
                    width: double.infinity,
                    child: Text(
                      _findings.isEmpty
                          ? 'Your device checks will appear here.'
                          : _findings,
                      style: const TextStyle(height: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const Key('inspection-report'),
                  controller: _report,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  minLines: 2,
                  maxLines: 6,
                  maxLength: 1500,
                  decoration: const InputDecoration(
                    labelText: 'Additional findings (optional)',
                    helperText: 'Add anything the checks above do not cover.',
                    alignLabelWithHint: true,
                  ),
                  validator: (value) => _fullReport(value ?? '').length > 2000
                      ? 'Shorten the notes so the full report fits 2000 characters.'
                      : null,
                ),
                const SizedBox(height: 20),
                TextFormField(
                  key: const Key('inspection-price'),
                  controller: _price,
                  onChanged: (_) => setState(() => _manualPrice = true),
                  autovalidateMode: AutovalidateMode.onUserInteraction,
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
                            price > 99999999.99 ||
                            !RegExp(
                              r'^\d+(\.\d{1,2})?$',
                            ).hasMatch(value?.trim() ?? '')
                        ? 'Enter an amount above RM 0, with up to 2 decimals.'
                        : null;
                  },
                ),
                if (_requiresApproval) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'This adjustment needs administrator approval before the customer can accept. Normal changes must stay within both 10% and RM 100 of the on-site suggestion.',
                  ),
                ],
                if (_priceAdjusted) ...[
                  const SizedBox(height: 20),
                  TextFormField(
                    key: const Key('inspection-adjustment-reason'),
                    controller: _adjustmentReason,
                    minLines: 2,
                    maxLines: 4,
                    maxLength: 1000,
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    decoration: const InputDecoration(
                      labelText: 'Reason for price adjustment',
                      helperText:
                          'Explain the difference from the suggested price. The customer will see this.',
                    ),
                    validator: (v) =>
                        _priceAdjusted && (v?.trim().length ?? 0) < 10
                        ? 'Price adjustment: explain in at least 10 characters.'
                        : null,
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _manualPrice = false;
                      _price.text = _preview!.recommendedPrice.toStringAsFixed(
                        2,
                      );
                    }),
                    child: const Text('Use suggested price'),
                  ),
                ],
                const SizedBox(height: 18),
                AppraisalPhotoGuide(key: _photoKey),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _busy || _checkingPhoto || _preview == null
                      ? null
                      : _addPhoto,
                  icon: const Icon(AppIcons.camera),
                  label: Text(
                    _checkingPhoto
                        ? 'Checking photo…'
                        : _proof == null
                        ? 'Add screen photo'
                        : 'Change screen photo',
                  ),
                ),
                if (_proof != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    height: 190,
                    decoration: BoxDecoration(
                      color: context.colors.panel,
                      borderRadius: BorderRadius.circular(AppRadii.lg),
                      border: Border.all(color: context.colors.line),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Image.memory(_proof!, fit: BoxFit.contain),
                  ),
                ],
                if (_photoCheck case final check?) ...[
                  const SizedBox(height: 16),
                  InspectionPhotoSummary(
                    check: {
                      ...check.toJson(),
                      'consistency_status': check.consistency,
                    },
                  ),
                  if (check.needsExplanation) ...[
                    const SizedBox(height: 20),
                    TextFormField(
                      key: const Key('inspection-photo-resolution'),
                      controller: _photoResolution,
                      minLines: 2,
                      maxLines: 4,
                      maxLength: 1000,
                      autovalidateMode: AutovalidateMode.onUserInteraction,
                      decoration: const InputDecoration(
                        labelText: 'Physical screen verification',
                        helperText:
                            'Check the screen in person and explain what you found. Retake an unclear photo if possible.',
                      ),
                      validator: (v) => (v?.trim().length ?? 0) < 10
                          ? 'Physical screen check: explain in at least 10 characters.'
                          : null,
                    ),
                  ],
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _busy || _checkingPhoto || _loadingPreview
                        ? null
                        : _submit,
                    icon: _busy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(AppIcons.send),
                    label: Text(
                      _busy
                          ? 'Sending...'
                          : _requiresApproval
                          ? 'Submit for admin approval'
                          : 'Send offer to customer',
                    ),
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
        ),
      ],
    ),
  );

  Widget _batteryChoices() => _select('Battery condition', 'battery', const [
    ('Healthy', 'healthy'),
    ('Reduced capacity', 'reduced'),
    ('Weak', 'weak'),
  ]);

  Widget _select(
    String title,
    String key,
    List<(String, String)> options, {
    String? helper,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: FormField<String>(
      key: ValueKey('inspection-field-$key'),
      autovalidateMode: AutovalidateMode.onUserInteraction,
      initialValue: _answers[key],
      validator: (value) =>
          value == null ? 'Select ${title.toLowerCase()}.' : null,
      builder: (field) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          if (helper != null)
            Text(helper, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final (label, value) in options)
                ChoiceChip(
                  label: Text(label),
                  selected: _answers[key] == value,
                  onSelected: (_) {
                    field.didChange(value);
                    if (key == 'screen' && _answers[key] != value) {
                      _photoResolution.clear();
                    }
                    _answers[key] = value;
                    _schedulePreview();
                  },
                ),
            ],
          ),
          if (field.errorText case final message?)
            Text(message, style: TextStyle(color: context.colors.red)),
        ],
      ),
    ),
  );

  Widget _pricePreview() {
    if (_loadingPreview) {
      return const SurfaceCard(
        child: Row(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 12),
            Expanded(child: Text('Calculating suggested price…')),
          ],
        ),
      );
    }
    if (_previewError != null) {
      return SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_previewError!, style: TextStyle(color: context.colors.red)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _schedulePreview,
              icon: const Icon(AppIcons.refresh),
              label: const Text('Retry suggested price'),
            ),
          ],
        ),
      );
    }
    if (_preview case final preview?) {
      return InspectionPricingSummary(
        price: preview.recommendedPrice,
        snapshot: preview.snapshot,
        breakdown: preview.breakdown,
        originalAnswers: preview.originalAnswers,
        batteryHealthPct: int.tryParse(_batteryHealth.text),
        answers: _conditionMap,
      );
    }
    return const SurfaceCard(
      child: Text(
        'Complete all condition checks to calculate the suggested buyback price.',
      ),
    );
  }
}
