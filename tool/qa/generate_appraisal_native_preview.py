"""Generate an external, offline AppraisalPage app using the REAL analyzer.

This script only writes source/assets and instructions. It never starts Flutter,
Gradle, adb, native inference, training, or a dependency installer. Run it AFTER
the parent has copied the intended model + metadata, then build the external app.
Example (from the repository root):
  python -B tool/qa/generate_appraisal_native_preview.py --sample F:/photos/front.jpg
"""

import argparse
import base64
from datetime import datetime
import hashlib
import json
from pathlib import Path
import re
import shutil
from urllib.parse import urljoin


REPO = Path(__file__).resolve().parents[2]
ARTIFACTS = REPO.parent / "EcoCycle_Local_Artifacts"
MAX_SAMPLE_BYTES = 12 * 1024 * 1024

DART = r'''// Generated offline QA entry. Production AppraisalPage and real native ML.
// Catalog/quote are fixtures. No Supabase initialization, credentials or writes.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/models/screen_photo_check.dart';
import 'package:ecocycle/src/screens/customer/appraisal_page.dart';
import 'package:ecocycle/src/services/appraisal_store.dart';
import 'package:ecocycle/src/services/screen_photo_analyzer.dart';
import 'package:ecocycle/src/theme/app_theme.dart';

const _payload = '__SAMPLES_BASE64__';
final _samples = (jsonDecode(utf8.decode(base64Decode(_payload))) as List)
    .cast<Map<String, dynamic>>();

Directory get _output => Directory('${Directory.systemTemp.path}/appraisal-native-preview');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) => debugPrint('ECO_NATIVE_UI_ERROR: ' + details.exceptionAsString());
  runApp(const NativeAppraisalPreview());
}

/// Fixture catalog and a constant DEMO amount, never a production pricing rule.
class OfflinePreviewStore implements AppraisalStore {
  static const device = AppraisalCatalogItem(
    referenceId: -1, category: 'Smartphone', brand: 'Offline demo',
    model: 'Sample phone', capacity: '128GB', tradeInReferenceRm: 1000,
  );

  @override
  Future<List<String>> brands(String category) async =>
      category == 'Smartphone' ? [device.brand] : [];
  @override
  Future<List<String>> models({required String category, required String brand,
      required String query}) async => category == device.category &&
      brand == device.brand && device.model.toLowerCase().contains(query.toLowerCase())
      ? [device.model] : [];
  @override
  Future<List<AppraisalCatalogItem>> variants({required String category,
      required String brand, required String model}) async =>
      category == device.category && brand == device.brand && model == device.model
      ? [device] : [];
  @override
  Future<AppraisalRecord> savedAppraisal(String id) async => throw StateError('No saved estimates in this preview');
  @override
  Future<List<AppraisalRecord>> recent({int limit = 5, int offset = 0}) async => [];
  @override
  Future<AppraisalRecord> preview(AppraisalSubmission submission) async {
    debugPrint('ECO_NATIVE_PREVIEW_QUOTE:${jsonEncode({
      'offline_fixture': true, 'saved': false,
      'screen_answer': submission.answers.screenCondition,
      'image_check': submission.imageCheck?.toJson(),
    })}');
    return AppraisalRecord(
      appraisalId: '', deviceName: 'OFFLINE DEMO · ${device.displayName}',
      status: 'estimated', estimatedPrice: 1000, finalPrice: null,
      referencePrice: 1000, grade: 'DEMO', factor: 1, ruleVersion: 0,
      appraisedAt: DateTime.now(), adminNote: 'Constant offline fixture amount.',
      conditionAnswers: {'screen_condition': submission.answers.screenCondition},
    );
  }
  @override
  Future<AppraisalRecord> submit(AppraisalSubmission submission) async =>
      throw const AppraisalException('Offline preview: saving is disabled. No data was sent.');
}

/// Observes real results, unchanged. No invented prediction, score or fallback.
class RecordingNativeAnalyzer implements ScreenPhotoAnalyzer {
  final ScreenPhotoAnalyzer _delegate = createScreenPhotoAnalyzer();
  final List<Map<String, dynamic>> results = [];
  String sampleName = '';

  @override
  Future<ScreenPhotoResult> analyze(Uint8List jpeg, {required String category}) async {
    final name = sampleName;
    final watch = Stopwatch()..start();
    final result = await _delegate.analyze(jpeg, category: category);
    final row = <String, dynamic>{
      'sample': name, 'category': category, 'prediction': result.prediction,
      'confidence': result.confidence, 'model_version': result.modelVersion,
      'image_sha256': result.imageSha256, 'reason': result.reason,
      'elapsed_ms': watch.elapsedMilliseconds,
      // A quality-gate result can name a model without running the interpreter.
      'native_score_returned': result.modelVersion != 'unavailable' && result.confidence != null,
    };
    results.add(row);
    debugPrint('ECO_NATIVE_PREVIEW_RESULT:${jsonEncode(row)}');
    try {
      await _output.create(recursive: true);
      await File('${_output.path}/results.json').writeAsString(
        const JsonEncoder.withIndent('  ').convert(results));
    } catch (error) {
      // Logging must not change what the real analyzer returned to the page.
      debugPrint('ECO_NATIVE_PREVIEW_LOG_ERROR:$error');
    }
    return result;
  }
}

class NativeAppraisalPreview extends StatefulWidget {
  const NativeAppraisalPreview({super.key});
  @override
  State<NativeAppraisalPreview> createState() => _NativeAppraisalPreviewState();
}

class _NativeAppraisalPreviewState extends State<NativeAppraisalPreview> {
  final _captureKey = GlobalKey();
  final _navigator = GlobalKey<NavigatorState>();
  final _store = OfflinePreviewStore();
  final _analyzer = RecordingNativeAnalyzer();
  bool _dark = false;
  bool _capturing = false;
  int _captureSequence = 0;
  String? _notice;

  Future<Uint8List?> _chooseSample() async {
    final context = _navigator.currentContext!;
    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Offline sample photo'),
        children: [
          for (final sample in _samples)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, sample),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(sample['name'] as String),
              ),
            ),
        ],
      ),
    );
    if (selected == null || !mounted) return null;
    try {
      final original = base64Decode(selected['base64'] as String);
      // The actual camera/gallery normalization: orientation, max 1280,
      // JPEG quality 85 and metadata removal. No Python-side crop or resize.
      // QA entry intentionally exercises the production preprocessing test hook.
      // ignore: invalid_use_of_visible_for_testing_member
      final jpeg = await compute(prepareAppraisalScreenPhoto, original);
      if (jpeg.lengthInBytes > 4194304) {
        throw StateError('Prepared JPEG exceeds 4 MB.');
      }
      if (!mounted) return null;
      await precacheImage(MemoryImage(jpeg), _navigator.currentContext!);
      _analyzer.sampleName = selected['name'] as String;
      debugPrint('ECO_NATIVE_PREVIEW_SAMPLE:${jsonEncode({
        'sample': selected['name'], 'original_sha256': selected['sha256'],
        'prepared_bytes': jpeg.lengthInBytes,
      })}');
      return jpeg;
    } catch (error) {
      if (mounted) {
        setState(() => _notice = 'Sample could not be opened: $error');
      }
      return null;
    }
  }

  Future<void> _captureThemes() async {
    if (_capturing) return;
    final originalTheme = _dark;
    setState(() { _capturing = true; _notice = null; });
    final stamp = '${DateTime.now().millisecondsSinceEpoch}-${++_captureSequence}';
    try {
      await _output.create(recursive: true);
      for (final dark in [false, true]) {
        setState(() => _dark = dark);
        await WidgetsBinding.instance.endOfFrame;
        await Future<void>.delayed(const Duration(milliseconds: 350));
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        final boundary = _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final name = '$stamp-${dark ? 'dark' : 'light'}.png';
          await File('${_output.path}/$name').writeAsBytes(bytes!.buffer.asUint8List());
          debugPrint('ECO_NATIVE_PREVIEW_CAPTURE:${jsonEncode({'file': name})}');
        } finally {
          image.dispose();
        }
      }
      final snapshot = {
        'offline_fixture': true,
        'sample_names': _samples.map((s) => s['name']).toList(),
        'analyzer_results': _analyzer.results,
        'captures': ['$stamp-light.png', '$stamp-dark.png'],
      };
      await File('${_output.path}/$stamp.json').writeAsString(
        const JsonEncoder.withIndent('  ').convert(snapshot));
      if (mounted) {
        setState(() => _notice = 'Saved light + dark captures. Use pull_captures.py on the host.');
      }
    } catch (error) {
      debugPrint('ECO_NATIVE_PREVIEW_CAPTURE_ERROR:$error');
      if (mounted) {
        setState(() => _notice = 'Capture failed: $error');
      }
    } finally {
      if (mounted) {
        setState(() { _dark = originalTheme; _capturing = false; });
      }
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: _navigator,
    debugShowCheckedModeBanner: false,
    title: 'Offline native appraisal QA',
    theme: AppTheme.light, darkTheme: AppTheme.dark,
    themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
    builder: (context, child) => Stack(children: [
      RepaintBoundary(key: _captureKey, child: child!),
      // QA controls sit above Navigator, so capture also works with the genuine
      // mismatch modal open. They are outside the captured production surface.
      Positioned(
        top: MediaQuery.paddingOf(context).top + 4, right: 8,
        child: Material(color: Colors.transparent, child: Row(children: [
          IconButton(
            onPressed: _capturing ? null : () => setState(() => _dark = !_dark),
            icon: Icon(_dark ? Icons.light_mode : Icons.dark_mode)),
          IconButton(
            onPressed: _capturing ? null : _captureThemes,
            icon: const Icon(Icons.photo_camera_outlined)),
        ])),
      ),
      if (_notice != null && !_capturing) Positioned(
        left: 8, right: 8, bottom: MediaQuery.paddingOf(context).bottom + 8,
        child: Material(color: Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(12), child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [Expanded(child: Text(_notice!)),
              IconButton(
                onPressed: () => setState(() => _notice = null), icon: const Icon(Icons.close)),
            ]),
          )),
      ),
    ]),
    home: Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        title: const Text('Offline QA · real native check\nDemo catalog / quote · no Supabase',
          style: TextStyle(fontSize: 12, height: 1.4)),
        actions: const [SizedBox(width: 104)],
      ),
      body: Platform.isAndroid
        ? AppraisalPage(store: _store, photoAnalyzer: _analyzer, choosePhoto: _chooseSample)
        : const Center(child: Padding(padding: EdgeInsets.all(24), child: Text(
            'Run this preview on Android. The production analyzer does not run '
            'native screen inference on Windows, iOS or web. No substitute result is used.'))),
    ),
  );
}
'''

