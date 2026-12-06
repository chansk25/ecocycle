import '../../widgets/history_preview.dart';
import '../../widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/appraisal_data.dart';
import '../../models/screen_photo_check.dart';
import '../../services/appraisal_store.dart';
import '../../services/screen_photo_analyzer.dart';
import '../../widgets/appraisal_photo_guidance.dart';
import '../../widgets/battery_health_field.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/moments.dart';
import '../../widgets/motion.dart';
import '../../models/service_flow_data.dart';

class AppraisalPage extends StatefulWidget {
  const AppraisalPage({
    super.key,
    this.active = true,
    this.store,
    this.onContinue,
    this.photoAnalyzer,
    this.choosePhoto,
  });

  final bool active;
  final AppraisalStore? store;
  final ValueChanged<AppraisalRecord>? onContinue;
  final ScreenPhotoAnalyzer? photoAnalyzer;
  final Future<Uint8List?> Function()? choosePhoto;

  @override
  State<AppraisalPage> createState() => _AppraisalPageState();
}

class _AppraisalPageState extends State<AppraisalPage> {
  final _batteryHealth = TextEditingController();
  bool _batteryUnavailable = false;
  int? _draftReference;
  final _modelSearch = TextEditingController();
  final Map<String, String> _answers = {};
  final Set<String> _issues = {};
  AppraisalStore? _store;
  Timer? _searchDebounce;
  int _modelVersion = 0;
  int _step = 0;
  String _category = 'Smartphone';
  String? _brand;
  String? _model;
  List<String> _brands = [];
  List<String> _models = [];
  List<AppraisalCatalogItem> _variants = [];
  AppraisalCatalogItem? _device;
  static const _historyPageSize = 20;
  List<AppraisalRecord> _history = [];
  bool _hasOlderEstimates = false;
  String? _historyError;
  AppraisalRecord? _result;
  AppraisalSubmission? _pendingSubmission;
  Uint8List? _photo;
  ScreenPhotoResult? _photoResult;
  String? _originalScreenAnswer;
  int _photoRevision = 0;
  int _photoPickRevision = 0;
  int _draftRevision = 0;
  bool _analyzingPhoto = false;
  bool _frontPhotoConfirmed = false;
  bool _confirmingPhoto = false;
  String? _catalogMessage;
  String? _message;
  bool _loadingBrands = false;
  bool _loadingModels = false;
  bool _loadingVariants = false;
  bool _submitting = false;
  bool _photoBusy = false;
  bool _issuesAnswered = false;
  bool _loaded = false;
  bool _refreshingHistory = false;

  AppraisalStore get store => _store ??=
      widget.store ?? SupabaseAppraisalStore(Supabase.instance.client);

  @override
  void initState() {
    super.initState();
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(covariant AppraisalPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      _store = null;
      _loaded = false;
      _refreshingHistory = _hasOlderEstimates = false;
      _history = [];
      _historyError = null;
    }
    if (widget.active && (!_loaded || !oldWidget.active)) _load();
  }

  @override
  void dispose() {
    _photoRevision++;
    _searchDebounce?.cancel();
    _modelSearch.dispose();
    _batteryHealth.dispose();
    super.dispose();
  }

  Future<void> _pullToRefresh() async {
    if (_submitting) return;
    if (_step == 2) return _refreshQuote();
    if (_step != 0) return;
    await Future.wait([
      _loadBrands(),
      if (_brand != null) _loadModels(),
      _refreshHistory(),
    ]);
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    await _loadBrands();
    await _refreshHistory(quiet: true);
  }

