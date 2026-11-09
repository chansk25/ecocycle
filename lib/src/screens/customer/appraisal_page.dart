import '../../widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/appraisal_data.dart';
import '../../services/appraisal_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/motion.dart';

class AppraisalPage extends StatefulWidget {
  const AppraisalPage({
    super.key,
    this.active = true,
    this.store,
    this.onContinue,
  });

  final bool active;
  final AppraisalStore? store;
  final ValueChanged<AppraisalRecord>? onContinue;

  @override
  State<AppraisalPage> createState() => _AppraisalPageState();
}

class _AppraisalPageState extends State<AppraisalPage> {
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
  List<AppraisalRecord> _history = [];
  AppraisalRecord? _result;
  AppraisalSubmission? _pendingSubmission;
  Uint8List? _photo;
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
    }
    if (widget.active && (!_loaded || !oldWidget.active)) _load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _modelSearch.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    await _loadBrands();
    try {
      final records = await store.recent();
      if (mounted) setState(() => _history = records);
    } catch (_) {
      // Catalog selection remains available even if history cannot load.
    }
  }

  Future<void> _refreshHistory() async {
    if (_refreshingHistory) return;
    setState(() => _refreshingHistory = true);
    try {
      final records = await store.recent();
      if (!mounted) return;
      setState(() {
        _history = records;
        if (_result != null) {
          for (final record in records) {
            if (record.appraisalId == _result!.appraisalId) {
              _result = record;
              break;
            }
          }
        }
      });
    } catch (error) {
      if (mounted) {
        AppNotice.show(
          context,
          appraisalErrorMessage(error),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _refreshingHistory = false);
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
    final selected = await showModalBottomSheet<String>(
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
                  Padding(
                    padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
                    child: Text(
                      'Select brand',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w900,
                        color: context.colors.ink,
                      ),
                    ),
                  ),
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
        _variants = variants;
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
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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
    );
    if (source == null || !mounted) return;
    setState(() => _photoBusy = true);
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (picked == null) return;
      final original = await picked.readAsBytes();
      if (original.lengthInBytes > 12 * 1024 * 1024) {
        throw const AppraisalException('Choose a photo smaller than 12 MB.');
      }
      final decoded = img.decodeImage(original);
      if (decoded == null) {
        throw const AppraisalException('This photo could not be opened.');
      }
      final resized = decoded.width > 1280
          ? img.copyResize(decoded, width: 1280)
          : decoded;
      final jpeg = Uint8List.fromList(img.encodeJpg(resized, quality: 78));
      if (jpeg.lengthInBytes > 4194304) {
        throw const AppraisalException('Choose a smaller device photo.');
      }
      if (mounted) setState(() => _photo = jpeg);
    } catch (error) {
      if (mounted) {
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

  Future<void> _submit() async {
    final device = _device;
    if (device == null) {
      setState(() => _message = 'Select a brand, model and variant first.');
      return;
    }
    if (_answers.length < 7 || !_issuesAnswered) {
      setState(() => _message = 'Complete all eight condition questions.');
      return;
    }
    setState(() {
      _submitting = true;
      _message = null;
    });
    try {
      final submission = AppraisalSubmission(
        device: device,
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
        photoJpeg: _photo,
      );
      final record = await store.preview(submission);
      if (!mounted) return;
      setState(() {
        _result = record;
        _pendingSubmission = submission;
        _step = 2;
      });
    } catch (error) {
      if (mounted) setState(() => _message = appraisalErrorMessage(error));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _continueToPickup() async {
    if (_submitting || widget.onContinue == null) return;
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
        _history = [saved, ..._history].take(5).toList();
      });
      widget.onContinue!(saved);
    } catch (error) {
      if (mounted) setState(() => _message = appraisalErrorMessage(error));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _startAnother() {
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
      _photo = null;
      _answers.clear();
      _issues.clear();
      _issuesAnswered = false;
      _message = null;
    });
  }

  @override
  Widget build(BuildContext context) => AppPage(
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
      _ProgressHeader(step: _step),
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
      Text('No estimates yet.', style: TextStyle(color: context.colors.muted))
    else
      ..._history.map(
        (record) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Pressable(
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
                  Text(
                    record.finalPrice != null
                        ? 'RM ${record.finalPrice!.toStringAsFixed(0)}'
                        : record.estimatedPrice == null
                        ? 'Reappraise'
                        : 'RM ${record.estimatedPrice!.toStringAsFixed(0)}',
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
      ),
  ];

  List<Widget> _conditionStep() => [
    Row(
      children: [
        IconButton(
          tooltip: 'Back to device',
          onPressed: () => setState(() => _step = 0),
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
    const SizedBox(height: 12),
    Text(
      '${_answers.length + (_issuesAnswered ? 1 : 0)} of 8 answered',
      style: TextStyle(
        color: context.colors.muted,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    ),
    const SizedBox(height: 6),
    LinearProgressIndicator(
      value: (_answers.length + (_issuesAnswered ? 1 : 0)) / 8,
      minHeight: 5,
      borderRadius: BorderRadius.circular(AppRadii.md),
      backgroundColor: context.colors.line,
      color: AppColors.green,
    ),
    const SizedBox(height: 12),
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
    _question(
      number: '07',
      title: 'How is the battery?',
      keyName: 'battery',
      options: const [
        ('Healthy', 'healthy'),
        ('Reduced capacity', 'reduced'),
        ('Weak', 'weak'),
      ],
    ),
    Divider(height: 30, color: context.colors.line),
    const _FieldLabel('08', 'Does the device have any of these issues?'),
    const SizedBox(height: 10),
    Wrap(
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
          onSelected: (_) => setState(() {
            _issuesAnswered = true;
            _issues.clear();
          }),
        ),
      ],
    ),
    const SizedBox(height: 28),
    const _SectionHeader(
      title: 'Device photo',
      subtitle: 'Optional; helps with the later inspection.',
    ),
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
            label: Text(_photoBusy ? 'Preparing...' : 'Add photo'),
          ),
        ),
        if (_photo != null)
          IconButton(
            tooltip: 'Remove photo',
            onPressed: _submitting ? null : () => setState(() => _photo = null),
            icon: const Icon(AppIcons.close),
          ),
      ],
    ),
    if (_message != null) ...[
      const SizedBox(height: 14),
      Text(_message!, style: TextStyle(color: context.colors.red)),
    ],
    const SizedBox(height: 20),
    FilledButton.icon(
      key: const Key('get-buyback-estimate'),
      onPressed: _submitting ? null : _submit,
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

  Widget _question({
    required String number,
    required String title,
    required String keyName,
    required List<(String, String)> options,
  }) => Column(
    key: Key('question-$keyName'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Divider(height: 30, color: context.colors.line),
      _FieldLabel(number, title),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: options
            .map(
              (option) => ChoiceChip(
                label: Text(option.$1),
                selected: _answers[keyName] == option.$2,
                onSelected: (_) =>
                    setState(() => _answers[keyName] = option.$2),
              ),
            )
            .toList(),
      ),
    ],
  );

  List<Widget> _quoteStep() => [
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
    const SizedBox(height: 12),
    _EstimateResult(record: _result!),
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
        onPressed: _submitting ? null : _continueToPickup,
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
      onPressed: _submitting ? null : _startAnother,
      icon: const Icon(AppIcons.refresh),
      label: const Text('Appraise another device'),
    ),
  ];
}

class _ProgressHeader extends StatelessWidget {
  const _ProgressHeader({required this.step});
  final int step;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (var index = 0; index < 3; index++) ...[
        if (index > 0)
          Expanded(
            child: Container(
              height: 2,
              margin: const EdgeInsets.only(bottom: 17),
              color: step >= index ? AppColors.green : context.colors.line,
            ),
          ),
        Column(
          children: [
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: step >= index ? AppColors.green : context.colors.panel,
                shape: BoxShape.circle,
                border: Border.all(
                  color: step >= index ? AppColors.green : context.colors.line,
                ),
              ),
              child: step > index
                  ? const Icon(AppIcons.check, size: 18, color: Colors.white)
                  : Text(
                      '${index + 1}',
                      style: TextStyle(
                        color: step == index
                            ? Colors.white
                            : context.colors.muted,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
            ),
            const SizedBox(height: 6),
            Text(
              const ['Device', 'Condition', 'Quote'][index],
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
        style: TextStyle(
          color: context.colors.ink,
          fontSize: 21,
          fontWeight: FontWeight.w900,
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
      SizedBox(
        width: 28,
        child: Text(
          number,
          style: TextStyle(
            color: context.colors.green,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
      Expanded(
        child: Text(
          title,
          style: TextStyle(
            color: context.colors.ink,
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    ],
  );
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
          Text(
            'RM ${(record.finalPrice ?? record.estimatedPrice)!.toStringAsFixed(0)}',
            style: TextStyle(
              color: context.colors.green,
              fontSize: 34,
              fontWeight: FontWeight.w900,
            ),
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
              value: 'RM ${record.estimatedPrice!.toStringAsFixed(0)}',
            ),
          InfoRow(
            label: 'Model reference',
            value: 'RM ${record.referencePrice.toStringAsFixed(0)}',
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
          'FYP estimate in RM, not a guaranteed offer. The final buyback price is confirmed after physical inspection. Marketplace resale pricing is separate.',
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
    tilePadding: const EdgeInsets.symmetric(horizontal: 4),
    childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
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
