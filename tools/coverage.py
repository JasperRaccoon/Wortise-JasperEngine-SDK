#!/usr/bin/env python3
"""Check all non-deprecated format delegates and render the public event matrix."""
import argparse
from pathlib import Path
import re
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
PLUGIN = ROOT / "plugins/native/Wortise"
OUT = ROOT / "docs/COVERAGE.md"
FORMATS = ["AppOpen", "Interstitial", "Rewarded", "Banner", "Native"]
OPERATIONS = {
    "initialize", "status", "wait", "requestConsent", "requestTracking", "requestLocation",
    "getConsent", "getUserData", "setUserData", "addEmail", "clearUserData", "load", "state",
    "assets", "show", "tryToShow", "hide", "pause", "resume", "isLoaded", "isDestroyed",
    "setRefresh", "destroy", "destroyAll",
}
LOCAL = {"available", "on", "off", "bindHtml", "controller"}
INTERNAL = {"place"}
# Android suffix, Swift method, Lua event
EVENTS = [
    ("Loaded", "didLoad", "loaded"),
    ("FailedToLoad", "didFailToLoad", "failed / load"),
    ("Shown", "didShow", "shown"),
    ("FailedToShow", "didFailToShow", "failed / show"),
    ("Dismissed", "didDismiss", "dismissed"),
    ("Impression", "didImpress", "impression"),
    ("Clicked", "didClick", "clicked"),
    ("RevenuePaid", "didPayRevenue", "revenue"),
    ("Completed", "didComplete", "completed → rewarded si hay éxito"),
]


def rows():
    for fmt in FORMATS:
        for java, swift, event in EVENTS:
            if fmt in ("Banner", "Native") and java in ("Shown", "FailedToShow", "Dismissed"):
                continue
            if java == "Completed" and fmt != "Rewarded":
                continue
            label = fmt[0].lower() + fmt[1:] + "Ad"
            yield fmt, "on" + fmt + java, swift + "(" + label, event


def compare(source, expected, actual):
    if actual != expected:
        raise SystemExit(f"{source} mismatch. Missing {sorted(expected - actual)}, unexpected {sorted(actual - expected)}")


def expect(source, content, signatures):
    for signature in signatures:
        if signature not in content:
            raise SystemExit(f"{source} missing {signature}")


def check_sources():
    java = (PLUGIN / "android/WortiseSlot.java").read_text()
    swift = (PLUGIN / "ios/WortiseSlot.swift").read_text()
    compare("Android listener", {row[1] for row in rows()}, set(re.findall(r"@Override public void (on\w+)\(", java)))
    compare("Swift delegate", {row[2] for row in rows()}, set(re.findall(r"func (did\w+\(\w+Ad)[: ]", swift)))
    lua = (ROOT / "lua/wortise.lua").read_text()
    html = (ROOT / "lua/wortise_html.lua").read_text()
    compare("Lua API", OPERATIONS | LOCAL, set(re.findall(r"^function W\.(\w+)\(", lua, re.M)))
    compare("Lua commands", OPERATIONS, set(re.findall(r'invoke\("(\w+)"', lua)))
    compare("HTML commands", INTERNAL | {"destroy"}, set(re.findall(r'invoke\("(\w+)"', html)))
    shared = {"tick", "ready", "status", "enable", "visible", "place", "show", "poll", "privacy", "stop"}
    compare("controller Lua", shared | {"bindHtml", "unbindHtml"}, set(re.findall(r"function ads:(\w+)\(", lua)))
    policy = (ROOT / "lua/wortise_controller.lua").read_text()
    expect("controller policy", policy, ["function Controller:" + op + "(" for op in shared])
    cpp = (ROOT / "cpp/WortiseController.hpp").read_text()
    expect("controller C++", cpp, ['call("' + op + '"' for op in shared])
    expect("HTML binding", html, ["getBoundingClientRect()", "Engine.viewRect", "Engine.onDraw:remove"])
    for plat, ext in (("android", "java"), ("ios", "swift")):
        bridge = (PLUGIN / plat / ("Wortise." + ext)).read_text()
        expect(plat, bridge, ['"' + op + '"' for op in OPERATIONS | INTERNAL])
        expect(plat, bridge, ['"consent"', '"consentChanged"', '"initialized"'])
        expect(plat, bridge, ['"canRequestAds"', '"consentStatus"', '"privacyOptionsRequired"', '"consent_pending"'])
        if plat == "android":
            expect(plat, bridge, ["ConsentManager.addListener(", "ConsentManager.requestIfRequired(",
                                  "ConsentManager.request(", "ConsentManager.edit(", "WortiseSdk.wait("])
        else:
            expect(plat, bridge, ["func didConsentChange(", "WAConsentManager.shared.add(delegate:",
                                  "WAConsentManager.shared.request(ifRequired:", "WortiseAds.shared.wait"])


def check_android(path):
    with tempfile.TemporaryDirectory() as temp:
        jar = path
        if path.suffix == ".aar":
            jar = Path(temp) / "classes.jar"
            with zipfile.ZipFile(path) as aar:
                jar.write_bytes(aar.read("classes.jar"))
        types = ["com.wortise.ads." + f.lower() + "." + f + "Ad$Listener" for f in FORMATS[:-1]]
        types.append("com.wortise.ads.natives.NativeAdLoader$Listener")
        api = subprocess.check_output(["javap", "-public", "-classpath", str(jar), *types], text=True)
        methods = set(re.findall(r" public (?:abstract |default )?void (on\w+)\(", api))
        compare("Android SDK", methods, {row[1] for row in rows()})
        privacy = subprocess.check_output(["javap", "-public", "-classpath", str(jar),
                                           "com.wortise.ads.WortiseSdk", "com.wortise.ads.consent.ConsentManager"],
                                          text=True)
        expect("Android SDK", privacy, ["void initialize(", "void wait(", "boolean isReady()",
                                        "void addListener(", "void edit(", "void request(", "void requestIfRequired(",
                                        "boolean canCollectData(", "boolean canRequestPersonalizedAds("])


