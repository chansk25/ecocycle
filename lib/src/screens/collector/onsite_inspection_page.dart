import 'package:ecocycle/src/widgets/app_notice.dart';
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
import '../../models/service_flow_data.dart';

class OnsiteInspectionPage extends StatefulWidget {
  const OnsiteInspectionPage({
    super.key,
    required this.job,
    required this.store,
    required this.chooseProof,
    this.photoAnalyzer,
    this.chooseSupporting,
  });

  final CollectionJob job;
  final OnsiteCollectionStore store;
  final Future<Uint8List?> Function() chooseProof;
  final ScreenPhotoAnalyzer? photoAnalyzer;
  final Future<List<Uint8List>> Function(int limit)? chooseSupporting;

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
  String? _category;
  String? _photoScreen;
  String? get _effectiveScreen {
    final answer = _answers['screen'];
    if (answer == null) return null;
    return _photoScreen ?? _photoResult?.screenForPricing(answer) ?? answer;
  }

  bool get _readyToEstimate =>
      _answers.length == 8 &&
      _issuesAnswered &&
      _photoCheck != null &&
      !_checkingPhoto &&
      !_busy &&
      !_loadingPreview;
  String? _previewError;
  int _previewGeneration = 0, _photoGeneration = 0;
  bool _loadingPreview = false, _checkingPhoto = false;
  Uint8List? _proof;
  final _supporting = <Uint8List>[];
  bool _issuesAnswered = false;
  bool _batteryUnavailable = false;
  bool _busy = false;

  @override
  void dispose() {
    _adjustmentReason.dispose();
    _photoResolution.dispose();
    _report.dispose();
    _price.dispose();
    _batteryHealth.dispose();
    super.dispose();
  }

