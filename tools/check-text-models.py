#!/usr/bin/env python3
"""Run every function of the bundled models in Core ML (macOS) and compare it with the ONNX original.

Each one runs in a process of its own, because a fault inside Core ML ends the
process. That is how flexible input shapes failed.

    python3 tools/check-text-models.py <folder with the ONNX files>
"""
import subprocess
import sys
import tempfile
import time
from pathlib import Path
import numpy as np

MODELS = Path(__file__).resolve().parent.parent / "ScreenTranslate/Core/TextReader"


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


def run(package, function, shape, output):
    import coremltools as ct
    start = time.perf_counter(); compiled = ct.models.utils.compile_model(package); compiling = time.perf_counter() - start
    start = time.perf_counter()
    model = ct.models.CompiledMLModel(compiled, compute_units=ct.ComputeUnit.CPU_ONLY, function_name=function)
    loading = time.perf_counter() - start
    x = picture(shape); result = model.predict({"x": x}); times = []
    for _ in range(8):
        start = time.perf_counter(); model.predict({"x": x}); times.append(time.perf_counter() - start)
    np.savez(output, **result)
    print("compile %.1f s, load %.0f ms, predict %.0f ms" % (compiling, 1000 * loading, 1000 * sorted(times)[4]))


def main(source):
    import coremltools as ct
    import onnxruntime as ort
    bad = 0
    for title, name in (("TextLineDetector", "manga_det"), ("TextLineRecognizer", "manga_rec")):
        package = MODELS / (title + ".mlpackage")
        session = ort.InferenceSession(str(source / (name + ".onnx")), providers=["CPUExecutionProvider"])
        for function in ct.models.MLModel(str(package), skip_model_load=True).get_spec().description.functions:
            shape = tuple(function.input[0].type.multiArrayType.shape)
            with tempfile.TemporaryDirectory() as folder:
                output = Path(folder) / "result.npz"
                done = subprocess.run([sys.executable, __file__, "run", str(package), function.name, ",".join(map(str, shape)), str(output)], capture_output=True, text=True)
                if done.returncode or not output.exists():
                    bad += 1; print(title, function.name, "DIED", done.returncode, done.stderr.strip()[-300:], flush=True); continue
                got = dict(np.load(output))
            reference = session.run(None, {session.get_inputs()[0].name: picture(shape)})[0]
            if "map" in got:
                difference = np.abs(got["map"].reshape(reference.shape) - reference)
                fine, text = difference.mean() < .005, "map differs by %.5f on average, %.3f at most" % (difference.mean(), difference.max())
            else:
                wrong = int((got["symbol"].reshape(-1) != reference.argmax(-1).reshape(-1)).sum())
                fine, text = wrong * 20 <= reference.shape[1], "%d of %d symbols differ" % (wrong, reference.shape[1])
            bad += not fine
            print(title, function.name, done.stdout.strip().split("\n")[-1] + ",", text, "" if fine else "  <-- too much", flush=True)
    sys.exit(bad and "%d functions failed" % bad)


if __name__ == "__main__":
    if sys.argv[1] == "run": run(sys.argv[2], sys.argv[3], tuple(map(int, sys.argv[4].split(","))), sys.argv[5])
    else: main(Path(sys.argv[1]))
