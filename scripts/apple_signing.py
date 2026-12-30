"""Sets up App Store signing for a CI build through the App Store Connect API.

Xcode's automatic signing wants a development profile when it archives, and Apple only makes one
for teams with a registered test device. An App Store profile needs no devices, so CI signs with
one directly:

1. Derive the distribution signing key from the App Store Connect key (ASC_KEY_P8). The same secret
   always gives the same signing key, so every run reuses one "Apple Distribution" certificate
   instead of creating a new one each time (Apple allows only a few). Anyone holding ASC_KEY_P8 can
   already sign builds for this team, so deriving from it exposes nothing new.
2. Find that certificate on the team, or create it the first time.
3. Make sure the App ID has the capabilities the app's entitlements ask for that aren't on yet
   (Sign in with Apple), then recreate the App Store provisioning profile for it, so the
   profile always carries the App ID's current capabilities.
4. Write a .p12 for the keychain and install the profile where Xcode looks for it.

Env in: KEY_PATH, CLEAN_KEY_ID, CLEAN_ISSUER_ID, BUNDLE_ID, RUNNER_TEMP, GITHUB_ENV.
Env out (GITHUB_ENV): P12_PATH, P12_PASSWORD, PROFILE_NAME, PROFILE_UUID.
"""

import base64
import datetime
import hashlib
import hmac
import json
import math
import os
import secrets
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives.serialization import pkcs12
from cryptography.x509.oid import NameOID

PROFILE_NAME = "DadBod App Store CI"
API = "https://api.appstoreconnect.apple.com/v1"


# --- Deterministic RSA key -------------------------------------------------------------------

_SMALL_PRIMES = [p for p in range(3, 2000) if all(p % d for d in range(2, int(p ** 0.5) + 1))]


# The label is the same as Deets' on purpose: both apps are on one team with one App Store Connect
# key, so they share one "Apple Distribution" certificate instead of using up another.
def derive_rsa_key(secret: bytes, label: bytes = b"deets/apple-distribution/rsa2048/v1"):
    """An RSA-2048 key that depends only on `secret` (HMAC-SHA512 stream -> Miller-Rabin primes)."""
    seed = hmac.new(secret, label, hashlib.sha256).digest()
    counter = 0

    def randbits(bits):
        nonlocal counter
        out = b""
        while len(out) * 8 < bits:
            out += hmac.new(seed, counter.to_bytes(8, "big"), hashlib.sha512).digest()
            counter += 1
        return int.from_bytes(out, "big") >> (len(out) * 8 - bits)

    def probably_prime(n, rounds=40):
        if any(n % p == 0 for p in _SMALL_PRIMES):
            return n in _SMALL_PRIMES
        d, s = n - 1, 0
        while d % 2 == 0:
            d //= 2
            s += 1
        for _ in range(rounds):
            a = 2 + randbits(n.bit_length()) % (n - 3)
            x = pow(a, d, n)
            if x in (1, n - 1):
                continue
            for _ in range(s - 1):
                x = pow(x, 2, n)
                if x == n - 1:
                    break
            else:
                return False
        return True

    e = 65537

    def prime(bits):
        while True:
            c = randbits(bits) | (3 << (bits - 2)) | 1   # top two bits set, so n has 2048 bits
            if math.gcd(c - 1, e) == 1 and probably_prime(c):
                return c

    p = prime(1024)
    q = prime(1024)
    while q == p:
        q = prime(1024)
    n = p * q
    d = pow(e, -1, (p - 1) * (q - 1))
    numbers = rsa.RSAPrivateNumbers(
        p=p, q=q, d=d,
        dmp1=rsa.rsa_crt_dmp1(d, p), dmq1=rsa.rsa_crt_dmq1(d, q), iqmp=rsa.rsa_crt_iqmp(p, q),
        public_numbers=rsa.RSAPublicNumbers(e, n),
    )
    return numbers.private_key()