  Future<void> _refreshHistory({bool more = false, bool quiet = false}) async {
    if (!mounted || _refreshingHistory) return;
    final source = store;
    setState(() => _refreshingHistory = true);
    try {
      final offset = more ? _history.length : 0;
      final records = await source.recent(
        limit: _historyPageSize + 1,
        offset: offset,
      );
      if (!mounted || source != _store) return;
      setState(() {
        _historyError = null;
        final seen = more
            ? _history.map((r) => r.appraisalId).toSet()
            : <String>{};
        _history = [
          if (more) ..._history,
          ...records
              .take(_historyPageSize)
              .where((r) => seen.add(r.appraisalId)),
        ];
        _hasOlderEstimates = records.length > _historyPageSize;
      });
    } catch (error) {
      if (mounted && source == _store && _history.isEmpty) {
        setState(() => _historyError = appraisalErrorMessage(error));
      } else if (mounted && !quiet && source == _store) {
        AppNotice.show(
          context,
          appraisalErrorMessage(error),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted && source == _store) {
        setState(() => _refreshingHistory = false);
      }
    }
  }

  Future<void> _refreshQuote() async {
    final id = _result?.appraisalId;
    // Only a saved estimate has a record to reload. Keep the draft and its photo.
    if (_pendingSubmission != null ||
        id == null ||
        id.isEmpty ||
        _refreshingHistory) {
      return;
    }
    final source = store;
    setState(() => _refreshingHistory = true);
    try {
      final updated = await source.savedAppraisal(id);
      if (!mounted || source != _store || _result?.appraisalId != id) return;
      setState(() {
        _result = updated;
        _history = [
          for (final r in _history) r.appraisalId == id ? updated : r,
        ];
      });
    } catch (error) {
      if (mounted && source == _store) {
        AppNotice.show(
          context,
          appraisalErrorMessage(error),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted && source == _store) {
        setState(() => _refreshingHistory = false);
      }
    }
  }

  Future<void> _loadBrands() async {
    final category = _category;
    setState(() {
      _loadingBrands = true;
      _catalogMessage = null;
    });
    try {
      final brands = await store.brands(category);
      if (!mounted || category != _category) return;
      setState(() {
        _brands = brands;
        if (brands.isEmpty) {
          _catalogMessage =
              'No devices are available yet. Load the appraisal catalog in Supabase, then retry.';
        }
      });
    } catch (error) {
      if (mounted && category == _category) {
        setState(() => _catalogMessage = appraisalErrorMessage(error));
      }
    } finally {
      if (mounted && category == _category) {
        setState(() => _loadingBrands = false);
      }
    }
  }

  void _chooseCategory(String category) {
    if (category == _category || _submitting) return;
    _modelVersion++;
    _searchDebounce?.cancel();
    _modelSearch.clear();
    setState(() {
      _category = category;
      _resetCondition();
      _brand = null;
      _model = null;
      _device = null;
      _result = null;
      _pendingSubmission = null;
      _brands = [];
      _models = [];
      _variants = [];
      _catalogMessage = null;
    });
    _loadBrands();
  }

  Future<void> _openBrandPicker() async {
    if (_brands.isEmpty) return;
    String query = '';
    final selected = await showEcoSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, updateSheet) {
          final matches = _brands
              .where(
                (brand) =>
                    brand.toLowerCase().contains(query.trim().toLowerCase()),
              )
              .toList();
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * 0.68,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const EcoSheetHeader('Select brand'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: TextField(
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: 'Search brands',
                        prefixIcon: Icon(AppIcons.search),
                      ),
                      onChanged: (value) => updateSheet(() => query = value),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (context, index) => ListTile(
                        title: Text(matches[index]),
                        trailing: matches[index] == _brand
                            ? Icon(AppIcons.check, color: context.colors.green)
                            : null,
                        onTap: () =>
                            Navigator.pop(sheetContext, matches[index]),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted || selected == null || selected == _brand) return;
    _modelVersion++;
    _searchDebounce?.cancel();
    _modelSearch.clear();
    setState(() {
      _brand = selected;
      _resetCondition();
      _model = null;
      _device = null;
      _result = null;
      _pendingSubmission = null;
      _models = [];
      _variants = [];
      _message = null;
    });
    _loadModels();
  }

  void _queueModels(String _) {
    _modelVersion++;
    _searchDebounce?.cancel();
    setState(() {
      _models = [];
      _loadingModels = true;
      _message = null;
    });
    _searchDebounce = Timer(const Duration(milliseconds: 280), _loadModels);
  }

  Future<void> _loadModels() async {
    final brand = _brand;
    if (brand == null) return;
    final version = ++_modelVersion;
    final category = _category;
    final query = _modelSearch.text;
    setState(() {
      _loadingModels = true;
      _message = null;
    });
    try {
      final models = await store.models(
        category: category,
        brand: brand,
        query: query,
      );
      if (!mounted || version != _modelVersion) return;
      setState(() => _models = models);
    } catch (error) {
      if (mounted && version == _modelVersion) {
        setState(() => _message = appraisalErrorMessage(error));
      }
    } finally {
      if (mounted && version == _modelVersion) {
        setState(() => _loadingModels = false);
      }
    }
  }

  Future<void> _chooseModel(String model) async {
    final brand = _brand;
    if (brand == null) return;
    _modelVersion++;
    _searchDebounce?.cancel();
    setState(() {
      _model = model;
      _device = null;
      _result = null;
      _pendingSubmission = null;
      _variants = [];
      _loadingVariants = true;
      _message = null;
    });
    try {
      final variants = await store.variants(
        category: _category,
        brand: brand,
        model: model,
      );
      if (!mounted || brand != _brand || model != _model) return;
      setState(() {
        _variants = [...variants]..sort(AppraisalCatalogItem.byCapacity);
        if (variants.isEmpty) {
          _message = 'No storage variants are available for this model.';
        }
      });
    } catch (error) {
      if (mounted && brand == _brand && model == _model) {
        setState(() => _message = appraisalErrorMessage(error));
      }
    } finally {
      if (mounted && brand == _brand && model == _model) {
        setState(() => _loadingVariants = false);
      }
    }
  }

  void _changeModel() {
    setState(() {
      _model = null;
      _device = null;
      _variants = [];
      _result = null;
      _pendingSubmission = null;
      _modelSearch.clear();
    });
    _loadModels();
  }

  Future<void> _pickPhoto() async {
    if (_photoBusy || _submitting) return;
    final request = ++_photoPickRevision;
    final draft = _draftRevision;
    bool isCurrentPick() =>
        mounted &&
        _step == 1 &&
        request == _photoPickRevision &&
        draft == _draftRevision;
    if (widget.choosePhoto case final choose?) {
      setState(() => _photoBusy = true);
      try {
        final bytes = await choose();
        if (bytes != null && isCurrentPick()) _acceptPhoto(bytes);
      } catch (error) {
        if (isCurrentPick()) {
          setState(() => _message = appraisalErrorMessage(error));
        }
      } finally {
        if (mounted) setState(() => _photoBusy = false);
      }
      return;
    }
    final source = await showEcoSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const EcoSheetHeader('Device photo'),
              ListTile(
                leading: const Icon(AppIcons.images),
                title: const Text('Choose from gallery'),
                onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
              ),
              ListTile(
                leading: const Icon(AppIcons.camera),
                title: const Text('Take photo'),
                onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
              ),
            ],
          ),
        ),
      ),
    );
    if (source == null || !isCurrentPick()) return;
    setState(() => _photoBusy = true);
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        // Native resizing also converts HEIC on supported Android devices.
        // Keep the bounded decode, but leave picker quality at its maximum;
        // the preparer below controls the final JPEG quality.
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (picked == null) return;
      if (await picked.length() > 12 * 1024 * 1024) {
        throw const AppraisalException('Choose a photo smaller than 12 MB.');
      }
      final original = await picked.readAsBytes();
      if (original.lengthInBytes > 12 * 1024 * 1024) {
        throw const AppraisalException('Choose a photo smaller than 12 MB.');
      }
      final jpeg = await compute(prepareAppraisalScreenPhoto, original);
      if (jpeg.lengthInBytes > 4194304) {
        throw const AppraisalException('Choose a smaller device photo.');
      }
      if (isCurrentPick()) _acceptPhoto(jpeg);
    } catch (error) {
      if (isCurrentPick()) {
        setState(
          () => _message = error is PlatformException
              ? 'Photo access is unavailable. Check device permissions.'
              : appraisalErrorMessage(error),
        );
      }
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  void _resetCondition() {
    _clearPhoto();
    _answers.clear();
    _issues.clear();
    _issuesAnswered = false;
    _batteryHealth.clear();
    _batteryUnavailable = false;
    _draftReference = null;
    _result = null;
    _pendingSubmission = null;
    _message = null;
  }

  void _clearPhoto() {
    _photoPickRevision++;
    _draftRevision++;
    _photoRevision++;
    _photo = null;
    _photoResult = null;
    _originalScreenAnswer = null;
    _frontPhotoConfirmed = false;
    _analyzingPhoto = false;
  }

  void _acceptPhoto(Uint8List jpeg) {
    setState(() {
      _clearPhoto();
      _photo = jpeg;
    });
  }

  void _viewPhoto() {
    final photo = _photo;
    if (photo == null) return;
    showEcoDialog<void>(
      context: context,
      builder: (_) => EcoDialog(
        title: const Text('Screen photo'),
        scrollable: true,
        content: SizedBox(
          width: 480,
          height: MediaQuery.sizeOf(context).height * .55,
          child: InteractiveViewer(
            minScale: 1,
            maxScale: 5,
            child: Image.memory(photo, fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }

  Future<void> _checkPhoto() async {
    final photo = _photo;
    if (photo == null || !_frontPhotoConfirmed || _analyzingPhoto) return;
    final revision = ++_photoRevision;
    final originalAnswer = _answers['screen'];
    setState(() {
      _analyzingPhoto = true;
      _photoResult = null;
    });
    try {
      final result = await (widget.photoAnalyzer ?? createScreenPhotoAnalyzer())
          .analyze(photo, category: _category);
      if (!mounted || revision != _photoRevision) return;
      setState(() {
        _photoResult = result;
        _originalScreenAnswer = originalAnswer;
      });
    } catch (_) {
      if (mounted && revision == _photoRevision) {
        setState(
          () => _message =
              'The photo check could not finish. '
              'Retry or continue with your questionnaire answers.',
        );
      }
    } finally {
      if (mounted && revision == _photoRevision) {
        setState(() => _analyzingPhoto = false);
      }
    }
  }

  Future<String?> _confirmPhotoAnswer() async {
    final result = _photoResult;
    final screen = _answers['screen']!;
    if (result == null) return 'not_needed';
    if (result.prediction == 'scratches') {
      final grade = result.screenForPricing(screen);
      if (grade == screen) return 'not_needed';
      // A photo can miss a crack, so the customer's own Cracked answer may
      // stand. Raising a grade the customer reported needs their choice.
      final canKeep = screen == 'cracked';
      return showEcoDialog<String>(
        context: context,
        builder: (dialogContext) => EcoDialog(
          title: const Text('Screen grade for this estimate'),
          scrollable: true,
          content: Text(
            canKeep
                ? 'Your answer: ${_screenLabel(screen)}. The photo shows '
                      'scratches but no clear crack, and a photo can miss a '
                      'crack. Choose the grade for this estimate. The '
                      'collector checks the screen at pickup.'
                : 'Your answer: ${_screenLabel(screen)}. The photo indicates scratches. '
                      'The estimate will use ${_screenLabel(grade)}.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, 'changed_answer'),
              child: Text(
                'Use ${_screenLabel(grade)}',
                textAlign: TextAlign.center,
              ),
            ),
            if (canKeep)
              OutlinedButton(
                onPressed: () => Navigator.pop(dialogContext, 'kept_answer'),
                child: Text(
                  'Keep ${_screenLabel(screen)}',
                  textAlign: TextAlign.center,
                ),
              ),
            OutlinedButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Edit answers or retake'),
            ),
          ],
        ),
      );
    }
    final consistency = result.consistencyWith(screen);
    final changed =
        _originalScreenAnswer != null && _originalScreenAnswer != screen;
    if (consistency == 'consistent' || consistency == 'not_applicable') {
      return changed ? 'changed_answer' : 'not_needed';
    }
    return showEcoDialog<String>(
      context: context,
      builder: (dialogContext) => EcoDialog(
        title: Text(
          consistency == 'possible_mismatch'
              ? 'Check your screen answer'
              : 'Continue with your answers?',
        ),
        scrollable: true,
        content: Text(
          '${result.reason}\n\nYour answer: '
          '${_screenLabel(screen)}. The estimate uses your confirmed answers; '
          'the collector will inspect the device before the final price.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              changed
                  ? 'changed_answer'
                  : consistency == 'possible_mismatch'
                  ? 'kept_answer'
                  : 'acknowledged',
            ),
            child: const Text('Use my answer', textAlign: TextAlign.center),
          ),
          if (result.prediction == 'cracked' && screen != 'cracked')
            OutlinedButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, 'change_to_cracked'),
              child: const Text('Select Cracked', textAlign: TextAlign.center),
            ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text(
              'Edit answers or retake',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    if (_step != 1 ||
        _submitting ||
        _photoBusy ||
        _analyzingPhoto ||
        _confirmingPhoto) {
      return;
    }
    final device = _device;
    if (device == null) {
      setState(() => _message = 'Select a brand, model and variant first.');
      return;
    }
    if (_answers.length < 7 || !_issuesAnswered) {
      setState(() => _message = 'Complete all eight condition questions.');
      return;
    }
    final draftRevision = _draftRevision;
    final photo = _photo;
    // Navigation and input replacement cancel this estimate attempt, even if
    // the customer returns to the same step before an awaited operation ends.
    bool isCurrentDraft() =>
        mounted &&
        _step == 1 &&
        _draftRevision == draftRevision &&
        identical(_device, device) &&
        identical(_photo, photo);
    setState(() => _confirmingPhoto = true);
    String? photoDecision;
    try {
      if (_photo != null && _frontPhotoConfirmed && _photoResult == null) {
        await _checkPhoto();
        if (!isCurrentDraft()) return;
      }
      photoDecision = await _confirmPhotoAnswer();
    } finally {
      if (mounted) setState(() => _confirmingPhoto = false);
    }
    if (!isCurrentDraft() || photoDecision == null) return;
    if (photoDecision == 'change_to_cracked') {
      setState(() => _answers['screen'] = 'cracked');
      photoDecision = 'changed_answer';
    }
    setState(() {
      _submitting = true;
      _message = null;
    });
    try {
      final declared = _answers['screen']!;
      // Only a kept Cracked answer reaches here as kept_answer with a scratch
      // result; every other kept answer already prices as declared.
      final confirmed = photoDecision == 'kept_answer'
          ? declared
          : _photoResult?.screenForPricing(declared) ?? declared;
      final submission = AppraisalSubmission(
        device: device,
        answers: AppraisalAnswers(
          unlocked: _answers['unlocked'] == 'yes',
          screenCondition: confirmed,
          bodyCondition: _answers['body']!,
          battery: _answers['battery']!,
          batteryHealthPct: int.tryParse(_batteryHealth.text),
          biometricOk: _answers['biometric'] == 'yes',
          coreFunctionsOk: _answers['functions'] == 'yes',
          camerasOk: _answers['cameras'] == 'yes',
          issues: _issues.toList()..sort(),
        ),
        photoJpeg: _photo,
        imageCheck: _photoResult == null
            ? null
            : AppraisalImageCheck(
                result: _photoResult!,
                declaredScreenCondition: _photoResult!.prediction == 'scratches'
                    ? declared
                    : (_originalScreenAnswer ?? declared),
                confirmedScreenCondition: confirmed,
                userDecision: photoDecision,
              ),
      );
      final record = await store.preview(submission);
      if (!isCurrentDraft()) return;
      setState(() {
        _result = record;
        _pendingSubmission = submission;
        _step = 2;
      });
    } catch (error) {
      if (isCurrentDraft()) {
        setState(() => _message = appraisalErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _continueToPickup() async {
    if (_step != 2 ||
        _quoteNavigationBusy ||
        widget.onContinue == null ||
        _result?.hasEstimate != true ||
        _result?.finalPrice != null) {
      return;
    }
    final pending = _pendingSubmission;
    if (pending == null) {
      final saved = _result;
      if (saved != null && saved.itemId != null) widget.onContinue!(saved);
      return;
    }
    setState(() {
      _submitting = true;
      _message = null;
    });
    try {
      final saved = await store.submit(pending);
      if (!mounted) return;
      setState(() {
        _result = saved;
        _pendingSubmission = null;
        _history = [
          saved,
          ..._history.where((r) => r.appraisalId != saved.appraisalId),
        ];
      });
      widget.onContinue!(saved);
    } catch (error) {
      if (mounted) setState(() => _message = appraisalErrorMessage(error));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  bool get _quoteNavigationBusy =>
      _submitting ||
      _photoBusy ||
      _analyzingPhoto ||
      _confirmingPhoto ||
      _refreshingHistory;

  bool _canGoBackToStep(int target) {
    if (target < 0 || target >= _step) return false;
    // Condition work is read-only and can be cancelled by navigating away.
    // A persisted quote is never an editable draft, even if answers remain in
    // memory after Continue. Saving must finish before any quote navigation.
    return _step == 1 ||
        (_step == 2 && _pendingSubmission != null && !_quoteNavigationBusy);
  }

  void _goBackToStep(int target) {
    if (!_canGoBackToStep(target)) return;
    setState(() {
      _draftRevision++;
      _photoPickRevision++;
      _photoRevision++;
      _analyzingPhoto = false;
      // Keep the declared answers and photo evidence. Only a fresh estimate
      // can create the next submission; the old quote cannot be saved later.
      _result = null;
      _pendingSubmission = null;
      _message = null;
      _step = target;
    });
  }

  void _startAnother() {
    if (_quoteNavigationBusy) return;
    _modelVersion++;
    _searchDebounce?.cancel();
    _modelSearch.clear();
    setState(() {
      _step = 0;
      _brand = null;
      _model = null;
      _device = null;
      _models = [];
      _variants = [];
      _result = null;
      _pendingSubmission = null;
      _resetCondition();
      _message = null;
    });
  }

  @override
  Widget build(BuildContext context) => AppPage(
    onRefresh: _step == 1 ? null : _pullToRefresh,
    key: ValueKey(_step),
    maxWidth: 480,
    children: [
      const ScreenTitle(
        title: 'Sell your device',
        subtitle: 'Home collection buyback estimate',
        trailing: SoftIcon(
          icon: AppIcons.mobile,
          color: AppColors.green,
          size: 46,
        ),
      ),
      const SizedBox(height: 20),
      _ProgressHeader(
        step: _step,
        backSteps: {
          for (var index = 0; index < _step; index++)
            if (_canGoBackToStep(index)) index,
        },
        onBack: _goBackToStep,
      ),
      const SizedBox(height: 24),
      if (_step == 0) ..._deviceStep(),
      if (_step == 1) ..._conditionStep(),
      if (_step == 2) ..._quoteStep(),
      const SizedBox(height: 16),
    ],
  );

  List<Widget> _deviceStep() => [
    const _SectionHeader(
      title: 'Choose your device',
      subtitle: 'Select the exact model and storage variant.',
    ),
    const SizedBox(height: 16),
    SegmentedButton<String>(
      segments: const [
        ButtonSegment(
          value: 'Smartphone',
          label: Text('Phone'),
          icon: Icon(AppIcons.mobile),
        ),
        ButtonSegment(
          value: 'Tablet',
          label: Text('Tablet'),
          icon: Icon(AppIcons.tablet),
        ),
      ],
      selected: {_category},
      onSelectionChanged: (selection) => _chooseCategory(selection.first),
    ),
    const SizedBox(height: 22),
    const _FieldLabel('01', 'Brand'),
    const SizedBox(height: 8),
    OutlinedButton.icon(
      key: const Key('choose-brand'),
      onPressed: _brands.isEmpty ? null : _openBrandPicker,
      icon: const Icon(AppIcons.devices),
      label: Row(
        children: [
          Expanded(
            child: Text(
              _brand ?? (_loadingBrands ? 'Loading brands...' : 'Select brand'),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Icon(AppIcons.chevronDown),
        ],
      ),
    ),
    if (_catalogMessage != null) ...[
      const SizedBox(height: 8),
      _InlineNotice(message: _catalogMessage!, onRetry: _loadBrands),
    ],
    if (_brand != null) ...[
      const SizedBox(height: 22),
      const _FieldLabel('02', 'Model'),
      const SizedBox(height: 8),
      if (_model == null) ...[
        TextField(
          key: const Key('model-search'),
          controller: _modelSearch,
          onChanged: _queueModels,
          decoration: InputDecoration(
            hintText: 'Search ${_brand!} models',
            prefixIcon: const Icon(AppIcons.search),
            suffixIcon: _loadingModels
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: AppLoadingIndicator(strokeWidth: 2),
                    ),
                  )
                : null,
          ),
        ),
        const SizedBox(height: 8),
        if (_models.isNotEmpty)
          SurfaceCard(
            padding: EdgeInsets.zero,
            child: Material(
              type: MaterialType.transparency,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 275),
                child: ListView.separated(
                  key: ValueKey('models-$_category-$_brand'),
                  primary: false,
                  shrinkWrap: true,
                  itemCount: _models.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: context.colors.line),
                  itemBuilder: (context, index) => ListTile(
                    title: Text(_models[index]),
                    trailing: const Icon(AppIcons.chevronRight),
                    onTap: () => _chooseModel(_models[index]),
                  ),
                ),
              ),
            ),
          )
        else if (!_loadingModels && _message == null)
          Text(
            'No matching models. Try another search or brand.',
            style: TextStyle(color: context.colors.muted),
          ),
      ] else
        OutlinedButton.icon(
          onPressed: _changeModel,
          icon: const Icon(AppIcons.mobile),
          label: Row(
            children: [
              Expanded(child: Text(_model!, overflow: TextOverflow.ellipsis)),
              const Icon(AppIcons.edit, size: 18),
            ],
          ),
        ),
    ],
    if (_model != null) ...[
      const SizedBox(height: 22),
      const _FieldLabel('03', 'Storage / variant'),
      const SizedBox(height: 8),
      if (_loadingVariants)
        const Center(child: AppLoadingIndicator())
      else
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _variants
              .map(
                (variant) => ChoiceChip(
                  label: Text(variant.capacity),
                  selected: _device?.referenceId == variant.referenceId,
                  onSelected: (_) => setState(() {
                    if (_draftReference != variant.referenceId) {
                      _resetCondition();
                      _draftReference = variant.referenceId;
                    }
                    _device = variant;
                    _result = null;
                    _pendingSubmission = null;
                    _message = null;
                  }),
                ),
              )
              .toList(),
        ),
    ],
    if (_message != null) ...[
      const SizedBox(height: 12),
      Text(_message!, style: TextStyle(color: context.colors.red)),
    ],
    const SizedBox(height: 24),
    FilledButton.icon(
      key: const Key('continue-condition'),
      onPressed: _device == null
          ? null
          : () => setState(() {
              _step = 1;
              _message = null;
            }),
      icon: const Icon(AppIcons.arrowRight),
      label: const Text('Continue to condition'),
    ),
    const SizedBox(height: 30),
    Row(
      children: [
        const Expanded(child: _SectionHeader(title: 'Recent estimates')),
        IconButton(
          tooltip: 'Refresh estimates',
          onPressed: _refreshingHistory ? null : _refreshHistory,
          icon: _refreshingHistory
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: AppLoadingIndicator(strokeWidth: 2),
                )
              : const Icon(AppIcons.refresh),
        ),
      ],
    ),
    const SizedBox(height: 10),
    if (_history.isEmpty)
      Text(
        _historyError ??
            (_refreshingHistory ? 'Loading estimates…' : 'No estimates yet.'),
        style: TextStyle(
          color: _historyError == null
              ? context.colors.muted
              : context.colors.red,
        ),
      )
    else
      HistoryPreview(
        key: ObjectKey(_store),
        items: _history,
        spacing: 8,
        moreButton: _hasOlderEstimates
            ? OutlinedButton(
                onPressed: _refreshingHistory
                    ? null
                    : () => _refreshHistory(more: true),
                child: const Text('Load older estimates'),
              )
            : null,
        itemBuilder: (record) => Pressable(
          onTap: () => setState(() {
            _result = record;
            _pendingSubmission = null;
            _step = 2;
          }),
          border: Border.all(color: context.colors.lineSoft),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(AppIcons.mobileSolid, color: context.colors.green),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        record.deviceName,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${record.appraisedAt.day}/${record.appraisedAt.month}/${record.appraisedAt.year}',
                        style: TextStyle(
                          color: context.colors.muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  record.finalPrice != null
                      ? formatRmWhole(record.finalPrice!)
                      : record.estimatedPrice == null
                      ? 'Reappraise'
                      : formatRmWhole(record.estimatedPrice!),
                  style: TextStyle(
                    color: context.colors.green,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(AppIcons.chevronRight, size: 18),
              ],
            ),
          ),
        ),
      ),
  ];

  List<Widget> _conditionStep() => [
    Row(
      children: [
        IconButton(
          tooltip: 'Back to device',
          onPressed: () => _goBackToStep(0),
          icon: const Icon(AppIcons.arrowLeft),
        ),
        const SizedBox(width: 4),
        const Expanded(child: _SectionHeader(title: 'Device condition')),
      ],
    ),
    const SizedBox(height: 10),
    SurfaceCard(
      color: context.colors.greenSoft,
      child: Row(
        children: [
          Icon(AppIcons.devices, color: context.colors.green),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _device!.displayName,
              style: TextStyle(
                color: context.colors.ink,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    ),
    const SizedBox(height: 14),
    Text(
      '${_answers.length + (_issuesAnswered ? 1 : 0)} of 8 answered',
      style: AppType.label(context, size: 13),
    ),
    const SizedBox(height: 7),
    // The bar glides to each new answer instead of jumping.
    TweenAnimationBuilder<double>(
      tween: Tween(end: (_answers.length + (_issuesAnswered ? 1 : 0)) / 8),
      duration: AppMotion.of(context, AppMotion.medium),
      curve: AppMotion.curve,
      builder: (context, value, _) => LinearProgressIndicator(
        value: value,
        minHeight: 6,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        backgroundColor: context.colors.lineSoft,
        color: AppColors.green,
      ),
    ),
    const SizedBox(height: 16),
    _question(
      number: '01',
      title: 'Is your device free of account and activation locks?',
      keyName: 'unlocked',
      options: const [('Yes', 'yes'), ('No', 'no')],
    ),
    _question(
      number: '02',
      title: 'What is the screen condition?',
      keyName: 'screen',
      options: const [
        ('Flawless', 'flawless'),
        ('Light scratches', 'minor_scratches'),
        ('Heavy scratches', 'heavy_scratches'),
        ('Cracked', 'cracked'),
        ('Not working', 'not_working'),
      ],
    ),
    _question(
      number: '03',
      title: 'What is the body condition?',
      keyName: 'body',
      options: const [
        ('Flawless', 'flawless'),
        ('Light scratches', 'minor_scratches'),
        ('Heavy scratches', 'heavy_scratches'),
        ('Dented', 'dented'),
        ('Cracked', 'cracked'),
      ],
    ),
    _question(
      number: '04',
      title: 'Does fingerprint or face unlock work?',
      keyName: 'biometric',
      options: const [('Yes', 'yes'), ('No', 'no')],
    ),
    _question(
      number: '05',
      title: 'Do sound, buttons, Wi-Fi and Bluetooth work?',
      keyName: 'functions',
      options: const [('Yes', 'yes'), ('No', 'no')],
    ),
    _question(
      number: '06',
      title: 'Do the cameras work?',
      keyName: 'cameras',
      options: const [('Yes', 'yes'), ('No', 'no')],
    ),
    if (_device!.brand.toLowerCase() == 'apple' &&
        usesBatteryHealth(_device!.model)) ...[
      _QuestionCard(
        number: '07',
        title: 'What is the battery health?',
        answered: _answers.containsKey('battery'),
        child: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: BatteryHealthField(
            controller: _batteryHealth,
            unavailable: _batteryUnavailable,
            onUnavailableChanged: (value) => setState(() {
              _batteryUnavailable = value;
              _batteryHealth.clear();
              _answers.remove('battery');
            }),
            onChanged: (band) => setState(() {
              if (band == null) {
                _answers.remove('battery');
              } else {
                _answers['battery'] = band;
              }
            }),
            conditionPicker: _batteryChoices(showHeading: false),
          ),
        ),
      ),
    ] else
      _batteryChoices(),
    _QuestionCard(
      number: '08',
      title: 'Does the device have any of these issues?',
      answered: _issuesAnswered,
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final issue in const [
              ('Swollen battery', 'swollen_battery'),
              ('Liquid damage', 'liquid_damage'),
              ('Does not power on', 'no_power'),
              ('Missing / non-genuine parts', 'non_genuine_parts'),
              ('Rooted / jailbroken', 'rooted'),
            ])
              FilterChip(
                label: Text(issue.$1),
                selected: _issues.contains(issue.$2),
                selectedColor: context.accent,
                checkmarkColor: Theme.of(context).colorScheme.onPrimary,
                labelStyle: _answerStyle(_issues.contains(issue.$2)),
                shape: _answerShape,
                side: _answerSide(_issues.contains(issue.$2)),
                padding: _answerPadding,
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
              label: const Text('None of these'),
              selected: _issuesAnswered && _issues.isEmpty,
              selectedColor: context.accent,
              checkmarkColor: Theme.of(context).colorScheme.onPrimary,
              labelStyle: _answerStyle(_issuesAnswered && _issues.isEmpty),
              shape: _answerShape,
              side: _answerSide(_issuesAnswered && _issues.isEmpty),
              padding: _answerPadding,
              onSelected: (_) => setState(() {
                _issuesAnswered = true;
                _issues.clear();
              }),
            ),
          ],
        ),
      ),
    ),
    const SizedBox(height: 16),
    const _SectionHeader(
      title: 'Screen photo check',
      subtitle:
          'Optional. Compare visible scratches and cracks with your screen answer.',
    ),
    const SizedBox(height: 10),
    const AppraisalPhotoGuide(),
    const SizedBox(height: 10),
    Row(
      children: [
        Container(
          width: 68,
          height: 68,
          decoration: BoxDecoration(
            color: context.colors.greenSoft,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: context.colors.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: _photo == null
              ? Icon(AppIcons.mobileSolid, color: context.colors.green)
              : Image.memory(_photo!, fit: BoxFit.cover),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _photoBusy || _submitting ? null : _pickPhoto,
            icon: const Icon(AppIcons.cameraPlus, size: 18),
            label: Text(
              _photoBusy
                  ? 'Preparing...'
                  : _photo == null
                  ? 'Add photo'
                  : 'Replace photo',
            ),
          ),
        ),
        if (_photo != null)
          IconButton(
            tooltip: 'Remove photo',
            onPressed: _submitting ? null : () => setState(_clearPhoto),
            icon: const Icon(AppIcons.close),
          ),
      ],
    ),
    if (_photo != null) ...[
      const SizedBox(height: 12),
      ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: Semantics(
          button: true,
          label: 'View screen photo. Pinch to zoom.',
          child: OverlayInkAction(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
            onTap: _viewPhoto,
            child: Image.memory(_photo!, height: 200, fit: BoxFit.contain),
          ),
        ),
      ),
      TextButton.icon(
        onPressed: _viewPhoto,
        icon: const Icon(Icons.zoom_in),
        label: const Text('View photo · pinch to zoom'),
      ),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text(
          'This photo shows the full front screen of this device.',
        ),
        value: _frontPhotoConfirmed,
        onChanged: _submitting || _analyzingPhoto
            ? null
            : (value) => setState(() {
                _frontPhotoConfirmed = value ?? false;
                _photoResult = null;
                _originalScreenAnswer = null;
                _photoRevision++;
              }),
      ),
      OutlinedButton.icon(
        key: const Key('check-screen-photo'),
        onPressed: !_frontPhotoConfirmed || _analyzingPhoto || _submitting
            ? null
            : _checkPhoto,
        icon: _analyzingPhoto
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.image_search),
        label: Text(
          _analyzingPhoto ? 'Checking on this device...' : 'Check screen photo',
        ),
      ),
      if (_photoResult case final result?) ...[
        const SizedBox(height: 12),
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The outcome is what the customer came for: it leads the card.
              Text(
                result.title,
                style: AppType.heading(
                  size: 21,
                  weight: FontWeight.w800,
                  color: context.colors.ink,
                ),
              ),
              if (result.confidence != null) ...[
                const SizedBox(height: 6),
                Text(
                  'Experimental check · visible screen damage',
                  style: TextStyle(fontSize: 12, color: context.colors.muted),
                ),
              ],
              const SizedBox(height: 8),
              Text(result.reason),
              if (_answers['screen'] case final screen?) ...[
                const SizedBox(height: 8),
                Text(
                  'Your answer: ${_screenLabel(screen)}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                if (result.prediction == 'scratches' && screen == 'cracked')
                  Text(
                    'The photo suggests ${_screenLabel(result.screenForPricing(screen))}. '
                    'You choose the grade when you continue.',
                  )
                else if (result.prediction == 'scratches' &&
                    screen != 'not_working')
                  Text(
                    'Grade used for pricing: ${_screenLabel(result.screenForPricing(screen))}',
                  )
                else
                  Text(switch (result.consistencyWith(screen)) {
                    'consistent' =>
                      'The photo and answer appear consistent for obvious cracks.',
                    'possible_mismatch' =>
                      'Possible mismatch. Review the screen answer or retake the photo.',
                    'not_applicable' =>
                      'A photo cannot verify display or touch functionality.',
                    _ =>
                      'Your answers will be used for a provisional estimate.',
                  }),
              ],
            ],
          ),
        ),
      ],
    ],
    if (_message != null) ...[
      const SizedBox(height: 14),
      Text(_message!, style: TextStyle(color: context.colors.red)),
    ],
    const SizedBox(height: 20),
    FilledButton.icon(
      key: const Key('get-buyback-estimate'),
      onPressed:
          _submitting || _photoBusy || _analyzingPhoto || _confirmingPhoto
          ? null
          : _submit,
      icon: _submitting
          ? SizedBox(
              width: 18,
              height: 18,
              child: AppLoadingIndicator(
                strokeWidth: 2,
                color: context.colors.muted,
              ),
            )
          : const Icon(AppIcons.calculator),
      label: Text(_submitting ? 'Calculating...' : 'Get buyback estimate'),
    ),
  ];

  Widget _batteryChoices({bool showHeading = true}) => _question(
    number: '07',
    showHeading: showHeading,
    title: 'How is the battery?',
    keyName: 'battery',
    options: const [
      ('Healthy', 'healthy'),
      ('Reduced capacity', 'reduced'),
      ('Weak', 'weak'),
    ],
  );

  Widget _question({
    bool showHeading = true,
    required String number,
    required String title,
    required String keyName,
    required List<(String, String)> options,
  }) {
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (keyName == 'screen') const ScreenConditionGuide(),
        if (keyName == 'body') const BodyConditionGuide(),
        const SizedBox(height: 12),
        _answerOptions(keyName, options),
      ],
    );
    // Without a heading the choices sit inside another question's card.
    if (!showHeading) {
      return KeyedSubtree(key: Key('question-$keyName'), child: body);
    }
    return _QuestionCard(
      key: Key('question-$keyName'),
      number: number,
      title: title,
      answered: _answers.containsKey(keyName),
      child: body,
    );
  }

  static const _answerPadding = EdgeInsets.symmetric(
    horizontal: 8,
    vertical: 9,
  );
  static final _answerShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppRadii.md),
  );

  TextStyle _answerStyle(bool selected) => TextStyle(
    fontSize: 14,
    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
    color: selected
        ? Theme.of(context).colorScheme.onPrimary
        : context.colors.ink,
  );

  BorderSide _answerSide(bool selected) => BorderSide(
    color: selected ? Colors.transparent : context.colors.lineSoft,
  );

  /// The answers to one question. A two-way choice becomes two equal
  /// buttons across the card; longer lists wrap.
  Widget _answerOptions(String keyName, List<(String, String)> options) {
    final pair =
        options.length == 2 && MediaQuery.textScalerOf(context).scale(14) <= 21;
    Widget chip((String, String) option) {
      final selected = _answers[keyName] == option.$2;
      return ChoiceChip(
        label: pair
            ? SizedBox(
                width: double.infinity,
                child: Text(option.$1, textAlign: TextAlign.center),
              )
            : Text(option.$1),
        selected: selected,
        // Two wide buttons need no tick; the filled colour says it.
        showCheckmark: !pair,
        selectedColor: context.accent,
        checkmarkColor: Theme.of(context).colorScheme.onPrimary,
        labelStyle: _answerStyle(selected),
        shape: _answerShape,
        side: _answerSide(selected),
        padding: _answerPadding,
        onSelected: (_) => setState(() => _answers[keyName] = option.$2),
      );
    }

    if (pair) {
      return Row(
        children: [
          Expanded(child: chip(options[0])),
          const SizedBox(width: 10),
          Expanded(child: chip(options[1])),
        ],
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [for (final option in options) chip(option)],
    );
  }

  List<Widget> _quoteStep() => [
    if (_pendingSubmission != null)
      OutlinedButton.icon(
        key: const Key('back-to-condition'),
        onPressed: _canGoBackToStep(1) ? () => _goBackToStep(1) : null,
        icon: const Icon(AppIcons.arrowLeft),
        label: const Text('Back to condition'),
      )
    else
      OutlinedButton.icon(
        key: const Key('back-to-estimates'),
        onPressed: _quoteNavigationBusy ? null : _startAnother,
        icon: const Icon(AppIcons.arrowLeft),
        label: const Text('Back to estimates'),
      ),
    const SizedBox(height: 12),
    Row(
      children: [
        Expanded(
          child: _SectionHeader(
            title: _result!.finalPrice == null
                ? 'Your buyback estimate'
                : 'Your final buyback price',
          ),
        ),
        if (_pendingSubmission == null)
          IconButton(
            tooltip: 'Refresh quote',
            onPressed: _quoteNavigationBusy ? null : _refreshQuote,
            icon: _refreshingHistory
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: AppLoadingIndicator(strokeWidth: 2),
                  )
                : const Icon(AppIcons.refresh),
          ),
      ],
    ),
    const SizedBox(height: 12),
    _EstimateResult(record: _result!),
    if (_pendingSubmission == null) ...[
      const SizedBox(height: 12),
      Text(
        'This estimate is saved. To change condition answers, start a separate '
        'appraisal with "Appraise another device".',
        style: TextStyle(color: context.colors.muted, height: 1.4),
      ),
    ],
    if (_pendingSubmission != null) ...[
      const SizedBox(height: 12),
      Text(
        _pendingSubmission!.imageCheck == null
            ? 'Photo not verified. This estimate is based on your answers.'
            : '${_pendingSubmission!.imageCheck!.result.title}. '
                  'The estimate uses your confirmed answers. Final price follows inspection.',
        style: TextStyle(color: context.colors.muted),
      ),
    ],
    if (_result!.adjustments.isNotEmpty) ...[
      const SizedBox(height: 6),
      _PriceBreakdown(record: _result!),
    ],
    const SizedBox(height: 20),
    const _SectionHeader(title: 'What happens next'),
    const SizedBox(height: 12),
    TimelineStep(
      title: _result!.finalPrice != null
          ? 'Final price confirmed'
          : _pendingSubmission != null
          ? 'Estimate ready'
          : _result!.hasEstimate
          ? 'Quote recorded'
          : 'Details recorded',
      subtitle: _result!.finalPrice != null
          ? 'The inspected amount is saved to your account.'
          : _pendingSubmission != null
          ? 'Continue to pickup details to save this estimate.'
          : _result!.hasEstimate
          ? 'This estimate is saved to your account.'
          : 'This older record needs a fresh estimate.',
      active: true,
    ),
    const TimelineStep(
      title: 'Arrange home collection',
      subtitle: 'Choose a pickup date and preferred time slot.',
    ),
    TimelineStep(
      title: 'Inspection and final price',
      subtitle: 'The final buyback amount follows a physical inspection.',
      active: _result!.finalPrice != null,
    ),
    const SizedBox(height: 16),
    // A device with a confirmed final price has already been collected, so
    // it cannot be booked again.
    if (widget.onContinue != null &&
        (_pendingSubmission != null || _result!.itemId != null) &&
        _result!.hasEstimate &&
        _result!.finalPrice == null) ...[
      FilledButton.icon(
        key: const Key('continue-booking'),
        onPressed: _quoteNavigationBusy ? null : _continueToPickup,
        icon: _submitting
            ? const SizedBox(
                width: 18,
                height: 18,
                child: AppLoadingIndicator(strokeWidth: 2),
              )
            : const Icon(AppIcons.calendar),
        label: Text(
          _submitting ? 'Saving estimate...' : 'Continue to pickup details',
        ),
      ),
      const SizedBox(height: 10),
    ],
    if (_message != null) ...[
      Text(_message!, style: TextStyle(color: context.colors.red)),
      const SizedBox(height: 10),
    ],
    OutlinedButton.icon(
      onPressed: _quoteNavigationBusy ? null : _startAnother,
      icon: const Icon(AppIcons.refresh),
      label: const Text('Appraise another device'),
    ),
  ];
}

