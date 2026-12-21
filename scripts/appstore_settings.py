"""Answers App Store Connect questions the person has agreed to, one flag each:

  --age-rating   None / No to every age rating question (a workout log: no chat, web browsing,
                 ads, gambling, mature themes or medical advice).
  --pricing      Free, available in every country and in new ones as Apple adds them.
  --content-rights  No third-party content.
  --no-china     Not sold in China mainland (which asks for a security assessment and an AI filing).
  --submit       Sends the prepared version to App Review (only when the person says so).
  --status       Says where each App Store version and review submission stands, with the build,
                 submission items and app info behind them (changes nothing).
  COPYRIGHT=...  (environment) the copyright line on the version being prepared.

Reads ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 and BUNDLE_ID from the environment. Prints only states.
"""
import json, os, sys, urllib.error, urllib.request

import testflight_status as asc
from testflight_status import call, get

V2 = "https://api.appstoreconnect.apple.com/v2/"

# Questions answered with a level, and yes/no questions. Only the ones App Store Connect lists for
# this app are sent, so new or retired questions don't break it.
LEVELS = ["alcoholTobaccoOrDrugUseOrReferences", "contests", "gamblingSimulated", "gunsOrOtherWeapons",
          "horrorOrFearThemes", "matureOrSuggestiveThemes", "medicalOrTreatmentInformation",
          "profanityOrCrudeHumor", "sexualContentGraphicAndNudity", "sexualContentOrNudity",
          "violenceCartoonOrFantasy", "violenceRealistic", "violenceRealisticProlongedGraphicOrSadistic"]
YES_NO = ["gambling", "unrestrictedWebAccess", "lootBox", "messagingAndChat", "parentalControls",
          "ageAssurance", "userGeneratedContent", "advertising", "healthOrWellnessTopics", "seventeenPlus", "socialMedia", "sharedLocation",
          "datingAndRelationships"]


