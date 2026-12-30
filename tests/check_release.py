#!/usr/bin/env python3
"""Verify R8 logs, resolved libraries, keep rules and DEX in the general-audience smoke export."""
import argparse
from io import BytesIO
from pathlib import Path
import re
import struct
import subprocess
import tempfile
import zipfile

ANNOTATIONS = {
    "com.bytedance.sdk.openadsdk.core.model.NetExtParams$RenderType",
    "com.bytedance.sdk.openadsdk.core.settings.TTSdkSettings$FETCH_REQUEST_SOURCE",
}
REMOVED = ("QueryPurchaseHistoryParams", "QueryPurchaseHistoryParams$Builder", "SkuDetails",
           "SkuDetailsParams", "SkuDetailsParams$Builder", "SkuDetailsResponseListener")
MEDIATION = ("bidmachine/BidMachine", "facebook/Facebook", "fyber/Fyber", "inmobi/InMobi",
             "pangle/Pangle", "unity/Unity", "vungle/Vungle")


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def check_log(log, standalone):
    # Pangle's own -ignorewarnings can let Gradle succeed despite an unresolved class.
    missing = set(re.findall(r"Missing class ([\w.$]+)", log))
    require(not missing, f"R8 reported {len(missing)} missing classes. Inspect the local build log.")
    require("BUILD SUCCESSFUL" in log and "ERROR: R8" not in log, "Expected successful Gradle output")
    require(re.search(r"^> Task :app:minifyReleaseWithR8\s*$", log, re.M),
            "Run minifyReleaseWithR8 again without task or build cache reuse")
    require("releaseRuntimeClasspath" in log, "Include :app:dependencies --configuration releaseRuntimeClasspath")
    require("tiktok-business-android-sdk-comp" not in log, "Unexpected TikTok App Events dependency")
    expected = ["com.wortise:android-sdk:1.8.0", "com.pangle.global:pag-sdk:8.2.0.4",
                "com.pangle.global:pag-sdk-ad:unfat-8204-20260721194003-release"]
    if standalone:
        require("com.revenuecat.purchases:" not in log and "com.android.billingclient:billing:" not in log,
                "Unexpected purchase SDK in standalone export")
    else:
        expected += ["com.revenuecat.purchases:purchases:11.10.0", "com.android.billingclient:billing:9.1.0"]
    for dependency in expected:
        require(re.search(re.escape(dependency) + r"(?=\s|$)(?! +->)", log), "Check resolved " + dependency)


def check_rules(studio):
    consumer = (studio / "np-Wortise/generated/consumer-rules.pro").read_text()
    rules = {line.strip() for line in consumer.splitlines() if line.strip().startswith(("-dont", "-ignore"))}
    require(rules == {"-dontwarn " + item for item in ANNOTATIONS}, "Unexpected Wortise consumer rules")
    config = (studio / "app/build/outputs/mapping/release/configuration.txt").read_text()
    for rule in rules:
        require(rule in config, "Wortise consumer rule missing in merged R8 configuration")
    require(not re.search(r"^-dontwarn\s+(?:com\.android\.billingclient|com\.tiktok|\*\*)", config, re.M),
            "Unexpected Billing, TikTok or global suppression in merged rules")
    if re.search(r"^-ignorewarnings\b", config, re.M):
        print("NOTE merged -ignorewarnings found. Inspect dependency rules even if Gradle succeeded.")


