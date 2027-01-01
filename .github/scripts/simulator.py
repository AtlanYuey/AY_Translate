#!/usr/bin/env python3
"""Print the test destination of a device with the newest iOS the selected
Xcode knows, installing that iOS first when the machine lacks it."""
import json
import subprocess
import sys

family = sys.argv[1] if len(sys.argv) > 1 else "iPhone"


def run(*command):
    return subprocess.run(command, check=True, stdout=subprocess.PIPE, text=True).stdout


def listing(kind):
    return json.loads(run("xcrun", "simctl", "list", kind, "--json"))[kind]


def version(text):
    return [int(part) for part in text.split(".")][:2]


def runtimes():
    """The installed iOS versions, newest first."""
    found = [r for r in listing("runtimes") if r.get("isAvailable") and ".iOS-" in r["identifier"]]
    return sorted(found, key=lambda r: version(r["version"]), reverse=True)


def device(runtime):
    # The foldable has its own check; "iPhone" means a regular one.
    found = [d for d in listing("devices").get(runtime["identifier"], [])
             if d.get("isAvailable") and d["name"].startswith(family) and (family == "iPhone Duo") == d["name"].startswith("iPhone Duo")]
    return max(found, key=lambda d: d["name"], default=None)


sdk = run("xcrun", "--sdk", "iphonesimulator", "--show-sdk-version").strip()
for attempt in range(3):
    installed = runtimes()
    if installed and version(installed[0]["version"]) >= version(sdk):
        break
    log = subprocess.run(["xcodebuild", "-downloadPlatform", "iOS"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True).stdout
    print(log[-400:], file=sys.stderr)
else:
    sys.exit(f"The iOS {sdk} simulator could not be installed. This is a runner prerequisite failure, not a source failure.")

chosen = device(installed[0])
if chosen:
    identifier = chosen["udid"]
else:
    # A freshly installed iOS has no devices yet: make the one an earlier has.
    model = next(d for d in map(device, installed[1:]) if d)
    identifier = run("xcrun", "simctl", "create", model["name"], model["deviceTypeIdentifier"], installed[0]["identifier"]).strip()
print(f"iOS {installed[0]['version']}, {(chosen or model)['name']}", file=sys.stderr)
print("platform=iOS Simulator,id=" + identifier)
