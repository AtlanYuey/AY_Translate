#!/usr/bin/env python3
"""Turn the two PP-OCRv6_manga ONNX graphs into Core ML packages (FP16).

Every input size is a function of its own with a fixed shape; the functions share
one copy of the weights. A single model with flexible shapes is smaller, but the
processor version of Core ML (BNNS) stops the whole process when it runs one of
these two networks that way (seen on macOS 26, ARM and Intel; run check-text-models.py after any change).

The recognizer ends in the best symbol and its probability per position, so the
app never copies a 19,055-wide table out of the model.

    pip install coremltools onnx numpy
    python3 tools/convert-text-models.py <folder with manga_det.onnx and manga_rec.onnx> <output folder>
"""
import sys
import tempfile
from pathlib import Path
import coremltools as ct
import numpy as np
import onnx
from coremltools.converters.mil import Builder as mb
from coremltools.converters.mil.mil import types
from onnx import numpy_helper

DETECTOR_SIZES = [(960, 704), (704, 960), (960, 960), (1216, 576), (576, 1216)]
RECOGNIZER_WIDTHS = [160, 320, 480, 640, 960, 1280]


def convert(source: Path, shape, finish, outputs, target: Path):
    graph = onnx.load(str(source)).graph
    constants = {t.name: numpy_helper.to_array(t) for t in graph.initializer}
    source_name, result_name = graph.input[0].name, graph.output[0].name

    @mb.program(input_specs=[mb.TensorSpec(shape=shape, dtype=types.fp32)], opset_version=ct.target.iOS18)
    def program(x):
        values = {source_name: x}

        def value(name):
            if name not in values:
                data = constants[name]
                values[name] = mb.const(val=data.astype({np.dtype("int64"): np.int32, np.dtype("float64"): np.float32}.get(data.dtype, data.dtype)))
            return values[name]

        def known(name):
            if name in constants:
                return constants[name]
            return getattr(values.get(name), "val", None)

        for node in graph.node:
            op, ins, out = node.op_type, list(node.input), node.output[0]
            a = {x.name: onnx.helper.get_attribute_value(x) for x in node.attribute}

            def padding():
                if a.get("auto_pad", b"NOTSET") == b"SAME_UPPER":
                    return dict(pad_type="same")
                top, left, bottom, right = a.get("pads", [0, 0, 0, 0])
                return dict(pad_type="custom", pad=[top, bottom, left, right])

            if op == "Identity":
                if ins[0] in constants: constants[out] = constants[ins[0]]
                else: values[out] = values[ins[0]]
            elif op == "Constant":
                constants[out] = numpy_helper.to_array(a["value"])
            elif op in ("Conv", "ConvTranspose"):
                extra = dict(bias=constants[ins[2]].astype(np.float32).reshape(-1)) if len(ins) > 2 and ins[2] else {}
                layer = mb.conv if op == "Conv" else mb.conv_transpose
                values[out] = layer(x=value(ins[0]), weight=value(ins[1]), strides=list(a.get("strides", [1, 1])),
                                    dilations=list(a.get("dilations", [1, 1])), groups=int(a.get("group", 1)), **padding(), **extra)
            elif op == "BatchNormalization":
                values[out] = mb.batch_norm(x=value(ins[0]), gamma=value(ins[1]), beta=value(ins[2]), mean=value(ins[3]),
                                            variance=value(ins[4]), epsilon=float(a.get("epsilon", 1e-5)))
            elif op in ("Relu", "Sigmoid", "Erf", "Sqrt"):
                values[out] = getattr(mb, op.lower())(x=value(ins[0]))
            elif op == "HardSigmoid":
                values[out] = mb.clip(x=mb.add(x=mb.mul(x=value(ins[0]), y=np.float32(a.get("alpha", 0.2))),
                                               y=np.float32(a.get("beta", 0.5))), alpha=0.0, beta=1.0)
            elif op in ("Add", "Sub", "Mul", "Div", "Pow"):
                layer = {"Add": mb.add, "Sub": mb.sub, "Mul": mb.mul, "Div": mb.real_div, "Pow": mb.pow}[op]
                values[out] = layer(x=value(ins[0]), y=value(ins[1]))
            elif op == "MatMul":
                values[out] = mb.matmul(x=value(ins[0]), y=value(ins[1]))
            elif op == "Softmax":
                values[out] = mb.softmax(x=value(ins[0]), axis=int(a.get("axis", -1)))
            elif op == "ReduceMean":
                values[out] = mb.reduce_mean(x=value(ins[0]), axes=list(a["axes"]), keep_dims=bool(a.get("keepdims", 1)))
            elif op == "GlobalAveragePool":
                values[out] = mb.reduce_mean(x=value(ins[0]), axes=[2, 3], keep_dims=True)
            elif op in ("MaxPool", "AveragePool"):
                extra = dict(exclude_padding_from_average=not a.get("count_include_pad", 0)) if op == "AveragePool" else {}
                layer = mb.max_pool if op == "MaxPool" else mb.avg_pool
                values[out] = layer(x=value(ins[0]), kernel_sizes=list(a["kernel_shape"]), strides=list(a.get("strides", [1, 1])), **padding(), **extra)
            elif op == "Resize":
                assert a.get("mode", b"nearest") == b"nearest"
                scale = constants[ins[2]]
                values[out] = mb.upsample_nearest_neighbor(x=value(ins[0]), scale_factor_height=int(scale[2]), scale_factor_width=int(scale[3]))
            elif op == "Concat":
                values[out] = mb.concat(values=[value(x) for x in ins], axis=int(a["axis"]))
            elif op == "Transpose":
                values[out] = mb.transpose(x=value(ins[0]), perm=list(a["perm"]))
            elif op in ("Squeeze", "Unsqueeze"):
                axes = [int(x) for x in (a.get("axes") or constants[ins[1]])]
                if ins[0] in constants:
                    data = constants[ins[0]]
                    constants[out] = np.squeeze(data, tuple(axes)) if op == "Squeeze" else np.expand_dims(data, tuple(axes))
                elif op == "Squeeze":
                    values[out] = mb.squeeze(x=value(ins[0]), axes=axes)
                else:
                    values[out] = mb.expand_dims(x=value(ins[0]), axes=axes)
            elif op == "Shape":
                values[out] = mb.shape(x=value(ins[0]))
            elif op == "Slice":
                data = value(ins[0]); rank = len(data.shape)
                starts, ends = constants[ins[1]].tolist(), constants[ins[2]].tolist()
                axes = constants[ins[3]].tolist() if len(ins) > 3 else list(range(len(starts)))
                begin, end, mask_begin, mask_end = [0] * rank, [0] * rank, [True] * rank, [True] * rank
                for axis, first, last in zip(axes, starts, ends):
                    begin[axis], mask_begin[axis] = int(first), False
                    if last < 2**31 - 1: end[axis], mask_end[axis] = int(last), False
                values[out] = mb.slice_by_index(x=data, begin=begin, end=end, begin_mask=mask_begin, end_mask=mask_end)
            elif op == "Reshape":
                data, wanted = value(ins[0]), known(ins[1])
                if wanted is not None:
                    wanted = [int(x) for x in wanted]
                    # ONNX copies a dimension where the new shape says zero.
                    wanted = [data.shape[i] if x == 0 and isinstance(data.shape[i], (int, np.integer)) else x for i, x in enumerate(wanted)]
                    if wanted.count(0) == 1 and -1 not in wanted: wanted[wanted.index(0)] = -1
                    if 0 in wanted: raise NotImplementedError(f"{node.name}: {wanted} from {data.shape}")
                    values[out] = mb.reshape(x=data, shape=np.array(wanted, np.int32))
                else:
                    # The one computed shape only inserts an axis: [0, 1, T, 120].
                    # Folding its zero literally would corrupt the prediction.
                    assert len(data.shape) == 3 and data.shape[-1] == 120, (node.name, data.shape)
                    values[out] = mb.expand_dims(x=data, axes=[1])
            else:
                raise NotImplementedError(op)
        return finish(values[result_name])

    ct.convert(program, inputs=[ct.TensorType(name="x", shape=shape, dtype=np.float32)],
               outputs=[ct.TensorType(name=name, dtype=kind) for name, kind in outputs], convert_to="mlprogram",
               minimum_deployment_target=ct.target.iOS18, compute_precision=ct.precision.FLOAT16, skip_model_load=True).save(str(target))