def send(method: str, url: str, body: dict) -> tuple[int, dict]:
    """Like call(), but hands back Apple's error list (field names only are printed)."""
    req = urllib.request.Request(url, data=json.dumps(body).encode(), method=method,
                                 headers={"Authorization": f"Bearer {asc.TOKEN}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            text = r.read()
            return r.status, json.loads(text) if text else {}
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read().decode(errors="replace"))
        except ValueError:
            return e.code, {}


def age_rating(app_id: str) -> None:
    infos = get(f"apps/{app_id}/appInfos", limit="10")["data"]
    info = next((i for i in infos if i["attributes"].get("state", i["attributes"].get("appStoreState"))
                 not in ("READY_FOR_DISTRIBUTION", "READY_FOR_SALE")), infos[0])
    decl = get(f"appInfos/{info['id']}/ageRatingDeclaration")["data"]
    known = decl["attributes"].keys()
    print(f"Age rating questions App Store Connect lists: {sorted(known)}")
    attrs = {k: "NONE" for k in LEVELS if k in known}
    attrs.update({k: False for k in YES_NO if k in known})
    for _ in range(5):
        status, answer = send("PATCH", asc.API + f"ageRatingDeclarations/{decl['id']}",
                              {"data": {"type": "ageRatingDeclarations", "id": decl["id"], "attributes": attrs}})
        if status < 300:
            print(f"Age rating: answered {len(attrs)} questions with None / No")
            return
        # Drop any question Apple says it doesn't take here, and try again.
        bad = {e.get("source", {}).get("pointer", "").rsplit("/", 1)[-1] for e in answer.get("errors", [])}
        bad &= attrs.keys()
        codes = ", ".join(e.get("code", "?") for e in answer.get("errors", []))
        if not bad:
            # Field names and Apple's wording only: nothing personal.
            for e in answer.get("errors", []):
                print(f"  {e.get('code')}: {e.get('source', {}).get('pointer', '')} {e.get('detail', '')[:200]}")
            print(f"::warning::Age rating not saved: HTTP {status} {codes}")
            return
        print(f"Age rating: App Store Connect doesn't take {sorted(bad)} here; leaving those out")
        for k in bad:
            attrs.pop(k)
    print("::warning::Age rating not saved after several tries.")


def pricing(app_id: str) -> None:
    # Price: free, starting now.
    try:
        existing = call("GET", f"apps/{app_id}/appPriceSchedule", {"include": "manualPrices"}, quiet=True)
        has_price = bool(existing.get("data", {}).get("relationships", {}).get("manualPrices", {}).get("data"))
    except urllib.error.HTTPError:
        has_price = False
    free, url = None, asc.API + f"apps/{app_id}/appPricePoints?filter[territory]=USA&fields[appPricePoints]=customerPrice&limit=200"
    while url and not free:
        page = call("GET", url, quiet=True)
        free = next((p for p in page["data"] if float(p["attributes"]["customerPrice"]) == 0), None)
        url = page.get("links", {}).get("next")
    if not free:
        print("::warning::Couldn't find the free price.")
    else:
        status, answer = send("POST", asc.API + "appPriceSchedules", {
            "data": {"type": "appPriceSchedules", "relationships": {
                "app": {"data": {"type": "apps", "id": app_id}},
                "baseTerritory": {"data": {"type": "territories", "id": "USA"}},
                "manualPrices": {"data": [{"type": "appPrices", "id": "${free}"}]}}},
            "included": [{"type": "appPrices", "id": "${free}", "attributes": {"startDate": None},
                          "relationships": {"appPricePoint": {"data": {"type": "appPricePoints", "id": free["id"]}}}}]})
        if status < 300:
            print(f"Price: Free{' (was set before; now Free)' if has_price else ''}")
        else:
            print(f"::warning::Price not saved: HTTP {status} {', '.join(e.get('code', '?') for e in answer.get('errors', []))}")

    # Availability: every country, and new ones as Apple adds them.
    territories = get("territories", limit="200")["data"]
    try:
        current = call("GET", f"apps/{app_id}/appAvailabilityV2", quiet=True).get("data")
    except urllib.error.HTTPError:
        current = None
    if not current:
        status, answer = send("POST", V2 + "appAvailabilities", {
            "data": {"type": "appAvailabilities", "attributes": {"availableInNewTerritories": True},
                     "relationships": {"app": {"data": {"type": "apps", "id": app_id}},
                                       "territoryAvailabilities": {"data": [
                                           {"type": "territoryAvailabilities", "id": f"${{t{i}}}"} for i in range(len(territories))]}}},
            "included": [{"type": "territoryAvailabilities", "id": f"${{t{i}}}", "attributes": {"available": True},
                          "relationships": {"territory": {"data": {"type": "territories", "id": t["id"]}}}}
                         for i, t in enumerate(territories)]})
        if status < 300:
            print(f"Availability: all {len(territories)} countries and regions, and new ones")
        else:
            print(f"::warning::Availability not saved: HTTP {status} {', '.join(e.get('code', '?') for e in answer.get('errors', []))}")
        return
    # Already set up: switch on any country that's off.
    rows, url = [], V2 + f"appAvailabilities/{current['id']}/territoryAvailabilities?limit=200&fields[territoryAvailabilities]=available"
    while url:
        page = call("GET", url, quiet=True)
        rows += page["data"]
        url = page.get("links", {}).get("next")
    off = [r for r in rows if not r["attributes"].get("available")]
    for r in off:
        send("PATCH", asc.API + f"territoryAvailabilities/{r['id']}",
             {"data": {"type": "territoryAvailabilities", "id": r["id"], "attributes": {"available": True}}})
    print(f"Availability: {len(rows)} countries and regions, {len(off)} switched on")


def no_china(app_id: str) -> None:
    try:
        avail = call("GET", f"apps/{app_id}/appAvailabilityV2", quiet=True)["data"]
    except urllib.error.HTTPError:
        print("::warning::Availability isn't set up yet; run with --pricing first.")
        return
    rows, url = [], V2 + f"appAvailabilities/{avail['id']}/territoryAvailabilities?limit=200&include=territory&fields[territoryAvailabilities]=available,territory"
    while url:
        page = call("GET", url, quiet=True)
        rows += page["data"]
        url = page.get("links", {}).get("next")
    china = [r for r in rows if r["relationships"]["territory"]["data"]["id"] == "CHN"]
    if not china:
        print("::warning::China mainland isn't in the list.")
        return
    if not china[0]["attributes"].get("available"):
        print("China mainland: already left out")
        return
    status, answer = send("PATCH", asc.API + f"territoryAvailabilities/{china[0]['id']}", {"data": {
        "type": "territoryAvailabilities", "id": china[0]["id"], "attributes": {"available": False}}})
    print("China mainland: left out (every other country still on)" if status < 300 else
          f"::warning::China mainland not changed: HTTP {status} {', '.join(e.get('code', '?') for e in answer.get('errors', []))}")


def submit(app_id: str) -> None:
    versions = get(f"apps/{app_id}/appStoreVersions", limit="10", **{"filter[platform]": "IOS",
                   "fields[appStoreVersions]": "versionString,appStoreState"})["data"]
    ready = [v for v in versions if v["attributes"]["appStoreState"] in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED",
                                                                         "REJECTED", "METADATA_REJECTED")]
    if not ready:
        print(f"::warning::Nothing to submit (versions: {[v['attributes']['appStoreState'] for v in versions]}).")
        return
    vid = ready[0]["id"]
    # Reuse a submission that was started but not sent (Add for Review makes one too).
    subs = get("reviewSubmissions", **{"filter[app]": app_id, "filter[platform]": "IOS",
                                       "filter[state]": "READY_FOR_REVIEW", "limit": "5"})["data"]
    if subs:
        sid = subs[0]["id"]
    else:
        status, answer = send("POST", asc.API + "reviewSubmissions", {"data": {
            "type": "reviewSubmissions", "attributes": {"platform": "IOS"},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})
        if status >= 300:
            print(f"::warning::Couldn't start a submission: HTTP {status}")
            for e in answer.get("errors", []):
                print(f"  {e.get('code')}: {e.get('detail', '')[:300]}")
            return
        sid = answer["data"]["id"]
    items = get(f"reviewSubmissions/{sid}/items", limit="10")["data"]
    if not items:
        status, answer = send("POST", asc.API + "reviewSubmissionItems", {"data": {
            "type": "reviewSubmissionItems",
            "relationships": {"reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sid}},
                              "appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
        if status >= 300:
            print(f"::warning::Couldn't add version {ready[0]['attributes']['versionString']} to the submission: HTTP {status}")
            for e in answer.get("errors", []):
                # Apple's wording says what's still missing (field names only, nothing personal).
                print(f"  {e.get('code')}: {e.get('detail', '')[:300]}")
            return
    status, answer = send("PATCH", asc.API + f"reviewSubmissions/{sid}", {"data": {
        "type": "reviewSubmissions", "id": sid, "attributes": {"submitted": True}}})
    if status < 300:
        print(f"Submitted version {ready[0]['attributes']['versionString']} to App Review.")
    else:
        print(f"::warning::Not submitted: HTTP {status}")
        for e in answer.get("errors", []):
            print(f"  {e.get('code')}: {e.get('detail', '')[:300]}")


def main() -> None:
    bundle = os.environ["BUNDLE_ID"].strip()
    apps = get("apps", **{"filter[bundleId]": bundle, "fields[apps]": "name"})["data"]
    if not apps:
        print(f"::error::No app with bundle ID {bundle}.")
        sys.exit(1)
    app_id = apps[0]["id"]
    if "--age-rating" in sys.argv:
        age_rating(app_id)
    if "--pricing" in sys.argv:
        pricing(app_id)
    if "--content-rights" in sys.argv:
        status, answer = send("PATCH", asc.API + f"apps/{app_id}", {"data": {"type": "apps", "id": app_id, "attributes": {
            "contentRightsDeclaration": "DOES_NOT_USE_THIRD_PARTY_CONTENT"}}})
        print("Content rights: no third-party content" if status < 300 else
              f"::warning::Content rights not saved: HTTP {status} {', '.join(e.get('code', '?') for e in answer.get('errors', []))}")
    if "--no-china" in sys.argv:
        no_china(app_id)
    copyright_line = os.environ.get("COPYRIGHT", "").strip()
    if copyright_line:
        versions = get(f"apps/{app_id}/appStoreVersions", limit="10", **{"filter[platform]": "IOS",
                       "fields[appStoreVersions]": "appStoreState"})["data"]
        open_ = [v for v in versions if v["attributes"]["appStoreState"] in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED",
                                                                              "REJECTED", "METADATA_REJECTED")]
        if not open_:
            print("::warning::No version open for editing; copyright not set.")
        else:
            status, answer = send("PATCH", asc.API + f"appStoreVersions/{open_[0]['id']}", {"data": {
                "type": "appStoreVersions", "id": open_[0]["id"], "attributes": {"copyright": copyright_line}}})
            print("Copyright: set" if status < 300 else
                  f"::warning::Copyright not saved: HTTP {status} {', '.join(e.get('code', '?') for e in answer.get('errors', []))}")

    if "--submit" in sys.argv:
        submit(app_id)
    if "--status" in sys.argv:
        versions = get(f"apps/{app_id}/appStoreVersions", limit="5", **{"filter[platform]": "IOS",
                       "fields[appStoreVersions]": "versionString,appStoreState,releaseType"})["data"]
        for v in versions:
            a = v["attributes"]
            print(f"Version {a['versionString']}: {a['appStoreState']} (release: {a.get('releaseType')})")
        subs = get("reviewSubmissions", **{"filter[app]": app_id, "limit": "5",
                                           "fields[reviewSubmissions]": "state,submittedDate"})["data"]
        for r in subs:
            print(f"Review submission: {r['attributes'].get('state')} (sent {r['attributes'].get('submittedDate')})")
        details(app_id, versions, subs)


def details(app_id: str, versions: list, subs: list) -> None:
    """A closer, read-only look for when a review seems stuck. Prints states only, never names."""
    def safe(label, fn):
        try:
            fn()
        except Exception as e:  # one missing piece shouldn't hide the rest
            print(f"{label}: couldn't read ({type(e).__name__})")

    for v in versions:
        def one(v=v):
            a = get(f"appStoreVersions/{v['id']}")["data"]["attributes"]
            print(f"Version {a.get('versionString')}: appVersionState={a.get('appVersionState')} "
                  f"created={a.get('createdDate')} downloadable={a.get('downloadable')}")
            b = get(f"appStoreVersions/{v['id']}/build").get("data")
            if b:
                ba = b["attributes"]
                print(f"  build {ba.get('version')}: processing={ba.get('processingState')} expired={ba.get('expired')} "
                      f"encryption={ba.get('usesNonExemptEncryption')}")
            else:
                print("  no build attached")
        safe(f"Version {v['attributes'].get('versionString')}", one)
    for r in subs:
        def items(r=r):
            got = get(f"reviewSubmissions/{r['id']}/items", limit="10")["data"]
            for it in got:
                rel = it.get("relationships", {})
                kinds = [k for k, x in rel.items() if isinstance(x, dict) and x.get("data")]
                print(f"  submission item: {it['attributes'].get('state')} ({', '.join(kinds) or 'kind not shown'})")
            if not got:
                print("  submission has no items")
        safe("Submission items", items)
    def infos():
        for i in get(f"apps/{app_id}/appInfos")["data"]:
            a = i["attributes"]
            print(f"App info: state={a.get('state')} appStoreState={a.get('appStoreState')} "
                  f"ageRating={a.get('appStoreAgeRating')}")
    safe("App info", infos)


if __name__ == "__main__":
    main()
