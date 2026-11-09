# Experimental phone screen crack pipeline

This directory contains scripts and documentation only. All environments, data,
cached pretrained weights, downloaded wheels, logs, snapshots and trained models
belong under `F:/StudioProjects1/EcoCycle_AI/screen_damage`. These scripts reject
data/output paths outside that root. They never edit Dart, pubspec, pricing, app
assets, or automatically copy/export weights into the repository.

This is a **small noncommercial research pilot**, not a production screen grader.
`no_obvious_crack` does not establish intact glass or a functioning display.
Class scores are not calibrated probabilities of physical condition. A photo
advisory must never change a price, grade, user answer or acceptance decision.

## Current result: v3, frozen 2026-11-06

**Current model:** `screen_crack_v3_mnv2_05_ft_20261106`, an explicitly experimental
FYP/academic possible-crack advisory. Intact advice is disabled. The parent task
owns any reviewed app copy and new Android smoke test; this pipeline does neither.

- Model: `F:/StudioProjects1/EcoCycle_AI/screen_damage/models/screen_crack_v3_mnv2_05_ft_20261106/screen_damage.tflite`
- Metadata: same directory, `screen_damage_metadata.json`
- Frozen dataset: `F:/StudioProjects1/EcoCycle_AI/screen_damage/datasets/screen_damage_v3_grouped_20261106`
- Report: `F:/StudioProjects1/EcoCycle_AI/screen_damage/results/screen_crack_v3_mnv2_05_ft_20261106/evaluation/REPORT.md`
- Complete evidence: the same results directory contains code/environment snapshots,
  manifests, validation threshold audit, training histories and per-image predictions.

**Selected checkpoint: `head_warmup`, epoch 10, MobileNetV2 alpha 0.5.** The
optional fine-tune stage actually ran 196 batches over four epochs and changed
upper convolution weights, with all BN/lower weights verified frozen. It did
not improve validation loss, so those updates were **not retained in the final
model**. The final backbone is the frozen ImageNet backbone with its trained
classifier. The directory's `_ft_` denotes the attempted workflow, not a claim
that the selected checkpoint contains fine-tuned backbone weights.

The validation-only threshold is frozen at **0.573016881942749** for `cracked`;
`no_obvious_crack` and `not_screen` are1.01 (disabled as advisories). The threshold
is not calibrated confidence. The fresh holdout was evaluated once after the
model/policy freeze, with the following actual advisory results:

| Fresh reviewed input | Crack alerts | Meaning |
| --- | ---: | --- |
| Cracked fronts | 9 / 10 | 90% recall on this tiny selected subset |
| No-obvious-crack fronts | 1 / 10 | One false alert |
| Invalid inputs | 2 / 10 | Two false alerts |

There were12 alerts, of which9 were correct, and18 inconclusive results on30
photos in29 groups. No quality gate rejected these photos. This is not reliable
general OOD rejection, an intact-screen certification or production validation.
The cohorts differ from v2; do not present a controlled before/after comparison.
No weights or thresholds were changed after this evaluation. This holdout is
now consumed and cannot support another independent tuning iteration.

Model SHA256: `df5665121bac40893c49fbe4fcec820e117c3f304be63c35fdec251cefcf08d6`

Metadata SHA256: `2d6f28f99fb228dc22aeaceb1af662581f811d83bc8925500a5862e921e10267`

### Reproduce v3 training in a new external run

Use the exact saved training code and environment lock. This command repeats the
development procedure, including validation's warmup-versus-fine-tune selection;
it is not authorization to rerun or retune against the consumed holdout. Pick
a new unused version name for every reproduction. Existing artifacts refuse
overwrites.

```powershell
$aiRoot = 'F:/StudioProjects1/EcoCycle_AI/screen_damage'
$aiPython = "$aiRoot/.venv/Scripts/python.exe"
$aiOriginalRun = "$aiRoot/results/screen_crack_v3_mnv2_05_ft_20261106"
& $aiPython -B "$aiOriginalRun/code/train.py" `
  --dataset "$aiRoot/datasets/screen_damage_v3_grouped_20261106" `
  --model-version screen_crack_v3_reproduction_01 --alpha 0.5 `
  --epochs 30 --patience 6 --batch-size 8 --augmentation-views 3 `
  --finetune-epochs 15 --finetune-from-block 13 --finetune-learning-rate 1e-5 `
  --finetune-patience 4 --max-training-seconds 600 `
  --balance-source-families --advisory-policy crack-only --development-only
```