def asc_key_secret(pem_text: str) -> bytes:
    """The DER bytes of the App Store Connect key, independent of line breaks and spacing."""
    key = serialization.load_pem_private_key(pem_text.encode(), password=None)
    return key.private_bytes(serialization.Encoding.DER, serialization.PrivateFormat.PKCS8,
                             serialization.NoEncryption())


def make_csr(key):
    return (x509.CertificateSigningRequestBuilder()
            .subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Deets CI")]))
            .sign(key, hashes.SHA256()))


def make_p12(key, cert, password: str) -> bytes:
    # macOS `security import` reads the older PKCS#12 encryption reliably, so use 3DES + SHA-1.
    enc = (serialization.PrivateFormat.PKCS12.encryption_builder()
           .kdf_rounds(50000)
           .key_cert_algorithm(pkcs12.PBES.PBESv1SHA1And3KeyTripleDESCBC)
           .hmac_hash(hashes.SHA1())
           .build(password.encode()))
    return pkcs12.serialize_key_and_certificates(b"Deets Distribution", key, cert, None, enc)


# --- App Store Connect API -------------------------------------------------------------------

class AppleError(Exception):
    def __init__(self, code, detail):
        super().__init__(f"HTTP {code}: {detail}")
        self.code = code
        self.detail = detail


def make_token(key_pem: str, kid: str, iss: str) -> str:
    import jwt
    now = int(time.time())
    return jwt.encode({"iss": iss, "iat": now, "exp": now + 1200, "aud": "appstoreconnect-v1"},
                      key_pem, algorithm="ES256", headers={"kid": kid, "typ": "JWT"})


