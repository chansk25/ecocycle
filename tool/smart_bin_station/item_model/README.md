# EcoCycle Smart Bin photo recognizer

The station classifies the actual JPEG from the inside webcam. One frame
should show one item on the tray. The customer selects either a computer
mouse or a phone wall charger. The classifier receives only the photo and
produces an independent prediction. Camera errors, low-quality frames,
uncertainty and predicted non-targets leave the tray closed.

## Model

`bin_item_v2` uses the quantized vision encoder from OpenAI CLIP ViT-B/32,
a newly fitted supervised head and fixed semantic prototypes. The original
screen-crack subsystem supplied the design precedent for transfer learning,
source-grouped evaluation and an explicit uncertain result. Training uses
source-labelled non-target subclasses such as USB cables and non-phone power
supplies. Their scores are combined into one rejected class. The selected
semantic weight, optional nearest-training-family weight, and the per-class
acceptance thresholds are stored in `metadata.json`.

The 224-pixel input retains the whole tray frame. CLIP embeddings are
L2-normalized. Curated PNGs are composited using their original alpha channel,
varying scale, pose, illumination, and background. Labeled real scenes are
also used in fitting and validation. Real-scene validation passes through the
same bounded JPEG encoder as the station. Different views of a product or
photographer group share a partition. Perceptual hashes screen for overlap
between real and catalogue sources. No installed-tray photos were available
for calibration. The softmax confidence is an operating score, not an
empirically guaranteed probability.

The current station configuration requires a score of at least 0.80 for both
classes. The image-to-text cosine floors are 0.24 for mice and 0.26 for chargers.

The deployed head also stores normalized image embeddings from three reviewed
earbud charging case photos, with crops and variations in position,
rotation and brightness. A match at a cosine similarity of 0.93 or higher
returns `unverified_item`. The recognizer checks both the full view and a view
with the outer 1/32 trimmed from each side to reduce the effect of the tray rim.
A third check crops around a dark object clear of the frame edges and compares it
with cropped examples from four earlier case photos at a 0.89 similarity floor.
Replay rejected all eight reviewed case scans, including four outside the crop
reference set, and preserved 11 previously accepted mouse scans and four charger
scans. Recheck these scans against any newly trained head before deploying it.

With an installed empty-tray calibration, a full-frame result below the
acceptance gates can trigger one focused retry. The full frame must already
favor a supported class with a score of at least 0.50. The station uses the
empty reference to locate one isolated object and crops the original JPEG
pixels with padding. The crop must independently pass the existing score and
cosine gates for the same class. The original photo stays attached to the
disposal, and this retry does not change the post-return empty-tray check.

If the tray is occupied and the full frame favors a charger, a separate retry
can crop around a bright, compact object near the tray rim. The crop must
independently favor a charger with a score of at least 0.50 and pass the charger
cosine floor. It must also match a reviewed charger crop at a cosine similarity
of at least 0.90. The reference bank holds seven successful charger captures
and small shifts and exposure variations of three of those captures. A tilted
charger can qualify for a crop by filling its rotated outline. The reference
bank also includes rotated views derived from successful charger scans. In
replay, the rotated charger and earlier off-centre chargers passed while mouse,
empty-tray, and unsupported-item scans retained their expected results.
The reference similarity supplies the operating score for the fallback.
The full-frame acceptance thresholds stay at 0.80.

Validate the installed camera with items at the center and all four sides,
plus empty and unsupported-item frames, before relying on field accuracy.

## Evaluation before independent field testing

The evaluation below used a mouse score floor of 0.85 and a charger score floor
of 0.80. The selected combination uses 75% supervised logits and 25%
scaled semantic logits. The model does not need to retain training-image
embeddings for inference.

| Evaluation condition | Correct mouse passes | Correct charger passes | Non-targets rejected |
| --- | ---: | ---: | ---: |
| Grouped catalogue holdout on a neutral background | 57/70 | 34/44 | 95/95 |
| Same holdout with changed background, pose and scale | 43/70 | 27/44 | 95/95 |
| Real field photographs used for threshold validation | 3/4 | 4/10 | 9/9 |