`--development-only` marks a reproduction as ineligible to consume a holdout;
it does not change the fitting algorithm. `environment.lock.txt` beside `code/`
records the exact packages. Frozen data-preparation commands are in the v3
section below. **V2 seed, r3 strict-policy and `screen_crack_pilot_v1_20261106`
sections below are historical evidence, not current model recommendations.**

## Environment

Use the existing external Python 3.12 venv. Coordinate with an active installer;
do not start a second installer. The implementation was exercised with TF 2.20.0,
Keras 3.11.3, NumPy 2.2.6, Pillow 11.3.0, ImageHash 4.3.2 and SciPy 1.16.3. Every
successful training run writes the full resolved `environment.lock.txt`, OS,
Python version, code snapshot and code SHA256s. For a fresh external environment,
install from a completed run's lock to reproduce its transitive dependencies.

```powershell
$aiRoot = 'F:/StudioProjects1/EcoCycle_AI/screen_damage'
$aiPython = "$aiRoot/.venv/Scripts/python.exe"
& $aiPython -B -c "import tensorflow as tf; print(tf.__version__)"
& $aiPython -m pip check
& $aiPython -B tool/ai/test_pipeline.py
```

The optional `download_tensorflow.py` fetches the official CPython 3.12 Windows
TF 2.20 wheel into `.wheels`, resumes partial transfers, and verifies the full
SHA256 against the official PyPI release API. It does not run pip. Do not install
an incomplete or mismatched wheel. The recorded PyPI response is retained next
to the wheel. Its transfer progress is printed while Windows may still report
the open file's size as zero. No app/runtime dependency is modified by it.

## Reviewed data contract

Supply a UTF-8 CSV with required columns:

| Column | Meaning |
| --- | --- |
| `filepath` | Actual local original image; absolute or relative to this CSV |
| `label` | `no_obvious_crack`, `cracked`, optional `not_screen` |
| `group_id` | Global identity linking the same device/session/near duplicates across all labels and sources |
| `source` | Exact key in provenance JSON's `sources` map |
| `license` | Exact reviewed license identifier matching the source record |

Unknown labels/licenses or missing evidence fail closed. Rows labeled
`ambiguous`/`exclude`, or with an ambiguous/excluded review status, are recorded
as exclusions and never trained. Explicit manual review is required; a source
folder named `good` or an object-detection phone box is not an intact-glass label.
Do not include synthetic/generated images or internet-scraped images without
the requested provenance. Extra columns (review notes, attribution, original
hashes, source family and original paths) are retained in the frozen manifest.

`provenance.json` has this structure (values below describe fields, not data):

```json
{
  "review": {
    "reviewer": "Who actually inspected the images",
    "completed_at_utc": "ISO 8601 timestamp",
    "policy": "Inclusion, ambiguity and label definitions",
    "grouping_method": "How physical devices and near duplicates were linked",
    "limitations": ["Unknown device identities, source artifacts, etc."]
  },
  "sources": {
    "source-id-used-in-csv": {
      "title": "Dataset or individual image title",
      "author": "Credited creator",
      "source_url": "https://primary-source.example/item",
      "download_url": "https://primary-source.example/versioned-download",
      "version": "Retrieved dataset/image version",
      "license": "CC-BY-4.0",
      "license_url": "https://creativecommons.org/licenses/by/4.0/",
      "license_evidence_path": "Local captured source metadata or license document",
      "retrieved_at_utc": "ISO 8601 timestamp",
      "archive_path": "Optional original local archive",
      "archive_sha256": "Required exact SHA256 when archive_path is present",
      "notes": "Attribution, transformation and provenance limitations"
    }
  }
}
```

Individual Commons files require their own authors, licenses, primary URLs and
local evidence. Country-specific licenses remain exactly identified; public
domain claims use recorded evidence, not an assumed CC0 designation. Publisher
license claims are evidence, not independent verification of chain of title.
ImageNet pretrained weights also have separate provenance; do not infer a
blanket commercial license from Keras's Apache-2.0 code license.

