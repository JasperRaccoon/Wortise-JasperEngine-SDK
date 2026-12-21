#!/usr/bin/env python3
"""Install and verify the exported smoke game on a dedicated emulator or simulator."""
import argparse
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import time
import zipfile

ROOT = Path(__file__).resolve().parent
PACKAGE = "io.jasper.wortise.probe"


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def run(*command):
    result = subprocess.run(command, capture_output=True, timeout=100, text=True, errors="replace")
    require(result.returncode == 0, f"{Path(command[0]).name} failed. Check the build and selected virtual device.")
    return result.stdout.strip()


def sample(path):
    return re.search(r"ca-app-pub-[0-9]+~[0-9]+", (ROOT / path).read_text())[0]


def check_scripts(read):
    for path in ("examples/WortiseProbe.lua", "lua/wortise.lua", "lua/wortise_html.lua", "lua/wortise_controller.lua"):
        expected = ROOT.parent / path
        require(read(expected.name) == expected.read_bytes(), "Re-export and build the current " + expected.name)


def wait_for(platform, output):
    target = "WortiseProbe PASS " + platform
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline:
        log = output()
        require("WortiseProbe FAIL" not in log, "Probe reported failure")
        if target in log:
            print(target)
            return
        time.sleep(0.7)
    raise SystemExit("Game did not report " + target)


def android(apk):
    serial = os.environ.get("ANDROID_SERIAL", "")
    require(re.fullmatch("emulator-[0-9]+", serial), "Set ANDROID_SERIAL to a dedicated emulator")
    home = Path(os.environ["ANDROID_HOME"])
    binaries = sorted((home / "build-tools").glob("*/aapt"))
    require(binaries, "Install Android build tools")
    aapt = binaries[-1]
    package_info = run(aapt, "dump", "badging", apk)
    require(f"package: name='{PACKAGE}'" in package_info, "Expected the probe APK")
    manifest = run(aapt, "dump", "xmltree", apk, "AndroidManifest.xml")
    require(sample("android/app/src/main/AndroidManifest.xml") in manifest, "Expected a public sample app ID")
    with zipfile.ZipFile(apk) as game:
        check_scripts(lambda name: game.read("assets/" + name))
    launchable = re.search(r"launchable-activity: name='([^']+)'", package_info)
    require(launchable, "Probe has no launchable activity")

    def adb(*args):
        return run(home / "platform-tools/adb", "-P", os.environ.get("ANDROID_ADB_SERVER_PORT", "5037"),
                   "-s", serial, *args)

    require(adb("shell", "getprop", "ro.product.cpu.abi") == "x86_64", "Expected an x86_64 emulator")
    require("Success" in adb("install", "-r", apk), "Could not install probe")
    adb("shell", "am", "force-stop", PACKAGE)
    adb("shell", "am", "start", "-W", "-n", PACKAGE + "/" + launchable[1])
    try:
        pid = adb("shell", "pidof", PACKAGE)
        require(pid.isdecimal(), "No running probe")
        wait_for("android", lambda: adb("logcat", "-d", "--pid=" + pid))
    finally:
        adb("shell", "am", "force-stop", PACKAGE)


def ios(app):
    device = os.environ.get("SIMULATOR_UDID", "")
    require(re.fullmatch(r"[a-fA-F0-9-]{36}", device), "Set SIMULATOR_UDID to a dedicated simulator")
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == PACKAGE and "iPhoneSimulator" in info["CFBundleSupportedPlatforms"],
            "Expected the simulator probe app")
    require(info.get("GADApplicationIdentifier") == sample("ios/Info.plist"), "Expected a public sample app ID")
    check_scripts(lambda name: (app / "lua" / name).read_bytes())
    run("xcrun", "simctl", "install", device, app)
    # simctl redirects some system temporary paths into the simulator's filesystem.
    with tempfile.TemporaryDirectory(dir=Path.cwd()) as work:
        out = Path(work) / "game.log"
        err = Path(work) / "game-error.log"
        out.touch()
        err.touch()
        run("xcrun", "simctl", "launch", "--terminate-running-process",
            "--stdout=" + str(out), "--stderr=" + str(err), device, PACKAGE)
        try:
            wait_for("ios", lambda: out.read_text(errors="replace") + err.read_text(errors="replace"))
        finally:
            run("xcrun", "simctl", "terminate", device, PACKAGE)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--android-apk", type=Path)
    group.add_argument("--ios-app", type=Path)
    args = parser.parse_args()
    if args.android_apk:
        android(args.android_apk.resolve())
    else:
        ios(args.ios_app.resolve())