@visibleForTesting
Uint8List prepareAppraisalScreenPhoto(Uint8List original) {
  final decoded = img.decodeImage(original);
  if (decoded == null) {
    throw const AppraisalException('This photo could not be opened.');
  }
  final oriented = img.bakeOrientation(decoded);
  final resized = oriented.width > 1280 || oriented.height > 1280
      ? img.copyResize(
          oriented,
          width: oriented.width >= oriented.height ? 1280 : null,
          height: oriented.height > oriented.width ? 1280 : null,
          interpolation: img.Interpolation.linear,
        )
      : oriented;
  // Strip source metadata (including GPS) from the appraisal copy.
  resized.exif.clear();
  return Uint8List.fromList(img.encodeJpg(resized, quality: 85));
}

String _screenLabel(String value) => switch (value) {
  'flawless' => 'Flawless',
  'minor_scratches' => 'Light scratches',
  'heavy_scratches' => 'Heavy scratches',
  'cracked' => 'Cracked',
  'not_working' => 'Not working',
  _ => value,
};

class _ProgressHeader extends StatelessWidget {
  const _ProgressHeader({
    required this.step,
    required this.backSteps,
    required this.onBack,
  });
  final int step;
  final Set<int> backSteps;
  final ValueChanged<int> onBack;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (var index = 0; index < 3; index++) ...[
        if (index > 0)
          SizedBox(
            width: 16,
            child: Container(
              height: 2,
              margin: const EdgeInsets.only(top: 23),
              color: step >= index ? context.colors.green : context.colors.line,
            ),
          ),
        Expanded(
          child: Semantics(
            label:
                'Step ${index + 1}: ${const ['Device', 'Condition', 'Quote'][index]}',
            selected: step == index,
            button: backSteps.contains(index),
            onTap: backSteps.contains(index) ? () => onBack(index) : null,
            excludeSemantics: true,
            child: OverlayInkAction(
              key: Key('appraisal-step-$index'),
              onTap: backSteps.contains(index) ? () => onBack(index) : null,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Column(
                  children: [
                    AnimatedContainer(
                      duration: AppMotion.of(context, AppMotion.fast),
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: step >= index
                            ? context.colors.green
                            : context.colors.panel,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: step >= index
                              ? context.colors.green
                              : context.colors.line,
                        ),
                      ),
                      child: step > index
                          ? Icon(
                              AppIcons.check,
                              size: 18,
                              color: Theme.of(context).colorScheme.onPrimary,
                            )
                          : Text(
                              '${index + 1}',
                              style: TextStyle(
                                color: step == index
                                    ? Theme.of(context).colorScheme.onPrimary
                                    : context.colors.muted,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      const ['Device', 'Condition', 'Quote'][index],
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: step >= index
                            ? context.colors.ink
                            : context.colors.muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ],
  );
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.subtitle});
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: AppType.heading(
          size: 21,
          weight: FontWeight.w800,
          color: context.colors.ink,
        ),
      ),
      if (subtitle != null) ...[
        const SizedBox(height: 4),
        Text(
          subtitle!,
          style: TextStyle(color: context.colors.muted, height: 1.35),
        ),
      ],
    ],
  );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.number, this.title);
  final String number;
  final String title;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // The same numbered tile as the question cards on the next step.
      Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.accentSoft,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          number,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: context.accentDeep,
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            title,
            style: TextStyle(
              color: context.colors.ink,
              fontSize: 15.5,
              height: 1.35,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    ],
  );
}

