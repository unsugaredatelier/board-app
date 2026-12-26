"""Development certificates of the Apple team, through the App Store Connect API.

Every runner starts without a signing key, so Xcode makes a new development certificate per build
until the team reaches its limit. Their private keys vanish with the runner.

  dev_certs.py list               types, dates and origin only (logs are public)
  dev_certs.py revoke ID,ID       revokes these, only if they are development ones made by the API
  dev_certs.py save FILE          remembers the ids there are now
  dev_certs.py clean FILE         revokes API-made ones that appeared since `save`
"""
import os, sys, time
import jwt, requests

API = "https://api.appstoreconnect.apple.com/v1/certificates"
TYPES = {"DEVELOPMENT", "IOS_DEVELOPMENT", "MAC_APP_DEVELOPMENT"}


def headers():
    now = int(time.time())
    with open(os.path.join(os.environ["RUNNER_TEMP"], "keys", "AuthKey.p8")) as f:
        key = f.read()
    token = jwt.encode({"iss": os.environ["ISSUER"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
                       key, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})
    return {"Authorization": f"Bearer {token}"}


def certificates():
    r = requests.get(API, headers=headers(), params={"limit": 200}, timeout=30)
    r.raise_for_status()
    return {c["id"]: c["attributes"] for c in r.json()["data"]}


def made_by_api(c):
    return c["certificateType"] in TYPES and "Created via API" in (c.get("displayName") or "") + (c.get("name") or "")


def revoke(ids, certs):
    for i in ids:
        if i not in certs or not made_by_api(certs[i]):
            sys.exit(f"{i}: not a development certificate made by the API, left alone")
    for i in ids:
        r = requests.delete(f"{API}/{i}", headers=headers(), timeout=30)
        r.raise_for_status()
        print("revoked", i)


command, *rest = sys.argv[1:]
certs = certificates()
if command == "list":
    for i, c in sorted(certs.items(), key=lambda x: x[1]["expirationDate"]):
        print(i, c["certificateType"], "expires", c["expirationDate"][:10], "made by API" if made_by_api(c) else "made by a person")
elif command == "revoke":
    revoke([i.strip() for i in rest[0].split(",") if i.strip()], certs)
elif command == "save":
    with open(rest[0], "w") as f:
        f.write("\n".join(certs))
elif command == "clean":
    with open(rest[0]) as f:
        before = set(f.read().split())
    revoke([i for i, c in certs.items() if i not in before and made_by_api(c)], certs)
else:
    sys.exit(__doc__)
