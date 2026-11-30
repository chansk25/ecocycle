# Screen photo model v7 (2026-12-01)

The scripts in this folder produced `assets/models/screen_v7.tflite`. They are
kept here as a record; they run from the external workspace
`F:/StudioProjects1/EcoCycle_AI/screen_damage/datasets/screen_v7_20261201/`,
where the photos, splits and the trained checkpoint live. No photo is stored
in this repository.

## What changed from v5/v6

| | v5 / v6 | v7 |
| --- | --- | --- |
| Training | Frozen ImageNet MobileNetV2 features + logistic regression | MobileNetV2 (alpha 0.5) fine-tuned end to end |
| Input | 224 x 224 | 384 x 384 |
| Training photos | 236 | 5,105 |
| Output | One label out of four | Three independent scores: cracked, display fault, scratches |

## Order of the scripts

1. `build_table.py` reads the Refined-mobile-tablet export, takes each photo's
   label from its box annotations and links near-identical photos.
2. `split.py` keeps photos where one device clearly fills the frame and
   freezes train, validation and test by group.
3. `apply_test_review.py` records the manual check of every test photo.
4. `prepare_v7.py` adds mobile_defect and Mobile Damage Diagnosis.
5. `train_v7.py` trains; `export_v7.py` converts to TFLite and sets the
   thresholds from the validation split only.
6. `evaluate_v7.py` runs the model the app shipped before, exactly as the app
   ran it, beside v7; `report_v7.py` prints the comparison.

`tool/qa/screen_v7_preprocess_dump.dart` writes the pixels the app itself
prepares, so the same test can be scored through the app's image code.

## Result on the frozen test photos (whole photo, as the app passes it)

| Test photos | Before | v7 |
| --- | --- | --- |
| Handheld, cracked (61): flagged cracked | 32 | 46 |
| Handheld, no crack or fault (57): flagged cracked | 6 | 0 |
| Earlier holdout from other sources, cracked (18): flagged cracked | 11 | 17 |
| Earlier holdout, no obvious crack (6): flagged cracked | 0 | 0 |
| Bench photos, scratch only (22): flagged scratches | 10 | 19 |
| Earlier holdout, real scratch photos (6): flagged scratches | 0 | 0 |

Through the app's own image preparation: 48 of 61 cracked, 0 of 57 false alarms.

## Limits

- The test photos come from public datasets, not from this app's users.
- Near-identical photos are grouped, but the same device photographed from a
  different angle can sit on both sides of the split. The earlier holdout is
  the independent check.
- Scratch examples all come from one bench-photo source. The scratch score
  does not carry over to handheld photos; the questionnaire and the collector
  still decide scratch grade.
- Source photos were exported at 640 x 640, so hairline cracks finer than
  that are not learnable from this data.
- A "no obvious crack" result was still really cracked for 4 of 61 cracked
  test photos. It is advice, never proof of intact glass.