PULL = r'''"""Pull debug-app captures with adb, without binary shell redirection."""
import argparse
import io
from pathlib import Path
import subprocess
import tarfile

parser = argparse.ArgumentParser()
parser.add_argument('--serial', help='adb device serial when more than one is connected')
parser.add_argument('--adb', default='adb')
args = parser.parse_args()
command = [args.adb] + (['-s', args.serial] if args.serial else [])
cache_dir = next((name for name in ('cache', 'code_cache')
    if subprocess.run(command + ['shell', 'run-as', '__APP_ID__',
        'test', '-d', name + '/appraisal-native-preview'],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE).returncode == 0), None)
if cache_dir is None:
    raise FileNotFoundError('No native captures found. Capture the UI first.')
command += ['exec-out', 'run-as', '__APP_ID__', 'tar', '-C', cache_dir,
            '-cf', '-', 'appraisal-native-preview']
result = subprocess.run(command, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
output = Path(__file__).resolve().parent / 'captures'
output.mkdir(exist_ok=True)
with tarfile.open(fileobj=io.BytesIO(result.stdout)) as archive:
    for member in archive.getmembers():
        name = Path(member.name)
        if not member.isfile() or member.issym() or member.islnk():
            continue
        if name.is_absolute() or '..' in name.parts:
            raise ValueError('Unsafe archive path')
        if name.suffix not in ('.png', '.json'):
            continue
        target = output / name.name
        data = archive.extractfile(member).read()
        if target.exists() and target.read_bytes() != data:
            if target.name != 'results.json':
                raise FileExistsError(target)
            target = output / 'results-latest.json'
        target.write_bytes(data)
        print(target)
'''


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sample_record(path: Path) -> dict:
    path = path.expanduser().resolve(strict=True)
    if not path.is_file() or not 0 < path.stat().st_size <= MAX_SAMPLE_BYTES:
        raise ValueError(f"Sample must be a file of at most 12 MB: {path}")
    data = path.read_bytes()
    return {"name": path.name, "path": str(path), "sha256": sha256(data),
            "bytes": len(data), "base64": base64.b64encode(data).decode("ascii")}


