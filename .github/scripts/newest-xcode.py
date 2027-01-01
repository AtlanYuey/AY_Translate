#!/usr/bin/env python3
"""Print the developer folder of the newest installed Xcode, betas included."""
import plistlib
import re
from pathlib import Path


def newness(app):
    info = plistlib.loads((app / "Contents/version.plist").read_bytes())
    build = info["ProductBuildVersion"]
    # A seed's build ends in a small letter; the finished version follows it.
    return ([int(part) for part in info["CFBundleShortVersionString"].split(".")],
            not build[-1].islower(), [int(part) for part in re.findall(r"\d+", build)])


apps = {app.resolve() for app in Path("/Applications").glob("Xcode*.app")}
print(max(apps, key=newness) / "Contents/Developer")
