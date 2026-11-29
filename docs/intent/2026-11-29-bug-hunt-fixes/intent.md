# Intent: fix the confirmed bugs from a bug hunt

Author: Claude
Source: a patch Paul supplied (`ship-gate-fixes.patch`, 29 Nov 2026). The bug report it cites was not attached; each fix
was reproduced against `main` (dc7ae19) before it was accepted.
Status: accepted
Accepted-by: Paul, 29 Nov 2026 (supplied the patch with "commit, push, open a PR, merge after CI is green and review is done")

## Problem

Parsers and guards in the gate break on edge cases:

| Area | Before the fix |
|---|---|
| `guard-bash.sh` | `cat <<<x; git push origin main` passed (here-string read as a heredoc); `git push -fu`, `git push origin 1.2.3`, `v1.2.3-rc.1` and `wrangler versions secret put` passed |
| `site-files.mjs` `assetsIgnore` | `drafts/` matched only at the root; gitignore and Cloudflare match it at any depth |
| `site-files.mjs` `attr` | `data-name="x"` was read as `name` |
| `gate-rules.mjs` conform `run` | a newline, `$(…)` or backtick after the conform call still passed as "nothing chained" |
| `discovery.mjs` `decode` | `&#99999999;` threw RangeError |
| `discovery.mjs` `parseLinkHeader` | `title="a;b"` split into two broken parameters |
| `check-structure.mjs` llms links | `https://example.com.evil/x` treated as on-site; bad `%` escape crashed the check |
| `serve-static.mjs` | redirect to a non-ASCII folder threw in `writeHead` and killed the server |
| live checks, `results.mjs` | trailing `/` on the site URL gave `//path` (not reachable: `prepare.mjs` rejects it); `results.mjs` default dir differed from the other scripts |

## Outcome

Each case behaves as described in CHANGELOG v4.2.1, with a regression test that failed before the fix.

## Who is affected

Sites, through a patch release. A site whose nested `dir/` rule hides a page it links to, or whose `conform:check`
chains a command over a newline, can start failing: both are real problems the gate missed.

## Open questions

None.
