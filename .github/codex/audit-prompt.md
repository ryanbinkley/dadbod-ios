# Weekly code audit

You are auditing this whole repository, not one change. Another agent (Claude) writes most of this code;
your job is an independent second opinion. You can read files and run read-only commands. Do not change
anything.

Read `AGENTS.md` first: it says what the project is, what matters most here, and what to ignore.

## What to look for, most important first

1. **Security**: secrets or keys in the code or history, missing auth checks, injection (SQL, shell, HTML),
   unsafe handling of user input or uploaded files, data sent somewhere it shouldn't go, overly broad
   permissions (database rules, CI tokens, API scopes).
2. **Correctness and data loss**: logic that gives wrong answers, edge cases that crash, data that can be
   lost, overwritten or corrupted, migrations that can't be undone.
3. **Reliability**: unhandled errors, missing timeouts, race conditions, things that break when a network
   call fails.
4. **Dependencies**: abandoned, badly outdated or known-vulnerable packages and pinned versions.
5. **Tests**: important logic with no test at all (name the function and the case that should be tested).
6. **Maintainability**, only when it is likely to cause a bug: duplicated logic that has already drifted
   apart, dead code that is still shipped, a file so tangled that changes to it keep breaking things.

## Rules

- **At most 10 findings**, the most important first. Fewer is fine. An empty list is fine if nothing is wrong.
- Every finding must point to a real file and line and describe a concrete way it goes wrong ("if X, then
  Y happens"). If you can't name the scenario, leave it out.
- Ignore formatting, naming, style and personal preference. Ignore anything `AGENTS.md` says to ignore.
- Read `.codex-audit/open-issues.md` if it exists: it lists findings already reported. Do not report any of
  them again, even reworded.
- `title` is one short line that would make sense as an issue title. `file` is a path from the repository
  root. `line` is the most relevant line (use 1 if the problem is the whole file).
- `suggested_fix` says what to change in plain words. Don't write a full patch.
- `summary` is two or three sentences on the overall health of the code. It may be shown publicly, so it
  must not describe any security problem: say only how many security findings there are.
