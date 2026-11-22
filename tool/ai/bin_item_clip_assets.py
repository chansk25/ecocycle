"""Retrieve the pinned training-only CLIP text encoder and tokenizer."""

import argparse
import hashlib
from pathlib import Path
import urllib.request

BASE = "https://huggingface.co/Xenova/clip-vit-base-patch32/resolve/6b7c523703ae26e39be4b03774966f8571c7f523/"
ASSETS = {
    "onnx/text_model_quantized.onnx": "73baab855d406190da9faa498cfedf65f15cf309f4cc7385b7b032e6d08e5c3a",
    "tokenizer.json": "f7f3b7af117d467b58374797691a6438d3e6b9e9cef800dfd5dced7f697a90cd",
}


def retrieve(directory):
    directory.mkdir(parents=True, exist_ok=True)
    for remote, expected in ASSETS.items():
        dest = directory / Path(remote).name
        if dest.is_file():
            with dest.open("rb") as f:
                if hashlib.file_digest(f, "sha256").hexdigest() == expected:
                    continue
        temporary = dest.with_suffix(".partial")
        with (
            urllib.request.urlopen(BASE + remote, timeout=180) as response,
            temporary.open("wb") as out,
        ):
            while chunk := response.read(1024 * 1024):
                out.write(chunk)
        with temporary.open("rb") as f:
            if hashlib.file_digest(f, "sha256").hexdigest() != expected:
                raise ValueError(f"Download checksum mismatch for {remote}")
        temporary.replace(dest)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path)
    retrieve(parser.parse_args().directory)
