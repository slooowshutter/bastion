"""Validate the TestFlight issuer before signing and again in the archived app."""
import os
import plistlib
import re
import sys


def check():
    endpoint = os.environ.get("BASTION_HOME_ENDPOINT", "")
    pin = os.environ.get("BASTION_HOME_CERTIFICATE_SHA256", "")
    # Use the same short MagicDNS name and explicit TCP port as the temporary issuer.
    match = re.fullmatch(r"[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?:([0-9]{1,5})", endpoint)
    if not match or not 1 <= int(match[1]) <= 65535:
        sys.exit("::error::BASTION_HOME_ENDPOINT must contain a short MagicDNS name and port.")
    if not re.fullmatch(r"[0-9a-f]{64}", pin):
        sys.exit("::error::BASTION_HOME_CERTIFICATE_SHA256 must be a lowercase SHA-256 fingerprint.")

    if len(sys.argv) == 2:
        with open(sys.argv[1], "rb") as file:
            home = plistlib.load(file).get("BastionHome")
        if home != {"Endpoint": endpoint, "CertificateSHA256": pin}:
            sys.exit("::error::The archived app is missing the expected BastionHome pairing settings.")
        print("Verified the automatic pairing settings in the archived app.")
    elif len(sys.argv) != 1:
        sys.exit("Usage: testflight-home.py [archived Info.plist]")


if __name__ == "__main__":
    check()
