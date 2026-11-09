"""Generate an offline Android smoke entry outside the repository.

Uses real held-out photos from the separately stored research dataset. Photos
are embedded only in this QA entry/APK, never in the production asset bundle.
Run from the Flutter project with --target pointing at the generated main.dart.
"""
import argparse
import base64
import csv
import json
from pathlib import Path

from PIL import Image

ROOT = Path('F:/StudioProjects1/EcoCycle_Local_Artifacts/screen-model-android-2026-11-06')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('splits')
    args = parser.parse_args()
    rows = list(csv.DictReader(Path(args.splits).open(encoding='utf-8-sig')))
    samples = []
    for label in ('cracked', 'no_obvious_crack', 'not_screen'):
        candidates = [r for r in rows if r['label'] == label and r['split'] == 'holdout']
        for row in candidates:
            path = Path(row['filepath'])
            with Image.open(path) as im:
                if min(im.size) < 256:
                    continue
            samples.append({'label': label, 'name': path.name,
                            'base64': base64.b64encode(path.read_bytes()).decode()})
            break
        else:
            raise ValueError(f'No sufficiently large holdout image for {label}')
    ROOT.mkdir(parents=True, exist_ok=True)
    payload = json.dumps(samples)
    script = r'''import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:ecocycle/src/services/screen_photo_analyzer.dart';
import 'package:ecocycle/src/screens/customer/appraisal_page.dart' show prepareAppraisalScreenPhoto;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: SmokePage()));
}
class SmokePage extends StatefulWidget {
  const SmokePage({super.key});
  @override
  State<SmokePage> createState() => _SmokePageState();
}
class _SmokePageState extends State<SmokePage> {
  final results = <Map<String, dynamic>>[];
  String status = 'Running actual Android TensorFlow Lite inference...';
  @override
  void initState() { super.initState(); run(); }
  Future<void> run() async {
    try {
      final samples = jsonDecode(r"""__PAYLOAD__""") as List;
      final analyzer = createScreenPhotoAnalyzer();
      for (final sample in samples) {
        final watch = Stopwatch()..start();
        final jpeg = await compute(prepareAppraisalScreenPhoto, base64Decode(sample['base64']));
        final result = await analyzer.analyze(jpeg, category: 'Smartphone');
        final row = <String, dynamic>{'name':sample['name'], 'label':sample['label'],
          'prediction':result.prediction, 'confidence':result.confidence,
          'model_version':result.modelVersion, 'image_sha256':result.imageSha256,
          'reason':result.reason, 'elapsed_ms':watch.elapsedMilliseconds};
        debugPrint('ECO_SCREEN_SMOKE:${jsonEncode(row)}');
        setState(() => results.add(row));
      }
      final valid = results.every((r) => r['model_version'] != 'unavailable') &&
          results.any((r) => r['confidence'] != null);
      status = valid ? 'Native model ran on all 3 held-out photos.' : 'Native smoke check FAILED.';
      debugPrint('ECO_SCREEN_SMOKE_DONE:${jsonEncode({'native_model_loaded':valid})}');
    } catch (error) {
      status = 'FAILED: $error';
      debugPrint('ECO_SCREEN_SMOKE_ERROR:$error');
    }
    if (mounted) setState(() {});
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Offline model QA · no Supabase writes')),
    body: ListView(padding: const EdgeInsets.all(16), children: [Text(status),
      for(final row in results) Card(child: Padding(padding: const EdgeInsets.all(12),
        child: SelectableText(const JsonEncoder.withIndent('  ').convert(row)))),
    ]),
  );
}
'''.replace('__PAYLOAD__', payload)
    (ROOT / 'main.dart').write_text(script, encoding='utf-8')
    (ROOT / 'input_manifest.json').write_text(json.dumps([
        {k:v for k,v in s.items() if k != 'base64'} for s in samples
    ], indent=2), encoding='utf-8')
    print(ROOT / 'main.dart')


if __name__ == '__main__':
    main()