def write_package_config(app: Path) -> None:
    """Allow static Dart analysis now; the parent still runs pub get before build."""
    source = REPO / ".dart_tool/package_config.json"
    if not source.is_file():
        return
    config = json.loads(source.read_text(encoding="utf-8"))
    for package in config["packages"]:
        package["rootUri"] = (app.as_uri() + "/" if package["name"] == "ecocycle"
                              else urljoin(source.parent.as_uri() + "/", package["rootUri"]))
    destination = app / ".dart_tool/package_config.json"
    destination.parent.mkdir(parents=True)
    destination.write_text(json.dumps(config, indent=2), encoding="utf-8")


def generate(samples: list[Path], output: Path, model_dir: Path) -> Path:
    output = output.expanduser().resolve()
    artifact_root = ARTIFACTS.resolve()
    if output == artifact_root or not output.is_relative_to(artifact_root):
        raise ValueError(f"Output must be a task subfolder under {artifact_root}")
    if output.exists():
        raise FileExistsError(f"Choose a new output directory; existing artifacts are preserved: {output}")
    sample_rows = [sample_record(path) for path in samples]
    if len({row['name'] for row in sample_rows}) != len(sample_rows):
        raise ValueError("Sample basenames must be unique so screenshots/results identify the source")
    model_dir = model_dir.resolve(strict=True)
    model = (model_dir / "screen_damage.tflite").read_bytes()
    metadata_bytes = (model_dir / "screen_damage_metadata.json").read_bytes()
    metadata = json.loads(metadata_bytes)
    model_hash = sha256(model)
    if not metadata.get("model_version"):
        raise ValueError("Model metadata must identify model_version")
    if metadata.get("model_sha256") != model_hash:
        raise ValueError("Model/metadata SHA256 mismatch: copy the intended matching pair first")
    page_bytes = (REPO / "lib/src/screens/customer/appraisal_page.dart").read_bytes()
    page = page_bytes.decode("utf-8")
    if "Uint8List prepareAppraisalScreenPhoto(" not in page:
        raise ValueError("AppraisalPage must expose its current prepareAppraisalScreenPhoto helper")
    gradle_file = REPO / "android/app/build.gradle.kts"
    gradle = gradle_file.read_text(encoding="utf-8")
    app_id_match = re.search(r'applicationId\s*=\s*"([A-Za-z0-9_.]+)"', gradle)
    if not app_id_match:
        raise ValueError("Cannot find Android applicationId in build.gradle.kts")
    app_id = app_id_match.group(1) + ".nativepreview"
    namespace_match = re.search(r'namespace\s*=\s*"([A-Za-z0-9_.]+)"', gradle)
    if not namespace_match:
        raise ValueError("Cannot find Android namespace in build.gradle.kts")
    old_namespace = namespace_match.group(1)
    namespace = old_namespace + ".nativepreview"
    activities = list((REPO / "android/app/src/main").rglob("MainActivity.kt"))
    activities += list((REPO / "android/app/src/main").rglob("MainActivity.java"))
    if len(activities) != 1:
        raise ValueError("Expected one Android MainActivity for the external namespace")
    activity = activities[0]
    activity_source = activity.read_text(encoding="utf-8")
    activity_source, changed = re.subn(
        rf'(?m)^package\s+{re.escape(old_namespace)}(?=\s|;|$)',
        f"package {namespace}", activity_source, count=1)
    if changed != 1:
        raise ValueError("MainActivity package does not match the production namespace")

    app = output / "app"
    app.mkdir(parents=True)
    ignored = shutil.ignore_patterns(
        "build", ".gradle", ".cxx", "local.properties", "key.properties", "*.jks", "*.keystore")
    for name in ("lib", "android", "assets"):
        shutil.copytree(REPO / name, app / name, ignore=ignored)
    for name in ("pubspec.yaml", "pubspec.lock", "analysis_options.yaml", ".metadata"):
        source = REPO / name
        if source.is_file():
            shutil.copy2(source, app / name)
    # This is an external snapshot; neither the repo's source nor bundle changes.
    destination_models = app / "assets/models"
    destination_models.mkdir(parents=True, exist_ok=True)
    (destination_models / "screen_damage.tflite").write_bytes(model)
    (destination_models / "screen_damage_metadata.json").write_bytes(metadata_bytes)
    for name in ("training_attribution.json",):
        source = model_dir / name
        if source.is_file():
            shutil.copy2(source, destination_models / name)
        elif name == "training_attribution.json" and (destination_models / name).exists():
            # Do not pair an older model's attribution with an alternate bundle.
            (destination_models / name).unlink()
    gradle = gradle[:app_id_match.start(1)] + app_id + gradle[app_id_match.end(1):]
    gradle = re.sub(r'(namespace\s*=\s*")[A-Za-z0-9_.]+(")',
                    lambda match: match[1] + namespace + match[2], gradle, count=1)
    (app / "android/app/build.gradle.kts").write_text(gradle, encoding="utf-8")
    (app / activity.relative_to(REPO)).write_text(activity_source, encoding="utf-8")
    manifest_file = app / "android/app/src/main/AndroidManifest.xml"
    manifest = manifest_file.read_text(encoding="utf-8")
    manifest = re.sub(r'android:label="[^"]*"', 'android:label="EcoCycle Native QA"', manifest, count=1)
    manifest_file.write_text(manifest, encoding="utf-8")

    embedded = [{k: v for k, v in row.items() if k != "path"} for row in sample_rows]
    payload = base64.b64encode(json.dumps(embedded).encode("utf-8")).decode("ascii")
    (app / "lib/main.dart").write_text(DART.replace("__SAMPLES_BASE64__", payload), encoding="utf-8")
    (output / "pull_captures.py").write_text(PULL.replace("__APP_ID__", app_id), encoding="utf-8")
    write_package_config(app)
    manifest_data = {
        "generated_at": datetime.now().astimezone().isoformat(),
        "source_repo": str(REPO), "source_page_sha256": sha256(page_bytes),
        "model_source": str(model_dir), "model_version": metadata["model_version"],
        "model_sha256": model_hash, "android_application_id": app_id,
        "android_namespace": namespace,
        "samples": [{k: v for k, v in row.items() if k != "base64"} for row in sample_rows],
        "native_inference_run_by_generator": False,
    }
    (output / "input_manifest.json").write_text(json.dumps(manifest_data, indent=2), encoding="utf-8")
    instructions = f"""OFFLINE NATIVE APPRAISAL PREVIEW — PREPARED SOURCE, NOT A MODEL RESULT

External app: {app}
Entry: {app / 'lib/main.dart'}
Android application ID: {app_id} (separate from the production app)
Android namespace/MainActivity package: {namespace} (external copy only)
Model snapshot: {metadata['model_version']}
Model SHA256: {model_hash}

The generator did not build, install, invoke Flutter, or run native inference.
Only catalog and quote data are fixtures; the analyzer delegates unmodified to
createScreenPhotoAnalyzer(). No Supabase initialization, login or writes occur.
The fixed RM 1000 / Grade DEMO preview is not a valuation. Saving is disabled.

PARENT BUILD — do this only after other Flutter/native work has finished:
1. The model and metadata were copied at GENERATION time. If the improved model
   changes, regenerate into a NEW output folder after copying its matching pair,
   or pass --model-dir to that improved bundle. Do not mix model/metadata versions.
2. In PowerShell:
   Set-Location -LiteralPath '{str(app).replace("'", "''")}'
   flutter pub get
   flutter build apk --debug
3. Install the resulting external app/build/app/outputs/flutter-apk/app-debug.apk
   on an Android device/emulator. Android is required by the current analyzer.
   Example: adb -s YOUR_SERIAL install -r build/app/outputs/flutter-apk/app-debug.apk
   Open 'EcoCycle Native QA'. All source, assets and build output stay external.

REAL PAGE WALKTHROUGH:
- Select Phone > Offline demo > Sample phone > 128GB > Continue to condition.
- Answer every question yourself. Use the screen answer you want to compare.
- Add photo opens the embedded sample chooser. Select your photo, confirm that
  it shows the full front, then Check screen photo. Samples use the production
  orientation/resize/JPEG-85/metadata-removal function before native analysis.
- Read the actual result. No prediction/confidence is forced. Inconclusive or
  model_version=unavailable is a genuine runtime outcome, not a successful score.
- At the photo result, use the top-right camera icon to save BOTH light/dark
  captures of the current viewport. The moon/sun icon toggles theme manually.
- Get buyback estimate opens the real confirmation modal only if warranted.
  While that modal is open, the same QA camera icon captures it in both themes.
  If the result is consistent, do not fabricate a mismatch for a screenshot.
- Repeat Add/Replace with other samples. Scroll manually before each capture.

EXPORT (after captures, with the debug app installed):
   python -B '{str(output / 'pull_captures.py').replace("'", "''")}' --serial YOUR_SERIAL
This uses adb run-as + binary-safe tar transfer, writes only under this external
folder's captures/, and does not start a build or run inference. Device cache
may be cleared by reinstall/OS cleanup, so export captures before uninstalling.
results.json and per-capture JSON retain the real prediction, score, model
version, prepared-image SHA256, reason and elapsed time. Native score returned
is false for unavailable or pre-inference quality rejection. Logcat prefixes:
ECO_NATIVE_PREVIEW_RESULT, ECO_NATIVE_PREVIEW_CAPTURE, ECO_NATIVE_PREVIEW_QUOTE.

GUIDE REVIEW (existing light/dark captures, not new native captures):
Labels, card contrast, collapsed guidance and modal decisions remain clear.
The small authorized photo-guidance update suggests switching the screen off
if safe to hide patterned wallpaper, while retaining separate glare advice and
stating that a photo cannot confirm intact glass or display function.
Never remove damaged glass or require unsafe power.

The preview validates native wiring/UI with the supplied photos, not accuracy
on unseen devices. No native run or new model accuracy claim is made here.
"""
    (output / "INSTRUCTIONS.txt").write_text(instructions, encoding="utf-8")
    return output


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sample", type=Path, action="append", required=True,
                        help="Local photo path; repeat to embed several samples")
    parser.add_argument("--output", type=Path, default=ARTIFACTS /
                        f"appraisal-native-preview-{datetime.now():%Y-%m-%d-%H%M%S}",
                        help="New external task directory (existing directories are refused)")
    parser.add_argument("--model-dir", type=Path, default=REPO / "assets/models",
                        help="Folder with the intended matching model/metadata pair")
    args = parser.parse_args()
    try:
        output = generate(args.sample, args.output, args.model_dir)
    except (OSError, ValueError, KeyError) as error:
        parser.exit(2, f"Generation stopped: {error}\n")
    print(f"External app: {output / 'app'}")
    print(f"Entry: {output / 'app/lib/main.dart'}")
    print(f"Instructions: {output / 'INSTRUCTIONS.txt'}")
    print("Source generation only. No Flutter build/native inference was started.")


if __name__ == "__main__":
    main()
