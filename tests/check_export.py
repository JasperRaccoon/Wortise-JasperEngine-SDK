#!/usr/bin/env python3
"""Check resolved settings in the source export and its final debug manifest without printing IDs."""
import argparse
from pathlib import Path
import plistlib
import re
import xml.etree.ElementTree as ET

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("export", type=Path)
parser.add_argument("--audience", choices=["general", "mixed", "children"], default="general")
args = parser.parse_args()
android = args.export / "workspaces/androidstudio"
apple = args.export / "workspaces/xcode"
settings = (android / "nativeplugins/build.gradle").read_text()
general = args.audience == "general"
assert ("com.wortise:android-sdk:1.8.0" in settings) == general
assert ("com.wortise:android-sdk-families:1.8.1" in settings) != general
assert "np_wortise" in (android / "np-Wortise/build.gradle").read_text()
assert "io.jasper.wortise.Wortise" in next(android.rglob("JasperNativeRegistry.java")).read_text()
xml = list((android / "app/build/intermediates/merged_manifest").glob("debug/**/AndroidManifest.xml"))
assert len(xml) == 1, "Run :app:processDebugMainManifest first"
manifest = ET.parse(xml[0])
prefix = "{http://schemas.android.com/apk/res/android}"
permissions = [p.get(prefix+"name", "") for p in manifest.findall("uses-permission")]
assert permissions.count("android.permission.INTERNET") == 1
if args.audience == "children":
    assert "com.google.android.gms.permission.AD_ID" not in permissions
assert not any("LOCATION" in p for p in permissions), "Unexpected permission in isolated test"
assert manifest.find("application").get(prefix+"name") == "io.jasper.wortise.WortiseApplication", "Battery guard missing"
values = [node.get(prefix+"value", "") for node in manifest.findall("application/meta-data")
          if node.get(prefix+"name") == "com.google.android.gms.ads.APPLICATION_ID"]
pattern = r"ca-app-pub-[0-9]{16}~[0-9]{10}"
assert len(values) == 1 and re.fullmatch(pattern, values[0])
pbx = (apple / "JasperEngine.xcodeproj/project.pbxproj").read_text()
for expected in ("WortiseSDK", "Wortise.swift", "WortiseSlot.swift", "WortiseViews.swift",
                 "@executable_path/Frameworks", "-ObjC", "SWIFT_OBJC_BRIDGING_HEADER"):
    assert expected in pbx, expected
info = next(plistlib.loads(p.read_bytes()) for p in apple.rglob("*.plist") if b"GADApplicationIdentifier" in p.read_bytes())
assert re.fullmatch(pattern, info["GADApplicationIdentifier"])
assert len({x["SKAdNetworkIdentifier"] for x in info["SKAdNetworkItems"]}) == 59
print("PASS", args.audience, "merged manifest, Gradle and Xcode settings")
