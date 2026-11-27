#!/usr/bin/env python3
"""Download the RawForge TreeNet denoise weights and convert them to Core ML.

The ONNX exports published by RawForge (MIT licensed) are converted into
256x256 tile models with the two inputs the network expects:

    input : float16 [1, 3, 256, 256]  linear Rec.2020 RGB, NCHW
    cond  : float16 [1, 1]            min(iso, 65535) / 6400

Run on macOS with:  python3 scripts/convert_models.py
"""

import argparse
import os
import pathlib
import urllib.request

import numpy as np
import coremltools as ct

BASE = "https://github.com/rymuelle/RawForge/releases/download/onnx_v1.0.0/"
MODELS = {
    "TreeNetDenoise": "ShadowWeightedL1.onnx",
    "TreeNetDenoiseLight": "ShadowWeightedL1_light.onnx",
    "TreeNetDenoiseSuperLight": "ShadowWeightedL1_super_light.onnx",
    "TreeNetDenoiseHeavy": "ShadowWeightedL1_24_deep_500.onnx",
}

TILE = 256


def download(name: str, url: str, cache: pathlib.Path) -> pathlib.Path:
    target = cache / name
    if target.exists() and target.stat().st_size > 1024:
        return target
    print(f"downloading {url}")
    with urllib.request.urlopen(url, timeout=300) as response, open(target, "wb") as handle:
        while True:
            chunk = response.read(1 << 20)
            if not chunk:
                break
            handle.write(chunk)
    return target


def convert(source: pathlib.Path, output: pathlib.Path) -> None:
    print(f"converting {source.name} -> {output.name}")
    mlmodel = ct.convert(
        str(source),
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT16,
        inputs=[
            ct.TensorType(name="input", shape=(1, 3, TILE, TILE), dtype=np.float16),
            ct.TensorType(name="cond", shape=(1, 1), dtype=np.float16),
        ],
        outputs=[ct.TensorType(name="output", dtype=np.float16)],
    )
    mlmodel.short_description = "RawForge TreeNet denoiser"
    mlmodel.author = "rymuelle / RawForge (MIT)"
    mlmodel.license = "MIT"
    mlmodel.save(str(output))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", default="PhotoForge/Models")
    parser.add_argument("--cache", default=".model-cache")
    parser.add_argument("--only", default=None)
    args = parser.parse_args()

    out_dir = pathlib.Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    cache = pathlib.Path(args.cache)
    cache.mkdir(parents=True, exist_ok=True)

    for name, filename in MODELS.items():
        if args.only and args.only != name:
            continue
        output = out_dir / f"{name}.mlpackage"
        if output.exists():
            print(f"skipping {name}, already exists")
            continue
        source = download(filename, BASE + filename, cache)
        convert(source, output)
    print("done")


if __name__ == "__main__":
    main()
