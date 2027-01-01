#!/usr/bin/env python3
"""Run the converted models in Core ML (macOS) and compare them with the ONNX originals.

Every combination runs in a process of its own, because a fault inside Core ML
ends the process. When one dies, the first graph node that causes it is searched.

    python3 tools/check-text-models.py <folder with the ONNX files> <work folder>
"""
import importlib.util
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import numpy as np

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent / "ScreenTranslate/Core/TextReader"


def picture(shape):
    """Dark strokes on white, normalized like a page."""
    rng = np.random.default_rng(7)
    _, _, h, w = shape
    image = np.ones((h, w), np.float32)
    for _ in range(max(12, h * w // 1500)):
        y, x = rng.integers(0, h), rng.integers(0, w)
        if rng.random() < .5: image[y:y + 2, x:x + rng.integers(4, 24)] = 0
        else: image[y:y + rng.integers(4, 24), x:x + 2] = 0
    return np.repeat(((image - .5) / .5)[None, None], 3, 1).astype(np.float32)


def run(package, units, shape, output, repeat=6):
    import coremltools as ct
    model = ct.models.MLModel(package, compute_units=getattr(ct.ComputeUnit, units))
    x = picture(shape); result = model.predict({"x": x}); times = []
    for _ in range(repeat):
        start = time.perf_counter(); model.predict({"x": x}); times.append(time.perf_counter() - start)
    np.savez(output, **result); print("%.0f ms" % (1000 * sorted(times)[len(times) // 2]))


def attempt(package, units, shape, work, reference=None):
    output = work / ("%s-%s-%s.npz" % (Path(package).stem, units, "x".join(map(str, shape[2:]))))
    output.unlink(missing_ok=True)
    try:
        done = subprocess.run([sys.executable, __file__, "run", str(package), units, ",".join(map(str, shape)), str(output)], capture_output=True, text=True, timeout=300)
    except subprocess.TimeoutExpired:
        return False, "TIMEOUT"
    if done.returncode or not output.exists():
        return False, "DIED %s %s" % (done.returncode, done.stderr.strip().split("\n")[-1][:200])
    text = done.stdout.strip().split("\n")[-1]
    if reference is not None:
        got = np.load(output)
        if "map" in got: text += ", largest difference %.4f" % np.abs(got["map"].reshape(reference.shape) - reference).max()
        else: text += ", %d of %d symbols differ" % ((got["symbol"].reshape(-1) != reference.argmax(-1).reshape(-1)).sum(), reference.shape[1])
    return True, text


def main(source, work):
    import coremltools as ct
    import onnx
    import onnxruntime as ort
    from coremltools.converters.mil import Builder as mb
    spec = importlib.util.spec_from_file_location("convert", HERE / "convert-text-models.py")
    tools = importlib.util.module_from_spec(spec); spec.loader.exec_module(tools)
    work.mkdir(parents=True, exist_ok=True)
    kinds = {"manga_det": ("TextLineDetector", tools.detector, [(1, 3, *s) for s in tools.DETECTOR_SIZES]),
             "manga_rec": ("TextLineRecognizer", tools.recognizer, [(1, 3, 48, w) for w in tools.RECOGNIZER_WIDTHS])}
    pool = ThreadPoolExecutor(2)
    for name, (title, make, shapes) in kinds.items():
        session = ort.InferenceSession(str(source / (name + ".onnx")), providers=["CPUExecutionProvider"])
        reference = {s: session.run(None, {session.get_inputs()[0].name: picture(s)})[0] for s in shapes}
        jobs = [(units, s) for units in ("CPU_ONLY", "CPU_AND_GPU", "CPU_AND_NE") for s in shapes]
        died = None
        for (units, s), (fine, text) in zip(jobs, pool.map(lambda j: attempt(ROOT / (title + ".mlpackage"), j[0], j[1], work, reference[j[1]]), jobs)):
            print(title, units, s[2:], text, flush=True)
            if not fine and units == "CPU_ONLY": died = died or s
        if not died: continue
        first = died[2:] if name == "manga_det" else died[3]
        variants = {"fp32": dict(precision=ct.precision.FLOAT32), "fixed": {("sizes" if name == "manga_det" else "widths"): [first]}}
        variants["fixed32"] = {**variants["fp32"], **variants["fixed"]}
        for label, options in variants.items():
            package = work / ("%s-%s.mlpackage" % (title, label)); make(source, package, **options)
            print(title, label, "CPU_ONLY", died[2:], attempt(package, "CPU_ONLY", died, work, reference[died])[1], flush=True)
        nodes = list(onnx.load(str(source / (name + ".onnx"))).graph.node)
        finish = lambda y: mb.cast(x=y, dtype="fp32", name="map")
        low, high = 5, len(nodes)  # `low` nodes are fine, `high` nodes die.
        while high - low > 1:
            middle = (low + high) // 2; package = work / ("%s-%d.mlpackage" % (title, middle))
            try:
                make(source, package, finish=finish, nodes=middle); fine, text = attempt(package, "CPU_ONLY", died, work)
            except Exception as error:
                print("  cannot cut at", middle, repr(error)[:150], flush=True); high -= 1; continue
            print("  first", middle, "nodes:", text, flush=True)
            if fine: low = middle
            else: high = middle
        for node in nodes[max(0, high - 12):high + 2]:
            print("  ", "->" if node is nodes[high - 1] else "  ", node.op_type, list(node.input), list(node.output), {a.name: onnx.helper.get_attribute_value(a) for a in node.attribute})


if __name__ == "__main__":
    if sys.argv[1] == "run": run(sys.argv[2], sys.argv[3], tuple(map(int, sys.argv[4].split(","))), sys.argv[5])
    else: main(Path(sys.argv[1]), Path(sys.argv[2]))
