"""Fills in DadBod's App Store listing in App Store Connect, ready for the person to submit:
the description, keywords, subtitle, support and privacy links, category, review notes, screenshots
(from the ci-screenshots branch) and the newest build. The version is set to be released by hand, so
it can't go live before Apple makes it unlisted.

It never submits anything for review, and leaves to the person what only they can answer or must not
be in a public log: their contact details, the copyright line, the age rating, App Privacy, content
rights and pricing.

Reads ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8, BUNDLE_ID, SERVER (DadBod's server URL) and SHOTS (a folder
of screenshots) from the environment. Prints only states and counts.
"""
import hashlib, os, struct, sys, urllib.error, urllib.request

from testflight_status import call, get

SERVER = os.environ.get("SERVER", "https://dadbod.ryanbinkley.workers.dev").rstrip("/")
SHOTS = os.environ.get("SHOTS", "")

SUBTITLE = "Write it. Lift it. Log it."
PROMO = ("Type your workout the way you'd write it on a whiteboard. DadBod turns it into a log you fill in "
         "with a few taps, and shows your numbers going up.")
DESCRIPTION = """DadBod Lifts is a no-nonsense workout log for people who lift, and the trainers who keep them honest.

WRITE IT THE WAY YOU'D SAY IT
Type or paste a workout the way you'd write it on a whiteboard: "Smith squat 3x10, RDL, copenhagens 30s". DadBod turns each line into an exercise with sets ready to fill in. Or start an empty workout and add exercises as you go.

LOG IT IN A FEW TAPS
Last time's weights and reps are filled in for you: change a number when today was different, and the next box is one tap away. Timed holds and bodyweight moves work too.

WATCH THE NUMBERS GO UP
See your best lifts, estimated one-rep max and full history for every exercise. A new personal best gets a trophy.

WORKS WITH APPLE HEALTH
Turn it on and each workout you log is saved to Apple Health as strength training. If your Apple Watch or another app already saved the same workout, DadBod leaves its copy out. It reads nothing else from Health.

TRAIN TOGETHER
Trainers can write workouts for their clients, run one session for several people and log everyone's sets. Link up with a simple invite code.

PRIVATE BY DEFAULT
Sign in with Apple. No ads, no tracking. Delete your account any time from the app."""
KEYWORDS = ["workout", "lifting", "gym", "log", "tracker", "strength", "weights", "training", "trainer",
            "reps", "sets", "1rm", "fitness", "coach", "barbell"]
REVIEW_NOTES = """This app is intended for unlisted distribution: it's a workout log for a small group (the developer, his trainer and a few training partners), and an unlisted distribution request is being sent for it.

Sign in with Apple. Any Apple Account works, so no demo account is needed.

After signing in, tap "Start an empty workout", type an exercise such as "bench press" into the "Add an exercise" box and press return. Enter a weight and reps, then tap "Log it".

"Write a workout" reads a typed workout. The first time, the app asks whether workouts may be sent to Anthropic's Claude to read them (only the workout lines, not the person's name or account). The choice can be changed in People › Read workouts with AI.

Trainer features: People › Invite a client makes a code that another account enters under People › I have a code.

Apple Health: People › Save workouts to Apple Health asks for permission to save workouts. Each workout logged after that is saved to Health as strength training with its start and end times; a workout already logged can be saved with ⋯ › Save to Apple Health on it. It reads Health's workouts only to avoid saving a workout twice (when an Apple Watch or another app saved the same one) and reads nothing else.

Accounts can be deleted in People › Delete my account."""
CATEGORY = "HEALTH_AND_FITNESS"
# In the order they appear on the App Store.
SCREENSHOTS = ["01-today", "02-write", "03-check-it", "05-logging", "06b-summary", "06c-same-or-new",
               "07-progress", "08-exercise-progress"]
# App Store screenshot sizes (portrait) and the display slot each goes in.
SIZES = {(1320, 2868): "APP_IPHONE_67", (1290, 2796): "APP_IPHONE_67", (1260, 2736): "APP_IPHONE_67",
         (1284, 2778): "APP_IPHONE_65", (1242, 2688): "APP_IPHONE_65"}


def keywords() -> str:
    out = ""
    for k in KEYWORDS:
        nxt = f"{out},{k}" if out else k
        if len(nxt) > 100:
            break
        out = nxt
    return out