The historical v2 seed manifest is `research/seed_manifest_v2.csv`, with
`provenance_v2.json`. It has 104 inspected original photos: 42 no-obvious-crack,
40 cracked, 22 rear/side phone negatives. 64 Axon photos are CC-BY-NC-4.0 and
40 Commons photos have individual BY/SA/public-domain records. Raw Axon has
71 images plus one spreadsheet; 7 ambiguous images were excluded by research.
The older v1 cropped exports are superseded and must not be used. DataCluster
and mobile-images downloads remain uncurated reserves, not training data.

The researcher's `excluded_v1.csv`, `duplicate_candidates_v1.json`,
`SCREEN_DATA_RESEARCH.txt` and `HANDOFF_TO_ML_AGENT.txt` retain upstream decisions.
Current data is too small and source-confounded to establish production quality.
`not_screen` covers rear/side phones only: it is not a general OOD benchmark.

## Historical v2 dataset preparation

From the repository root:

```powershell
& $aiPython -B tool/ai/prepare_dataset.py `
  --manifest "$aiRoot/research/seed_manifest_v2.csv" `
  --provenance "$aiRoot/research/provenance_v2.json" `
  --dataset-id seed_v2_grouped_20261106 --allow-noncommercial
```

The explicit noncommercial flag permits this research run; it is not deployment
approval. Preparation copies the input CSV/provenance, source license evidence,
normalized manifest, SHA256/pixel hashes, duplicate merges, exclusions, counts
and immutable `splits.csv` into `datasets/<dataset-id>`. It refuses overwrites.

Device groups are merged transitively with exact decoded-pixel duplicates and
pHash distance <=6. Identical photos with contradictory labels fail. Exact pixel
copies are deduplicated; non-identical near duplicates stay in the same split.
This can overgroup conservatively. It cannot authenticate device identities or
detect every crop, screenshot, reflection or re-encoding: manual review remains
essential. At least three independent groups per label are required.

Seed 20261106 allocates groups approximately 60/20/20 using class-count balance
only (4096 deterministic candidate allocations). It never looks at model
scores. Splits are frozen **before augmentation**. Do not reroll splits after
viewing validation or holdout results. A reroll/new directory is not a fresh
independent test set if it reuses inspected holdout images.

## Historical v2 train/export example and shared contract

```powershell
& $aiPython -B tool/ai/train.py `
  --dataset "$aiRoot/datasets/seed_v2_grouped_20261106" `
  --model-version screen_damage_mnv2_035_seed_v2_20261106_r3 `
  --alpha 0.35
```

Alpha `0.35` and `0.5` are supported; each experiment requires a unique version.
Choose architecture and any hyperparameters using training/validation only.
Do not compare candidates using holdout. Defaults are frozen ImageNet features,
global average pooling, dropout 0.25, L2 0.001 and a class-balanced softmax head,
Adam 0.001, batch16, <=50 epochs, patience8, and minimum validation cross-entropy
checkpointing. CPU features are cached externally. Training has three views per
image: original plus two seeded brightness/contrast/flip variations. No crop,
border removal or validation/holdout augmentation is performed. The train
command never reads holdout pixels. Hardware/dependency changes can affect
floating-point results; bit-identical cross-platform reproduction is not promised.

Camera-path approximation: apply EXIF orientation; limit longest side to1280;
JPEG quality85; decode RGB; stretch to224x224 bilinearly. Pillow and Dart image
codecs are not guaranteed pixel-identical; a real native-runtime test is still
required. Original black screenshot bars remain to match the agreed app path;
they are an explicit class/source confound, not a feature whose validity is known.

Exported TFLite contract:

| Item | Contract |
| --- | --- |
| Input | One float32 tensor `[1,224,224,3]`, RGB raw0..255 |
| Resize | Stretch bilinear; no letterbox, no border cropping |
| Normalization | `x/127.5-1` inside the graph; never normalize twice |
| Output | float32 softmax `[1,2]` or `[1,3]` |
| Label order | `no_obvious_crack`, `cracked`, optional `not_screen` |
| Required metadata | `model_version`, `labels`, `thresholds` map |
| Integrity metadata | `model_sha256` of the exact TFLite file |