def check_annotations(aar):
    """Re-audit the two narrow exclusions whenever Pangle changes its published bytecode."""
    with zipfile.ZipFile(aar) as package:
        contents = package.read("classes.jar")
    references = {name: [] for name in ANNOTATIONS}
    with zipfile.ZipFile(BytesIO(contents)) as jar:
        require("com/bytedance/sdk/openadsdk/api/init/PAGSdk.class" in jar.namelist(), "Expected pag-sdk-ad AAR")
        for path in jar.namelist():
            if not path.endswith(".class"):
                continue
            data = jar.read(path)
            require(b"com/tiktok/" not in data and b"com.tiktok." not in data, "Review Pangle to TikTok linkage")
            for name in ANNOTATIONS:
                if name.replace(".", "/").encode() in data:
                    references[name].append(path[:-6].replace("/", "."))
    with tempfile.TemporaryDirectory() as work:
        jar = Path(work) / "classes.jar"
        jar.write_bytes(contents)
        for name, classes in references.items():
            require(len(classes) == 1, "Review Pangle references to " + name)
            text = subprocess.check_output(["javap", "-v", "-p", "-classpath", str(jar), classes[0]], text=True)
            simple = name.rsplit(".", 1)[-1]
            annotation = r"RuntimeInvisible(?:Parameter)?Annotations:\s+(?:parameter 0:\s+)?0: #\d+\(\)\s+" + re.escape(name)
            require(text.count(simple) == 2 and re.search(annotation, text), "Review annotation " + name)
    print("PASS both Pangle references are invisible annotations, no direct TikTok linkage")


def defined_types(dex):
    """Resolve class_def → type_id → string_id. A reference alone does not prove a class is packaged."""
    def word(offset):
        return struct.unpack_from("<I", dex, offset)[0]

    strings, types, count, classes = word(0x3c), word(0x44), word(0x60), word(0x64)
    for entry in range(classes, classes + 32 * count, 32):
        descriptor = word(types + 4 * word(entry))
        start = word(strings + 4 * descriptor)
        while dex[start] & 0x80:  # Skip the ULEB128 length of the descriptor.
            start += 1
        start += 1
        yield dex[start:dex.index(b"\0", start)]


def check_dex(files, standalone):
    # The battery guard recognizes the DT Exchange receiver by its package name.
    required = {b"Lio/jasper/wortise/Wortise;", b"Lio/jasper/wortise/WortiseApplication;",
                b"Lcom/fyber/inneractive/sdk/bidder/f;", b"Lcom/bytedance/sdk/openadsdk/api/init/PAGSdk;"}
    if not standalone:
        required.update({b"Lcom/android/billingclient/api/BillingClient;", b"Lio/jasper/probebilling/ProbeBilling;"})
    required.update(("Lcom/google/ads/mediation/" + network + "MediationAdapter;").encode() for network in MEDIATION)
    excluded = {b"Lcom/tiktok/iap/billing/client/V5_V8BillingProxy;"}
    excluded.update(("Lcom/android/billingclient/api/" + name + ";").encode() for name in REMOVED)
    for dex in files:
        require(dex.startswith(b"dex\n"), "Expected compiled DEX")
        require(not any(item in dex for item in excluded), "Legacy billing reference remains in DEX")
        required.difference_update(defined_types(dex))
    require(not required, "Missing DEX definitions " + ", ".join(sorted(x.decode() for x in required)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("export", type=Path)
    parser.add_argument("gradle_log", type=Path)
    parser.add_argument("--apk", type=Path, help="Also inspect the final Release APK")
    parser.add_argument("--pangle-aar", type=Path, help="Check Pangle annotations in pag-sdk-ad with javap")
    parser.add_argument("--standalone", action="store_true", help="Expect no purchase library in the export")
    args = parser.parse_args()
    studio = args.export / "workspaces/androidstudio"
    check_log(args.gradle_log.read_text(errors="replace"), args.standalone)
    check_rules(studio)
    dex = studio / "app/build/intermediates/dex/release/minifyReleaseWithR8"
    check_dex((path.read_bytes() for path in dex.glob("classes*.dex")), args.standalone)
    if args.apk:
        with zipfile.ZipFile(args.apk) as apk:
            check_dex((apk.read(name) for name in apk.namelist() if re.fullmatch(r"classes\d*\.dex", name)),
                      args.standalone)
    if args.pangle_aar:
        check_annotations(args.pangle_aar)
    mode = "standalone" if args.standalone else "RevenueCat 11.10.0, Billing 9.1.0"
    print(f"PASS R8, {mode}, 7 mediation adapters, no legacy TikTok IAP")
