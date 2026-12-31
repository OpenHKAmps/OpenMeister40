"""Portable signature-policy checks, including the observed ad hoc startup failure."""

import unittest

from check_macos import check_signatures


LOCAL = "CodeDirectory flags=0x2(adhoc)\nSignature=adhoc\nTeamIdentifier=not set"
RUNTIME = "CodeDirectory flags=0x10000(runtime)\n"
SIGNED = "Authority=Developer ID Application: Fixture\nTeamIdentifier=EXAMPLE123\nTimestamp=fixture"


class SignatureChecks(unittest.TestCase):
    def test_local_without_team(self):
        check_signatures(LOCAL, {"App": LOCAL})
        with self.assertRaisesRegex(ValueError, "Developer ID"):
            check_signatures(LOCAL, {"App": LOCAL}, distribution=True)

    def test_adhoc_runtime_rejected_before_launch(self):
        invalid = LOCAL.replace("0x2(adhoc)", "0x10002(adhoc,runtime)")
        with self.assertRaisesRegex(ValueError, "signing team"):
            check_signatures(invalid, {"FlutterMacOS": LOCAL})

    def test_mixed_framework_team_rejected(self):
        for framework in [LOCAL, SIGNED.replace("EXAMPLE123", "OTHERTEAM1")]:
            with self.subTest(framework=framework), self.assertRaisesRegex(ValueError, "FlutterMacOS"):
                check_signatures(RUNTIME + SIGNED, {"App": SIGNED, "FlutterMacOS": framework})

    def test_distribution_requires_timestamp_and_runtime(self):
        check_signatures(RUNTIME + SIGNED, {"App": SIGNED}, distribution=True)
        with self.assertRaisesRegex(ValueError, "timestamped"):
            check_signatures(RUNTIME + SIGNED, {"App": SIGNED.split("Timestamp")[0]}, True)
        with self.assertRaisesRegex(ValueError, "Hardened Runtime"):
            check_signatures(SIGNED, {"App": SIGNED}, True)


if __name__ == "__main__":
    unittest.main()
