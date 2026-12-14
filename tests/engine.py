#!/usr/bin/env python3
"""Exercise the actual JasperEngine editor via its stdio MCP. Requires an empty working directory."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("editor", type=Path)
parser.add_argument("work", type=Path)
parser.add_argument("--audience", default="general", choices=["general", "mixed", "children"])
parser.add_argument("--ci-samples", action="store_true", help="Exercise --google-from-env with public Google samples")
parser.add_argument("--revenuecat", action="store_true", help="Add RevenueCat 11.10.0 and its transitive Play Billing 9.1.0")
args = parser.parse_args()
work = args.work.resolve()
work.mkdir(parents=True, exist_ok=True)
project = work / "game"
output = project / ".jasperengine/builds/source"
home = work / "home"
home.mkdir(exist_ok=True)
env = dict(os.environ, HOME=str(home), LIBGL_ALWAYS_SOFTWARE="1", LP_NUM_THREADS="3", JASPER_NO_UPDATE_CHECK="1")
for k in list(env):
    if k.startswith("XDG_") or k in ("DISPLAY", "WAYLAND_DISPLAY"):
        env.pop(k)
assert not project.exists(), "Use a fresh scratch directory"
editor = subprocess.Popen([str(args.editor.resolve()), "mcp", "--create", str(project), "--name", "WortiseDemo", "--headless"],
                          env=env, cwd=work, text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=(work / "editor.log").open("w"))
serial = 0


def rpc(method, params, notify=False):
    global serial
    serial += 1
    request = dict(jsonrpc="2.0", method=method, params=params)
    if not notify:
        request["id"] = serial
    print(json.dumps(request), file=editor.stdin, flush=True)
    if notify:
        return
    for line in editor.stdout:
        if not line.startswith("{"):
            continue
        msg = json.loads(line)
        if msg.get("id") != serial:
            continue
        if "error" in msg:
            raise RuntimeError(msg["error"])
        return msg["result"]
    raise RuntimeError("Editor exited. Check editor.log")


def tool(name, /, **args):
    result = rpc("tools/call", {"name": name, "arguments": args})
    text = result.get("content", [{}])[0].get("text", "{}")
    if result.get("isError"):
        raise RuntimeError(name + " " + re.sub(r"ca-app-pub-[0-9~]+", "***", text[:650]))
    obj = result.get("structuredContent") or json.loads(text)
    if name != "get_job" and obj.get("job_id"):
        for _ in range(900):
            job = tool("get_job", job_id=obj["job_id"])
            if job.get("status") in ("queued", "running", "pending"):
                time.sleep(1)
                continue
            if job.get("status") in ("failed", "cancelled"):
                raise RuntimeError(str(job)[:350])
            return job.get("result", job)
        raise TimeoutError(name)
    return obj


def public_id(file):
    return re.search(r"ca-app-pub-[0-9]+~[0-9]+", (ROOT / file).read_text())[0]


try:
    rpc("initialize", dict(protocolVersion="2025-06-18", capabilities={}, clientInfo={"name":"wortise-test","version":"1"}))
    rpc("notifications/initialized", {}, True)
    print("Editor initialized", flush=True)
    tool("save_project", untitled_scene_dir="scenes")
    android = public_id("tests/android/app/src/main/AndroidManifest.xml")
    ios = public_id("tests/ios/Info.plist")
    install = [sys.executable, str(ROOT / "tools/install.py"), str(project), "--audience", args.audience]
    values = {
        "android.package_name":"io.jasper.wortise.probe", "ios.bundle_identifier":"io.jasper.wortise.probe",
        "android.min_sdk": 24, "android.target_sdk": 36, "android.internet_access": "require", "ios.deployment_target":"15.0"}
    if args.ci_samples:
        install += ["--google-from-env", "both"]
    else:
        values["native_plugins.Wortise.GOOGLE_APP_ID_ANDROID"] = android
        values["native_plugins.Wortise.GOOGLE_APP_ID_IOS"] = ios
    subprocess.run(install, env=dict(env, GOOGLE_APP_ID_ANDROID=android, GOOGLE_APP_ID_IOS=ios), check=True)
    if args.revenuecat:
        billing = project / "plugins/native/ProbeBilling"
        (billing / "android").mkdir(parents=True)
        (billing / "plugin.yaml").write_text(
            'schemaVersion: 1\nname: ProbeBilling\nversion: 1.0.0\nandroid:\n'
            '  gradle_dependencies: ["com.revenuecat.purchases:purchases:11.10.0"]\n')
        # A separate, reachable plugin. Never configure a store, fetch products or make purchases.
        (billing / "android/ProbeBilling.java").write_text(
            'package io.jasper.probebilling;\n'
            'import com.revenuecat.purchases.Purchases;\n'
            'public final class ProbeBilling {\n'
            '    public static boolean isConfigured() { return Purchases.isConfigured(); }\n'
            '    public static String version() { return Purchases.getFrameworkVersion(); }\n'
            '}\n')
    tool("set_project_settings", values=values)
    listed = tool("native_plugins", action="list")
    assert not listed["missing_values"] and not listed["conflicts"]
    merged = listed["merged"]
    assert android in merged["android.manifest_application_xml"][0]["value"]
    assert ios in merged["ios.plist_entries"][0]["value"]
    assert "wortise-ios-sdk-spm" in str(merged["ios.swift_packages"]), merged["ios.swift_packages"]
    print("Plugin settings and dependencies merged", flush=True)
    made = tool("create_scene", name="WortiseMain", type="2D", path="scenes/WortiseMain", in_build=True)
    scene = made["scene"]["id"]
    tool("edit_build_scenes", action="set_start", scene=scene)
    entity = tool("create_entity", scene=scene, type="empty", name="Probe")
    tool("create_script", kind="lua", name="WortiseProbe", content=(ROOT / "examples/WortiseProbe.lua").read_text(),
         scene=scene, entity=entity["entity_id"])
    tool("save_scene", scene=scene)
    tool("save_project")
    tool("play", action="start", scene=scene, timeout_seconds=180)
    try:
        tool("wait", until="wortiseProbeResult ~= nil", timeout_seconds=20)
        result = tool("eval_lua", code="return wortiseProbeResult")["values"][0]
        assert result == "PASS", result
        print("PASS editor Play + real Native mock delivery", flush=True)
    finally:
        tool("play", action="stop")
    tool("build_project", mode="source", output_dir=str(output), overwrite=True, timeout_seconds=900)
    gradle = output / "workspaces/androidstudio"
    xcode = output / "workspaces/xcode"
    assert (gradle / "np-Wortise/build.gradle").is_file()
    assert "io.jasper.wortise.Wortise" in next(gradle.rglob("JasperNativeRegistry.java")).read_text()
    deps = (gradle / "nativeplugins/build.gradle").read_text()
    assert "com.wortise:android-sdk" in deps
    assert ("exclude group: 'com.pangle.global', module: 'tiktok-business-android-sdk-comp'" in deps) == (args.audience == "general")
    if args.revenuecat:
        assert "com.revenuecat.purchases:purchases:11.10.0" in deps
    consumer = (gradle / "np-Wortise/generated/consumer-rules.pro").read_text()
    assert ("NetExtParams$RenderType" in consumer) == (args.audience == "general")
    pbx = (xcode / "JasperEngine.xcodeproj/project.pbxproj").read_text()
    for needle in ["Wortise.swift", "WortiseSlot.swift", "WortiseViews.swift", "wortise-ios-sdk-spm", "WortiseSDK"]:
        assert needle in pbx, needle
    info = next(plistlib.loads(p.read_bytes()) for p in xcode.rglob("*.plist") if b"GADApplicationIdentifier" in p.read_bytes())
    assert info["GADApplicationIdentifier"] == ios and len(info["SKAdNetworkItems"]) == 59
    print("PASS Android and iOS source exports")
finally:
    editor.stdin.close()
    try:
        editor.wait(timeout=15)
    except subprocess.TimeoutExpired:
        editor.terminate()