In these samples the other target items were refused. Neither target was
mistaken for the other category. These counts do not establish accuracy on
the installed tray. On this Windows station the complete JPEG prediction
took a median of 40 ms over the 23 real validation pictures. Archive versions
of the data, the independent review and the held-out predictions are stored
in the project's external Smart Bin AI artifacts.

## Sources and attribution

* OpenAI CLIP ViT-B/32, original weights and model card, MIT license.
  Xenova's quantized ONNX conversion is pinned to revision
  `6b7c523703ae26e39be4b03774966f8571c7f523`. The deployed vision encoder
  has SHA-256 `583fd1110a514667812fee7d684952aaf82a99b959760c8d7dca7e0ab9839299`.
  The MIT notice is in `LICENSE-backbone.txt`. [Model](https://huggingface.co/Xenova/clip-vit-base-patch32/tree/6b7c523703ae26e39be4b03774966f8571c7f523) · [Original CLIP model card](https://github.com/openai/CLIP/blob/main/model-card.md)
* Zisan Md Abdul Aziz, Md Sohag and Mayen Uddin Mojumdar (2024),
  *Electronic Accessories Classification Dataset: A Comprehensive Collection
  for Accessory Recognition and Categorization*, version 1, CC BY 4.0.
  The reviewed data use 412 mice and 260 confirmed phone wall chargers.
  Forty-three definite non-targets and 512 other accessory originals support
  rejection training and evaluation. Another 105 uncertain charger images
  were excluded. [Mendeley Data](https://doi.org/10.17632/9njzry9f6m.1)
* Aya Sayed, Md Mosarrof Hossen, Tala Jano, Ridha Hamila, Faycal Bensaali,
  Farid Touati and Iraklis Varlamis, *E-Tadweer Image Dataset*, version 1,
  CC BY 4.0. EcoCycle selected and relabeled 84 real kiosk/room scenes for
  the training partition. [ETID](https://doi.org/10.17632/bndsgcspbx.1)
* The additional field-photo authors, per-file licenses, links and
  modification notes are listed in `field_photo_credits.csv`. Preserve
  those attributions and the original licenses when reusing the photos.

## Reproduce the trained head

The production station uses Python 3.11, OpenCV 4.14 and ONNX Runtime CPU
1.32.0. The vision encoder and head are local. Training additionally uses
SciPy 1.17.1 and `tokenizers` 0.23.3. From the repository root, point `$run` at an external working
directory. `originals.zip` contains the original Mouse and Charger PNG
folders. Place the credited and split real images alongside their respective
field/ETID CSV manifests using the paths in those manifests.

```powershell
$vision = 'tool/smart_bin_station/item_model'
python tool/ai/bin_item_clip_assets.py $run
python tool/ai/bin_item_texts.py $run
python tool/ai/bin_item_negatives.py "$run/negative_originals.zip"
python tool/ai/bin_item_features.py "$run/catalogue.npz" "$run/originals.zip" --clip-model $vision
python tool/ai/bin_item_features.py "$run/negatives.npz" "$run/negative_originals.zip" --add-empty --clip-model $vision
python tool/ai/bin_item_field_features.py "$run/etid/manifest.csv" "$run/etid.npz" $vision
python tool/ai/bin_item_field_features.py "$run/field_dataset/manifest.csv" "$run/field.npz" $vision
python tool/ai/train_bin_item_v2.py --review tool/ai/bin_item_review.csv --grouped tool/ai/bin_item_splits.csv --texts "$run/texts.npz" --catalogue "$run/catalogue.npz" "$run/negatives.npz" --field "$run/etid.npz" "$run/field.npz" --model-dir "$run/candidate" --output "$run/results"
```

The final command writes model metadata, the trained head, sample-level
predictions and confusion matrices. A classifier candidate must use the
matching vision encoder in its model directory. The head's checksums and
the class order are enforced by the station at load time.