def check_ios(path):
    api = path.read_text()
    methods = set()
    for fmt in FORMATS:
        block = api.split("public protocol WA" + fmt + "Delegate {", 1)[1].split("\n}", 1)[0]
        methods.update(re.findall(r"func (\w+\(\w+)", block))
    compare("Swift SDK", methods, {row[2] for row in rows()})
    expect("Swift SDK", api, ["func initialize(assetKey:", "func wait(_ delegate:", "var isReady:",
                              "func didConsentChange(_ data:", "func add(delegate:", "func request(_ controller:",
                              "func request(ifRequired controller:", "var canCollectData:", "var canRequestPersonalizedAds:"])


def render():
    text = """# Matriz de cobertura

Generada con `python3 tools/coverage.py --write`. Cada fila representa un callback de anuncios de los SDK nativos.
La comprobación estática compara los métodos implementados con esta lista. Con `--android` y `--ios`
también contrasta las interfaces públicas del AAR y el XCFramework. Ver [pruebas](TESTS.md)
para distinguir cobertura de firmas, ejecución con datos sintéticos y pruebas de anuncios.

| Formato | Listener Android | Delegate iOS (primer argumento) | Evento Lua y fase |
|---|---|---|---|
"""
    for fmt, android, ios, event in rows():
        text += f"| {fmt} | `{android}` | `{ios}:…)` | {event} |\n"
    return text + """
## Operaciones y límites

Se comprueban las 29 funciones públicas de Lua, las 25 operaciones de puente y las firmas
de inicio y consentimiento. Algunas operaciones son específicas de una plataforma. El resto
de la API Lua administra la disponibilidad del plugin y las suscripciones.

| Área | Android | iOS | Superficie Lua |
|---|---|---|---|
| Integración con JasperEngine | JasperNative | JasperNative | available, on, off |
| Inicio y espera | WortiseSdk | WortiseAds.shared | initialize, wait, status, initialized |
| Ajustes antes de iniciar | AdSettings, WortiseLog | WAAdSettings, WortiseLog | appKey, test, childDirected, maxAdContentRating, logLevel |
| CMP | requestIfRequired, request, edit | request(ifRequired:), request, presentPrivacyOptionsForm | requestConsent, getConsent, consent |
| Elegibilidad UMP | ConsentInformation.canRequestAds() | ConsentInformation.shared.canRequestAds | canRequestAds, consentStatus, privacyOptionsRequired |
| [Controlador compartido](CONTROLLER.md) | Lua y C++ | Lua y C++ | controller, tick, ready, status, enable, visible, place, bindHtml, unbindHtml, show, poll, privacy, stop |
| Cambio de consentimiento | ConsentManager.addListener | WAConsentDelegate.didConsentChange | consentChanged |
| ATT | unsupported | ATTrackingManager | requestTracking, tracking |
| Ubicación | Activity.requestPermissions | unsupported | requestLocation, location |
| Datos opcionales | AdSettings, DataManager | unsupported | setUserData, getUserData, clearUserData, addEmail |
| App Open manual o automático | AppOpenAd, AppOpenManager | WAAppOpenAd, WAAppOpenManager | load, show, tryToShow, managed, autoReload |
| Intersticial y recompensa | InterstitialAd, RewardedAd | WAInterstitialAd, WARewardedAd | load, show, completed, rewarded |
| Banner | BannerAd, AdSize | WABannerAd, WAAdSize | load, show, hide, setRefresh, layout, hidden, pause/resume solo en Android |
| Native | NativeAdLoader, NativeAdView | WANativeAdLoader, WANativeAdView | load, assets, show, hide, layout, hidden |
| Anclaje HTML | WortiseHtml, FrameLayout | WOverlay, UIView | bindHtml, setVisible, sync, destroy. El puente usa place internamente. |
| Solicitudes | RequestParameters | WARequestParameters | agent, collapsible |
| Consulta y liberación | isAvailable, cooldownRemainingMs, destroy | isAvailable, cooldownRemaining, destroy | isLoaded, state, isDestroyed, destroy, destroyAll, destroyed |
| Fallos | AdError y validaciones | WAAdError y validaciones | failed, error, callback de cada comando |

Los eventos de visibilidad de banner y Native los genera el puente. Los callbacks de impresión, clic y
revenue proceden del SDK. El plugin usa los loaders Native actuales y excluye GoogleNativeAd y
WAGoogleNativeAd, obsoletos. Los métodos internos de mediación, la lectura del identificador publicitario
y la generación programática de clics quedan fuera de la API de juego.

[Referencia Lua](API.md) · [Android](https://docs.wortise.com/android-sdk/sdk-integration/) ·
[iOS](https://docs.wortise.com/ios-sdk/sdk-integration/) · [Unity](https://docs.wortise.com/unity-sdk/sdk-integration/)
"""


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--android", type=Path, help="android-core AAR or its classes.jar, requires javap")
    parser.add_argument("--ios", type=Path, help="WortiseSDK public .swiftinterface")
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    check_sources()
    if args.android:
        check_android(args.android)
    if args.ios:
        check_ios(args.ios)
    if args.write:
        OUT.write_text(render())
    if OUT.read_text() != render():
        raise SystemExit("Stale coverage matrix. Run tools/coverage.py --write")
    print(f"PASS {len(list(rows()))} ad callbacks per platform, {len(OPERATIONS | INTERNAL)} commands, "
          f"{len(OPERATIONS | LOCAL)} Lua functions")