def call(token, method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(API + path, data=data, method=method, headers={
        "Authorization": f"Bearer {token}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        try:
            errors = json.loads(e.read()).get("errors", [])
            detail = " ".join(f"{x.get('title', '')} {x.get('detail', '')}".strip() for x in errors)
        except Exception:
            detail = ""
        raise AppleError(e.code, detail or e.reason)


def fail(message):
    print(f"::error::{message}")
    sys.exit(1)


def find_or_create_certificate(token, key):
    modulus = key.public_key().public_numbers().n
    soon = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=7)
    listing = call(token, "GET", "/certificates?filter[certificateType]=DISTRIBUTION&limit=200")
    for item in listing.get("data", []):
        content = item["attributes"].get("certificateContent")
        if not content:
            continue
        cert = x509.load_der_x509_certificate(base64.b64decode(content))
        if cert.public_key().public_numbers().n == modulus and cert.not_valid_after_utc > soon:
            print(f"Reusing the CI distribution certificate (expires {cert.not_valid_after_utc:%Y-%m-%d}).")
            return item["id"], cert

    csr = make_csr(key).public_bytes(serialization.Encoding.PEM).decode()
    try:
        made = call(token, "POST", "/certificates", {"data": {
            "type": "certificates",
            "attributes": {"certificateType": "DISTRIBUTION", "csrContent": csr}}})
    except AppleError as e:
        if e.code == 409:
            fail("Apple won't issue another distribution certificate: the team already has the most allowed "
                 f"({e.detail}). In Certificates, Identifiers & Profiles > Certificates, revoke an "
                 "'Apple Distribution' certificate you no longer use, then run the build again.")
        if e.code == 403:
            fail(f"The App Store Connect key can't create certificates ({e.detail}). Give the key Admin access.")
        raise
    cert = x509.load_der_x509_certificate(base64.b64decode(made["data"]["attributes"]["certificateContent"]))
    print(f"Created the CI distribution certificate (expires {cert.not_valid_after_utc:%Y-%m-%d}).")
    return made["data"]["id"], cert


def bundle_id_resource(token, bundle):
    listing = call(token, "GET", f"/bundleIds?filter[identifier]={urllib.parse.quote(bundle)}&limit=200")
    items = listing.get("data", [])
    exact = [i for i in items if i["attributes"]["identifier"] == bundle]
    if exact:
        return exact[0]["id"]
    loose = [i["attributes"]["identifier"] for i in items if i["attributes"]["identifier"].lower() == bundle.lower()]
    if loose:
        fail(f"The App ID is registered as {loose[0]}, but Config/DadBod.xcconfig says {bundle}. They must match exactly.")
    fail(f"No App ID {bundle} in Certificates, Identifiers & Profiles > Identifiers. Register it (docs/SETUP.md, Apple step 1).")


# Capabilities the app needs that this script turns on itself if they're missing, with their
# names in Certificates, Identifiers & Profiles.
NEEDED_CAPABILITIES = {"APPLE_ID_AUTH": "Sign In with Apple", "HEALTHKIT": "HealthKit"}


def ensure_capabilities(token, bundle_resource_id):
    listing = call(token, "GET", f"/bundleIds/{bundle_resource_id}/bundleIdCapabilities")
    have = {item["attributes"].get("capabilityType") for item in listing.get("data", [])}
    for capability, label in NEEDED_CAPABILITIES.items():
        if capability in have:
            continue
        try:
            call(token, "POST", "/bundleIdCapabilities", {"data": {
                "type": "bundleIdCapabilities",
                "attributes": {"capabilityType": capability},
                "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle_resource_id}}}}})
        except AppleError as e:
            fail(f"Couldn't turn on {capability} for the App ID ({e}). In Certificates, Identifiers & Profiles > "
                 f"Identifiers, open DadBod, tick {label}, save, then run the build again.")
        print(f"Turned on {capability} for the App ID.")


def recreate_profile(token, bundle_resource_id, cert_id):
    old = call(token, "GET", f"/profiles?filter[name]={urllib.parse.quote(PROFILE_NAME)}&limit=200")
    for item in old.get("data", []):
        if item["attributes"].get("name") == PROFILE_NAME:
            call(token, "DELETE", f"/profiles/{item['id']}")
    made = call(token, "POST", "/profiles", {"data": {
        "type": "profiles",
        "attributes": {"name": PROFILE_NAME, "profileType": "IOS_APP_STORE"},
        "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": bundle_resource_id}},
            "certificates": {"data": [{"type": "certificates", "id": cert_id}]}}}})
    attrs = made["data"]["attributes"]
    return attrs["uuid"], base64.b64decode(attrs["profileContent"])


def main():
    key_pem = open(os.environ["KEY_PATH"]).read()
    bundle = os.environ["BUNDLE_ID"].strip()
    tmp = os.environ["RUNNER_TEMP"]
    token = make_token(key_pem, os.environ["CLEAN_KEY_ID"], os.environ["CLEAN_ISSUER_ID"])

    key = derive_rsa_key(asc_key_secret(key_pem))
    try:
        cert_id, cert = find_or_create_certificate(token, key)
        bundle_resource_id = bundle_id_resource(token, bundle)
        ensure_capabilities(token, bundle_resource_id)
        uuid, profile = recreate_profile(token, bundle_resource_id, cert_id)
    except AppleError as e:
        fail(f"App Store Connect refused a signing request ({e}).")
    print(f"Made the App Store profile '{PROFILE_NAME}' for {bundle}.")

    password = secrets.token_hex(16)
    print(f"::add-mask::{password}")
    p12_path = os.path.join(tmp, "dadbod-distribution.p12")
    with open(p12_path, "wb") as fh:
        fh.write(make_p12(key, cert, password))

    home = os.path.expanduser("~")
    for folder in ("Library/MobileDevice/Provisioning Profiles",
                   "Library/Developer/Xcode/UserData/Provisioning Profiles"):
        path = os.path.join(home, folder)
        os.makedirs(path, exist_ok=True)
        with open(os.path.join(path, f"{uuid}.mobileprovision"), "wb") as fh:
            fh.write(profile)

    with open(os.environ["GITHUB_ENV"], "a") as env:
        env.write(f"P12_PATH={p12_path}\nP12_PASSWORD={password}\n"
                  f"PROFILE_NAME={PROFILE_NAME}\nPROFILE_UUID={uuid}\n")


if __name__ == "__main__":
    main()