/// One question on its own pane. The number turns into a tick once the
/// question has an answer, so progress is visible at a glance while scrolling.
class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    super.key,
    required this.number,
    required this.title,
    required this.answered,
    required this.child,
  });
  final String number;
  final String title;
  final bool answered;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final time = AppMotion.of(context, AppMotion.medium);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SurfaceCard(
        padding: const EdgeInsets.fromLTRB(15, 15, 15, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedContainer(
                  duration: time,
                  curve: AppMotion.curve,
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: answered ? colors.green : context.accentSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: AnimatedSwitcher(
                    duration: time,
                    transitionBuilder: (child, animation) => ScaleTransition(
                      scale: animation,
                      child: FadeTransition(opacity: animation, child: child),
                    ),
                    child: answered
                        ? Icon(
                            AppIcons.check,
                            key: const ValueKey('done'),
                            size: 17,
                            color: Theme.of(context).colorScheme.onPrimary,
                          )
                        : Text(
                            number,
                            key: const ValueKey('number'),
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              color: context.accentDeep,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      title,
                      style: TextStyle(
                        color: colors.ink,
                        fontSize: 15.5,
                        height: 1.35,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            child,
          ],
        ),
      ),
    );
  }
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: context.colors.amberSoft,
      borderRadius: BorderRadius.circular(AppRadii.md),
    ),
    child: Row(
      children: [
        Icon(AppIcons.info, color: context.colors.amber),
        const SizedBox(width: 8),
        Expanded(child: Text(message, style: const TextStyle(fontSize: 12))),
        IconButton(
          tooltip: 'Retry catalog',
          onPressed: onRetry,
          icon: const Icon(AppIcons.refresh, size: 20),
        ),
      ],
    ),
  );
}

