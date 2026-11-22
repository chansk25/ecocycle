"""Fit a CLIP transfer head and select the deployed rule using development data only."""

import argparse
import csv
import hashlib
import json
import sys
from collections import Counter
from pathlib import Path

import numpy as np
from scipy.optimize import minimize
from scipy.special import logsumexp

from bin_item_training_data import LABELS, combined_data, evaluate

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "smart_bin_station"))
from item_recognition import (
    probabilities,
    semantic_scores,
    neighbor_scores,
    supervised_scores,
)


def dataset(args):
    rows, arrays = combined_data(args.review, args.catalogue)
    with args.grouped.open(encoding="utf8", newline="") as f:
        assignment = {r["name"]: (r["group"], r["split"]) for r in csv.DictReader(f)}
    for r in rows:
        r["group"], r["split"] = assignment[r["name"]]
        r["field"] = False
        base = {
            "synthetic": "empty",
            "Game-Controller": "game_controller",
            "Headphone": "headphones",
            "Keyboard": "keyboard",
            "Laptop": "laptop",
            "Monitor": "monitor",
            "Smartphone": "phone",
            "Smartwatch": "watch",
            "Speaker": "speaker",
        }
        r["fine"] = base.get(r["kind"], r["label"])
        if r["label"] == "other" and r["kind"] == "Charger":
            r["fine"] = "cable" if "cable_only" in r["group"] else "nonphone_adapter"
    matrices = [arrays]
    for file in args.field:
        with np.load(file, allow_pickle=False) as data:
            matrices.append(data["features"])
            names, y, fine, groups, splits, hashes, shas = [
                data[k]
                for k in ("names", "labels", "fine", "groups", "splits", "phash", "sha")
            ]
            for name, label, sub, group, split, h, sha in zip(
                names, y, fine, groups, splits, hashes, shas
            ):
                rows.append(
                    dict(
                        name=str(name),
                        label=str(label),
                        fine=str(sub),
                        group=str(group),
                        split=str(split),
                        kind=file.stem,
                        phash=str(h),
                        sha=str(sha),
                        field=True,
                    )
                )
    x = np.concatenate(matrices)
    # Give validation/holdout priority over training when two sources share a photo.
    priorities = {"holdout": 0, "validation": 1, "train": 2}
    clean = []
    drop = []
    for i in sorted(range(len(rows)), key=lambda k: priorities[rows[k]["split"]]):
        r = rows[i]
        if r["phash"] and any(
            (r["field"] or rows[j]["field"])
            and r["split"] != rows[j]["split"]
            and (
                r["sha"] == rows[j]["sha"]
                or (
                    rows[j]["phash"]
                    and (int(r["phash"], 16) ^ int(rows[j]["phash"], 16)).bit_count()
                    <= 4
                )
            )
            for j in clean
        ):
            drop.append(r["name"])
        else:
            clean.append(i)
    clean.sort()
    rows = [rows[i] for i in clean]
    sets = {}
    for row in rows:
        if sets.setdefault(row["group"], row["split"]) != row["split"]:
            raise ValueError(f"Source family in two splits: {row['group']}")
    return rows, x[clean], drop


def fit_subclasses(x, names, example_weight):
    fine = LABELS[:2] + sorted(set(names) - set(LABELS[:2]))
    y = np.array([fine.index(name) for name in names])
    x = np.asarray(x, dtype="float64")
    n, d = x.shape
    k = len(fine)
    totals = np.bincount(y)
    # Normalize first by source subclass to keep generic product pictures from
    # drowning out the nearest lookalikes. The field examples carry extra weight.
    prior = np.array(
        [
            0.30
            if c in LABELS[:2]
            else 0.11
            if c in ("cable", "nonphone_adapter")
            else 0.18 / (k - 4)
            for c in fine
        ]
    )
    weights = example_weight * prior[y] / totals[y]
    weights /= weights.sum()
    onehot = np.eye(k)[y]

    def objective(theta):
        w, b = theta[:-k].reshape(d, k), theta[-k:]
        scores = x @ w + b
        loss = (logsumexp(scores, axis=1) - scores[np.arange(n), y]) @ weights
        residual = (probabilities(scores) - onehot) * weights[:, None]
        grad = np.concatenate(
            ((x.T @ residual + 0.00008 * w).ravel(), residual.sum(axis=0))
        )
        return loss + 0.00004 * (w * w).sum(), grad

    res = minimize(
        objective,
        np.zeros(d * k + k),
        jac=True,
        method="L-BFGS-B",
        options=dict(maxiter=300, ftol=1e-10),
    )
    if not res.success and res.status != 1:
        raise ValueError(res.message)
    return (
        res.x[:-k].reshape(d, k).astype("float32"),
        res.x[-k:].astype("float32"),
        fine,
    )


