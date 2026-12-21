#!/usr/bin/env python3
"""Check a built .app without dumping app identifiers, tracking domains or usage strings."""
import argparse
from pathlib import Path
import plistlib


def inspect(app, require_att=False):
    app = app.resolve()
    with (app / "Info.plist").open("rb") as file:
        info = plistlib.load(file)
    description = info.get("NSUserTrackingUsageDescription")
    att = (isinstance(description, str) and bool(description.strip())
           and "$(" not in description and "${" not in description)
    errors = []
    if require_att and not att:
        errors.append("Missing or unresolved NSUserTrackingUsageDescription")
    entries = []
    for path in sorted(app.rglob("PrivacyInfo.xcprivacy")):
        if app not in path.resolve().parents:
            raise ValueError("Privacy manifest outside app bundle")
        with path.open("rb") as file:
            manifest = plistlib.load(file)
        declared = manifest.get("NSPrivacyTracking")
        domains = manifest.get("NSPrivacyTrackingDomains", [])
        types = manifest.get("NSPrivacyCollectedDataTypes", [])
        if ((declared is not None and type(declared) is not bool)
                or not isinstance(domains, list) or not all(isinstance(d, str) for d in domains)
                or not isinstance(types, list) or not all(isinstance(d, dict) for d in types)):
            errors.append("Invalid privacy manifest in " + path.parent.name)
            continue
        tracked = sum(item.get("NSPrivacyCollectedDataTypeTracking") is True for item in types)
        entries.append((path.parent.name if path.parent != app else "app", declared, len(domains), tracked))
    if not entries:
        errors.append("No privacy manifests found in app")
    return att, entries, errors


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("--require-att", action="store_true", help="Fail if the ATT purpose string is missing")
    args = parser.parse_args()
    try:
        att, entries, errors = inspect(args.app, args.require_att)
    except (OSError, ValueError, plistlib.InvalidFileException) as exc:
        parser.error(str(exc))
    print("ATT purpose string", "present" if att else "missing", "| privacy manifests", len(entries))
    for bundle, tracking, domains, tracked_types in entries:
        if tracking or domains or tracked_types:
            print("Review", bundle, "tracking", tracking, "domains", domains, "tracking data types", tracked_types)
    print("Static declarations only. Verify partner settings, consent propagation and App Store disclosures separately.")
    if errors:
        raise SystemExit("\n".join(errors))
