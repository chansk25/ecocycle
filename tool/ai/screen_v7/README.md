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

`tool/qa/screen_model_preprocess_dump.dart` writes the pixels the app itself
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

## v10 (2026-12-01): real phone-camera photos

**The app now ships `assets/models/screen_v10.tflite`.** v7 looked good on
the test photos above and then failed on the owner's own phone: an intact
screen, switched off and mirroring the photographer, was called cracked in
three of four photos. All training photos are soft 640 px exports, so the
model had learned that crisp fine detail on dark glass means a crack.

What was tried, in order:

| Attempt | Script | Owner's four clean photos flagged cracked |
| --- | --- | --- |
| v7 as shipped | `train_v7.py` | 3 |
| v8: synthetic mirrored scene + haze in training | `train_v8.py`, `stress_reflection.py` | 3 |
| v9: v8 + random sharpening in training | `train_v9.py`, `stress_veil.py` | 3 |
| Blur the photo before the model | - | 0, but cracked recall fell from 43 to 27 of 61 |
| v10: v9 continued with real photos added | `cv_field.py` | see below |

v10 adds 18 real photos: 9 of the owner's intact phone, 5 cracked and 4
scratched screens found on the web. Before training on all of them, a
three-fold check trained on two thirds and scored the unseen third
(`cv_unseen_scores_20261201.json`), so every real photo was judged once by a
model that had never seen it:

| Unseen real photos | v7 | v10 recipe, at the shipped limits |
| --- | --- | --- |
| Intact (9): called cracked | 4 | 0 |
| Cracked (5): called cracked | 5 | 5 |
| Scratched (4): called scratches | 0 | 1 (1 called cracked, 2 undecided) |

Public test photos through the app's own image code, v10 at crack limit 0.75:
cracked 36 of 61 flagged (v7: 48), clean 0 of 57 flagged. The earlier
holdout: 16 of 18 cracked, 0 of 6 clean flagged. The crack limit was raised
from the validation value (0.50) to 0.75 because one unseen intact photo
scored 0.69; that costs 8 of the 44 cracked test photos caught at 0.50.

Limits specific to v10:

- Eighteen real photos is very few, all intact ones from one phone and one
  photographer, and no real-camera photo of a cracked screen exists yet.
- Scratches and cracks are both bright lines on dark glass. With four real
  scratch photos the model separates them poorly; the questionnaire and the
  collector still decide.
- The nine web images have no recorded source or licence (one carries a
  stock-photo watermark). They are not redistributed here.
- `loo_field.py` records a mistake worth remembering: its first run skipped
  loading the trained weights and produced meaningless numbers. A
  no-training control exposed it.

