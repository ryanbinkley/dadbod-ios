# DadBod setup (from an iPad, no Mac needed)

One-time steps. GitHub builds the app on its Macs and sends it to TestFlight; Cloudflare runs the
server and database; Claude reads the workouts. Allow about 30 minutes.

You'll collect these values and add them to GitHub in the last step:

| Secret name             | What it is                                   | From         |
|-------------------------|----------------------------------------------|--------------|
| `APPLE_TEAM_ID`         | Your Apple Team ID                           | same as Deets |
| `ASC_KEY_ID`            | App Store Connect API key ID                 | same as Deets |
| `ASC_ISSUER_ID`         | App Store Connect issuer ID                  | same as Deets |
| `ASC_KEY_P8`            | The `.p8` key's full text                    | same as Deets |
| `CLOUDFLARE_API_TOKEN`  | Cloudflare token for GitHub                  | Cloudflare 3 |
| `CLOUDFLARE_ACCOUNT_ID` | Your Cloudflare account ID                   | Cloudflare 2 |
| `ANTHROPIC_API_KEY`     | Claude API key, for reading workouts         | Anthropic    |

The four Apple values are the same ones Deets uses (one team, one key). If you no longer have the
`.p8` text, make a new key as in Deets' `docs/APPLE_SETUP.md` step 6 and update both repos.

---

## Apple

### 1. Register the app's bundle ID

DadBod uses **`Com.ryanbinkley.dadbod`** (capital C, like Deets, because the iPad capitalises the first
letter; it must match `Config/DadBod.xcconfig` and `server/wrangler.toml` exactly).

1. [developer.apple.com/account/resources/identifiers](https://developer.apple.com/account/resources/identifiers/list) → **+**.
2. **App IDs** → **App** → Continue.
3. Description: `DadBod`. Bundle ID: **Explicit**, `Com.ryanbinkley.dadbod`.
4. Under Capabilities, tick **Sign In with Apple** (leave it as a primary App ID).
5. Continue → Register.

### 2. Create the app in App Store Connect

1. [appstoreconnect.apple.com](https://appstoreconnect.apple.com) → **Apps** → **+** → **New App**.
2. Platform **iOS**. Name: `DadBod` (if taken, something like `DadBod Lifts`; only testers see it).
3. Primary language English (U.S.). Bundle ID: **Com.ryanbinkley.dadbod**. SKU: `dadbod`. Full Access.
4. Create.

## Cloudflare (free plan)

You already have an account from Deets' Oura helper.

### 1. workers.dev subdomain
Already picked for Deets. The server will live at `https://dadbod.<subdomain>.workers.dev`.

### 2. Account ID
**Workers & Pages** page, on the right (or the account home page: **⋯ › Copy account ID**). Same as Deets.

### 3. A token for GitHub
Profile icon › **My Profile › API Tokens › Create Token** › **Create Custom Token**:
- Name: `DadBod GitHub`
- Permissions (Account): **Workers Scripts — Edit**, **D1 — Edit**, **Account Settings — Read**
- Permissions (User): **Memberships — Read**, **User Details — Read**
- Account Resources: your account
- **Continue to summary › Create Token**, and copy it (shown once).

(The Deets token from the “Edit Cloudflare Workers” template can't create databases, so DadBod needs its own.)

## Anthropic (the AI that reads workouts)

1. [console.anthropic.com](https://console.anthropic.com) → sign in → **Settings › Billing**: add a few dollars of credit.
   Reading one workout costs about a cent, and lines DadBod has seen before cost nothing.
2. **Settings › API Keys › Create Key**, name `DadBod`, copy it.

Without a key DadBod still works: it reads workouts with simple rules, which get typos and nicknames wrong more often.

## GitHub

[github.com/ryanbinkley/dadbod-ios/settings/secrets/actions](https://github.com/ryanbinkley/dadbod-ios/settings/secrets/actions)
→ **New repository secret**, once for each of the seven names in the table above.
Never paste them anywhere else (not in chat, not in a file).

## Put it online

1. **Actions › Server › Run workflow** (on `main`). When it's green, its summary shows the server's
   address, e.g. `https://dadbod.example.workers.dev`. Opening it in Safari says “DadBod server”.
2. Tell Claude the address (it isn't a secret). Claude puts the host in `Config/DadBod.xcconfig`
   as `DADBOD_SERVER_HOST`, and the next push to `main` builds the app and uploads it to TestFlight.
3. App Store Connect → DadBod → **TestFlight** → **Internal Testing** → **+** → add yourself and
   your trainer (they need to be added under **Users and Access** first, with the Developer or Marketing role),
   then choose the build. Open the invite email on the iPhone → **View in TestFlight** → **Install**.

## First run

1. You: open DadBod, **Sign in with Apple**, then **People › Invite my trainer**, and send your trainer the code.
2. Your trainer: sign in, **People › I have a code**, enter it. You're now their client.
3. Your trainer: **People › Invite a client** for each training partner, who enters the code the same way.
4. Your trainer: **Write a workout**, tick who's training, **Start workout**.

### If something fails
- **Sign in with Apple says the token is for another app**: the bundle ID in `server/wrangler.toml`
  (`APPLE_BUNDLE_IDS`) must match `Config/DadBod.xcconfig`.
- **Server workflow: couldn't create the D1 database**: the Cloudflare token needs **D1 — Edit**.
- Signing errors: see Deets' `docs/APPLE_SETUP.md`, “If something fails”; the same fixes apply.
- Anything else: send Claude the failing run's link or a screenshot.
