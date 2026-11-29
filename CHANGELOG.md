# Changelog

## v4.2.1 — 2026-11-29

**Fixed**
- **`.assetsignore`:** a `dir/` line now matches that folder at any depth, as in gitignore and Cloudflare; it matched only at the root, so the gate checked files Cloudflare does not serve.
- **`standard: conform`:** the `conform:check` script no longer passes as the bare conform call when a second command follows on a new line or through `$(…)` or backticks.
- **Attribute reads:** `data-name`, `data-href` and similar no longer count as `name`, `href`, so the meta, canonical, hreflang and image checks read the right attribute.
- **`Link` headers:** a `;` inside a quoted parameter (`title="a;b"`) no longer splits it into parameters that fail to parse.
- **HTML entities:** an out-of-range numeric entity (`&#99999999;`) decodes to U+FFFD instead of crashing the text checks.
- **`llms.txt` links:** a link to another host that only starts with `siteUrl` (`https://example.com.evil/`) is no longer treated as on-site, and a malformed percent-escape is reported as a failure instead of crashing the check.
- **`serve-static.mjs`:** a redirect to a non-ASCII folder (`/日本` → `/日本/`) is percent-encoded; it crashed the server and every browser test after it.
- **Hardening:** the live checks strip a trailing slash from `SHIP_GATE_SITE_URL` (config validation already rejects one), and `results.mjs` writes to `.ship-gate` outside Actions, like the other scripts.
- **`guard-bash.sh` (this repo's agent hook, not site-facing):** blocks combined force flags (`-fu`), tags without `v` or with a pre-release suffix, and `wrangler versions secret put`; a here-string (`<<<word`) no longer hides the rest of its line.

Intent and plan: `docs/intent/2026-11-29-bug-hunt-fixes/`.

## v4.2.0 — 2026-11-15

**Added**
- **`browser:history` (SEO, error): back button hijacking fails.** Google made it a spam policy (malicious practices) enforced from 15 Jun 2026 ([Google](https://developers.google.com/search/blog/2026/04/back-button-hijacking)). The page test now records the session-history length before any page script runs and fails a page that added an entry by the end of the test (load, scrolling at each reflow width, tabbing) with no click: `history.pushState` or a hash change on load or scroll, or a redirect after load (the starting length is kept per tab), often from third-party ad or widget code. `verify` blocks third-party requests, so it sees first-party code; website-audit T-11 checks the live site. The message names the count and the fix (add entries only on a visitor's action, or use `history.replaceState`). Desktop only, on the existing page load; no exemption. New fixture variant `back-button-hijack` (browser group: two pushState on load) must fail `browser:history` in `reports/results.json`; the conforming fixture passes; a self-test case files a `history:` failure under `browser:history`.

Intent, spec and plan: `docs/intent/2026-11-15-back-button-hijacking/` (Skills ai-readiness gap 6).

## v4.1.0 — 2026-11-15

**Added**
- **`html-size` (SEO, error): a page Googlebot would cut fails.** Googlebot fetches up to 2 MB of an HTML URL, HTTP response headers included, and drops the rest ([Inside Googlebot](https://developers.google.com/search/blog/2026/03/crawler-blog-post), updated 29 Oct 2026). Every built indexable page over `buildChecks.htmlSize.maxBytes` (2,097,152 bytes less 16 KiB for the headers) fails, and the message names the `<title>`, canonical, meta robots or JSON-LD that fall past the cut. A conforming site is far below it. New self-test cases: over the limit fails, a title past the cut is named, just under passes.
- **`retiredRichResults`:** ClaimReview (removed from Search Console reporting on 9 Sep 2025, [Google](https://developers.google.com/search/blog/2025/06/simplifying-search-results)) and the Sitelinks search box (date unverified, like HowTo).

Intent, spec and plan: `docs/intent/2026-11-15-html-size-retired-rich-results/` (Skills ai-readiness gaps 5 and 7).

## v4.0.1 — 2026-11-15

**Fixed**
- **`posthog-secrets` asks for the Turnstile secret only when a form uses Turnstile.** Under `turnstile-forms` it required the Turnstile secret in `secrets.required` even on a site with no Turnstile form. Such a Worker holds no Turnstile secret, and declaring one would fail every deploy, so the site could not pass `verify` either way. Guard 3b (the `turnstile-forms` check without `posthog-hybrid`) already scanned `src` for `cf-turnstile` or `<Turnstile` first; `posthog-secrets` now uses the same test, and both scans ignore case, as guard 3's per-form check does. `POSTHOG_API_KEY` is still required. Found on Playway and LowLightKing, whose forms were removed, in their web-baseline 6.15.1 upgrade PRs. New self-test cases: `turnstile-forms` with no form needs no Turnstile secret, and still needs `POSTHOG_API_KEY`. Intent and plan: `docs/intent/2026-11-15-turnstile-secret-only-with-form/`.

## v4.0.0 — 2026-11-14

One rule file, one owner per check. Ship Gate and the website-audit skill (`pauljosephdp/Skills`) ran about 20 of the same checks with different rules. Now anything provable from the build, or the build served on `localhost`, is Ship Gate's; anything that needs production, the edge, field data or Search Console is website-audit's; both read `standards/standards.json`, owned here. This removes checks callers relied on, so it is a major. Intent, spec and plan: `docs/intent/2026-11-14-standards-v4/`.

**Migration (what a site changes to stay green)**
- **`robots.txt`, training block list:** add `User-agent: MistralAI-Training` to the group that disallows the training crawlers. `ai-training` now requires `groups.trainingOnly` (GPTBot, ClaudeBot, Google-Extended, Applebot-Extended, CCBot, MistralAI-Training); meta-externalagent and Bytespider are no longer required, and blocking them stays fine. web-baseline's robots generator needs the same line.
- **`robots.txt`, AI search crawlers:** `ai-search-crawlers` now also requires **Amzn-SearchBot** and **MistralAI-Index** to reach every indexable page (`groups.searchMustAllow`). A site that disallows either (or blocks every bot but a list) must allow them.
- **JSON-LD:** where `jsonLdScope` applies the row, an Organization (or LocalBusiness) node at the top of a JSON-LD block or `@graph`, or in `publisher`, needs `url` (LocalBusiness: `address`); a nested reference (a Person's `worksFor`, `alumniOf`, `memberOf`) does not. An Offer in a Product's or Event's `offers` needs `price` and `priceCurrency`, directly or in a `priceSpecification` carrying both; an Offer in `makesOffer` is not checked. A publisher Organization without `url` now fails `structured-data`.
- **`<img>`:** every local image needs `width` and `height` (`img-dimensions`, error). Astro's `<Image>` sets them.
- **`posthog-hybrid`:** `secrets.required` listing `POSTHOG_API_KEY` (and the Turnstile secret with `turnstile-forms`) is now an error, `posthog-secrets` (exemptible with a date), as v3 announced.
- **`market-cn`:** more hosts fail (website-audit's list merged in): LinkedIn (`linkedin.com`, `licdn.com`), WhatsApp, reCAPTCHA's `recaptcha.net`, Typekit, Dropbox, Medium, Slack, Notion, Figma, WordPress.org and `cloudfront.net/gtm`. Only resources fail now: loading elements, CSS `@import`/`url()`, URLs script visibly loads (calls, `.src`, static `import`/`export … from`), and in a hand-written inline `<script>` any blocked URL not in a link context (comments included). A link, a share or intent URL, or another blocked URL in a bundle passes or warns.
- **`consent-before-tracking`:** the tracker list is `trackerVendors`' consent-sensitive categories, a superset of v3's (Segment, Mixpanel, Amplitude, FullStory, LogRocket, Criteo, Taboola, Bing UET, Pinterest and Reddit pixels, and others).
- **Post-deploy callers:** remove `crux-api-key` from `post-deploy.yml` (the input is gone; GitHub warns on an unknown input). Re-copy `templates/caller/.github/workflows/post-deploy.yml`.
- **`discoveryOverrides`:** an entry for `markdown-negotiation` warns and is ignored; remove it.
- **Full sweep:** re-copy `templates/caller/.github/workflows/full-sweep.yml` (it uploads `ship-gate-results`).
- **web-baseline sites (optional):** `"standard": "web-baseline"` hands `node-pin` to web-baseline, and needs `conform:check` in `checks.preBuild` or `checks.postBuild`, and its script must be the conform call alone, `node scripts/standard/conform.mjs --ci --final` (no `--report`, nothing chained after it) (web-baseline's template runs `--ci` alone, which the contract refuses).

**Fixed**
- The fixture sites pin Node 22.23.4, the floor of Astro 7.4 (`engines.node` `>=22.23.4`; Astro 7.3's was `>=22.12.0`). Dependabot's tooling bump (#48) moved the fixtures to Astro 7.4.4 while they still pinned 22.12.0, so every fixture variant failed `astro check` on `main` since 13 Nov.

**Added**
- `standards/standards.json`: crawler agents and groups, retired tokens, the AI-training opt-out, JSON-LD required properties, retired rich results, llms.txt, CWV, redirects, robots.txt and sitemap limits, meta description and title, security headers, and, merged from both codebases, `chinaBlockedHosts`, `chinaUnreliableHosts` and `trackerVendors`, plus `buildChecks` (thresholds of the checks moved in). `scripts/standards.mjs` derives every list the scripts read; `test/standards.test.mjs` checks the file and that no script keeps its own copy.
- Discovery rules moved in from website-audit, all from the build: `sitemap-lastmod-bulk` (warn: of 10 or more URLs with a `lastmod`, 90% share one, unless it is the first commit's date or the site derives `lastmod` from git; or a `lastmod` is the build's own time), `img-dimensions` (error), `faq-markup-missing` (warn: 2 or more question-and-answer pairs in `<main>` without FAQPage markup), `orphan-pages` and `click-depth` (warn: the built link graph, more than 3 clicks).
- `jsonLdScope` in `standards/standards.json`: where a `jsonLdRequired` row applies.
- `ai-training-optout-scope` (warn): a `__usage_ai-training` line under `User-agent: *` has no effect.
- `e2e/render.spec.ts`, against the served build: `rendered-content` is now the no-JS ratio (warn under 70% of words or 50% of links), replacing v3's 50-word floor; `lazy-first-viewport` (warn); `content-parity` (warn: mobile missing 15% or more of the main content's words; text behind a disclosure control counts). axe's `target-size` (WCAG 2.5.8) already ran under `wcag22aa`; nothing added.
- Stack policy `first-party-only`, with `allowedOrigins`: every sitemap page loads only first-party resources.
- `"standard": "web-baseline"`: `node-pin` is left to web-baseline's `conform:check`, which the contract requires in `checks.preBuild` or `checks.postBuild`, as the conform call alone with `--final` (no `--report`, nothing chained). `tailwind-config`, `posthog-secrets` and the PostHog layout wiring stay here (a web-baseline deviation could waive them), and `env-file` is never delegated.
- `reports/results.json` on every `verify` run (schema in the README, Results for website-audit), written by `scripts/results.mjs` in an always-on step that never fails the gate: a record per discovery rule, per guard (`guard:<id>`, from `reports/guards.tsv`), per structure check and per browser check (`browser:smoke`, `axe`, `consent`, `csp`, `keyboard`, `reflow`, …), plus each step and failed Lighthouse assertion. The caller `full-sweep.yml` uploads it as `ship-gate-results` on every run for 35 days. The structure scan writes `structure.json` and the discovery scan `discovery.json` for it; Playwright also writes a JSON report.

**Removed (now website-audit's)**
- Post-deploy: field Core Web Vitals from the Chrome UX Report (and the `crux-api-key` input), the Zaraz check (`check-analytics-live.mjs`), the `ETag`/`Last-Modified` warning, live Markdown negotiation, the live `Link` header, and the live re-evaluation of `robots-blocks-page`, `ai-search-crawlers` and `ai-training`. Post-deploy keeps deploy health: the build SHA, smoke 200s, `robots.txt` and sitemaps answering with the right type, no 403/429 to a plain request, and the PostHog key policy.
- The `markdown-negotiation` rule.

**Changed**
- `ai-search-crawlers` checks `groups.searchMustAllow` (beyond Googlebot and bingbot) plus `groups.userFetchShouldAllow`: Amzn-SearchBot and MistralAI-Index are new.
- `link-headers`, `ai-training` and `ai-uses-allowed` are build rules only.
- The llms.txt rules read `llmsTxt` (sections stay optional).

## v3.15.0 — 2026-11-13

**Changed**
- The caller `dependabot-auto-merge.yml` also queues Dependabot's **npm patch** PRs (a grouped PR counts by its largest move) to squash-merge once `verify` passes. Before, npm PRs waited for a person, and a routine bump sat green for days: six sites had the same 9-package patch group open from 5 Nov. npm minor and major updates, and Ship Gate majors, still wait. Merges use `AUTOMATION_TOKEN` when the site has it as a **Dependabot** secret, so the merge starts `main`'s own workflows. Sites replace the file with the template and bump the pin (web-baseline does both); a site that wants the token adds the Dependabot secret. Intent, spec and plan: `docs/intent/2026-11-13-dependabot-npm-patch-automerge/`.

## v3.14.1 — 2026-11-01

**Fixed**
- The caller `full-sweep.yml` wrote `ship-gate.full.json` into the repo root, so web-baseline's `conform:check` failed the monthly sweep (`unlisted-path … ship-gate.full.json`) on every site. It now writes the file to `$RUNNER_TEMP` and passes `config: ${{ runner.temp }}/ship-gate.full.json`. Sites replace `.github/workflows/full-sweep.yml` with the template and bump the pin; the action is unchanged. Intent, spec and plan: `docs/intent/2026-11-01-full-sweep-config-outside-workspace/`.

## v3.14.0 — 2026-10-14

**Added**
- `"server": "preview"` is now proven with `@astrojs/cloudflare`: the gate runs the site's own Worker and tests pages it renders on request. Intent, spec and plan: `docs/intent/2026-10-14-x3-on-demand-pages/`.
  - The preview serve command is local by construction: no Cloudflare credentials, `CLOUDFLARE_VITE_FORCE_LOCAL=true`, `CLOUDFLARE_INCLUDE_PROCESS_ENV=false` pinned (the plugin's default, which a site's `.env` could turn on: the job's environment never becomes Worker secrets), and `ASTRO_PREVIEW_BACKGROUND=1` (Astro 7 backgrounds preview under an agent). The browser suite, Lighthouse and `checks.browser` share it.
  - `prepare` fails when the wrangler config or the built `dist/server/wrangler.json` marks a binding `remote: true` (or `experimental_remote: true`), or can't be read.
  - `onDemand.signInPath`: where a gated page redirects a visitor without a session.
  - `e2e/on-demand.spec.ts` (preview only): every link target and page outside the static build, with relative links resolved from their page, answers 200 after following redirects on the site (a permanent redirect, or a temporary one to `onDemand.signInPath`); when the final answer is HTML, it names itself as canonical and a `noindex` page is not in the sitemap (a feed or a download only has to answer).
  - In preview mode, when the home page sends a CSP, every listed page must send one too (`_headers` covers static files only).
  - `run-checks.sh --serve` waits up to 90 s and stops the server's whole process group.
  - `test/fixture-worker`, a Cloudflare Worker fixture with pages rendered on request, and a `fixture (worker)` CI job with three broken variants (`worker-remote-binding`, `worker-no-csp`, `worker-dead-link`).

**Changed**
- `templates/caller/posthog/src/components/PostHog.astro` loads `posthog-js` lazily: a dynamic `import()` after the `load` event, when the browser is idle (1 s at most). Its ~95 KB gzip leaves the first-screen JS; the key stays in the small entry script, so the PostHog scans are unchanged. It fires `posthog:ready` on `document`; a site's own consent banner applies a choice made before then on that event. A visitor who leaves within about a second of the page loading sends no pageview. Sites copy the new component.
- `PostHogZarazConsent.astro` also syncs on `posthog:ready`, so a consent choice made before PostHog loaded is applied. Sites copy it too.
- The PostHog browser test waits up to 10 s for the npm embed to load (it waited a fixed 1.5 s). The fixture's `analytics-always-on` run checks that posthog-js is not in the first-screen JS.
- A static site needs no change: every new check runs only with `"server": "preview"`.

## v3.13.1 — 2026-10-11

**Fixed**
- The axe scan no longer catches scroll-driven transitions halfway. `settle()` scrolled back to the top and checked for running animations at once, before a header's hide fade had started a frame later, so axe read its links mid-fade and failed `color-contrast` some of the time (Gallivant's home page, pauljosephdp/Gallivant#39). It now waits three frames and needs two quiet checks in a row. Bump the pin; no site change is needed.

## v3.13.0 — 2026-10-08

Ship Gate now works the way Anthropic's *AI-Native SDLC Playbook* describes. It follows web-baseline's layout and policy: `docs/intent/`, a `TALLY:` line in `REVIEW.md`, and no model in CI. The `verify` action and the caller templates are unchanged apart from the version pins. Sites take this release through web-baseline (`references/ship-gate.json`), which also brings v3.12.0's faster `verify`.

**Added**
- `pauljosephdp/Ship-Gate/ci-health`: weekly control bands over a workflow's duration and failure rate, computed by `scripts/ci-health.mjs` (unit tested).
  - The rules are Western Electric 1 and 2, a run within 20% of the timeout, and a failure-rate band. `timed_out` runs count as failures.
  - Tier 2 and 3 open one issue, written as an `intent.md`, for a cloud session to diagnose.
  - No model runs and no key is needed.
- In Ship Gate itself:
  - `docs/intent/` for each change's intent, spec and plan;
  - `.claude/` hooks: `guard-bash` (no pushes to main, including a bare `git push origin` on main; no force pushes, `--no-verify`, tags, releases, `--admin` merges, wrangler production writes, or creating or deleting Cloudflare resources), `protect-tests` (also catches shell edits) and `lint-shell`;
  - read-only `verifier` and `reviewer` subagents;
  - `REVIEW.md` and `CODEOWNERS`;
  - a weekly `ci-health.yml`;
  - session-run agent evals (`evals/`);
  - a `CLAUDE.md` with commands and their healthy output.

**Changed**
- `check-readme.sh` checks every `Ship-Gate/<path>@vX.Y.Z` pin.
- Self-test fails if any workflow or action calls Claude or reads `ANTHROPIC_API_KEY`.

## v3.12.0 — 2026-10-08

`verify` is faster, and it fails fast. The checks are the same ones. On the
portfolio's largest site, 38 pages, `verify` took 28–30 minutes and timed out
three times inside Lighthouse. Bump the pin; no site change is needed.

**Changed**
- **Playwright uses every core** of the runner (`workers: '100%'` on CI). On
  GitHub's 2-vCPU runners that is 2 workers instead of 1.
- **One page load per page on desktop.** `e2e/page.spec.ts` runs smoke, axe,
  consent, CSP and keyboard in a single test. That test then resizes the same
  page to each `reflowWidths` width for the reflow check. This replaces
  `smoke`, `consent`, `csp`, `keyboard` and `reflow.spec.ts`, which each loaded
  and settled the page again. 200% zoom stays a separate test, and mobile
  (Pixel 7) keeps its own smoke and axe pass. Checks are soft assertions, so
  every failing check and width is still listed. The narrow widths now resize
  a page loaded at 1440, so script that reads the width only at load sees 1440.
- **Lighthouse on a pull request with `"all"`** checks one URL per route:
  every top-level page, and the first page under each deeper parent.
  Scheduled and manual runs check every URL, and so does the monthly full
  sweep. Explicit lists are never sampled.
- **Fail fast.** The browser suite and Lighthouse run only when every earlier
  check passed, and Lighthouse runs only when the browser suite passed too.
  The summary says why they did not run. A broken PR now goes red in a few
  minutes instead of running into the 30-minute timeout and showing
  "cancelled".
- **Cloud-only wording.** The README, the caller `ci.yml` comment and
  `pull_request_template.md` now say to check in a cloud session, not
  locally. The README says the gate runs entirely on GitHub-hosted runners and
  in Workers Builds. `localhost` there is the runner serving the build to
  itself.

## v3.11.0 — 2026-10-03

Production-only delivery is the caller template's default: Cloudflare Workers
Builds builds `main` and nothing else, and `verify` runs the whole gate on the
pull request. Re-copy `templates/caller/.github/workflows/ci.yml` and
`pull_request_template.md`; a site that keeps building previews keeps working
by leaving `skip-fast: true` in its own `ci.yml`.

**Changed**
- `templates/caller/.github/workflows/ci.yml`: `skip-fast: false`, and the
  `checks: read` permission is gone (only `skip-fast` read check runs). With
  `skip-fast: true` and no "Workers Builds" check on the commit, `verify` waited
  90 s on every pull request, warned that preview builds look off, and ran the
  fast stage anyway; production-only sites no longer pay the wait or see the
  warning. Workers Builds also posts its check late when builds queue (8 to 14
  minutes seen on a busy account), so a short wait for it is unreliable.
- `pull_request_template.md`: the "Preview URL" section becomes "How it was
  checked", and the preview checklist lines say what is checked locally and after
  the deploy.
- README: "Where the gate runs" describes production-only delivery first; the
  ruleset step requires `verify` only (previews-on sites also require "Workers
  Builds: <worker>"); the Workers Builds step turns non-production branch builds
  off. The action, `skip-fast` and `scripts/fast-stage-source.sh` are unchanged,
  so sites on previews are unaffected.
- `self-test.sh`: asserts the caller template runs the whole gate and needs no
  `checks: read`.

## v3.10.0 — 2026-10-02

Ship Gate is public, so sites need no token to use it. Re-copy
`templates/caller/scripts/` and `templates/caller/.github/dependabot.yml`; nothing
else changes, and an old token keeps working until it is removed.

**Changed**
- `ship-gate-workers.sh` and `ship-gate-after-deploy.sh` clone the pinned tag from
  `https://github.com/pauljosephdp/Ship-Gate.git` without a token. A
  `SHIP_GATE_READ_TOKEN` build secret is still used when set. When the clone
  fails, the fast stage is skipped (a failure with `SHIP_GATE_REQUIRE_FAST=1`)
  and the after-deploy check fails, as before.
- The caller `dependabot.yml` drops the `ship-gate` git registry and its
  Dependabot secret: Dependabot reads public release tags directly.
- README steps 12 and 14 and "Where the gate runs" no longer ask for
  `SHIP_GATE_READ_TOKEN`.

## v3.9.2 — 2026-10-02

**Changed**
- `verify` restores Astro's optimised-image cache (`node_modules/.astro`) after `npm ci`, so a build re-encodes only new or changed images. On Cocoon this was 5 m 22 s of an 11.5-minute run; with the cache warm the image step takes about a second. No check is added, removed or weakened. The cache key covers the site's `src/` images and lockfile; a pull request also reads the cache the monthly full sweep saves on `main`. Sites get it from the Dependabot pin bump alone.
- `skip-fast` now checks that Workers Builds built the commit. `verify` waits up to 90 s for a "Workers Builds" check run on the PR head and skips the fast stage only when one exists. Otherwise it runs `astro check`, lint, unit tests and the scans itself and notes it in the summary. Cocoon had preview builds off, so with `skip-fast` those checks ran nowhere. The caller `ci.yml` adds `checks: read`; without it, `verify` warns and keeps the old behaviour.

## v3.9.1 — 2026-10-02

**Fixed**
- `ship-gate-after-deploy.sh`: the automatic rollback never ran on a depth-1 clone. With no parent commit, the changed-files check treated every commit as a Wrangler config change and fixed forward. It now deepens the clone by one commit, or asks the GitHub API with `AUTOMATION_TOKEN`, and only falls back to "no rollback" (with a warning) when it can do neither. A missing `remote.origin.url` no longer stops the script under `set -e`. Found by web-baseline's review of Cocoon, the first live site.

## v3.9.0 — 2026-10-02

Each Actions minute is spent once, a failed deploy can roll itself back, and a
green pull request can merge itself (README → Where the gate runs). No site fails
because of this release: the new inputs default to the old behaviour. To adopt,
re-copy `templates/caller/`, then follow steps 11, 12 and 15 (the ruleset also
requires the "Workers Builds" check and no longer requires an up-to-date branch;
Workers Builds sets `SHIP_GATE_REQUIRE_FAST=1`, and optionally
`SHIP_GATE_ROLLBACK=1` with an `AUTOMATION_TOKEN` build secret; auto-merge and
"Automatically delete head branches" are on).

**Added**
- `skip-fast` input: `verify` skips `astro check`, lint, unit tests and the
  post-build scans, which the Workers Builds fast stage already ran on the same
  commit. Contract, guards, the site's own checks, build, the browser suite and
  Lighthouse still run. The caller template turns it on.
- `lighthouse-runs` input (1–5): Lighthouse runs per URL. The caller template
  passes 1 on pull requests; performance only warns and the other categories
  are deterministic.
- `SHIP_GATE_REQUIRE_FAST=1` in `ship-gate-workers.sh`: a preview build that
  cannot run the fast stage (no `SHIP_GATE_READ_TOKEN`) fails instead of passing.
- `SHIP_GATE_ROLLBACK=1` in `ship-gate-after-deploy.sh`: a failed post-deploy
  check runs `wrangler rollback`, except for a commit that changed the Wrangler
  config or a migration, and still fails the build. With an `AUTOMATION_TOKEN`
  build secret it then sends a `deploy-failed` `repository_dispatch` so the site
  can open a revert pull request.

**Changed**
- Caller `ci.yml`: passes a pull request that changes only `docs/` or root
  Markdown without running the gate, in the same `verify` job.
- README steps 11 and 15: the ruleset requires the "Workers Builds" check and
  not an up-to-date branch; turn on "Automatically delete head branches".
- Caller `dependabot-auto-merge.yml`: no `@dependabot rebase` needed any more.

## v3.8.0 — 2026-09-27

The gate is split between Cloudflare Workers Builds and GitHub Actions, so both
free tiers carry a site's CI (README → Where the gate runs). No site fails
because of this release. To move work off Actions, re-copy the caller templates
and set the Workers Builds build command, deploy command and
`SHIP_GATE_READ_TOKEN` build secret.

**Added**
- `scripts/gate-fast.sh`: every check that needs no browser (contract, guards,
  `astro check`, lint, tests, the site's checks, every post-build scan), run
  outside Actions against a finished build. It prints the verify summary table.
- `templates/caller/scripts/ship-gate-workers.sh`: called at the end of the
  site's build, it runs the fast stage in every non-production Workers Builds
  build. It does nothing locally, in `verify` or on `main`. `SHIP_GATE_SKIP_CHECKS`
  leaves named site checks (ones that need git history) to `verify`.
- `scripts/post-deploy.sh` and `templates/caller/scripts/ship-gate-after-deploy.sh`:
  the post-deploy check, appended to the Workers Builds deploy command, so it
  runs straight after each deploy without an Actions runner.

**Changed**
- The post-deploy action runs `scripts/post-deploy.sh`: one implementation for
  both callers. Every live check now runs even after another fails.
- Caller `ci.yml`: `verify` skips draft pull requests entirely; the fast stage
  in Workers Builds covers them.
- Caller `post-deploy.yml` is a manual fallback (`workflow_dispatch`).
- Caller `full-sweep.yml` and `dependabot.yml` run monthly instead of weekly.

**Ship Gate's own CI**
- `fixture (scans)` also runs `gate-fast.sh` against the fixture site: the
  conforming build must pass, and a build with two `h1`s must fail its
  structure scan.

## v3.7.0 — 2026-09-26

Ship Gate bumps can merge themselves. No site fails because of this release.

**Added**
- `templates/caller/.github/workflows/dependabot-auto-merge.yml`: queues
  Dependabot's minor or patch Ship Gate bump to squash-merge once `verify`
  passes. A major Ship Gate release, a group that also carries another
  action's major, and npm updates still wait for a person.

**Copy into each site** (optional, from `templates/caller/`)
- `.github/workflows/dependabot-auto-merge.yml`, then turn on Settings →
  General → Allow auto-merge (README → Adopting it in a site repo, step 15).
- Raise the pin in `ci.yml`, `post-deploy.yml` and `full-sweep.yml` to v3.7.0.

## v3.6.0 — 2026-09-26

Three new warnings, and the reflow check now sees motion as shipped. No site
fails because of the warnings; see Changed for the reflow check.

**Added**
- `node-pin` warns on any pin that isn't an exact `major.minor.patch`. Only a
  bare `22` warned before, so a bare `24` passed silently.
- `turnstile-forms` warns when a page carries the Turnstile widget and the
  wrangler config's `secrets.required` lacks the `turnstileEnv` secret
  (`TURNSTILE_SECRET_KEY` by default). `posthog-hybrid` sites already had this
  warning; it now applies whatever the PostHog mode.
- A `tailwind.config.*` file beside Tailwind 4 or later warns, unless a
  stylesheet in `src` loads it with `@config`.

**Changed**
- The reflow check no longer emulates `prefers-reduced-motion`. It measures
  the page with its motion as shipped, after scrolling and letting animations
  finish. An element an animation leaves past the right edge now fails, as it
  scrolls sideways for visitors too.
- The caller pull request template's preview checklist drops "reduced motion".

**Copy into each site** (optional, from `templates/caller/`)
- `.github/pull_request_template.md`.

## v3.5.3 — 2026-09-26

The action's own steps move to the current GitHub Actions majors. No site fails
because of this release.

**Changed**
- `action.yml` pins `actions/setup-node@v7`, `actions/setup-python@v7`,
  `actions/cache@v6` and `actions/upload-artifact@v7` (from v4/v5). These run
  on Node 24, so the Node 20 deprecation warning is gone from site runs.
  GitHub-hosted runners need nothing; a self-hosted runner must be v2.327.1 or
  later.

## v3.5.2 — 2026-09-26

Post-deploy accepts a PostHog proxy that refuses `/static/` on purpose. No site
fails because of this release.

**Fixed**
- `check-posthog-live.mjs` failed any same-origin proxy that did not serve
  `recorder.js`. A site with session replay off can refuse `<apiHost>/static/`
  so replay, surveys and the toolbar can never load through its own origin;
  that plain-text 404 now warns. An HTML or empty 404 still fails.
- The remote config fetched through the proxy now fails when it comes back as
  HTML: the site answered, not PostHog.

## v3.5.1 — 2026-09-26

`tags-via-zaraz` and `faq-visible` no longer fail a site on text that is fine:
a tag host where nothing loads, or a FAQ question split by inline markup. No
site fails because of this release.

**Fixed**
- `direct-tags` failed on a Zaraz tool's hosts in the CSP. Clarity runs as a
  Zaraz Custom HTML tool and calls its own hosts from the browser, so the CSP
  must name `www.clarity.ms`; the guard read that as a direct load. `_headers`
  comment lines and `Content-Security-Policy` values are now skipped.
- `direct-tags` failed on a bare `www.clarity.ms` in prose, such as a cookie
  policy naming where Clarity sends data. The guard now matches Clarity's
  loader (`clarity.ms/tag`) only.
- `faq-visible` failed a FAQ question that was on the page when it contained
  inline markup: `CuSO<sub>4</sub>` read as "CuSO 4", so "CuSO4" in the JSON-LD
  never matched. The discovery scan now reads text as rendered, joining across
  inline elements (`span`, `sub`, `sup`, `a`, `em` and the rest).

## v3.5.0 — 2026-09-26

Google Analytics and PostHog can run on every page, with or without consent,
and store nothing until the visitor accepts. No site fails because of this
release. The new policy is opt-in.

**Added**
- The `analytics-always-on` policy. It needs `posthog-hybrid` (not
  `"cookieless": "off"`) and `tags-via-zaraz`. GA4 runs as a Zaraz tool with no
  consent purpose, in Google Consent Mode v2 with every signal denied by
  default. The consent test still fails a direct Google tag or a `_ga` cookie
  before consent.
- Post-deploy, with `analytics-always-on`: a warning when production's home
  page has no Zaraz loader (`/cdn-cgi/zaraz/`).
- `templates/caller/analytics/zaraz-setup.md`: the Zaraz dashboard checklist
  (GA4 tool, Consent Mode default, purposes, and a production check).
- `templates/caller/legal/analytics-disclosure.md`: cookie and privacy policy
  text for GA4 and PostHog before and after consent. Review it with counsel.

**Changed**
- `PostHogZarazConsent.astro` also sets Google Consent Mode: the analytics
  purpose's answer grants or denies `analytics_storage` through
  `zaraz.set('google_consent_update', …)`.

**Fixed**
- `PostHogZarazConsent.astro` said it needed no CSP inline allowance, but Astro
  inlines a script that small, so a CSP without `'unsafe-inline'` blocked it
  and no visitor was ever opted in. Sites using it add the `assetsInlineLimit`
  line from the README to `astro.config.mjs`.

## v3.4.1 — 2026-09-26

Dependabot can now raise the Ship Gate pin in site repos. No site fails
because of this release.

**Fixed**
- The caller `dependabot.yml` gives the `github-actions` updates a `git`
  registry for this private repo, authenticated by the Dependabot secret
  `SHIP_GATE_READ_TOKEN` (a fine-grained token with read-only Contents on
  `pauljosephdp/Ship-Gate`). Before, Dependabot's `github_actions` job in every
  site failed with "Repository not found", so the pin never moved on its own.
  Re-copy the template's `registries` block and add the secret (README →
  Adopting it in a site repo, step 14).

## v3.4.0 — 2026-09-26

Ship Gate costs sites far fewer Actions minutes and far less artifact storage.
No site fails because of this release. To get the savings, re-copy the caller
templates (`ci.yml`, `post-deploy.yml`, `dependabot.yml`, and the new
`full-sweep.yml`) and bump the pin.

**Added**
- A `stage` input on the verify action: `full` (default), `browser` (no
  Lighthouse) or `scans` (no browser, about two minutes). The caller `ci.yml`
  runs drafts at `scans` and re-runs the full gate when the PR is marked ready.
- A `sha` input on the post-deploy action: the commit production must serve.
  It defaults to the triggering commit.
- `templates/caller/.github/workflows/full-sweep.yml`: the gate against every
  page, weekly and on demand, so PR config can sample pages.

**Changed**
- Reports upload only when a check failed, and are kept 5 days instead of 14.
  Green runs upload nothing.
- Each run deletes its branch's older report artifacts, so a branch keeps at
  most its latest failed run's reports. The caller `ci.yml` and `full-sweep.yml`
  grant `actions: write` for this; without it the step logs a notice.
- The caller `post-deploy.yml` starts when Cloudflare Workers Builds reports a
  successful build of `main`, instead of polling from the push while the deploy
  runs. Sites deployed another way keep `on: push`.
- The caller `dependabot.yml` groups action updates into one PR and does not
  rebase open PRs when `main` moves.
- Site browser checks no longer reinstall Playwright's system packages when the
  test tools already did on the same runner.

**Ship Gate's own CI**
- The fixture jobs run only when a change touches what they exercise (the
  verify action, its scripts, browser tests, tools and fixtures), on pull
  requests and on pushes to `main`. Docs, `post-deploy/` and `templates/`
  changes cost about a minute.
- Fixture steps pass their stage through the new `stage` input.

## v3.3.0 — 2026-09-26

Lessons from getting `posthog-hybrid` running on Qualified Deals, moved into the
templates and checks. No site needs to change anything to stay green; bump the
pin. Sites on `posthog-hybrid` should re-copy the templates they use from
`templates/caller/posthog/`, and add `secrets.required` to their wrangler config.

**Added**
- Proxy in the Worker entry: `src/lib/server/posthog-proxy.ts` (a pure function,
  unit-tested in `test/posthog-proxy.test.mjs`) and `src/worker.ts`. It serves
  `/ph` by default: `/ph/static/*` and `/ph/array/*` go to
  `eu-assets.i.posthog.com`, the rest to `eu.i.posthog.com`. It drops the site's
  cookies and PostHog's `Set-Cookie`, and forwards `CF-Connecting-IP` as
  `X-Forwarded-For`. It needs no on-demand rendering and isn't redirected by
  `trailingSlash: 'always'`.
- `optional/src/components/PostHogZarazConsent.astro`: syncs Zaraz consent
  into PostHog's opt-in or opt-out. It does nothing until
  `zaraz.consent.APIReady`, so a returning visitor who said yes isn't opted out
  on first paint.
- `optional/src/lib/hubspot-conversion.ts`: a HubSpot embed submission
  (`hsFormCallback`/`onFormSubmitted`) goes to `zaraz.track` and
  `posthog.capture` with the form ID only.
- `posthog-hybrid` warns when the wrangler config's `secrets.required` lacks
  `POSTHOG_API_KEY` or, with `turnstile-forms`, the `turnstileEnv` secret. This
  becomes an error in v4.
- Post-deploy with a proxy path: `<siteUrl><apiHost>/static/recorder.js` must
  answer 200 with a JavaScript content type.
- README: where each key goes, the PostHog project settings (cookieless server
  hash mode 2), the unconfirmed consent-copy caveat on session replay, and
  one-use Turnstile tokens.

**Fixed**
- `PostHog.astro` and `PostHogSnippet.astro` register `environment` again
  after `opt_in_capturing()` and `opt_out_capturing()`. Opting in moved
  posthog-js to cookie storage and dropped the tag, so every event after
  consent went untagged and slipped past the "not production" filter.
- `analytics.ts`:
  - finds the visitor from the tracing headers, then ids sent in the form body
    (`browserIds(body)`), then the cookie's `distinct_id` and `$sesid[1]`
  - with no identity at all, uses a random id with
    `$process_person_profile: false`, not one shared `'server'` person
  - trims the key, logs each send (key prefix and length) and PostHog's own
    errors, and when the key is missing warns once with the binding names
    (never their values)

**Removed**
- `optional/src/pages/api/ingest/[...path].ts`, replaced by the Worker-entry
  proxy. A site that copied it keeps working; move to `/ph` when convenient.

## v3.2.1 — 2026-09-26

A fix for sites on `posthog-hybrid` with a same-origin proxy
(`posthog.apiHost` a path such as `"/ph"` or `"/api/ingest"`). Sites on EU
Cloud (`"https://eu.i.posthog.com"`) need nothing; bump the pin.

**Fixed**
- The browser tests abort PostHog requests to the proxy path, as they already
  did for PostHog's own hosts. Before, the static server answered them with an
  HTML page, the browser refused to run it as a script, and every page failed
  "no JS errors" on the SDK's lazily loaded extensions
  (`/ph/static/…/web-vitals-with-attribution.js`, `/ph/array/…/config.js`).
  Found on Qualified Deals. PostHog's requests are still recorded before the
  abort, so "PostHog on every page" keeps proving the attempt.

## v3.2.0 — 2026-09-25

A new opt-in stack policy, `posthog-hybrid`: PostHog in the browser on every
page and on the server, every feature on. No site needs to change anything;
bump the pin.

**Added**
- `posthog-hybrid` policy. Guards: `posthog-node` is a dependency and stays in
  server paths; a component in `src` calls `posthog.init(` and registers
  `environment: __DEPLOY_ENV__`; with `"embed": "npm"`, `posthog-js` is a
  dependency; only `PUBLIC_POSTHOG_KEY` is public (no `PUBLIC_POSTHOG_*PERSONAL*`
  or `*SECRET*`); EU host; no hard-coded `phc_`/`phx_` key (never exempt).
- `posthog` config: `embed` (`"snippet"` or `"npm"`), `cookieless`
  (`"on_reject"`, `"always"` or `"off"`) and `apiHost` (EU Cloud or a
  same-origin proxy path). `"off"` together with `consent-before-tracking` is
  refused. `posthog-hybrid` and `posthog-server-only` can't be combined.
- The build gets Ship Gate's CI-only PostHog key in `PUBLIC_POSTHOG_KEY`, so no
  real key is needed in GitHub.
- PostHog scan (`scripts/check-posthog.mjs`, "PostHog on every page"): the key
  on every indexable page, inline or in a script the page loads; no other key
  and no personal key in client output; every CSP allows PostHog's hosts,
  `blob:` workers and, for the snippet, `'unsafe-inline'`.
- Browser checks: every page reaches PostHog and defines `window.posthog`; with
  the npm embed, the SDK is loaded, capturing before consent, in the configured
  cookieless mode. Under `consent-before-tracking`, cookieless PostHog may load
  before consent but stores nothing, and (npm, `on_reject`) starts storing once
  the visitor opts in.
- Post-deploy (`scripts/check-posthog-live.mjs`): production's home page starts
  PostHog with a key PostHog knows, never the CI key or a personal key.
- `templates/caller/posthog/`: the options file, the npm and snippet
  components, the `posthog-node` wrapper (events, error tracking, feature flags,
  joined to the browser session), `env.d.ts`, the CSP sources, and an optional
  `/api/ingest` reverse proxy.
- Fixture variants `posthog-hybrid` (must pass), `posthog-hybrid-missing` and
  `posthog-hybrid-csp` (must fail the PostHog scan), built from the templates.
- New exemptible guards `posthog-missing`, `posthog-server` and `posthog-csp`;
  `posthog-public-var`, `posthog-us-host` and `posthog-env-tag` now belong to
  both PostHog policies.

## v3.1.0 — 2026-09-25

A third AI-training policy, and two false positives fixed. No site needs to
change anything; bump the pin.

**Added**
- `discovery.aiTraining: "reserve"`: training crawlers may fetch, and training
  is reserved by signal instead. `ai-training` fails unless every training
  token (GPTBot, ClaudeBot, Google-Extended, Applebot-Extended, CCBot,
  meta-externalagent, Bytespider) that can fetch `/` is governed by a group
  whose `Content-Signal` says `ai-train=no`: its own named group, or `*` when it
  has none. A governing group with no `ai-train` signal fails, and any
  `ai-train=yes` fails. A token disallowed from `/` passes (stricter is
  allowed). Applies in the build discovery scan and the post-deploy robots.txt
  check. For sites such as Cocoon and Playway that let training crawlers fetch
  with `Content-Signal: search=yes, ai-input=yes, ai-train=no` on every group,
  backed by their terms.

**Fixed**
- The contract check no longer flags a production write named only in a
  comment. Node files a script starts lose their `/* … */` and `//` comments
  (never a URL's `//` or anything in a string), and shell files their
  whole-line and trailing ` #` comments, before matching. Found on Cocoon, whose
  `scripts/install-markdown-negotiation.mjs` mentions `wrangler deploy` in a
  JSDoc line. `execSync('wrangler deploy')` and IndexNow calls in code are still
  caught.
- `posthog-server-only` no longer flags a privacy policy that names PostHog.
  Markdown content under `src/content` (`*.md`, `*.mdx`) may say
  `posthog.com/privacy`; `posthog-node`, `POSTHOG_`, `new PostHog(`,
  `posthog.init` and ingestion hosts (`i.posthog.com`, `eu.i.posthog.com`,
  `us-assets.i.posthog.com`) still fail there. `self-test` now proves the
  disclosure also passes the client-bundle and production-HTML checks, and that
  an ingestion host or `posthog-js` still fails them. Found on Cocoon's
  `src/content/pages/privacy-policy.mdx`.

## v3.0.3 — 2026-09-25

Ship Gate's own CI spends fewer Actions minutes again. No site needs to change
anything; a site calling the action installs and checks exactly as before.

**Ship Gate's own CI**
- Within a fixture job only the first variant installs. Later variants reuse
  the fixture's and the test tools' `node_modules` and skip the npm and
  Playwright cache restores. This is honoured only when the action runs from
  this repo's own checkout.
- The `release` job starts a runner only when `CHANGELOG.md` names a version
  that has no GitHub release yet.
- Dependabot groups each ecosystem's updates into one PR and no longer rebases
  open PRs whenever `main` moves.
- Pull requests are opened as drafts and marked ready once, so the fixture jobs
  run once per finished change.

## v3.0.2 — 2026-09-25

The post-deploy check could fail on a healthy deploy and pass on a bad one. No
site needs to change anything; bump the pin.

**Fixed**
- **Wait for production to serve this commit** never succeeded once production
  did serve it. It piped `curl` into `grep -q` under the runner's `pipefail`:
  `grep` exits on the first match, `curl` then fails writing the rest of the
  page (exit 23), and the pipeline reads the match as a miss. Every post-deploy
  run on a site with a large home page timed out and skipped every later step.
  Found on Qualified Deals, whose home page is about 80 KB.
- **Production HTML is PostHog-free** had the same pipeline the other way round:
  a match could read as a pass. It now also fails when the page can't be
  fetched, rather than reporting it PostHog-free.
- Both steps now fetch the page into a variable and search that. `self-test`
  fails if either action pipes `curl` into `grep -q` again.
- The caller template's `post-deploy.yml` comment no longer names a `wrangler`
  write command, which the `workers-builds-only` guard flagged in every site
  that copied it.

## v3.0.1 — 2026-09-25

Ship Gate's own CI costs about a quarter of the Actions minutes it did. No site
needs to change anything; sites run every check exactly as before.

**Fixed**
- The Playwright system packages install once per runner. A second gate run in
  the same job skips the apt step.

**Ship Gate's own CI**
- Each fixture variant stops at the stage that owns its fault: scan faults never
  start a browser, browser faults skip Lighthouse, and only the conforming run
  does everything. The stage is honoured only when the action runs from this
  repo's own checkout.
- Two fixture jobs, `fixture (browser)` and `fixture (scans)`, instead of four.
- A push to `main` skips the fixture jobs when its pull request already passed
  them on the exact same tree; the release still waits for `self-test`.

## v3.0.0 — 2026-09-25

AI training is off by default; every other crawler and use stays on. This is a
major release: a site whose `robots.txt` doesn't block the training crawlers
fails until it does, or until it opts in to training.

**To stay green**, add to `public/robots.txt`:

```
User-agent: GPTBot
User-agent: ClaudeBot
User-agent: Google-Extended
User-agent: Applebot-Extended
User-agent: CCBot
User-agent: meta-externalagent
User-agent: Bytespider
Disallow: /
```

and, in the `User-agent: *` group, `Content-Signal: search=yes, ai-input=yes,
ai-train=no`. Or, to allow training, set `"discovery": { "aiTraining": "allow" }`.

**Can fail**
- `ai-training` (error, build and post-deploy): with the default
  `aiTraining: "block"`, every training token must be disallowed at `/` and a
  `Content-Signal` must not say `ai-train=yes`. With `"allow"`, none may be
  blocked and the signal must not say `ai-train=no`. Replaces the old
  "AI training crawlers blocked" note.
- `ai-uses-allowed` (error, build and post-deploy): a `Content-Signal` with
  `search=no` or `ai-input=no`.

**Warn**
- `content-signals` also warns when a signal leaves out `search`, `ai-input`
  or `ai-train`.

**Config**: new `discovery.aiTraining` (`"block"` default, or `"allow"`), in
the caller template too. Post-deploy receives it as `SHIP_GATE_AI_TRAINING`.

**Self-test**: new cases for both modes, each training token, the signal and
production robots.txt. New fixture variant `allows-training` must fail the
discovery scan.

## v2.3.1 — 2026-09-25

Faster, cheaper runs. No site needs to change anything.

**Fixed**
- The Playwright browser download is cached per Playwright version, and Python
  packages for site checks (`python.packages`) are cached too, so repeat runs
  skip both downloads.

**Ship Gate's own CI**
- The 15 fixture variants run five to a job (`fixture (1)`–`fixture (3)`)
  instead of one job each, and only after `self-test` passes.
- Pull requests skip the fixture jobs while in draft and when they change only
  Markdown outside `test/`. Pushes to `main` always run everything.

## v2.3.0 — 2026-09-25

Fixes from a review of the gate. Two rules now catch what they always claimed
to; the rest stop failing sites that are fine, or stop races.

**Can fail**
- The production-write contract now covers every script CI runs: `test`, the
  install scripts `npm ci` runs (`preinstall`, `install`, `postinstall`,
  `prepare`), and the `pre`/`post` scripts around each one. It follows `pnpm`,
  `yarn`, `run-s`, `run-p` and `npm-run-all` (globs included), and reads shell
  files a script starts. A `"postbuild": "node scripts/ping-indexnow.mjs"` now
  fails; move it to `post-deploy.yml`.
- The committed-secrets guard reads the whole repository, not only the site
  directory, so a `.env` or `.dev.vars` beside a `site/` folder now fails.

**Fixed**
- `site-entity` and `structured-data` accept every schema.org Organization and
  LocalBusiness subtype (Hotel, Resort, Dentist, Attorney, Plumber…).
- The consent check matches trackers by hostname: a site's own
  `/hubspot-partner-badge.svg` and HubSpot form embeds (`hsforms.net`) pass.
- Post-deploy: a network error reaching the Chrome UX Report API warns instead
  of failing the job.
- The summary table lists the Node pin and Ship Gate test-tool install steps,
  so a failure there no longer reads "Ship Gate passed".
- Ship Gate's own releases: two merges to `main` close together no longer
  cancel the first one's release.

**Copy into each site** (optional, from `templates/caller/`)
- `post-deploy.yml`: a `concurrency` block, so a newer merge cancels an older
  check instead of letting it fail on a healthy deploy.
- `gitignore-additions.txt`: `.lighthouseci/`.

## v2.2.0 — 2026-09-25

Agent-readiness checks: the gaps an isitagentready.com scan reported, as
discovery rules. New rules warn by default. A site whose `robots.txt` follows
RFC 9309 stays green; the ones that can fail are listed first.

**Can fail**
- `robots-txt` now fails a `robots.txt` with no `User-agent` group (it holds no
  rules). After deploy, it also fails when production serves `robots.txt` with
  a status other than 200 or 404, or not as `text/plain`.
- `content-signals-format` (error): a `Content-Signal` entry that isn't
  `search`, `ai-input` or `ai-train` set to `yes` or `no`, or one before any
  `User-agent` line.
- `sitemap-live` (error, post-deploy): every on-site sitemap named in
  production `robots.txt` answers 200 with XML that parses.

**Warn**
- `ai-crawler-rules`: no `User-agent` group names an AI crawler. Retired
  Anthropic tokens (`Claude-Web`, `anthropic-ai`) are noted.
- `content-signals`: no `Content-Signal` line.
- `sitemap-xml`: `/sitemap.xml` is neither built nor redirected.
- `link-headers`: the home page has no RFC 8288 `Link` header with rel
  `api-catalog`, `service-desc`, `service-doc` or `describedby`; checked in
  `_headers` on the PR and on the real response after deploy.
- `markdown-negotiation` (post-deploy): `Accept: text/markdown` on `/` gets
  `text/markdown`, and browsers still get HTML.

**Post-deploy**
- `check-robots-live.mjs` is now `check-live.mjs` (it keeps
  `discovery.searchCrawlers`). It honours
  `discoveryOverrides`, so a site can lower or raise the live rules like the
  build ones. Its robots crawler checks report as `robots-blocks-page` and
  `ai-search-crawlers`.

**Not added**: DNS-AID. It is an individual Internet-Draft and applies only to
sites with agent endpoints.

**Self-test**: 248 cases (was 222), including a stand-in production server for
the live checks. New fixture variant `robots-no-agents` must fail the discovery
scan.

## v2.1.0 — 2026-09-25

Closes gaps found by checking Ship Gate against a 2026 global SEO and GEO
checklist. The new rules either warn or are opt-in, with one exception:
`rtl-direction` fails, and only a page in a right-to-left language without
`dir="rtl"` can trigger it. That page is already broken for its readers.

**Discovery scan: four new rules**
- `redirect-permanence` (SEO, warn): a `_redirects` rule answering 302 or 307,
  including a rule with no status (Cloudflare's default is 302).
- `rtl-direction` (SEO, error): a page whose `lang` is a right-to-left language
  has no `dir="rtl"`.
- `hreflang-pairs` (SEO, warn): an `hreflang` alternate names a page that is
  missing from the build or doesn't link back.
- `markdown-mirrors` (GEO, warn): a Markdown or text file linked from
  `llms.txt` has no `X-Robots-Tag: noindex` or canonical `Link` header. A
  `robots.txt` Disallow does not keep a URL out of the index.
- New `discovery.searchCrawlers` setting: extra crawler tokens (`Baiduspider`,
  `Yeti`, `YandexBot`) that `robots-blocks-page` and the post-deploy
  robots.txt check must admit.

**Browser checks**
- Keyboard: Tab reaches every control, focus is never trapped, and every
  focused control is on screen and visibly changes (WCAG 2.1.2, 2.4.7,
  2.4.11). It warns by default; `"keyboard": "error"` makes it fail.
- Consent (`consent-before-tracking` policy): no non-essential cookie and no
  tracker before the visitor chooses. `consentEssentialCookies` lists the
  strictly necessary ones.

**New stack policies (off by default)**
- `market-cn`: fails when the build loads from hosts blocked in mainland China
  (Google, YouTube, Facebook, Instagram, X, Vimeo, Gravatar). Exemptible guard:
  `blocked-in-cn`.
- `rtl-logical-css`: warns on physical left/right CSS that won't mirror under
  `dir="rtl"`.
- `consent-before-tracking`: see Browser checks. Exemptible guard: `consent`.
- New "Market scan" row in the summary.

**Post-deploy**
- Fails when `/`, `/robots.txt` or a smoke path answers 403 or 429 to a plain
  request (a WAF refusing ordinary traffic refuses crawlers too).
- Warns when a page has neither `ETag` nor `Last-Modified`.
- Optional `crux-api-key` input: field Core Web Vitals (p75 LCP, INP, CLS on
  phones) from the Chrome UX Report, warn-only.

**Docs**
- README "Out of scope" section: content-quality heuristics, WAF
  configuration, legal compliance, accessibility overlays and IndexNow
  submission, each with the reason it isn't gated.
- The fixture site gains an Arabic page with hreflang pairs, a Markdown mirror
  and the new policies. The new break variants are `rtl-no-dir`, `google-font`,
  `no-focus-ring` and `tracker-cookie`.

## v2.0.0 — 2026-09-24

Ship Gate is now a generic gate for any Astro site. Vendor choices became
opt-in policies, and a new discovery scan checks SEO, AEO, GEO and AIO
readiness. This is a major release: a site must add `policies` to keep its
vendor guards, and the discovery scan fails sites that aren't yet
discoverable.

**Stack policies (breaking)**
- New `policies` config. `posthog-server-only`, `tags-via-zaraz`,
  `turnstile-forms` and `workers-builds-only` are off by default; each turns on
  its guards, scans and browser checks.
- `tags-via-zaraz` allows HubSpot form embeds (`js-*.hsforms.net`): they are
  the portfolio's form standard until HubSpot's forms API is available. HubSpot
  tracking (`hs-scripts`, `hs-analytics`) stays blocked.
- To keep the v1.1 behaviour, a site sets `"policies": ["posthog-server-only",
  "tags-via-zaraz", "turnstile-forms", "workers-builds-only"]`.
- Every site still gets the core guards: no committed env files, no workflow
  pushing to `main`, a pinned Node at or above Astro 7's floor, and no public
  Lighthouse reports.
- The client-bundle PostHog scan, the browser PostHog check, the Turnstile
  widget check, Turnstile test keys and the post-deploy PostHog check run only
  under their policy.
- An exemption for a guard whose policy is off is rejected as a no-op.
- No brand names left in the code, templates or README. The PR template is
  generic.

**Discovery scan: SEO, AEO, GEO, AIO (new, may fail)**
- `check-discovery.mjs` reads the built site and checks 23 rules:
  - robots.txt, sitemap, sitemap coverage and `lastmod`
  - canonical, `lang`, viewport and internal links
  - JSON-LD validity and key properties, the site entity and its `sameAs`
  - FAQ markup against visible text, and breadcrumbs
  - AI search and user-fetch crawler access, Open Graph, article dates and
    server-rendered text
  - `llms.txt`, and snippet and image-preview controls
- Blocking AI *training* tokens never fails. It is reported.
- `discoveryOverrides` raises a rule freely and lowers one only with a reason
  and a restore date. `discovery.sitemap` and `discovery.ignoreLinks` are new
  settings.
- A readiness table goes to the job summary and `reports/discovery.md`.
- Canonical checking moved here from the structure scan. Every indexable page
  now needs exactly one canonical.

**Post-deploy**
- New: the `robots.txt` production actually serves must not block Googlebot,
  Bingbot or an AI search crawler from a smoke path.

**Releases are automatic**: after every check passes on `main`, a `release` job
publishes the newest `CHANGELOG.md` version as a tag and GitHub release, once.

**Self-test**: 192 cases (was 115). The fixture site is discovery-ready, and
the new fixture variants `blocks-ai-search` and `bad-jsonld` must fail the
discovery scan.

## v1.1.0 — 2026-09-24

The first published release. v1.0.0 was committed but never tagged or adopted:
an audit of every portfolio repo found it would have failed every site on its
contract check before running a test. This release sets the standard from what
the sites already enforce. See `docs/portfolio-ci-audit-2026-09-24.md`.

**Works with the sites as they are**
- `working-directory` input on both actions, for sites in a subfolder (Playway).
- Node pinned in `.nvmrc` or `.node-version`.
- `lint` is optional; it runs when the site has the script.
- Ship Gate installs and pins its own Playwright 1.63.0, axe 4.13.0 and
  Lighthouse CI 0.15.1, outside the site so `astro check` never sees them.
  Sites no longer need `@playwright/test`, `@axe-core/playwright` or `@lhci/cli`.
- A built-in static server (`"server": "static"`, the default) replaces the
  dependence on `astro preview`, and finds `dist/client` from the Cloudflare
  adapter. It behaves like Workers static assets: `_redirects`, `_headers`,
  `.assetsignore` and trailing-slash redirects all apply. No `wrangler`.
- Every check runs even after another fails; a summary table names each result.
- Unit tests run when the site has a `test` script.
- `checks.preBuild`, `checks.postBuild` and `checks.browser` run a site's own
  npm scripts; all run, then all failures are reported. Optional `python` for
  Python checks.

**Lighthouse standard**
- Fail: accessibility 1.0, best practices ≥ 0.90 (was warn), CLS ≤ 0.05, and
  six SEO audits individually. `canonical` is checked by the structure scan
  instead, because every canonical fails on localhost.
- Warn: performance ≥ 0.90 (was fail), LCP ≤ 4000 ms, TBT ≤ 300 ms.
- The SEO category score is no longer asserted; Lighthouse fails it on correct
  robots.txt and noindex pages.
- `"lighthouseUrls": "all"` gates every emitted page. Third-party code is
  blocked during measurement.
- Overrides may raise any standard freely; loosening still needs a reason and
  an expiry date. v1's `category` form is still accepted; a v1 SEO override is
  now a warning and a no-op.
- `"all"` skips 404, noindex pages, meta-refresh stubs and verification files.

**Browser checks**
- axe runs WCAG 2.2 AA on the settled page (after scroll and fade-ins).
- Reflow at 320, 360 and 390px and at 200% zoom, naming the offending elements.
- CSP measured in the browser: zero violations on every page that sends one.
- Edge files: `_redirects` statuses, Locations and destinations; security
  headers; immutable `/_astro/`; the 404 page; `.assetsignore`.
- `e2ePages` (`"all"` or a list) chooses the pages. Fixed: the title check
  passed on every page, whatever its title.

**Build-output scans**
- Structure: one `h1`, heading order, `noopener`, title and description present,
  unique and within bands, canonical on `siteUrl`, no `{{tokens}}`, valid
  `_headers`/`_redirects`, `llms.txt` links resolve.
- Placeholder copy on indexable pages.

**New guards**
- Node at or above 22.12.0, Astro 7's floor.
- No workflow pushes to `main`. No exemption.
- No Cloudflare API token or `wrangler` write command in a workflow.
- No public Lighthouse report storage.
- Microsoft Clarity, HubSpot tracking and inline GTM container ids must go
  through Zaraz. HubSpot form embeds stay allowed: they are the portfolio's form
  standard until HubSpot's forms API is available.
- `guardExemptions`: any guard except a hard-coded key, a committed env file or
  a push to `main` can be exempted with a reason and a restore date. It warns
  on every run and fails again after the date.
- Warning when Dependabot and Renovate are both configured.
- The contract check refuses any `build`, `check`, `lint` script or site check
  that writes to production, following `npm run` chains and the Node files a
  script starts. `git push` and IndexNow submissions count.

**Self-test**: 115 cases (was 24), covering every rule, scan, the generated
Lighthouse config, and the static server's routing, headers, redirects and path
containment. New `fixture` jobs run the whole action against a tiny Astro site
and six broken copies of it.

## v1.0.0 — 2026-09-24 (not released)

Initial commit of the central gate, replacing the per-repo `ship-gate-kit/`
copies. Superseded by v1.1.0 before any site adopted it.
