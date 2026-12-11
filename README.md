# DadBod

A very simple workout tracker for iPhone. A trainer (or you) writes the workout in plain English,
one exercise per line, the way trainers actually write:

```
Wall squat warmup
Smith Squat 3x10
RDL
copenhagens
courtsey step ups
Ham curl
```

DadBod works out what each line means, even with typos and nicknames, and how it's logged:
**weights** (sets × reps × pounds), **bodyweight** (reps), **timed** (seconds) or a **warm-up** to tick off.
Then you log the sets with a tap or two, with last time and your current max right there.

- **Today**: write a workout, or carry on with one in progress; recent workouts.
- **Workout**: each exercise shows last time, max weight and estimated 1-rep max. Add set copies the
  previous set; one-tap weights around last time and your max. Training together? Switch between
  people at the top; each person logs their own sets. A trophy marks a new best.
- **Workouts**: saved workouts to start again, for anyone, any day.
- **Progress**: per exercise, best estimated 1-rep max (Epley: weight × (1 + reps ÷ 30), sets up to
  12 reps), max weight, change over 3 months and a chart over time.
- **People**: trainer and clients, linked with six-letter invite codes. Clients see only their own
  lifts; a trainer sees their clients'.

## How it's built

- `DadBod/`: the SwiftUI app (iOS 17). `project.yml` is an XcodeGen spec; CI generates the Xcode project.
- `DadBodCore/`: data types, the server client, strength math and demo data. Builds and tests on Linux.
- `server/`: a Cloudflare Worker with a D1 (SQLite) database. Sign in with Apple; workouts are read
  by Claude (`server/src/interpret.ts`), and every line once read is remembered, so it's free and
  instant the next time.
- `.github/workflows/ci.yml`: every push tests the core on Linux; pushes to `main` build the app on a
  Mac, run the screenshot test (pictures go to the `ci-screenshots` branch) and ship to TestFlight.
- `.github/workflows/server.yml`: tests the server; on `main` deploys it to Cloudflare.

Setup: [docs/SETUP.md](docs/SETUP.md).

## Running things locally

```sh
cd server && npm ci && npm test        # server unit and end-to-end tests
cd DadBodCore && swift test            # core tests (add DADBOD_SERVER_URL to test against a server)
```

The app has a demo mode with sample data (launch argument `-demo`), used for screenshots.
