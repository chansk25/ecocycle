"""Freeze CLIP semantic descriptions before training. Text ONNX runs only here."""

import argparse
from pathlib import Path
import sys

import numpy as np
from tokenizers import Tokenizer

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "smart_bin_station"))
from item_recognition import checked, make_session

CONCEPTS = (
    (
        "a computer mouse",
        "a wired optical computer mouse",
        "a wireless computer mouse",
        "a gaming mouse with buttons and a scroll wheel",
        "the underside of a computer mouse",
    ),
    (
        "a USB wall charger for a mobile phone",
        "a compact white phone charging brick with an AC plug",
        "a smartphone wall charger with a USB port",
        "a black mobile phone charger plug",
        "a phone charger with its charging cable attached",
        "a multiport USB wall charger",
        "the side of a USB-C smartphone power adapter",
        "a UK three-pin phone charging plug",
        "a cell phone AC charger and USB cable set",
        "a USB mains adapter for a smartphone",
        "a two-prong USB phone charger with a USB socket",
        "a USB-C charging block with folding metal prongs",
    ),
    (
        "a loose USB cable with connectors at both ends",
        "a tangled bundle of coiled wires",
        "a laptop power supply brick with a barrel connector and cords",
        "a DC barrel jack power supply for a router",
        "a universal travel converter with a mains socket on the front",
        "an electrical socket, extension cord or power strip",
        "a wireless charging pad",
        "a portable power bank",
        "a mobile phone",
        "a computer keyboard",
        "a TV remote control",
        "a portable speaker",
        "a pair of headphones or earbuds",
        "a console video game controller",
        "a computer monitor",
        "a laptop computer",
        "a smartwatch",
        "a USB flash drive",
        "a pen",
        "an empty plastic tray",
        "the empty inside compartment of a recycling bin",
        "an empty tabletop with nothing on it",
        "an empty cardboard box",
        "a pile of trash",
        "a hand or person",
        "a computer mouse pad",
        "a household tool",
        "a battery",
        "a piece of paper or cardboard",
        "a plastic bottle",
        "a car cigarette lighter charger",
    ),
)
TEMPLATES = ("a photograph of {}.", "a close-up photo showing {}.", "{} on a table.")


def main(folder):
    path = folder / "text_model_quantized.onnx"
    checked(path, "73baab855d406190da9faa498cfedf65f15cf309f4cc7385b7b032e6d08e5c3a")
    checked(
        folder / "tokenizer.json",
        "f7f3b7af117d467b58374797691a6438d3e6b9e9cef800dfd5dced7f697a90cd",
    )
    model = make_session(path)
    token = Tokenizer.from_file(str(folder / "tokenizer.json"))
    texts, labels = [], []
    for i, concepts in enumerate(CONCEPTS):
        for concept in concepts:
            views = []
            for template in TEMPLATES:
                ids = token.encode(template.format(concept)).ids
                embedding = model.run(
                    ["text_embeds"], {"input_ids": np.array([ids], np.int64)}
                )[0][0]
                views.append(embedding / np.linalg.norm(embedding))
            mean = np.mean(views, axis=0)
            texts.append(mean / np.linalg.norm(mean))
            labels.append(i)
    np.savez(
        folder / "texts.npz",
        texts=np.stack(texts),
        concept_labels=np.array(labels, dtype="uint8"),
    )


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("folder", type=Path)
    main(p.parse_args().folder)
