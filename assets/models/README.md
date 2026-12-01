# Android screen photo checks

## Current model: `screen_v10` (2026-12-01)

Customer appraisals and collector inspections use `screen_v10.tflite` for both Smartphone and Tablet. It is a MobileNetV2 (alpha 0.5) fine-tuned end to end at 384 x 384, and returns three independent scores: cracked glass, display fault and scratches. `screen_v10.json` holds the input size, score order, thresholds and SHA-256.

The app turns the scores into the outcomes it already had:

1. cracked score at or above its threshold (0.75): `cracked`
2. otherwise scratches score at or above its threshold: `scratches` (the questionnaire still decides light or heavy)
3. otherwise a display-fault score at or above its threshold: `inconclusive`, with advice to retake the photo with the screen off
4. otherwise a cracked score below the `clear` limit (0.10): `no_obvious_crack`
5. otherwise: `inconclusive`

A display fault is never shown as a result of its own. The glare veto and the phone crack fallback described below apply only to the earlier models.

v10 replaces v7, which called an intact, switched-off screen cracked on real phone photos. v10 was trained with 18 real photos added. Judged by models that had not seen them, none of 9 intact real photos was called cracked (v7: 4), all 5 cracked ones were, and 1 of 4 scratched ones was called scratches. On the public test photos it flags 36 of 61 cracked screens with 0 false alarms on 57 clean ones. `no_obvious_crack` is advice, not proof of intact glass. The full history, comparison and limits are in `tool/ai/screen_v7/README.md`; sources and licences are in `screen_v10_training_attribution.json`.

## Earlier models (removed from the app on 2026-12-01)

`surface_phone`, `surface_tablet` and `screen_damage` were deleted from this folder together with the phone crack fallback in the analyzer. They remain in the repository history. Their attribution files (`surface_training_attribution.json`, `training_attribution.json`) are kept as the record of what they were trained on. The notes below describe them as they were.

Until 2026-12-01 customer appraisals and collector inspections selected `surface_phone` for Smartphone and `surface_tablet` for Tablet. Each TFLite file has a matching JSON label order, confidence thresholds and SHA-256. Both are experimental MobileNetV2 models. The two heads use device-weighted training. Tablet scratch supervision comes from phone/source examples. The training manifest is in `surface_training_attribution.json`.

The pilot reports scratches as one visual class. Light and heavy grades come from the questionnaire. A scratch prediction maps flawless to light and cracked to heavy, retaining a declared scratch severity or a non-working display. The original and priced answers are saved separately. Glare and uncertain results retain the questionnaire grade. A flawless prediction is disabled. These models have no independent scratch holdout for either device.

## Phone crack fallback

When the new phone model has an uncertain score, the Android app can still issue a positive result from the existing crack detector. This fallback runs only on phones. It preserves the original model version on any result it supplies.

Academic, noncommercial experimental model. This is an actual MobileNetV2
transfer-learning model, not a rule or mock result. Only validation-thresholded
**possible visible cracks** produce an advisory. The intact-screen output is
disabled: absence of a crack prediction is inconclusive, never proof of an
undamaged screen. No inferred value is used by the price rules.

`screen_damage_metadata.json` records the exact input, class order, model hash,
thresholds, limitations and policy history. Its `release_gate.approved = false`
means this pilot is not approved for general production deployment. It can be
used for the explicitly labelled FYP experiment with front-photo confirmation.

Current bundle: `screen_crack_v3_mnv2_05_ft_20261106`, MobileNetV2 alpha0.5.
The selected checkpoint is the trained classifier-head stage. Upper-block
fine-tuning was tried but did not improve validation loss, so those convolution
updates were not retained. The frozen crack threshold is 0.573016881942749;
class scores are not calibrated probabilities of physical damage. Other
advisories are disabled with threshold1.01. Do not clamp that sentinel.

The reviewed dataset has197 photos:129 training,38 validation,30 fresh holdout
photos in29 groups. Previously evaluated photos are development-only. On the
fresh holdout, the exact TFLite model flagged9/10 cracked fronts, falsely
flagged1/10 no-obvious-crack fronts and2/10 invalid views/objects. This small,
selected set does not establish real phone-camera performance. In particular,
automatic invalid-photo rejection remains imperfect. The threshold was frozen
before this evaluation and was not changed after seeing these results.

Full report:
`F:/StudioProjects1/EcoCycle_AI/screen_damage/results/screen_crack_v3_mnv2_05_ft_20261106/evaluation/REPORT.md`.
The superseded v1's poor external result remains in the external experiment
history. Neither v1 nor v3 should be described as a reliable intact-screen
classifier or a detector of dishonest answers.

Training sources: Axon Data's publicly downloadable cracked/intact phone sample
(CC BY-NC 4.0), DataCluster's CC0 cracked-device collection and individually
attributed Wikimedia Commons photos. The complete reviewed collection comprises
64 Axon,33 DataCluster and100 Commons photos. Full
per-image author, license, source URL and exclusions are retained in
`training_attribution.json` (including validation/holdout-source provenance).
This bundle contains model weights and provenance,
not the source photos. Axon source:
https://www.kaggle.com/datasets/axondata/cracked-and-intact-smartphone-images-dataset
https://www.kaggle.com/datasets/dataclusterlabs/cracked-screen-dataset

Training, dataset preparation, evaluation and reproduction instructions are in
`tool/ai/README.md`. Raw photos and actual experiment results are outside the app
repository at `F:/StudioProjects1/EcoCycle_AI/screen_damage/`.

The model checks neither the phone's identity nor screen protector vs display
damage, internal faults, battery health, scratches or functional condition.
Collector inspection and customer confirmation determine the final price.