TF2.20/Keras3 on Windows produced uninitialized TFLite resource variables when
converting SavedModel directly in the first attempt. Conversion therefore
freezes **actual trained weights** into graph constants before generating
float32 built-in TFLite ops, with no quantization/Optimize.DEFAULT. The export
must match Keras on every validation image with finite probabilities, identical
argmax and max absolute error <=1e-4. Failed runs retain their failure status
and must never be treated as reviewable model artifacts.

The model directory contains real `.keras`, SavedModel, frozen graph, `.tflite`,
metadata, artifact hashes and a model card. Results contain config, environment,
code snapshot, manifest/splits/provenance, cached features, training history,
pretrained weight source/hash, validation predictions/confusion/metrics,
threshold audit, and immutable `selection.json`.

## Advisory thresholds and rejection

Thresholds are chosen **only on eligible validation photos**, maximizing accepted
count while requiring >=5 examples and >=0.90 empirical precision for each
class. Ties choose the highest threshold. Small-sample Wilson intervals are
reported; empirical precision on five images is not a generalization guarantee.
Classes without evidence receive threshold1.01, which means disabled. Consumers
must not clamp it. Argmax `not_screen` always returns inconclusive.

Binary models disable both advisory classes, since binary softmax cannot verify
the input is a screen. Three-class models also disable screen advisories when
there are fewer than three eligible validation negative groups or any observed
validation negative false acceptance. These gates are conservative, incomplete
OOD handling, not evidence that arbitrary objects are reliably rejected.
Reference inference mirrors the app quality gates: prepared minimum side256,
mean-channel gray variance>=100, fraction of gray<7 or>248 <=0.92. These gates
catch some bad photos; they do not detect all glare, blur, screenshots or OOD.

`release_gate.approved` remains false regardless of a high metric. This pilot
needs independent target-device photos, broader negatives, source-held-out
work, clearer image rights and review before deployment. No automatic price
integration is part of the model or scripts.

## Historical v2 holdout evaluation example

```powershell
& $aiPython -B tool/ai/evaluate.py `
  --run "$aiRoot/results/screen_damage_mnv2_035_seed_v2_20261106_r3"
```

The evaluator checks dataset/model/metadata hashes and takes a dataset-wide
holdout lock before inference. Only one frozen candidate can consume a given
holdout. Completed evaluation is read-only/idempotent; an interrupted evaluation
can use `--resume` only with identical selection/model/metadata hashes. Never
delete the lock to compare candidates. Software cannot prevent deliberate data
reuse, so preserve the evaluation history when planning later experiments.

`results/<version>/evaluation/` includes exact probabilities and decisions per
image, class confusion, precision/recall/F1, raw argmax accuracy, advisory
coverage/selective accuracy, observed narrow negative false-acceptance rate,
source-family breakdown, group-bootstrap interval, report and file hashes.
Source breakdown is descriptive, not a source-held-out experiment. Correlated
photos, uncertain groups, small sample size and source artifacts limit every
metric. Do not quote development accuracy as test accuracy.

For a real external image:

```powershell
& $aiPython -B tool/ai/predict.py `
  --model-dir "$aiRoot/models/screen_damage_mnv2_035_seed_v2_20261106_r3" `
  --image "$aiRoot/research/path-to-reviewed-original.jpg"
```

This verifies model SHA256, applies the preparation/quality gates and reports
real scores plus an advisory or inconclusive decision. It never modifies prices.

## Historical first crack-only pilot and consumed external evaluation

The parent task separately created `models/screen_crack_pilot_v1_20261106`
using the exact r3 weight bytes, with `cracked=0.90` and other class thresholds
1.01. It is intentionally a **possible-crack-only** advisory requiring explicit
whole-front photo confirmation. Everything else is inconclusive, never an
intact-glass confirmation. The parent owns app asset copying and Android smoke
tests; the training/evaluation scripts here do not copy app assets.

The strict r3 holdout had already been evaluated when this pilot policy was
requested. Its original metadata, selection and holdout lock are preserved.
The pilot is a transparent post-evaluation policy change; do not cite the old
holdout as independent performance evidence for that policy. Its weight hash,
metadata hash, fixed thresholds and timestamp are in `pilot_selection.json`.
Do not alter the0.90 threshold after seeing the new external results.

The researcher independently curates a bounded DataCluster challenge without
seeing model predictions. Keep this set external and never train on it before
the frozen evaluation. Positive-only data can estimate crack recall, but cannot
establish specificity, real-use precision, intact judgment or general OOD
rejection. Uncertain negatives must be excluded, not relabeled from scores.

```powershell
& $aiPython -B tool/ai/prepare_dataset.py `
  --manifest "$aiRoot/research/external_evaluation_manifest.csv" `
  --provenance "$aiRoot/research/external_evaluation_provenance.json" `
  --dataset-id datacluster_external_v1 `
  --external-against "$aiRoot/datasets/seed_v2_grouped_20261106"

