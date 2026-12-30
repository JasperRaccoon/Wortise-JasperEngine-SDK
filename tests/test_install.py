import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import install


class InstallTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.project = Path(temp.name)
        self.yaml = self.project / "project.yaml"
        self.yaml.write_text('name: Demo\nluaDir: "game scripts"\n')
        self.folder = self.project / install.PLUGIN
        self.manifest = self.folder / "plugin.yaml"

    def test_cli_check_and_safe_updates(self):
        cmd = [sys.executable, str(ROOT / "tools/install.py"), str(self.project)]
        before = self.yaml.read_bytes()
        subprocess.run(cmd, check=True, stdout=subprocess.PIPE)
        subprocess.run([*cmd, "--check"], check=True, stdout=subprocess.PIPE)
        self.assertEqual(self.yaml.read_bytes(), before)
        guard = Path("android/WortiseAppOpen.java")
        self.assertEqual((self.folder / guard).read_bytes(), (ROOT / install.PLUGIN / guard).read_bytes())
        lua = self.project / "game scripts/wortise.lua"
        self.assertEqual(lua.read_bytes(), (ROOT / "lua/wortise.lua").read_bytes())
        self.assertEqual(lua.with_name("wortise_html.lua").read_bytes(), (ROOT / "lua/wortise_html.lua").read_bytes())
        self.assertEqual(lua.with_name("wortise_controller.lua").read_bytes(),
                         (ROOT / "lua/wortise_controller.lua").read_bytes())
        self.assertEqual(install.install(self.project), 0)
        lua.write_text("custom")
        with self.assertRaises(ValueError):
            install.install(self.project)
        with self.assertRaises(ValueError):
            install.install(self.project, check=True)
        self.assertEqual(lua.read_text(), "custom")
        self.assertEqual(install.install(self.project, force=True), 1)

    def test_default_and_profiles(self):
        self.yaml.write_text("name: Flat\n")
        install.install(self.project)
        self.assertTrue((self.project / "wortise.lua").exists())
        self.assertIn("com.wortise:android-sdk:1.8.0", self.manifest.read_text())
        self.assertIn("exclude group: 'com.pangle.global', module: 'tiktok-business-android-sdk-comp'", self.manifest.read_text())
        rules = self.folder / "android/proguard-rules.pro"
        self.assertEqual([line for line in rules.read_text().splitlines() if not line.startswith("#")], [
            "-dontwarn com.bytedance.sdk.openadsdk.core.model.NetExtParams$RenderType",
            "-dontwarn com.bytedance.sdk.openadsdk.core.settings.TTSdkSettings$FETCH_REQUEST_SOURCE",
        ])
        for profile in ("mixed", "children"):
            install.install(self.project, audience=profile, force=True)
            data = self.manifest.read_text()
            self.assertIn("com.wortise:android-sdk-families:1.8.1", data)
            self.assertNotIn("com.wortise:android-sdk:", data)
            self.assertNotIn("bytedance", data)
            self.assertNotIn("tiktok-business", data)
            self.assertNotIn("-dontwarn", rules.read_text())
            self.assertEqual('tools:node="remove"' in data, profile == "children")
            self.assertIn(">" + profile + "<", (self.folder / "android/res/values/wortise.xml").read_text())

    def test_application_base(self):
        source = self.folder / "android/WortiseApplication.java"
        install.install(self.project)
        self.assertIn("class WortiseApplication extends Application {", source.read_text())
        application = ET.parse(self.folder / "android/AndroidManifest.xml").find("application")
        self.assertEqual(list(application.attrib.values()), ["io.jasper.wortise.WortiseApplication"])
        for name in ("GameApplication", "game.App {}", "game..App", ""):
            with self.assertRaises(ValueError):
                install.install(self.project, application_base=name, force=True)
        install.install(self.project, application_base="game.app.GameApplication", force=True)
        self.assertIn("class WortiseApplication extends game.app.GameApplication {", source.read_text())
        self.assertEqual(install.install(self.project, application_base="game.app.GameApplication", check=True), 0)

    def test_ci_mode(self):
        with patch.dict(os.environ, {"GOOGLE_APP_ID_ANDROID":"invalid"}):
            with self.assertRaises(ValueError):
                install.install(self.project, google_from_env="android")
        self.assertFalse(self.manifest.exists())
        def demo_id(file):
            return install.GOOGLE_ID.search((ROOT / "tests" / file).read_text())[0]
        ids = {"GOOGLE_APP_ID_ANDROID":demo_id("android/app/src/main/AndroidManifest.xml"),
               "GOOGLE_APP_ID_IOS":demo_id("ios/Info.plist")}
        with patch.dict(os.environ, ids):
            install.install(self.project, google_from_env="ios")
            payload = self.manifest.read_text()
            self.assertIn("GOOGLE_APP_ID_ANDROID", payload)
            self.assertNotIn("GOOGLE_APP_ID_IOS", payload)
            install.install(self.project, google_from_env="both", force=True)
            payload = self.manifest.read_text()
            self.assertNotIn("GOOGLE_APP_ID", payload)
            self.assertIn("values: []", payload)
            self.assertTrue(all(v in payload for v in ids.values()))

    def test_path_guard(self):
        with self.assertRaises(ValueError):
            install.install(self.project, lua="../outside")
        self.assertFalse(self.manifest.exists())

    def test_controller_and_att(self):
        desc = 'Explicación propia "localizada"'
        install.install(self.project, att_description=desc, cpp_dir="src/generated")
        self.assertIn('NSUserTrackingUsageDescription: "Explicación propia \\"localizada\\""', self.manifest.read_text())
        generated = self.project / "src/generated/WortiseController.hpp"
        self.assertIn((ROOT / "lua/wortise_controller.lua").read_bytes(), generated.read_bytes())
        subprocess.run([sys.executable, str(ROOT / "tools/export_cpp.py"), str(generated.parent), "--check"], check=True)
        with self.assertRaises(ValueError):
            install.install(self.project, att_description=desc, audience="children", force=True)
        for invalid in ("", "value\nother", "${APP_VALUE}"):
            with self.assertRaises(ValueError):
                install.install(self.project, att_description=invalid, force=True)
        with self.assertRaises(ValueError):
            install.install(self.project, cpp_dir="../other", force=True)

    def test_plist(self):
        install.install(self.project)
        payload = self.manifest.read_text().split("  plist_xml: |\n", 1)[1]
        entries = plistlib.loads(("<plist><dict>" + payload + "</dict></plist>").encode())
        names = {x["SKAdNetworkIdentifier"] for x in entries["SKAdNetworkItems"]}
        self.assertEqual(len(names), len(entries["SKAdNetworkItems"]))
        self.assertEqual(len(names), 59)
        self.assertTrue(all(re.fullmatch(r"[a-z0-9]{10}\.skadnetwork", n) for n in names))


if __name__ == "__main__":
    unittest.main()
