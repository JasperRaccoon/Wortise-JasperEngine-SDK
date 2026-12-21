import plistlib
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from check_ios_privacy import inspect


class BundleAudit(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.app = Path(temp.name) / "Demo.app"
        self.partner = self.app / "Partner.bundle"
        self.partner.mkdir(parents=True)
        self.info = self.app / "Info.plist"
        self.manifest = self.partner / "PrivacyInfo.xcprivacy"
        self.manifest.write_bytes(plistlib.dumps({"NSPrivacyTracking": True,
            "NSPrivacyTrackingDomains": ["example.invalid"],
            "NSPrivacyCollectedDataTypes": [{"NSPrivacyCollectedDataTypeTracking": True}]}))

    def test_description_and_partner(self):
        for purpose in ("", " ", "$(UNSET)", "${MISSING}"):
            self.info.write_bytes(plistlib.dumps({"NSUserTrackingUsageDescription": purpose}))
            self.assertTrue(inspect(self.app, True)[2])
        self.info.write_bytes(plistlib.dumps({"NSUserTrackingUsageDescription": "Example purpose"},
                                             fmt=plistlib.FMT_BINARY))
        att, entries, errors = inspect(self.app, True)
        self.assertTrue(att)
        self.assertEqual(entries, [("Partner.bundle", True, 1, 1)])
        self.assertFalse(errors)

    def test_missing_and_invalid_records(self):
        self.info.write_bytes(plistlib.dumps({}))
        self.assertFalse(inspect(self.app)[2])
        self.manifest.write_bytes(plistlib.dumps({"NSPrivacyTracking": "yes"}))
        self.assertTrue(inspect(self.app)[2])
        self.manifest.unlink()
        self.assertTrue(inspect(self.app)[2])