& $aiPython -B tool/ai/evaluate_external.py `
  --model-dir "$aiRoot/models/screen_crack_pilot_v1_20261106" `
  --dataset "$aiRoot/datasets/datacluster_external_v1"
```

External preparation preserves all reviewed rows for evaluation; there is no
fit, augmentation, random resplit or threshold search. It verifies provenance
and rejects exact/pixel/pHash/group overlap with the original frozen seed.
The evaluator verifies `pilot_selection.json`, takes a new dataset-specific
evaluation lock, records exact predictions and quality-gated decisions, and
writes recall/confusion/uncertainty/report and an evaluation code snapshot into
`results/screen_crack_pilot_v1_20261106/<external-dataset-id>/`. The original
seed holdout is neither reread for inference nor unlocked. Completed external
evaluation is idempotent; `--resume` is restricted to identical frozen artifacts.

Reference pilot inference requires `--confirmed-front-screen`. That flag records
an actual user confirmation; it is not an automated screen detector or a claim
that arbitrary photographs are safe inputs. Parent Android evidence is separate
from Python CPU/reference-interpreter evidence and must be labeled accordingly.

Completed external result (2026-11-06): the frozen0.90 policy flagged **8/20
cracked fronts**, with12 inconclusive. It also **falsely flagged3/4 invalid views**
(two rear/case views and one disassembled handset), leaving only1 inconclusive.
No quality gates rejected these24 photos. This is **40% crack advisory recall**
on this selected set, and a clear failure of automatic invalid-view rejection.
High softmax scores did not prevent those invalid-view false alarms. There were
no intact fronts, so intact-screen false-positive rate remains unknown. The
unmodified model/threshold must not be advertised as reliable general OOD
rejection or as an intact-screen classifier. Full-front human confirmation is a
scope restriction, not evidence that the model has solved this failure.

The definitive files are in
`F:/StudioProjects1/EcoCycle_AI/screen_damage/results/screen_crack_pilot_v1_20261106/datacluster_external_v1/`:
`REPORT.md`, `metrics.json`, `predictions.csv`, `confusion.json`,
`group_bootstrap.json`, `complete.json`, code/environment snapshots and
manifest/provenance. Model and metadata SHA256 remained unchanged. This set is
now consumed evaluation evidence; any future model or threshold development on
it needs a genuinely new evaluation set. The original strict-r3 holdout remains
locked and is not independent evidence for this post-holdout pilot policy.

## Bounded v3 fine-tuning iteration

The first pilot failed the new invalid-view challenge. A separately versioned
v3 iteration may use the old seed and consumed external challenge as development
data. Their historical audits/locks remain intact; neither is a new independent
test. Researcher-provided v3 splits must identify a genuinely fresh group-disjoint
holdout with cracked, no-obvious-crack and invalid inputs, with labels fixed
before any new model scores. The pipeline does not move prior data into a new
holdout by randomly rerolling splits.

`prepare_dataset.py --preassigned-splits` respects a CSV `split` column with
train/validation/holdout values and fails if merged device/duplicate groups
cross roles. Repeat `--prior-dataset` for both previously exposed prepared
datasets to reject exact/pixel/group/pHash matches in the new holdout. Original
source/license hashes, split roles and previous-use fields remain in the audit.

Optional fine-tuning is real gradient training of upper MobileNetV2 convolution
kernels, following head warmup. Alpha0.35,0.5,1.0 are supported. The bounded v3
plan is alpha0.5, blocks13–16 plus final convolution, batch8, Adam1e-5, <=15
fine-tune epochs, patience4, with a600-second training cap. Batch-normalization
parameters and moving statistics stay frozen; the base is called in inference
mode while gradients flow through trainable convolutions. Lower layers stay
frozen. The code asserts frozen-weight hashes did not change and records actual
upper-kernel changes. The head remains trainable. A low validation loss may
retain the warmup checkpoint rather than the fine-tuned one; this is reported.

`--balance-source-families` requires a source_family field and gives each class
equal total training weight, then each source family equal weight within its
class. Augmentation is training-only. The chosen checkpoint minimizes validation
cross-entropy across both stages. The wall-time cap is checked between batches
or warmup epochs; a running TensorFlow operation and final export can add time.
Warmup history, fine-tune history, before/after frozen-layer hashes, actual kernel
deltas, elapsed time and selected stage/epoch are saved. `--development-only`
marks mechanics prototypes and prevents them from consuming a fresh holdout.

```powershell
# Actual v3 manifest/provenance paths are supplied by the researcher at freeze.
& $aiPython -B tool/ai/prepare_dataset.py `
  --manifest "$aiRoot/research/v3/v3_manifest.csv" `
  --provenance "$aiRoot/research/v3/provenance_v3_training_schema.json" `
  --dataset-id screen_damage_v3_grouped_20261106 --allow-noncommercial `
  --preassigned-splits `
  --prior-dataset "$aiRoot/datasets/seed_v2_grouped_20261106" `
  --prior-dataset "$aiRoot/datasets/datacluster_external_v1"

