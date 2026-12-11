# Notes for Claude

- The owner works only on an iPad: no Mac, no Xcode. GitHub Actions builds the app (`.github/workflows/ci.yml`),
  and the `ci-screenshots` branch has screenshots of the last build. Explain steps for Safari on an iPad.
- Refer to the owner as "the owner" and use they/them.
- Before pushing app changes, run `swift test --package-path DadBodCore` and `cd server && npm test`.
  The Mac job only runs on `main` (macOS minutes cost 10x on a private repo), so check carefully first.
- The server's JSON (server/src/index.ts) and DadBodCore/Sources/DadBodCore/Models.swift must agree; the
  `ServerTests` test checks this against a local server (`DADBOD_SERVER_URL`).
- `scripts/apple_signing.py` derives the signing key with the same label as Deets on purpose, so both
  apps share one distribution certificate. Don't change the label.
- Secrets live only in GitHub (see docs/SETUP.md). Never ask for them in chat or commit them.
