#!/usr/bin/env python3
"""Download the RawForge TreeNet denoise weights and convert them to Core ML.

The published ONNX exports (MIT licensed, see https://github.com/rymuelle/RawForge)
are turned into PyTorch modules with onnx2torch, traced at a fixed 256x256 tile,
and then converted to an mlprogram with coremltools. The resulting model has the
two inputs the network expects:

    input : float16 [1, 3, 256, 256]  linear Rec.2020 RGB, NCHW
    cond  : float16 [1, 1]            min(iso, 65535) / 6400

Run on macOS (or Linux) with:  python3 scripts/convert_models.py
"""

import argparse
import pathlib
import urllib.request

import numpy as np
import torch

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
    print(f"downloading {url}", flush=True)
    with urllib.request.urlopen(url, timeout=600) as response, open(target, "wb") as handle:
        while True:
            chunk = response.read(1 << 20)
            if not chunk:
                break
            handle.write(chunk)
    return target


def patch_onnx2torch() -> None:
    """Teach onnx2torch the two opset-18 signatures used by these exports.

    onnx2torch only implements Pad and ReduceMean up to opset 13. In opset 18 the
    padding amounts and reduction axes move from attributes to inputs.
    """
    import onnx2torch.node_converters.pad as pad_module
    from onnx2torch.node_converters.reduce import OnnxReduceStaticAxes
    from onnx2torch.node_converters.registry import add_converter
    from onnx2torch.utils.common import (
        OnnxMapping,
        OperationConverterResult,
        get_const_value,
    )

    @add_converter(operation_type="Pad", version=18)
    def _pad_18(node, graph):  # noqa: ANN001, ARG001
        mode = pad_module._onnx_to_torch_mode(node.attributes.get("mode", "constant"))
        inputs = tuple(name for name in node.input_values if name)
        return OperationConverterResult(
            torch_module=pad_module.OnnxPadDynamic(mode=mode),
            onnx_mapping=OnnxMapping(inputs=inputs, outputs=node.output_values),
        )

    @add_converter(operation_type="ReduceMean", version=18)
    def _reduce_mean_18(node, graph):  # noqa: ANN001
        axes = None
        if len(node.input_values) > 1 and node.input_values[1]:
            axes = get_const_value(node.input_values[1], graph)
            axes = axes.tolist() if hasattr(axes, "tolist") else list(axes)
        return OperationConverterResult(
            torch_module=OnnxReduceStaticAxes(
                operation_type="ReduceMean",
                axes=axes,
                keepdims=int(node.attributes.get("keepdims", 1)),
            ),
            onnx_mapping=OnnxMapping(
                inputs=(node.input_values[0],),
                outputs=node.output_values,
            ),
        )


def convert(source: pathlib.Path, output: pathlib.Path) -> None:
    import coremltools as ct
    import onnx
    from onnx2torch import convert as onnx_to_torch

    print(f"converting {source.name} -> {output.name}", flush=True)
    module = onnx_to_torch(onnx.load(str(source))).eval().float()

    example_input = torch.rand(1, 3, TILE, TILE)
    example_cond = torch.tensor([[0.4]])
    traced = torch.jit.trace(module, (example_input, example_cond), strict=False)

    mlmodel = ct.convert(
        traced,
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

    patch_onnx2torch()

    out_dir = pathlib.Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    cache = pathlib.Path(args.cache)
    cache.mkdir(parents=True, exist_ok=True)

    for name, filename in MODELS.items():
        if args.only and args.only != name:
            continue
        output = out_dir / f"{name}.mlpackage"
        if output.exists():
            print(f"skipping {name}, already exists", flush=True)
            continue
        source = download(filename, BASE + filename, cache)
        convert(source, output)
    print("done", flush=True)


if __name__ == "__main__":
    main()
