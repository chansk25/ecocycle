"""Load human-reviewed labels and summarize model outputs."""

import csv
import numpy as np

LABELS = ["computer_mouse", "phone_charger", "other"]


def combined_data(manifest, archives):
    with manifest.open(encoding="utf-8-sig", newline="") as f:
        reviewed = {r["source_member"]: r for r in csv.DictReader(f)}
    images, examples = [], []
    for cache in archives:
        with np.load(cache, allow_pickle=False) as archive:
            data = {k: archive[k] for k in archive.files}
        for i, raw_name in enumerate(data["names"]):
            name = str(raw_name)
            kind = name.split("/", 1)[0]
            row = reviewed.get(name)
            if kind in ("Mouse", "Charger") and row is None:
                raise ValueError(f"Missing human review for {name}")
            if row and row["decision"] not in ("keep", "negative"):
                continue
            images.append(
                dict(
                    name=name,
                    label=row["label"] if row else "other",
                    phash=str(data["phash"][i]),
                    sha=str(data["sha"][i]),
                    kind=kind,
                )
            )
            examples.append(data["features"][i])
    return images, np.stack(examples)


def evaluate(pred, y, kinds, mask, view):
    matrix = np.zeros((3, 3), dtype=int)
    for target, guess in zip(y[mask], pred[mask, view]):
        matrix[target, guess] += 1
    hard = mask & (kinds == "Charger") & (y == 2)
    return dict(
        n=int(mask.sum()),
        confusion=matrix.tolist(),
        accuracy=float(matrix.trace() / max(1, matrix.sum())),
        hard_negative_total=int(hard.sum()),
        hard_negative_accepted=int((hard & (pred[:, view] != 2)).sum()),
    )
