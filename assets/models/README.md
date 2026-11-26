# Android screen photo checks

Customer appraisals and collector inspections select `surface_phone` for Smartphone and `surface_tablet` for Tablet. Each TFLite file has a matching JSON label order, confidence thresholds and SHA-256. Both are experimental MobileNetV2 models. The two heads use device-weighted training. Tablet scratch supervision comes from phone/source examples. The training manifest is in `surface_training_attribution.json`.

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
