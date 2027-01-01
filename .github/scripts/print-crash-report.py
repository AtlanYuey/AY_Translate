#!/usr/bin/env python3
"""Print why a test process crashed: the reason and the frames of the thread that did."""
import json
import pathlib
import time

folder = pathlib.Path.home() / "Library/Logs/DiagnosticReports"
for _ in range(20):  # macOS writes the report a few seconds after the crash.
    reports = sorted(folder.glob("xctest*.ips"), key=lambda p: p.stat().st_mtime)
    if reports:
        break
    time.sleep(3)
for path in reports[-2:]:
    body = json.loads(path.read_text().split("\n", 1)[1])
    print(path.name, json.dumps({k: body.get(k) for k in ("exception", "termination", "asi")}, ensure_ascii=False))
    images = body["usedImages"]
    for frame in body["threads"][body["faultingThread"]]["frames"][:40]:
        print("  ", images[frame["imageIndex"]].get("name"), frame.get("symbol", hex(frame["imageOffset"])), frame.get("sourceFile", ""), frame.get("sourceLine", ""))
if not reports:
    print("no crash report")
