"""Revokes the team's Apple Development and Apple Distribution certificates
that are more than two hours old, before the TestFlight pipeline archives.

Cloud signing mints a certificate at each archive and Apple caps how many a
team holds. FitFight's pipeline revokes every certificate of the same team at
each of its runs; this one keeps the young ones, so a build of the other app
that runs at the same moment keeps its certificate.

Reads APP_STORE_CONNECT_KEY_ID, APP_STORE_CONNECT_ISSUER_ID and ASC_KEY_PATH.
A failure of the cleanup is reported and does not stop the build: the archive
then says plainly if the cap is reached.
"""

import datetime
import json
import os
import sys
import time
import urllib.request

import jwt

API = "https://api.appstoreconnect.apple.com/v1"
# Apple Development and Apple Distribution, old and new names. Developer ID
# (the Mac app) is never touched.
KINDS = {"DEVELOPMENT", "DISTRIBUTION", "IOS_DEVELOPMENT", "IOS_DISTRIBUTION"}
# These certificates last one year: their age is a year minus what is left.
LIFETIME = datetime.timedelta(days=365)
YOUNG = datetime.timedelta(hours=2)


def token() -> str:
    now = int(time.time())
    with open(os.environ["ASC_KEY_PATH"], encoding="utf-8") as key:
        return jwt.encode(
            {"iss": os.environ["APP_STORE_CONNECT_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
            key.read(),
            algorithm="ES256",
            headers={"kid": os.environ["APP_STORE_CONNECT_KEY_ID"], "typ": "JWT"},
        )


def call(method: str, path: str, bearer: str):
    request = urllib.request.Request(API + path, method=method, headers={"Authorization": "Bearer " + bearer})
    with urllib.request.urlopen(request, timeout=30) as response:
        body = response.read()
        return json.loads(body) if body else None


def main() -> None:
    bearer = token()
    now = datetime.datetime.now(datetime.timezone.utc)
    certificates = call("GET", "/certificates?limit=200", bearer)["data"]
    for certificate in certificates:
        attributes = certificate["attributes"]
        if attributes.get("certificateType") not in KINDS:
            continue
        expires = datetime.datetime.fromisoformat(attributes["expirationDate"].replace("Z", "+00:00"))
        age = LIFETIME - (expires - now)
        if age < YOUNG:
            print(f"Keeping {attributes['certificateType']} {certificate['id']}: made less than two hours ago")
            continue
        try:
            call("DELETE", f"/certificates/{certificate['id']}", bearer)
            print(f"Revoked {attributes['certificateType']} {certificate['id']}")
        except Exception as error:  # noqa: BLE001 — one refusal must not stop the others
            print(f"::warning::Could not revoke {certificate['id']}: {error}")


if __name__ == "__main__":
    try:
        main()
    except Exception as error:  # noqa: BLE001
        print(f"::warning::Certificate cleanup skipped: {error}")
        sys.exit(0)