def package(source: Path, shapes: dict, finish, outputs, description: str, target: Path):
    """One package with a function per shape."""
    with tempfile.TemporaryDirectory() as folder:
        functions = ct.utils.MultiFunctionDescriptor()
        for name, shape in shapes.items():
            single = Path(folder) / (name + ".mlpackage")
            convert(source, shape, finish, outputs, single)
            functions.add_function(str(single), src_function_name="main", target_function_name=name)
        functions.default_function_name = next(iter(shapes))
        joined = Path(folder) / "joined.mlpackage"
        ct.utils.save_multifunction(functions, str(joined))
        model = ct.models.MLModel(str(joined), skip_model_load=True)
        model.short_description = description
        model.license = "Apache-2.0"
        model.author = "PaddlePaddle; fine-tuned by Kellenok"
        model.save(str(target))


DETECTOR = {f"h{h}w{w}": (1, 3, h, w) for h, w in DETECTOR_SIZES}
RECOGNIZER = {f"w{w}": (1, 3, 48, w) for w in RECOGNIZER_WIDTHS}

if __name__ == "__main__":
    source, output = Path(sys.argv[1]), Path(sys.argv[2])
    output.mkdir(parents=True, exist_ok=True)
    package(source / "manga_det.onnx", DETECTOR, lambda y: mb.identity(x=y, name="map"), [("map", np.float32)],
            "PP-OCRv6_manga text line detector", output / "TextLineDetector.mlpackage")
    package(source / "manga_rec.onnx", RECOGNIZER,
            lambda y: (mb.reduce_argmax(x=y, axis=-1, keep_dims=False, name="symbol"), mb.reduce_max(x=y, axes=[-1], keep_dims=False, name="confidence")),
            [("symbol", np.int32), ("confidence", np.float32)], "PP-OCRv6_manga text line recognizer", output / "TextLineRecognizer.mlpackage")
