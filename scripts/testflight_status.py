"""Asks App Store Connect what happened to the latest builds: whether Apple finished processing
them, whether they're cleared for testing, and which tester groups have them. With --fix it adds
the newest ready build to tester groups that don't get every build automatically.

Reads ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 and BUNDLE_ID from the environment. Never prints them.
"""
import json, os, re, sys, time, urllib.error, urllib.parse, urllib.request

import jwt

API = "https://api.appstoreconnect.apple.com/v1/"


def token() -> str:
    raw = os.environ["ASC_KEY_P8"]
    kid = re.sub(r"\s", "", os.environ["ASC_KEY_ID"])
    iss = re.sub(r"\s", "", os.environ["ASC_ISSUER_ID"])
    for value in (kid, iss):
        print(f"::add-mask::{value}")
    body = re.sub(r"-----(BEGIN|END)[A-Z ]*-----", "", raw)
    body = re.sub(r"[^A-Za-z0-9+/=]", "", body)
    pem = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(body[i:i + 64] for i in range(0, len(body), 64)) + "\n-----END PRIVATE KEY-----\n"
    now = int(time.time())
    return jwt.encode({"iss": iss, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
                      pem, algorithm="ES256", headers={"kid": kid, "typ": "JWT"})


TOKEN = token()


def call(method: str, path: str, params: dict | None = None, body: dict | None = None) -> dict:
    url = API + path + ("?" + urllib.parse.urlencode(params) if params else "")
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"Authorization": f"Bearer {TOKEN}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            text = r.read()
            return json.loads(text) if text else {}
    except urllib.error.HTTPError as e:
        detail = e.read().decode(errors="replace")[:600]
        print(f"::error::{method} {path} answered HTTP {e.code}: {detail}")
        raise


def get(path: str, **params) -> dict:
    return call("GET", path, params)


def main() -> None:
    fix = "--fix" in sys.argv
    bundle = os.environ["BUNDLE_ID"].strip()
    apps = get("apps", **{"filter[bundleId]": bundle})["data"]
    if not apps:
        print(f"::error::No app with bundle ID {bundle}.")
        sys.exit(1)
    app = apps[0]["id"]

    builds = get("builds", **{
        "filter[app]": app, "sort": "-uploadedDate", "limit": "8",
        "include": "buildBetaDetail,preReleaseVersion",
        "fields[builds]": "version,uploadedDate,processingState,expired,usesNonExemptEncryption,buildBetaDetail,preReleaseVersion",
    })
    included = {(i["type"], i["id"]): i for i in builds.get("included", [])}

    print("== Latest builds (newest first)")
    rows = []
    for b in builds["data"]:
        a = b["attributes"]
        detail = b["relationships"]["buildBetaDetail"]["data"]
        beta = included.get(("buildBetaDetails", detail["id"]), {}).get("attributes", {}) if detail else {}
        version = b["relationships"]["preReleaseVersion"]["data"]
        marketing = included.get(("preReleaseVersions", version["id"]), {}).get("attributes", {}).get("version") if version else "?"
        rows.append((b, a, beta))
        print(f"Build {a['version']} (v{marketing}) uploaded {a['uploadedDate']}: processing={a['processingState']}"
              f" expired={a['expired']} encryption={a.get('usesNonExemptEncryption')}"
              f" internal={beta.get('internalBuildState')} external={beta.get('externalBuildState')}")

    groups = get("betaGroups", **{"filter[app]": app, "limit": "50",
                                  "fields[betaGroups]": "name,isInternalGroup,hasAccessToAllBuilds"})["data"]
    print("== Tester groups")
    for g in groups:
        a = g["attributes"]
        in_group = get(f"betaGroups/{g['id']}/builds", limit="5", **{"fields[builds]": "version"})["data"]
        testers = get(f"betaGroups/{g['id']}/betaTesters", limit="50", **{"fields[betaTesters]": "state"})["data"]
        states = ", ".join(sorted({t["attributes"].get("state") or "?" for t in testers})) or "none"
        print(f"{a['name']}: {'internal' if a['isInternalGroup'] else 'external'},"
              f" gets every build automatically={a.get('hasAccessToAllBuilds')},"
              f" testers={len(testers)} ({states}),"
              f" latest builds in it={[x['attributes']['version'] for x in in_group]}")
        g["builds"] = {x["id"] for x in in_group}

    if not fix:
        return
    ready = next((b for b, a, _ in rows if a["processingState"] == "VALID" and not a["expired"]), None)
    if not ready:
        print("::warning::No processed build to add to the groups yet.")
        return
    if ready["attributes"].get("usesNonExemptEncryption") is None:
        call("PATCH", f"builds/{ready['id']}", body={"data": {"type": "builds", "id": ready["id"],
                                                              "attributes": {"usesNonExemptEncryption": False}}})
        print(f"Answered the encryption question for build {ready['attributes']['version']} (none beyond the standard).")
    for g in groups:
        a = g["attributes"]
        if a.get("hasAccessToAllBuilds") or ready["id"] in g["builds"]:
            continue
        call("POST", f"betaGroups/{g['id']}/relationships/builds", body={"data": [{"type": "builds", "id": ready["id"]}]})
        print(f"Added build {ready['attributes']['version']} to {a['name']}.")
        if not a["isInternalGroup"]:
            try:
                call("POST", "betaAppReviewSubmissions",
                     body={"data": {"type": "betaAppReviewSubmissions",
                                    "relationships": {"build": {"data": {"type": "builds", "id": ready["id"]}}}}})
                print(f"Sent build {ready['attributes']['version']} to Apple's beta review (needed for external testers).")
            except urllib.error.HTTPError:
                print("::warning::Couldn't send it to beta review; it may already be in review or approved.")


if __name__ == "__main__":
    main()