  Future<void> _addSupporting() async {
    if (_busy || _checkingPhoto || _supporting.length >= 5) return;
    setState(() => _checkingPhoto = true);
    try {
      final limit = 5 - _supporting.length;
      final picker = widget.chooseSupporting;
      final photos = picker != null
          ? await picker(limit)
          : [?await widget.chooseProof()];
      if (!mounted) return;
      if (photos.length > limit) {
        throw CollectionException('Choose up to $limit photos.');
      }
      setState(() => _supporting.addAll(photos));
    } catch (e) {
      if (mounted) {
        AppNotice.show(
          context,
          inspectionErrorMessage(e),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _checkingPhoto = false);
    }
  }

  Future<void> _addPhoto([Uint8List? selected]) async {
    if (_busy || _checkingPhoto) return;
    final generation = ++_photoGeneration;
    setState(() => _checkingPhoto = true);
    try {
      final category = _category ??= await widget.store.inspectionCategory(
        widget.job.pickupTaskId!,
      );
      if (!mounted) return;
      final photo = selected ?? await widget.chooseProof();
      if (!mounted || generation != _photoGeneration) return;
      if (photo == null) return;
      setState(() {
        if (selected != null &&
            _supporting.remove(selected) &&
            _proof != null) {
          _supporting.add(_proof!);
        }
        _proof = photo;
        _photoResult = null;
        _photoScreen = null;
        _clearEstimate();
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
    screenCondition: _effectiveScreen!,
    bodyCondition: _answers['body']!,
    battery: _answers['battery']!,
    biometricOk: _answers['biometric'] == 'yes',
    coreFunctionsOk: _answers['functions'] == 'yes',
    camerasOk: _answers['cameras'] == 'yes',
    issues: _issues.toList()..sort(),
  );

  Map<String, dynamic> get _conditionMap => {
    'unlocked': _answers['unlocked'] == 'yes',
    'screen_condition': _effectiveScreen,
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
      final answer = key == 'screen' ? _effectiveScreen : _answers[key];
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

  void _clearEstimate() {
    _previewGeneration++;
    _preview = null;
    _previewError = null;
    _loadingPreview = false;
    _price.clear();
    _adjustmentReason.clear();
  }

  void _invalidateEstimate() => setState(_clearEstimate);

  Future<void> _estimate({bool revealPrice = true}) async {
    if (!_readyToEstimate) return;
    final generation = ++_previewGeneration;
    setState(() {
      _loadingPreview = true;
      _previewError = null;
    });
    try {
      final preview = await widget.store.previewInspection(
        widget.job.pickupTaskId!,
        _conditionMap,
      );
      if (!mounted || generation != _previewGeneration) return;
      setState(() {
        final keepEditedOffer = _priceAdjusted;
        _preview = preview;
        if (!keepEditedOffer) {
          _price.text = preview.recommendedPrice.toStringAsFixed(2);
        }
      });
    } catch (error) {
      if (mounted && generation == _previewGeneration) {
        setState(() {
          _previewError = inspectionErrorMessage(error);
        });
      }
    } finally {
      if (mounted && generation == _previewGeneration) {
        setState(() => _loadingPreview = false);
        if (revealPrice) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final target = _previewKey.currentContext;
            if (mounted && generation == _previewGeneration && target != null) {
              Scrollable.ensureVisible(target, alignment: .12);
            }
          });
        }
      }
    }
  }

  InspectionPhotoCheck? get _photoCheck =>
      _photoResult == null || _answers['screen'] == null
      ? null
      : InspectionPhotoCheck(
          result: _photoResult!,
          declaredScreen: _answers['screen']!,
          confirmedScreen: _effectiveScreen!,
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
    if (_preview == null || _previewError != null || _loadingPreview) {
      await _validationMessage(
        _previewError ??
            'Tap Estimate buyback price after the device checks and screen photo.',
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
              ? '${formatRm(price)} differs from the on-site recommendation by more than 10% or RM 100. An administrator must approve it before the customer can decide.'
              : 'Offer ${formatRm(price)} to the customer. '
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
          supportingPhotos: List.of(_supporting),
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
      // Keep the same scrollable when the first estimate becomes available.
      onRefresh: () async {
        if (_preview != null) await _estimate(revealPrice: false);
      },
      maxWidth: 560,
      children: [
        Text(
          widget.job.deviceName,
          style: AppType.heading(size: 22, weight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          'Customer estimate: ${widget.job.estimatedPrice == null ? 'RM —' : formatRm(widget.job.estimatedPrice!)}',
          style: TextStyle(color: context.colors.muted),
        ),
        AppraisalEvidenceButton(itemId: widget.job.itemId),
        const SizedBox(height: 14),
        _progressSummary(),
        const SizedBox(height: 18),
        Form(
          key: _formKey,
          child: AbsorbPointer(
            absorbing: _busy,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Device checks',
                  style: AppType.heading(size: 19, weight: FontWeight.w800),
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
                  _checkBlock(
                    card: true,
                    child: BatteryHealthField(
                      controller: _batteryHealth,
                      unavailable: _batteryUnavailable,
                      onUnavailableChanged: (value) {
                        setState(() {
                          _batteryUnavailable = value;
                          _batteryHealth.clear();
                          _answers.remove('battery');
                        });
                        _invalidateEstimate();
                      },
                      onChanged: (band) {
                        if (band == null) {
                          _answers.remove('battery');
                        } else {
                          _answers['battery'] = band;
                        }
                        _invalidateEstimate();
                      },
                      conditionPicker: _batteryChoices(card: false),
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
                          _invalidateEstimate();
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
                        _invalidateEstimate();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                const SizedBox(height: 18),
                AppraisalPhotoGuide(key: _photoKey),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed:
                      _busy || _checkingPhoto || _answers['screen'] == null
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
                if (_proof != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'AI photo · Screen',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  for (final (index, photo) in _supporting.indexed)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Image.memory(
                        photo,
                        width: 54,
                        height: 54,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.image_outlined),
                      ),
                      title: Text('Supporting photo ${index + 1}'),
                      subtitle: TextButton(
                        onPressed: _checkingPhoto || _busy
                            ? null
                            : () => _addPhoto(photo),
                        child: const Text('Use for screen check'),
                      ),
                      trailing: IconButton(
                        tooltip: 'Remove photo',
                        onPressed: _checkingPhoto || _busy
                            ? null
                            : () => setState(() => _supporting.remove(photo)),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed:
                        _supporting.length >= 5 || _busy || _checkingPhoto
                        ? null
                        : _addSupporting,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: Text(
                      'Add supporting photos · ${1 + _supporting.length}/6',
                    ),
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
                  ..._screenBasis(),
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
                        labelText: 'Screen note (required)',
                        helperText:
                            'The photo check did not confirm your screen answer. Describe what you saw in person. This note appears in the inspection review.',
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
                    onPressed:
                        _readyToEstimate &&
                            _preview == null &&
                            _previewError == null
                        ? _estimate
                        : null,
                    icon: const Icon(Icons.calculate_outlined),
                    label: const Text('Estimate buyback price'),
                  ),
                ),
                const SizedBox(height: 10),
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
                  enabled: _preview != null,
                  onChanged: (_) => setState(() {}),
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
                    onPressed: _loadingPreview || _previewError != null
                        ? null
                        : () => setState(() {
                            _adjustmentReason.clear();
                            _price.text = _preview!.recommendedPrice
                                .toStringAsFixed(2);
                          }),
                    child: const Text('Use suggested price'),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed:
                        _busy ||
                            _checkingPhoto ||
                            _loadingPreview ||
                            _preview == null ||
                            _previewError != null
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
                  _preview == null
                      ? 'Complete the device checks, add a screen photo and estimate the price to send an offer.'
                      : 'The customer must accept the inspected price before collection is completed.',
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  List<Widget> _screenBasis() {
    final answer = _answers['screen'];
    final prediction = _photoResult?.prediction;
    if (answer == null || answer == 'not_working') return const [];
    if (prediction == 'scratches') {
      return [
        if (_photoResult!.screenForPricing(answer) != answer)
          Wrap(
            spacing: 8,
            children: [
              for (final grade in [
                answer,
                _photoResult!.screenForPricing(answer),
              ])
                ChoiceChip(
                  label: Text(
                    '${grade == answer ? 'Questionnaire' : 'Photo'} · ${inspectionConditionName(grade)}',
                  ),
                  selected: _effectiveScreen == grade,
                  onSelected: (_) => setState(() {
                    _photoScreen = grade;
                    _photoResolution.clear();
                    _clearEstimate();
                  }),
                ),
            ],
          ),
        const SizedBox(height: 12),
        Text(
          'Grade used for pricing: ${inspectionConditionName(_effectiveScreen!)}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ];
    }
    final choices = switch (prediction) {
      'cracked' when answer != 'cracked' => ['cracked'],
      // Absence of visible cracks cannot distinguish scratches from flawless glass.
      'no_obvious_crack' when answer == 'cracked' => [
        'flawless',
        'minor_scratches',
        'heavy_scratches',
      ],
      _ => <String>[],
    };
    if (choices.isEmpty) return const [];
    return [
      const SizedBox(height: 14),
      Text(
        'Screen condition for pricing',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      const SizedBox(height: 6),
      const Text(
        'Keep your questionnaire answer or confirm a photo-based change after checking the glass in person.',
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final choice in <String?>[null, ...choices])
            ChoiceChip(
              label: Text(
                choice == null
                    ? 'Questionnaire · ${inspectionConditionName(answer)}'
                    : 'Photo · ${inspectionConditionName(choice)}',
              ),
              selected: _photoScreen == choice,
              onSelected: (_) {
                if (_photoScreen == choice) return;
                setState(() {
                  _photoScreen = choice;
                  _photoResolution.clear();
                  _clearEstimate();
                });
              },
            ),
        ],
      ),
    ];
  }

  Widget _batteryChoices({bool card = true}) =>
      _select('Battery condition', 'battery', const [
        ('Healthy', 'healthy'),
        ('Reduced capacity', 'reduced'),
        ('Weak', 'weak'),
      ], card: card);

  /// The checks every inspection must record before it can be priced.
  static const _requiredChecks = [
    'unlocked',
    'screen',
    'body',
    'biometric',
    'functions',
    'cameras',
    'battery',
    'data_removal',
  ];

  /// How far through the checks the collector is. Reads existing answers.
  Widget _progressSummary() {
    final done = _requiredChecks.where(_answers.containsKey).length;
    final total = _requiredChecks.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$done of $total checks recorded',
          style: AppType.label(context, size: 13),
        ),
        const SizedBox(height: 7),
        TweenAnimationBuilder<double>(
          tween: Tween(end: done / total),
          duration: AppMotion.of(context, AppMotion.medium),
          curve: AppMotion.curve,
          builder: (context, value, _) => LinearProgressIndicator(
            value: value,
            minHeight: 6,
            borderRadius: BorderRadius.circular(AppRadii.pill),
          ),
        ),
      ],
    );
  }

  /// One question on its own pane, or flat when it sits inside another.
  Widget _checkBlock({required bool card, required Widget child}) => card
      ? Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SurfaceCard(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: child,
          ),
        )
      : Padding(padding: const EdgeInsets.only(bottom: 20), child: child);

  Widget _select(
    String title,
    String key,
    List<(String, String)> options, {
    String? helper,
    bool card = true,
  }) => _checkBlock(
    card: card,
    child: FormField<String>(
      key: ValueKey('inspection-field-$key'),
      autovalidateMode: AutovalidateMode.onUserInteraction,
      initialValue: _answers[key],
      validator: (value) =>
          value == null ? 'Select ${title.toLowerCase()}.' : null,
      builder: (field) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The question is a label; the chips under it are the answers.
          Text(title, style: AppType.label(context, size: 13.5)),
          if (helper != null)
            Text(helper, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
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
                      _photoScreen = null;
                    }
                    _answers[key] = value;
                    _invalidateEstimate();
                  },
                ),
            ],
          ),
          if (field.errorText case final message?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(message, style: TextStyle(color: context.colors.red)),
            ),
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
              onPressed: _readyToEstimate ? _estimate : null,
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
    return SurfaceCard(
      child: Text(
        _readyToEstimate
            ? 'Checks complete. Tap Estimate buyback price to see the suggested price.'
            : 'Complete the device checks and add a screen photo, then tap Estimate buyback price.',
      ),
    );
  }
}