class _EstimateResult extends StatelessWidget {
  const _EstimateResult({required this.record});
  final AppraisalRecord record;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          record.deviceName,
          style: TextStyle(
            color: context.colors.ink,
            fontSize: 17,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 12),
        if (!record.hasEstimate && record.finalPrice == null)
          Text(
            'Estimate unavailable',
            style: TextStyle(
              color: context.colors.amber,
              fontSize: 23,
              fontWeight: FontWeight.w900,
            ),
          )
        else
          Row(
            children: [
              Expanded(
                // The figure counts up once when the estimate arrives.
                child: CountUpText(
                  value: (record.finalPrice ?? record.estimatedPrice)!,
                  format: (value) => formatRmWhole(value.toDouble()),
                  style: AppType.heading(
                    size: 36,
                    weight: FontWeight.w800,
                    color: context.colors.green,
                    height: 1.1,
                  ),
                ),
              ),
              if (record.finalPrice == null && record.factor != null)
                FillRing(
                  fraction: record.factor!,
                  label: '${record.grade}',
                  semanticLabel: 'Grade ${record.grade}',
                ),
            ],
          ),
        const SizedBox(height: 8),
        Text(
          record.finalPrice != null
              ? 'Final buyback price after inspection'
              : record.hasEstimate
              ? 'Estimated buyback value - Grade ${record.grade}'
              : 'This older record has no saved amount. Appraise the device again for a new quote.',
          style: TextStyle(color: context.colors.muted),
        ),
        if (record.hasEstimate) ...[
          Divider(height: 28, color: context.colors.line),
          if (record.finalPrice != null)
            InfoRow(
              label: 'Original estimate',
              value: formatRmWhole(record.estimatedPrice!),
            ),
          if (record.conditionAnswers['battery_health_pct'] case final int pct)
            InfoRow(label: 'Battery health', value: '$pct%'),
          InfoRow(
            label: 'Model reference',
            value: formatRmWhole(record.referencePrice),
          ),
          if (record.factor != null)
            InfoRow(
              label: 'Total condition factor',
              value: '${(record.factor! * 100).round()}%',
            ),
        ],
        if (record.cautions.isNotEmpty) ...[
          const SizedBox(height: 14),
          for (final caution in record.cautions) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(AppIcons.warning, size: 18, color: context.colors.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    caution,
                    style: TextStyle(
                      color: context.colors.ink,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
          ],
        ],
        const SizedBox(height: 14),
        Text(
          'Estimate in RM, not a guaranteed offer. The final buyback price is confirmed after physical inspection. Marketplace resale pricing is separate.',
          style: TextStyle(
            color: context.colors.muted,
            fontSize: 12,
            height: 1.35,
          ),
        ),
      ],
    ),
  );
}

class _PriceBreakdown extends StatelessWidget {
  const _PriceBreakdown({required this.record});

  final AppraisalRecord record;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    key: const Key('price-breakdown'),
    title: const Text(
      'Price adjustments',
      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
    ),
    subtitle: Text(
      'Based on your selected condition',
      style: TextStyle(fontSize: 12, color: context.colors.muted),
    ),
    children: [
      for (final adjustment in record.adjustments)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              Expanded(child: Text(adjustment.label)),
              const SizedBox(width: 8),
              Text(
                '-${adjustment.discountPercent}%',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ),
      const SizedBox(height: 4),
      Text(
        'Factors are multiplied, not added. The model reference is a published trade-in credit, not a cash offer.',
        style: TextStyle(
          color: context.colors.muted,
          fontSize: 12,
          height: 1.35,
        ),
      ),
    ],
  );
}