def patch(kind: str, id_: str, attributes: dict | None = None, relationships: dict | None = None) -> dict:
    data: dict = {"type": kind, "id": id_}
    if attributes:
        data["attributes"] = attributes
    if relationships:
        data["relationships"] = relationships
    return call("PATCH", f"{kind}/{id_}", body={"data": data}, quiet=True)


PROBLEMS: list[str] = []


def step(name: str, fn) -> None:
    """Runs one part; if App Store Connect refuses it, says so and goes on with the rest."""
    try:
        fn()
    except urllib.error.HTTPError as e:
        PROBLEMS.append(name)
        print(f"::warning::{name}: App Store Connect answered HTTP {e.code} (see the error above).")


def png_size(path: str) -> tuple[int, int]:
    with open(path, "rb") as f:
        head = f.read(24)
    return struct.unpack(">II", head[16:24])


def upload_screenshots(loc_id: str) -> None:
    files = [os.path.join(SHOTS, f"{n}.png") for n in SCREENSHOTS]
    files = [f for f in files if os.path.exists(f)]
    if not files:
        print(f"::warning::No screenshots found in {SHOTS or '(not set)'}; skipped them.")
        return
    sizes = {png_size(f) for f in files}
    if len(sizes) != 1 or next(iter(sizes)) not in SIZES:
        print(f"::warning::The screenshots are {sorted(sizes)}, not a size the App Store takes; skipped them.")
        return
    slot = SIZES[next(iter(sizes))]

    sets = get(f"appStoreVersionLocalizations/{loc_id}/appScreenshotSets", limit="50")["data"]
    shot_set = next((s for s in sets if s["attributes"]["screenshotDisplayType"] == slot), None)
    if shot_set is None:
        shot_set = call("POST", "appScreenshotSets", quiet=True, body={"data": {
            "type": "appScreenshotSets", "attributes": {"screenshotDisplayType": slot},
            "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": loc_id}}}}})["data"]
    old = get(f"appScreenshotSets/{shot_set['id']}/appScreenshots", limit="50")["data"]
    for o in old:
        call("DELETE", f"appScreenshots/{o['id']}", quiet=True)

    for path in files:
        raw = open(path, "rb").read()
        shot = call("POST", "appScreenshots", quiet=True, body={"data": {
            "type": "appScreenshots", "attributes": {"fileName": os.path.basename(path), "fileSize": len(raw)},
            "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": shot_set["id"]}}}}})["data"]
        for op in shot["attributes"]["uploadOperations"]:
            chunk = raw[op["offset"]:op["offset"] + op["length"]]
            req = urllib.request.Request(op["url"], data=chunk, method=op["method"],
                                         headers={h["name"]: h["value"] for h in op.get("requestHeaders", [])})
            with urllib.request.urlopen(req, timeout=60):
                pass
        patch("appScreenshots", shot["id"], {"uploaded": True, "sourceFileChecksum": hashlib.md5(raw).hexdigest()})
    print(f"Screenshots: replaced {len(old)} with {len(files)} ({slot}, {next(iter(sizes))[0]}x{next(iter(sizes))[1]}).")


