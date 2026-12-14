import tempfile
import unittest
from pathlib import Path

import check_release as audit


LOG = """
releaseRuntimeClasspath
+--- com.wortise:android-sdk:1.8.0
|    +--- com.pangle.global:pag-sdk:8.2.0.4
|    |    +--- com.pangle.global:pag-sdk-ad:unfat-8204-20260721194003-release
> Task :app:minifyReleaseWithR8
BUILD SUCCESSFUL in 1s
"""
WITH_BILLING = LOG + """
+--- com.revenuecat.purchases:purchases:11.10.0
|    +--- com.android.billingclient:billing:9.1.0
"""


class ReleaseAuditTests(unittest.TestCase):
    def test_strict_result(self):
        audit.check_log(LOG, standalone=True)
        audit.check_log(WITH_BILLING, standalone=False)
        for log in (LOG, WITH_BILLING.replace("9.1.0", "9.1.0 -> 9.0.0"),
                    WITH_BILLING + "WARNING: R8: Missing class vendor.A",
                    WITH_BILLING + "com.pangle.global:tiktok-business-android-sdk-comp:1.6.1",
                    WITH_BILLING.replace("WithR8", "WithR8 UP-TO-DATE")):
            with self.assertRaises(SystemExit):
                audit.check_log(log, standalone=False)
        with self.assertRaises(SystemExit):
            audit.check_log(WITH_BILLING, standalone=True)

    def test_rules(self):
        rules = (Path(__file__).resolve().parents[1] / "plugins/native/Wortise/android/proguard-rules.pro").read_text()
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            consumer = root / "np-Wortise/generated/consumer-rules.pro"
            merged = root / "app/build/outputs/mapping/release/configuration.txt"
            for dest in (consumer, merged):
                dest.parent.mkdir(parents=True)
                dest.write_text(rules)
            audit.check_rules(root)
            for extra in ("-dontwarn com.android.billingclient.**", "-dontwarn **", "-dontwarn com.tiktok.**"):
                merged.write_text(rules + "\n" + extra)
                with self.assertRaises(SystemExit):
                    audit.check_rules(root)
            merged.write_text(rules)
            consumer.write_text(rules + "\n-ignorewarnings")
            with self.assertRaises(SystemExit):
                audit.check_rules(root)