def choose_rule(y, kind, field, group, supervised, semantic, nearest):
    candidates = []
    for blend, beta in (
        (0.25, 0),
        (0.50, 0),
        (0.80, 0),
        (0.25, 0.20),
        (0.25, 0.40),
        (0.50, 0.25),
        (0.12, 0.50),
    ):
        p = probabilities(
            (1 - blend - beta) * supervised
            + 100 * blend * semantic
            + 45 * beta * nearest
        )
        winners = p.argmax(axis=2)
        limits = {}
        overall = []
        for c, label in enumerate(LABELS[:2]):
            target = y == c
            catalog_target = target & ~field
            field_target = target & field
            if not field_target.any() or not catalog_target.any():
                raise ValueError(
                    f"Need real and catalogue validation examples for {label}"
                )
            hard = (
                ((kind == "Charger") & (y == 2))
                | (field & (y == 2))
                | ((y != c) & (y < 2))
            )
            normal = (y == 2) & ~hard
            options = []
            for minimum in (
                0.60,
                0.65,
                0.70,
                0.75,
                0.80,
                0.85,
                0.90,
                0.95,
                0.98,
                0.995,
                1.01,
            ):
                for floor in (0.16, 0.18, 0.20, 0.22, 0.24, 0.26, 0.28):
                    ok = (
                        (winners == c)
                        & (p[:, :, c] >= minimum)
                        & (semantic[:, :, c] >= floor)
                    )
                    any_ok = ok.any(axis=1)
                    bad_hard = int((any_ok & hard).sum())
                    bad_normal = int((any_ok & normal).sum())
                    # A false accept on one variant counts against its original.
                    excess = max(0, bad_normal - int(0.01 * normal.sum()))
                    hit = ok[field_target, 0]
                    product_groups = group[field_target]
                    by_group = np.mean(
                        [hit[product_groups == g].mean() for g in set(product_groups)]
                    )
                    coverage = [
                        ok[catalog_target].mean(axis=0).min(),
                        hit.mean(),
                        by_group,
                    ]
                    # Do not trade cross-target or hard negative errors for coverage.
                    rank = (
                        -bad_hard,
                        -excess,
                        min(coverage),
                        np.mean(coverage),
                        -bad_normal,
                        minimum,
                        floor,
                    )
                    options.append(
                        (
                            rank,
                            minimum,
                            floor,
                            dict(
                                field_n=int(field_target.sum()),
                                field_recall=float(hit.mean()),
                                group_mean_recall=float(by_group),
                                catalog_min_view_recall=float(coverage[0]),
                                hard_false_accepts=bad_hard,
                                other_false_accepts=bad_normal,
                            ),
                        )
                    )
            rank, minimum, floor, summary = max(options, key=lambda rec: rec[0])
            limits[label] = (minimum, floor, summary)
            overall.append(rank)
        rank = (
            sum(r[0] for r in overall),
            sum(r[1] for r in overall),
            min(r[2] for r in overall),
            sum(r[2] for r in overall),
            sum(r[3] for r in overall),
            sum(r[4] for r in overall),
        )
        candidates.append((rank, blend, beta, limits))
    _, blend, beta, limits = max(candidates, key=lambda rec: rec[0])
    return blend, beta, limits


