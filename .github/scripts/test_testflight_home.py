"""Run without network, signing or a real deployment."""
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest

CHECK = Path(__file__).with_name("testflight-home.py")
ENDPOINT = "BASTION_HOME_ENDPOINT"
PIN = "BASTION_HOME_CERTIFICATE_SHA256"
CONFIG = {ENDPOINT: "home-mac:443", PIN: "ab" * 32}


class TestFlightHome(unittest.TestCase):
    def check(self, config, info=None):
        with tempfile.TemporaryDirectory() as folder:
            command = [sys.executable, str(CHECK)]
            if info is not None:
                path = Path(folder) / "Info.plist"
                path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
                command.append(str(path))
            env = {**os.environ, ENDPOINT: "", PIN: "", **config}
            result = subprocess.run(command, env=env, text=True, capture_output=True)
            for value in CONFIG.values():
                self.assertNotIn(value, result.stdout + result.stderr)
            return result.returncode

    def test_validate_before_signing(self):
        self.assertEqual(self.check(CONFIG), 0)
        for config in ({}, {ENDPOINT: CONFIG[ENDPOINT]}, {PIN: CONFIG[PIN]},
                       {**CONFIG, PIN: "z" * 64}, {**CONFIG, PIN: "ab"},
                       {**CONFIG, ENDPOINT: "home-mac:99999"}, {**CONFIG, ENDPOINT: "http://example.org"}):
            self.assertNotEqual(self.check(config), 0)

    def test_verify_the_processed_archive(self):
        home = {"Endpoint": CONFIG[ENDPOINT], "CertificateSHA256": CONFIG[PIN]}
        self.assertEqual(self.check(CONFIG, {"BastionHome": home}), 0)
        for info in ({}, {"BastionHome": {**home, "Endpoint": "$(BASTION_HOME_ENDPOINT)"}},
                     {"BastionHome": {**home, "CertificateSHA256": "cd" * 32}}):
            self.assertNotEqual(self.check(CONFIG, info), 0)


if __name__ == "__main__":
    unittest.main()