& $aiPython -B tool/ai/train.py `
  --dataset "$aiRoot/datasets/screen_damage_v3_grouped_20261106" `
  --model-version screen_crack_v3_mnv2_05_ft_20261106 --alpha 0.5 `
  --epochs 30 --patience 6 --batch-size 8 --augmentation-views 3 `
  --finetune-epochs 15 --finetune-from-block 13 --finetune-learning-rate 1e-5 `
  --finetune-patience 4 --max-training-seconds 600 `
  --balance-source-families --advisory-policy crack-only
```

No app code, pubspec or assets are changed by this path.
The native contract remains float32 RGB224x224 raw0..255 with normalization
inside the model.

V3's frozen research metadata recorded day-level retrieval dates but omitted
the schema fields for exact request timestamps and two public-domain license
URLs. `normalize_provenance.py` produces a separate derived snapshot, retaining
the original JSON/hash, recording date precision truthfully, and using a Commons
description page only when its saved API evidence explicitly says Public domain.
It never substitutes CC0 or invents an exact retrieval time. The v3 snapshot
used for training is `provenance_v3_training_schema.json`; labels, image bytes,
roles and the original researcher freeze remain unchanged.

```powershell
# Run only if this derived snapshot does not already exist.
& $aiPython -B tool/ai/normalize_provenance.py `
  --input "$aiRoot/research/v3/provenance_v3.json" `
  --output "$aiRoot/research/v3/provenance_v3_training_schema.json"
```

Crack-only policy selection is validation-only: maximize accepted examples
subject to >=5 accepted, >=0.90 empirical precision and0 accepted invalid views,
then use the highest threshold among tied coverages. Three eligible negative
groups remain a minimum data gate, not a statistical generalization guarantee.
This searches for a higher feasible threshold rather than disabling a class
solely because a lower candidate threshold accepts an invalid image. No eligible
threshold means disabled. Freeze metadata/model hashes before invoking the
fresh holdout evaluator; never retune using its results. The previous pilot's
0.90 threshold is not automatically reused for a new model.

## Technical references

- [TensorFlow MobileNetV2 API](https://www.tensorflow.org/api_docs/python/tf/keras/applications/MobileNetV2)
- [Deterministic TensorFlow operations](https://www.tensorflow.org/api_docs/python/tf/config/experimental/enable_op_determinism)
- [TensorFlow to LiteRT conversion](https://developers.google.com/edge/litert/conversion/tensorflow/convert_tf)
- [Exact Keras3.11.3 MobileNetV2 source](https://github.com/keras-team/keras/blob/v3.11.3/keras/src/applications/mobilenet_v2.py)
- [Keras transfer learning and frozen-BN fine-tuning](https://keras.io/guides/transfer_learning/)

The unit tests use synthetic probability tables and identifiers only to test
leakage and abstention logic. They are not a dataset, trained weights or evidence
of model accuracy. Actual metrics appear only after real-image execution.
