#!/usr/bin/env python3
"""Install the bridge, Lua modules and optional C++ include. No network access."""
import argparse
import json
import os
from pathlib import Path
import re
import sys
import tempfile
if __package__:
    from .export_cpp import header
else:
    from export_cpp import header

ROOT = Path(__file__).resolve().parents[1]
PLUGIN = Path("plugins/native/Wortise")
JAVA_CLASS = re.compile(r"(?:[A-Za-z_]\w*\.)+[A-Za-z_]\w*", re.ASCII)
GOOGLE_ID = re.compile(r"ca-app-pub-[0-9]{16}~[0-9]{10}")


def lua_dir(project, override):
    if override is not None:
        return Path(override)
    yaml = (project / "project.yaml").read_text(encoding="utf-8")
    match = re.search(r"^luaDir:[ \t]*(.*)$", yaml, re.MULTILINE)
    if not match:
        return Path(".")
    value = match[1].strip()
    if value.startswith(("'", '"')) and value[-1:] == value[0]:
        value = value[1:-1]
    elif any(c in value for c in "#{}[]&*!|>"):
        raise ValueError("Specify --lua-dir explicitly for non-scalar luaDir")
    return Path(value or ".")


def configure(manifest, audience, platform, att_description=None):
    if att_description is not None:
        if audience == "children" or not att_description.strip() or any(
                ord(c) < 32 or c in "\u2028\u2029" for c in att_description) or "${" in att_description:
            raise ValueError("ATT requires a single literal description for an eligible audience")
        value = json.dumps(att_description.strip(), ensure_ascii=False)
        manifest = manifest.replace("  plist_entries:\n",
                                    '  plist_entries:\n    NSUserTrackingUsageDescription: ' + value + '\n')
    if audience != "general":
        manifest = "\n".join(
            '    - "com.wortise:android-sdk-families:1.8.1"' if "com.wortise:android-sdk:" in line else line
            for line in manifest.split("\n")
            if not any(item in line for item in ("artifact.bytedance.com", "artifactory.bidmachine.io", "# Keep Pangle"))
        )
    if audience == "children":
        removal = ('  manifest_xml: |\n'
                   '    <uses-permission android:name="com.google.android.gms.permission.AD_ID" tools:node="remove"/>\n')
        manifest = manifest.replace("  manifest_application_xml:", removal + "  manifest_application_xml:")
    # Optional CI mode. Read from the job environment and write only the staging plugin.
    for os_name in {"android": ["ANDROID"], "ios": ["IOS"], "both": ["ANDROID", "IOS"]}.get(platform, []):
        name = "GOOGLE_APP_ID_" + os_name
        app_id = os.environ.get(name, "")
        if not GOOGLE_ID.fullmatch(app_id):
            raise ValueError(f"{name} missing or invalid. Expected a Google app ID with a tilde")
        manifest = manifest.replace("${" + name + "}", app_id)
        manifest = "\n".join(line for line in manifest.split("\n") if "{name: " + name + "," not in line)
    return manifest.replace("values:\nandroid:", "values: []\nandroid:")


def install(project, lua=None, audience="general", google_from_env=None, force=False, check=False,
            att_description=None, cpp_dir=None, application_base=None):
    project = project.resolve()
    if not (project / "project.yaml").is_file():
        raise ValueError("Expected project.yaml in the game root")
    if application_base is not None and not JAVA_CLASS.fullmatch(application_base):
        raise ValueError("--application-base expects a full Java class name")
    lua_path = lua_dir(project, lua)
    files = {lua_path / name: (ROOT / "lua" / name).read_bytes()
             for name in ("wortise.lua", "wortise_html.lua", "wortise_controller.lua")}
    if cpp_dir is not None:
        files[Path(cpp_dir) / "WortiseController.hpp"] = header()
    for path in (ROOT / PLUGIN).rglob("*"):
        rel = path.relative_to(ROOT)
        if not path.is_file() or path.suffix == ".meta" or any(part.startswith(".") for part in rel.parts):
            continue
        data = path.read_bytes()
        if path.name == "plugin.yaml":
            data = configure(data.decode(), audience, google_from_env, att_description).encode()
        elif path.name == "WortiseApplication.java" and application_base:
            data = data.replace(b"extends Application {", b"extends " + application_base.encode() + b" {")
        elif path.name == "wortise.xml":
            data = data.replace(b">general<", b">" + audience.encode() + b"<")
        elif path.name == "proguard-rules.pro" and audience != "general":
            data = b"# The Families artifact does not include Pangle.\n"
        files[rel] = data
    changes = {}
    for rel, data in files.items():
        dest = (project / rel).resolve()
        if project not in dest.parents or (project / rel).is_symlink():
            raise ValueError(f"Destination must be inside project and not a symlink: {rel}")
        if dest.exists():
            if dest.read_bytes() == data:
                continue
            if not force and not check:
                raise ValueError(f"{rel} differs. Review first, then pass --force to replace SDK files")
        changes[dest] = data
    if check and changes:
        raise ValueError(f"{len(changes)} SDK files missing or different")
    for dest, data in changes.items():
        dest.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=dest.parent, delete=False) as tmp:
            tmp.write(data)
        os.replace(tmp.name, dest)
    return len(changes)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("project", type=Path)
    parser.add_argument("--lua-dir", dest="lua", help="Relative to game root. Default reads luaDir from project.yaml")
    parser.add_argument("--audience", choices=["general", "mixed", "children"], default="general")
    parser.add_argument("--att-description", help="App-specific NSUserTrackingUsageDescription for iOS")
    parser.add_argument("--cpp-dir", help="Stage the generated C++ include relative to the project root")
    parser.add_argument("--application-base", metavar="CLASS",
                        help="The game's own Android Application class, kept as the base of WortiseApplication")
    parser.add_argument("--google-from-env", choices=["android", "ios", "both"],
                        help="CI staging only. Bake GOOGLE_APP_ID_ANDROID / GOOGLE_APP_ID_IOS into the plugin")
    parser.add_argument("--force", action="store_true", help="Replace changed SDK files")
    parser.add_argument("--check", action="store_true", help="Check installation without changing files")
    try:
        count = install(**vars(parser.parse_args()))
        print(f"Wortise SDK ready. {count} files changed.")
    except (OSError, ValueError) as error:
        sys.exit(str(error))