def main() -> None:
    bundle = os.environ["BUNDLE_ID"].strip()
    apps = get("apps", **{"filter[bundleId]": bundle, "fields[apps]": "name,primaryLocale"})["data"]
    if not apps:
        print(f"::error::No app with bundle ID {bundle}.")
        sys.exit(1)
    app = apps[0]
    locale = app["attributes"]["primaryLocale"]
    print(f"App: {app['attributes']['name']}, Apple ID {app['id']} (for the unlisted request form), language {locale}")

    # The version being prepared (a new app starts with 1.0 waiting to be filled in).
    versions = get(f"apps/{app['id']}/appStoreVersions", limit="10", **{"filter[platform]": "IOS",
                   "fields[appStoreVersions]": "versionString,appStoreState,releaseType"})["data"]
    editable = [v for v in versions if v["attributes"]["appStoreState"] in
                ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED")]
    if not editable:
        states = [v["attributes"]["appStoreState"] for v in versions]
        print(f"::warning::No version open for editing (versions: {states}). Nothing changed.")
        return
    version = editable[0]
    vid = version["id"]
    print(f"Version {version['attributes']['versionString']}: {version['attributes']['appStoreState']}")
    step("Release by hand", lambda: (patch("appStoreVersions", vid, {"releaseType": "MANUAL"}),
                                     print("Release: by hand after approval (so it can't go live before it's unlisted)")))

    # Description, keywords and links.
    loc = None

    def texts() -> None:
        nonlocal loc
        locs = get(f"appStoreVersions/{vid}/appStoreVersionLocalizations", limit="50")["data"]
        loc = next((l for l in locs if l["attributes"]["locale"] == locale), None)
        attrs = {"description": DESCRIPTION, "keywords": keywords(), "promotionalText": PROMO,
                 "supportUrl": f"{SERVER}/support"}
        if loc:
            patch("appStoreVersionLocalizations", loc["id"], attrs)
        else:
            loc = call("POST", "appStoreVersionLocalizations", quiet=True, body={"data": {
                "type": "appStoreVersionLocalizations", "attributes": {"locale": locale, **attrs},
                "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})["data"]
        print(f"Description ({len(DESCRIPTION)} characters), keywords ({len(keywords())} characters), promotional text, support link: set")
    step("Description and links", texts)

    # Subtitle, privacy link and category (on the app's info being prepared).
    def app_info() -> None:
        infos = get(f"apps/{app['id']}/appInfos", limit="10")["data"]
        info = next((i for i in infos if i["attributes"].get("state", i["attributes"].get("appStoreState"))
                     not in ("READY_FOR_DISTRIBUTION", "READY_FOR_SALE")), infos[0])
        patch("appInfos", info["id"], relationships={"primaryCategory": {"data": {"type": "appCategories", "id": CATEGORY}}})
        print("Category: Health & Fitness")
        info_locs = get(f"appInfos/{info['id']}/appInfoLocalizations", limit="50")["data"]
        info_loc = next((l for l in info_locs if l["attributes"]["locale"] == locale), None)
        if info_loc:
            patch("appInfoLocalizations", info_loc["id"], {"subtitle": SUBTITLE, "privacyPolicyUrl": f"{SERVER}/privacy"})
            print("Subtitle and privacy policy link: set")
        else:
            print("::warning::No app info in the app's language; subtitle and privacy link not set.")
    step("Subtitle, privacy link and category", app_info)

    # Notes for Apple's reviewer (the contact details are left for the person to fill in).
    def review_notes() -> None:
        try:
            detail = call("GET", f"appStoreVersions/{vid}/appStoreReviewDetail", quiet=True).get("data")
        except urllib.error.HTTPError as e:
            if e.code != 404:
                raise
            detail = None
        review = {"notes": REVIEW_NOTES, "demoAccountRequired": False}
        if detail and all(detail["attributes"].get(k) == v for k, v in review.items()):
            print("Review notes: already set (sign-in not required)")
            return
        if detail:
            # Apple wants the contact details sent along with any change here.
            patch("appStoreReviewDetails", detail["id"], review)
        else:
            call("POST", "appStoreReviewDetails", quiet=True, body={"data": {
                "type": "appStoreReviewDetails", "attributes": review,
                "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
        print("Review notes: set (sign-in not required)")
    step("Review notes", review_notes)

    if loc:
        step("Screenshots", lambda: upload_screenshots(loc["id"]))

    # The newest processed build.
    builds = get("builds", **{"filter[app]": app["id"], "sort": "-uploadedDate", "limit": "5",
                              "fields[builds]": "version,processingState,expired"})["data"]
    ready = next((b for b in builds if b["attributes"]["processingState"] == "VALID" and not b["attributes"]["expired"]), None)
    if ready:
        step("Build", lambda: (call("PATCH", f"appStoreVersions/{vid}/relationships/build", quiet=True,
                                    body={"data": {"type": "builds", "id": ready["id"]}}),
                               print(f"Build {ready['attributes']['version']}: attached to the version")))
    else:
        print("::warning::No processed build to attach yet.")
    if PROBLEMS:
        print(f"::warning::Not done: {', '.join(PROBLEMS)}.")

    print("Not submitted. Left for you in App Store Connect: contact details, copyright, age rating, "
          "App Privacy, content rights, price and availability, then Add for Review.")


if __name__ == "__main__":
    main()
