# DadBod (iPhone): notes for Codex

A public iPhone workout tracker (SwiftUI). Logic lives in the `DadBodCore` Swift package; `server/` is a
Cloudflare Worker with a D1 database that reads workouts written in plain English using the Anthropic API.
See `README.md`.

See `CLAUDE.md` for how the project is built and released.

You review code here; Claude Code and the owner write it. Report problems, don't fix them, unless a
person asks you to.

## Review guidelines

These apply to every review of this repository, on a pull request or in the weekly audit.

- Flag only problems that matter: security holes, wrong results, lost or corrupted data, crashes,
  unhandled failures, and important logic with no test. Every comment names the file and line and says
  how it goes wrong.
- Do not comment on formatting, naming, style or personal preference.
- Treat as serious: secrets or API keys in code, logs or commits; missing auth checks; user input reaching
  SQL, shell commands or HTML unescaped; personal data sent anywhere new.
- Most of this code is written by an AI coding agent (Claude). Watch for its typical slips: code that looks
  finished but is never called, the same logic written twice and drifting apart, errors caught and silently
  ignored, and tests that pass without checking anything.
- Be brief. If nothing is wrong, say so.

## What matters most in this project

- The server: every route checks who is calling; one user can never read or change another's data;
  the Anthropic API key stays on the server and is never returned or logged; cost limits per user.
- Workout text from users goes to an AI model: treat it as untrusted (prompt injection must not reach
  other users' data or change what the server does).
- D1 migrations: no data loss for existing users.
- Parsing of workout text in `DadBodCore`: sets, reps and weights read correctly.

## Ignore

- Screenshots, `docs/`, and Xcode project settings generated from `project.yml`.
