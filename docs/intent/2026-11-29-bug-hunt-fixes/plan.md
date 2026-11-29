# Plan: bug-hunt fixes (from intent.md 2026-11-29)

## Files that change
- `.claude/hooks/guard-bash.sh`: here-string, combined force flags, tag forms, `versions secret`.
- `scripts/site-files.mjs`, `scripts/gate-rules.mjs`, `scripts/discovery.mjs`, `scripts/check-structure.mjs`,
  `scripts/serve-static.mjs`, `scripts/check-live.mjs`, `scripts/check-headers-live.mjs`,
  `scripts/check-posthog-live.mjs`, `scripts/results.mjs`: the fixes in intent.md.
- `scripts/self-test.sh`: seven new `hook_case` lines. `test/parser-edge-cases.test.mjs`: new, six tests.
- `README.md`, `CHANGELOG.md` (v4.2.1), caller template pins.

## Order of work
1. Apply the patch; reproduce each bug on `main` and confirm the fix.
2. Add regression tests; confirm they fail on `main` and pass on the branch.
3. README, CHANGELOG, pins; run the Commands in CLAUDE.md; reviewer and verifier subagents.

## Risks
- `attr` skips a name preceded by a word character, `:`, `.` or `-` (`data-name`, `xml:lang`). A first draft required
  whitespace before the name, which stopped reading minified `<a href="x"target="_blank">` (review finding); fixed with a lookbehind.
- The conform `run` regex now rejects any `$` in the script, so a plain env-var argument also fails. Accepted: the
  canonical `runText` has none.
- The tag guard blocks a branch named like `1.2.3-x` on push. Accepted: such branch names are not used here.
- Known gaps not fixed here: a heredoc started on the same line as a later command (`cat <<EOF > f; git push origin main`)
  still hides that command from `guard-bash.sh`, as on `main`; so does an arithmetic shift with a letter operand
  (`$((a<<b)); …`); and a backslash-escaped quote in a `Link` parameter (`title="a\";b"`) still splits.

## Proof
- `bash scripts/self-test.sh` → "Self-test: N passed, 0 failed."
- `node --test test/parser-edge-cases.test.mjs` → 6 pass on the branch, 6 fail on `main`.
- `shellcheck -S error …` → no output. `bash scripts/check-readme.sh origin/main` → "README.md is up to date."
- `bash evals/run.sh` (`.claude/` changed) → pass rate ≥ `evals/threshold`.