def train(args):
    rows, x, removed = dataset(args)
    if args.development_only:
        indices = [i for i, r in enumerate(rows) if r["split"] != "holdout"]
        rows = [rows[i] for i in indices]
        x = x[indices]
    groups = np.array([r["group"] for r in rows])
    field = np.array([r["field"] for r in rows])
    y = np.array([LABELS.index(r["label"]) for r in rows])
    kinds = np.array([r["kind"] for r in rows])
    splits = np.array([r["split"] for r in rows])
    train = splits == "train"
    strength = np.where(field, 6.0, 1.0)
    nviews = x.shape[1]
    names = np.array([r["fine"] for r in rows])
    w, b, fine = fit_subclasses(
        x[train].reshape(-1, x.shape[-1]),
        np.repeat(names[train], nviews),
        np.repeat(strength[train], nviews),
    )
    with np.load(args.texts, allow_pickle=False) as corpus:
        texts, labels = corpus["texts"], corpus["concept_labels"]
    # Families can include an ambiguous image or several site photographs; use
    # distinct (label,family) bins and prototype only the fitting partition.
    bank = {}
    for i in np.flatnonzero(train):
        bank.setdefault((int(y[i]), groups[i]), []).extend(x[i, :2])
    offsets, bank_labels, prototypes = [], [], []
    for (label, _), values in sorted(bank.items()):
        offsets.append(len(prototypes))
        bank_labels.append(label)
        prototypes.extend(values)
    neighbor_head = dict(
        prototypes=np.asarray(prototypes, dtype=np.float32),
        group_offsets=np.asarray(offsets, dtype=np.int32),
        group_labels=np.asarray(bank_labels),
    )
    supervised = supervised_scores(x, dict(weights=w, bias=b))
    semantic = semantic_scores(x, texts, labels)
    nearest = neighbor_scores(x, neighbor_head)
    v = splits == "validation"
    blend, beta, limits = choose_rule(
        y[v], kinds[v], field[v], groups[v], supervised[v], semantic[v], nearest[v]
    )

    out = args.output
    out.mkdir(parents=True, exist_ok=True)
    model = args.model_dir
    model.mkdir(parents=True, exist_ok=True)
    head = model / "classifier.npz"
    np.savez_compressed(
        head,
        weights=w,
        bias=b,
        texts=texts,
        concept_labels=labels,
        **(neighbor_head if beta else {}),
    )
    field_manifests = {}
    for file in args.field:
        with np.load(file, allow_pickle=False) as cache:
            field_manifests[file.stem] = str(cache["manifest_digest"])
    meta = dict(
        version="bin_item_v2",
        labels=LABELS,
        supervised_subclasses=fine,
        semantic_weight=blend,
        neighbor_weight=beta,
        classifier_sha256=hashlib.sha256(head.read_bytes()).hexdigest(),
        minimum_probability={k: val[0] for k, val in limits.items()},
        minimum_semantic={k: val[1] for k, val in limits.items()},
        training_review_sha256=hashlib.sha256(args.review.read_bytes()).hexdigest(),
        catalogue_splits_sha256=hashlib.sha256(args.grouped.read_bytes()).hexdigest(),
        field_manifest_sha256=field_manifests,
        physical_bin_validated=False,
    )
    (model / "metadata.json").write_text(
        json.dumps(meta, indent=2) + "\n", encoding="utf8"
    )
    p = probabilities(
        (1 - blend - beta) * supervised + 100 * blend * semantic + 45 * beta * nearest
    )
    pred = np.full(p.shape[:2], 2)
    for i, label in enumerate(LABELS[:2]):
        pred[
            (p.argmax(axis=2) == i)
            & (p[:, :, i] >= limits[label][0])
            & (semantic[:, :, i] >= limits[label][1])
        ] = i
    report = dict(
        model=meta,
        validation_selection={k: v[2] for k, v in limits.items()},
        cross_source_duplicates_removed=removed,
        matrix_order=LABELS,
        counts=dict(Counter(f"{r['split']}/{r['kind']}/{r['label']}" for r in rows)),
        metrics={},
    )
    for part in ("train", "validation", "holdout"):
        use = splits == part
        for source, sm in (
            ("catalogue", ~field & (kinds != "synthetic")),
            ("real", field),
            ("synthetic_empty", kinds == "synthetic"),
        ):
            mask = use & sm
            if mask.any():
                report["metrics"][part + "/" + source] = [
                    evaluate(pred, y, kinds, mask, view) for view in (0, 1)
                ]
    (out / "evaluation.json").write_text(
        json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf8"
    )
    with (out / "predictions.csv").open("w", newline="", encoding="utf8") as f:
        writer = csv.writer(f)
        writer.writerow(
            ["name", "group", "sha256", "split", "truth", "prediction", "confidence"]
        )
        for i, r in enumerate(rows):
            writer.writerow(
                [
                    r["name"],
                    r["group"],
                    r["sha"],
                    r["split"],
                    r["label"],
                    LABELS[pred[i, 0]],
                    float(p[i, 0].max()),
                ]
            )
    print(
        json.dumps(
            dict(
                model=meta,
                validation=report["validation_selection"],
                real=report["metrics"]["validation/real"][0],
                catalogue=report["metrics"].get("holdout/catalogue"),
            ),
            indent=2,
        ),
        flush=True,
    )


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    for name in ("grouped", "review", "texts", "model-dir", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    for name in ("catalogue", "field"):
        p.add_argument("--" + name, type=Path, nargs="+", required=True)
    p.add_argument("--development-only", action="store_true")
    train(p.parse_args())
