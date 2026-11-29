# Ship Gate

One merge gate for any Astro site: accessibility, performance, security
headers, and whether search engines, answer engines and AI assistants can
find, read and cite the site (SEO, AEO, GEO and AIO readiness).

Site repos do not copy these files. They call this repo, pinned to a version.
A rule or threshold changes here once, and reaches each site through that
site's own reviewed Dependabot PR.

The core gate makes no vendor choices for a site. Opinions about which vendors
a site uses (analytics, tag management, bot protection, deploy pipeline) are
**stack policies**, off by default; a site or a portfolio opts in by name.

## What lives where

**Here, identical for every site:** stack guards, the contract check, the
structure, placeholder and discovery scans, the opt-in stack policies, the Playwright
suite (axe, reflow, CSP, redirects and headers, the no-JS and parity checks), Lighthouse standards, the
static server, the test tooling and its versions (`tools/package-lock.json`),
the post-deploy check, and **the rule file**, `standards/standards.json`.

**One rule file, one owner per check (v4).** `standards/standards.json` holds
the crawler tokens and groups, the AI-training opt-out, the JSON-LD required
properties, the llms.txt reading, the China host list, the tracker vendors and
the thresholds of the checks below. Every script reads its lists from it
(`scripts/standards.mjs`); none keeps a copy. The website-audit skill
(`pauljosephdp/Skills`, the live-site auditor) carries a generated copy of the
same file, so a rule changes once, here, and a change to it is a Ship Gate
release. The split is: anything provable from the build, or the build served
on `localhost`, is Ship Gate's; anything that needs production, the edge, field
data or Search Console is website-audit's. No check runs in both. website-audit
reads Ship Gate's results (`reports/results.json`, below) instead of re-testing
what the build proves.

**In each site repo, small and site-specific:**

| File | Purpose |
|---|---|
| `.github/workflows/ci.yml` | Calls `pauljosephdp/Ship-Gate@vX.Y.Z` in a job named `verify` with `skip-fast: false` (the whole gate runs on the pull request) and one Lighthouse run; skips drafts, and passes docs-only PRs without running the gate |
| `scripts/ship-gate-workers.sh` | Called at the end of the Workers Builds build command: the fast stage on every non-production push (a no-op on `main`; unused when Workers Builds builds only `main`) |
| `scripts/ship-gate-after-deploy.sh` | Appended to the Workers Builds deploy command: the post-deploy check after every production deploy; with `SHIP_GATE_ROLLBACK=1` a failed check rolls production back and asks the repo for a revert PR |
| `.github/workflows/post-deploy.yml` | Manual fallback: `pauljosephdp/Ship-Gate/post-deploy@vX.Y.Z` on demand |
| `.github/workflows/full-sweep.yml` | Monthly: the gate against every page (`"all"`), which pull requests only sample; its generated config goes to `$RUNNER_TEMP`, never into the checkout (a stray file fails web-baseline's `conform:check`). Uploads `reports/results.json` as the `ship-gate-results` artifact on every run, green or red, for 35 days (Results for website-audit) |
| `ship-gate.config.json` | Site URL, pages, policies, the site's own checks, stricter or temporarily looser thresholds |
| `.github/dependabot.yml` | Bumps npm packages and the pinned Ship Gate version, grouped, without rebasing open PRs; Ship Gate is public, so no token or registry (step 14) |
| `.github/workflows/dependabot-auto-merge.yml` | Queues Dependabot's minor or patch Ship Gate bump, and its npm patch PRs, to squash-merge once `verify` passes; majors and npm minors wait for a person (step 15) |
| `.github/pull_request_template.md` | The review checklist |

Templates for all of them are in `templates/caller/`. Sites on the `posthog-hybrid`
policy also copy `templates/caller/posthog/` (see PostHog in the browser and on the server).
Sites on `analytics-always-on` also follow `templates/caller/analytics/` and
`templates/caller/legal/` (see Analytics on every page).

## The gate

`verify` runs, in order:

1. Contract and config check, then stack guards
2. `npm ci`, `astro check`, lint (if the site has `lint`), unit tests (if it has `test`)
3. Site checks before the build, then the build
4. On the built output: structure scan, discovery scan (SEO, AEO, GEO, AIO),
   placeholder scan, the client-bundle PostHog scan (`posthog-server-only`
   policy) or the PostHog scan (`posthog-hybrid` policy), the market scan (`market-cn` and `rtl-logical-css` policies), site
   checks after the build
5. Against the served build: site browser checks, then the Playwright suite
   (smoke + axe on desktop 1440 and Pixel 7, keyboard, reflow, history, CSP, consent,
   edge files, the no-JS ratio, lazy images in the first viewport, desktop and
   mobile parity, and `first-party-only`)
6. Lighthouse CI (mobile)
7. Always, even after a failure: `reports/results.json`, every check's result in
   one machine-readable file (Results for website-audit)

Everything runs in the cloud: the action on GitHub-hosted runners, the fast stage
and deploys in Cloudflare Workers Builds. Steps 5 and 6 start a static server
for the build inside the runner (`http://localhost:4321`, the runner talking to
itself) and point Chromium at it; nothing runs on anyone's computer. "Desktop"
and "mobile" are browser viewports (1440×900 and an emulated Pixel 7), not machines.

The Playwright suite uses every core of the runner (two workers on GitHub's
2-vCPU runners). Each page is loaded once on desktop for one test that runs
smoke, axe, consent, CSP and keyboard, then resizes to each `reflowWidths`
width for the reflow check and ends with the history check; 200% zoom gets its own test, since it needs a
2× device scale. Every check is a soft assertion, so the test lists every
failing check and width for the page.

**Fail fast.** Steps 1–4 always all run, so a PR shows every failure among
them at once. The browser suite and Lighthouse, the slow part, run only when
steps 1–4 are green, and Lighthouse only when the browser suite is green too;
the summary says why they show "not run". A broken PR goes red in a few
minutes instead of running into the job timeout.

The action's steps use Node 24 actions (`setup-node@v7`, `setup-python@v7`,
`cache@v6`, `upload-artifact@v7`). GitHub-hosted runners, which the caller
templates use, need nothing; a self-hosted runner must be v2.327.1 or later.

Every check up to the browser suite runs even after another fails, so a PR
shows all those failures at once; checks that need the build skip when the
build fails, and the browser suite and Lighthouse skip when an earlier check
failed (fail fast, above). A summary table at
the end names each check's result, and the job fails if any check failed.
When a check fails, the reports (Playwright traces, Lighthouse HTML, the
discovery table) upload as a build artifact for 5 days, never to public
storage. A green run uploads nothing: its summary table is the record, and
storing reports for every green run filled the account's artifact quota. Each
run also deletes its branch's older reports, so a branch keeps at most its
latest failed run's and a green run leaves none. Other branches' reports stay,
since someone may be reading one. Deleting needs `actions: write`, which the
caller `ci.yml` and `full-sweep.yml` grant; without it (a fork's PR, an older
caller) the step logs a notice and the reports simply expire.

**Stages.** The `stage` input decides how far the gate runs: `full` (the
default) runs everything above; `browser` stops before Lighthouse; `scans`
stops after step 4, with no browser, in about two minutes. Skipped checks read
"➖ not run" and the summary says which stage ran.

### Where the gate runs: Cloudflare vs GitHub

**Production-only delivery (v3.11.0, the caller template's default).** Workers
Builds builds `main` and nothing else: non-production branch builds are off, so a
pull request has no preview build and no "Workers Builds" check. `verify` then runs
the **whole gate** on the pull request (`skip-fast: false`): contract, guards,
`astro check`, lint, tests, the site's checks, the build, the post-build scans, the
browser suite and Lighthouse. The `main` ruleset requires only `verify`; auto-merge
lands the PR when it is green, Workers Builds builds and deploys production, and the
post-deploy check (with `SHIP_GATE_ROLLBACK=1`, the rollback) is the safety net. The
table below describes the other layout, previews on, which `skip-fast: true` and the
"Workers Builds" required check still support. A site on production-only delivery that
leaves `skip-fast: true` waits 90 s on every PR for a check that never comes, warns,
and runs the fast stage anyway, so set it to `false`.

Both free tiers are small (GitHub Actions: 2,000 minutes a month on private
repos; Cloudflare Workers Builds: 3,000 build minutes, one build at a time,
20 minutes per build), so the gate is split by what each does best:

| Work | Runs in | When |
|---|---|---|
| Fast stage: contract, guards, `astro check`, lint and tests, the site's checks, every post-build scan (`scripts/gate-fast.sh`) | **Cloudflare Workers Builds**, inside the preview build it already runs | every push to a non-production branch, drafts included |
| Browser suite (smoke, axe, keyboard, reflow, CSP, consent, edge) and Lighthouse (the verify action; with `skip-fast` the fast stage's generic checks are left to Workers Builds) | **GitHub Actions** | once a pull request is ready for review, and on each push to it after that |
| Post-deploy check (`scripts/post-deploy.sh`), the optional rollback, and the site's own after-deploy steps | **Cloudflare Workers Builds**, in the deploy command | every production deploy |
| Full sweep of every page | **GitHub Actions** | monthly, and on demand |

The fast stage takes about 15 seconds on top of a site's build and needs no
browser, so it fits Workers Builds' single build slot without holding up
production deploys. The browser suite stays on Actions: the Workers Builds
image has no documented way to install Chromium's system packages.

A draft runs no Actions job at all; the "Workers Builds: <worker>" check shows
the fast stage's result. So: open a PR as a draft, iterate on it, run the
browser suite in a Claude Code cloud session (it has Chromium) before you mark
it ready, and mark it ready once. Each push after that costs a full `verify`,
roughly ten Actions minutes.

With three sites of about 40 PRs and 40 merges a month each, the split comes to
about 1,100 Workers Builds minutes and 1,500 Actions minutes. The biggest
variable is pushes to a PR after it is ready.

**Spending each minute once (v3.9.0).** The fast stage already ran in the
preview build for the same commit, so `verify` need not repeat it:

- `skip-fast: true` (opt-in since v3.11.0, for sites that build previews) skips `astro check`, lint,
  unit tests and the post-build scans in `verify`. Contract, guards, the site's
  own checks, build, the browser suite and Lighthouse still run. It is only
  sound while the `main` ruleset also requires the **"Workers Builds: <worker>"**
  check and Workers Builds sets the build variable **`SHIP_GATE_REQUIRE_FAST=1`**:
  that variable fails the preview build when Ship Gate cannot be fetched,
  so a green Workers Builds check always means the fast stage ran. Without both,
  set `skip-fast: false`. As a backstop (v3.9.2), `verify` looks for a
  "Workers Builds" check run on the commit, waiting up to 90 s, and skips the
  fast stage only when it finds one. With none (preview builds off, as Cocoon
  found), it runs the fast stage itself and says so in the summary. It needs
  `checks: read` in the caller workflow; without it, it warns and trusts the
  ruleset.
- `lighthouse-runs: 1` on pull requests. Performance only warns (runner noise),
  and accessibility, SEO and best practices are deterministic, so one run per URL
  gives the same verdict as three. The full sweep (`"all"`) runs once per URL too.
- A pull request that changes only `docs/` or root Markdown passes `verify`
  without running the gate. The check stays one job named `verify`; a second
  workflow with the same check name would make the required check ambiguous.
- Optimised images are cached (v3.9.2). Astro re-encodes every image on a cold
  build (on Cocoon, 365 AVIFs took 5 m 22 s of an 11.5-minute `verify`). The
  action restores `node_modules/.astro` after `npm ci`, keyed on the site's
  `src/` images and lockfile, so a build encodes only new or changed images. A
  pull request also reads the cache the monthly full sweep saves on `main`. No
  check changes: Astro keys each cached image by its source and transform. Turn
  on **Settings → Build → Build cache** in Workers Builds too: it caches the
  same directory for preview and production builds, which shortens plan→deploy.
- `[skip ci]` in a commit message skips GitHub Actions only. Workers Builds
  builds every push (it drops only superseded queued builds), so push once per
  pull request, not once per commit.

**Rolling back automatically.** With the build variable `SHIP_GATE_ROLLBACK=1`, a
failed post-deploy check runs `wrangler rollback` with the API token Workers Builds
already gives the deploy command, then still fails the build. It does not roll
back a commit that changed `wrangler.jsonc`/`wrangler.toml` or a migration: a
rollback cannot cross a binding change, and a D1 migration only goes forward, so
those fix forward. Workers Builds may clone with depth 1, so the script deepens the clone by one commit to see what changed (or asks the GitHub API with `AUTOMATION_TOKEN`); when it can do neither, it treats the commit as a binding change and does not roll back. With the optional build secret `AUTOMATION_TOKEN` (a
fine-grained token with Contents: write on the site repo, which repository
dispatch requires), the script then sends a `deploy-failed` `repository_dispatch` carrying the
commit SHA, so the site can open a revert pull request and `main` matches
production again before the next deploy ships the same commit.

**Set up Workers Builds** (dashboard → the Worker → Settings → Build):
- **Build command:** the site's existing build, with `scripts/ship-gate-workers.sh`
  at its end, in `package.json` (`"build": "astro build && bash scripts/ship-gate-workers.sh"`,
  or at the end of `ci:build` if that is the build command). It does nothing
  outside Workers Builds (locally and in `verify`) and nothing on `main`.
  Workers Builds clones without git history, so a site check that needs it
  (e.g. a sitemap `lastmod` check) is left to `verify`:
  `SHIP_GATE_SKIP_CHECKS="lastmod:check" bash scripts/ship-gate-workers.sh`.
  The summary lists it as not run.
- **Deploy command:** the existing one, then `&& bash scripts/ship-gate-after-deploy.sh`,
  then any after-deploy step the site had in `post-deploy.yml` (IndexNow, live
  checks). A failure marks the production build red: roll back, then fix forward
  (or set `SHIP_GATE_ROLLBACK=1`, above).
- **Build variables and secrets:** none for Ship Gate itself. It is public
  (v3.10.0), so both hooks clone the pinned tag anonymously. A
  `SHIP_GATE_READ_TOKEN` build secret left from the private days is still used
  if set, and can be deleted. If the clone fails, the fast stage is skipped
  with a notice (a failure with `SHIP_GATE_REQUIRE_FAST=1`) and the after-deploy
  check fails.

**What a run costs.** Actions bills a private repo's runner by the minute,
rounded up per job, and PR `verify` time is dominated by the browser suite and
Lighthouse, which scale with the pages they cover. Keep `e2ePages` to the
listed `pages` and `lighthouseUrls` to one page per template on pull requests
(a list runs three times per URL, `"all"` once), and put `"all"` in the
monthly `full-sweep.yml`, which the template builds from the same config (written to
`$RUNNER_TEMP`, so no file lands in the checkout).

The built site is served by `scripts/serve-static.mjs`, which behaves like
Cloudflare Workers static assets: it applies `_redirects` and `_headers`, hides
`.assetsignore` files (a `dir/` line matches that folder at any depth, as in
gitignore), and redirects `/about` to `/about/` as Workers does, percent-encoding a
non-ASCII path in the `Location` header. So
CSP, security headers and redirects are tested on the PR, not discovered in
production. The gate never runs `wrangler deploy` or a remote command: some site
configs run a remote migration whenever wrangler's build command runs.

**Pages rendered on request (`"server": "preview"`).** A site whose Worker renders
pages on request (Astro `export const prerender = false` with
`@astrojs/cloudflare`) sets `"server": "preview"`. The gate then serves it with
`npm run preview`, which runs the site's own Worker in workerd, and every
served-URL check (the browser suite, Lighthouse and `checks.browser`) runs
against that Worker. The serve command is local by construction:

- it unsets `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_API_KEY`, `CLOUDFLARE_ACCOUNT_ID`
  and `CLOUDFLARE_EMAIL`, and sets `CLOUDFLARE_VITE_FORCE_LOCAL=true`, so every
  binding is local;
- it sets `ASTRO_PREVIEW_BACKGROUND=1`, which keeps Astro 7's preview in the
  foreground in an agent session;
- `prepare` fails when the wrangler config (`wrangler.jsonc`, `.json` or
  `.toml`) or the built `dist/server/wrangler.json` marks a binding
  `remote: true` (or the older `experimental_remote: true`), and when it can't
  read the config;
- the preview's build-time config is read from the build; wrangler's
  `build.command` never runs.

The serve command also pins `CLOUDFLARE_INCLUDE_PROCESS_ENV=false` (the
plugin's default, which a site's `.env` file could otherwise turn on), so the job's
environment is never handed to the Worker as secrets; the Worker reads the
site's own `.dev.vars` or `.env` files, so never commit a production secret
there. Preview starts in
about 15 s; the serve step waits up to 90 s and stops the whole process group
afterwards. The fixture `test/fixture-worker` proves this mode on every Ship Gate
change (`fixture (worker)` in `self-test.yml`).

List the on-demand pages in `pages` (and `e2ePages`; `"all"` only finds pages
the build emits). A gated page may redirect a visitor without a session to
`onDemand.signInPath`; Playwright follows the redirect and checks the sign-in
page. Two checks run only in preview mode:

- **On-demand links** (`e2e/on-demand.spec.ts`): every internal link in the
  build whose target has no emitted file (outside `/api/` and `/ph/`; relative
  links resolve against their page), and every such page in `pages`, must end
  in a 200 after following redirects on the site, at most five: permanent ones,
  and temporary ones only to `onDemand.signInPath`. So a link missing its
  trailing slash fails when the page it lands on is missing. A `Location` on the
  production origin (`siteUrl`) counts as on the site. When the final answer is
  HTML, it must name itself as canonical, and a `noindex` page must not be in the
  sitemap; a feed or a download only has to answer. A static `public/_redirects`
  rule that redirects is left to the edge checks, which verify its status,
  `Location` and destination; any other rule (a splat, a placeholder, a 200
  rewrite) is followed on the served site, and a rule may send a visitor to
  another site. Sitemaps are read from `discovery.sitemap` (or every
  `sitemap*.xml` at the root), following sitemap-index entries. The key pages in `pages` are
  checked even when `e2ePages` leaves them out.
  The discovery scan still reads the static build only, so keep these prefixes
  in `discovery.ignoreLinks`.
- **CSP on every page**: `public/_headers` covers static files only, so a page
  the Worker renders can lose the CSP its static pages carry. When the home page
  sends a CSP, every listed page must send one too.

### Lighthouse standard

Deterministic lab signals fail the build. Throttled performance on a shared CI
runner moves several points between identical runs, so performance warns: a
gate that fails on runner noise is a gate that gets switched off. One measured
baseline of 24 September 2026 (performance 89–96 across 37 identical-quality
pages) would have failed a hard 0.90 floor on pages that are fine.

| Audit | Standard | Enforcement |
|---|---|---|
| Accessibility score | 1.0 | fail |
| Best Practices score | ≥ 0.90 | fail |
| Cumulative Layout Shift | ≤ 0.05 | fail |
| `document-title`, `meta-description`, `http-status-code`, `link-text`, `crawlable-anchors`, `hreflang` | pass | fail |
| Performance score | ≥ 0.90 | warn |
| Largest Contentful Paint | ≤ 4000 ms | warn |
| Total Blocking Time | ≤ 300 ms | warn |

The SEO category score is not asserted. Lighthouse fails `robots-txt` on the
Content-Signal directive (a deliberate `ai-train=no`) and `is-crawlable` on
deliberate noindex pages, so the category would fail correct sites. The SEO
audits that matter are asserted one by one instead. `canonical` is not asserted
either: served from localhost, every canonical points at another origin. The
discovery scan checks canonicals against `siteUrl` instead.

Accessibility is 1.0 because axe already fails any WCAG 2.2 AA violation, and
well-built pages score 100. A site below it loosens it with a reason
and a date, like any other threshold.

Third-party code is blocked during measurement (PostHog, HubSpot, Clarity,
Google tags, Zaraz, Turnstile), so a vendor's release never moves a site's
score. `"lighthouseUrls": "all"` tests every indexable page the build emits
(not 404, noindex, meta-refresh stubs or verification files), one run each,
so a new page is gated the day it ships. On a pull request, `"all"` checks one
URL per route: every top-level page and the first page under each deeper parent
(`/syllabus/icse/` stands for `/syllabus/*/`), since pages under one parent
share a template and Lighthouse is the slowest step. Scheduled and manual runs,
the monthly full sweep among them, check every URL. A list of paths is never
sampled; it runs three times each and takes the median.

### Browser checks

On every page in `e2ePages` (default: `pages`; `"all"` for every indexable page):

- **Smoke:** 200, one `h1`, a title and one meta description, no JS errors.
  With `posthog-server-only`, no browser calls to PostHog. With
  `posthog-hybrid` (desktop), every page tries to reach PostHog and defines
  `window.posthog`; with the npm embed the real SDK must also be loaded (the
  test waits up to 10 s for the lazy load),
  capturing before any consent choice, and in the configured cookieless mode.
  With `turnstile-forms`, a Turnstile widget on every `formPages` page.
- **axe, WCAG 2.2 AA** (`wcag2a`, `wcag2aa`, `wcag21a`, `wcag21aa`, `wcag22aa`),
  desktop and mobile, after scrolling the page and letting fade-in animations
  finish, so a card mid-fade is not scanned. Transitions that scroll-driven
  state starts a few frames after the scroll (a header hiding at the top) are
  waited for too.
- **Keyboard** (desktop): pressing Tab reaches every control, focus is never
  trapped (WCAG 2.1.2), every focused control is on screen (2.4.11) and changes
  visibly when focused (2.4.7): an outline, ring, border, background, colour or
  underline that isn't there without focus. It warns by default;
  `"keyboard": "error"` makes it fail. axe checks the markup; this presses the keys.
- **Reflow:** no horizontal scroll at 320, 360 and 390px and at 200% zoom
  (1280px at 2x), WCAG 1.4.10 and 1.4.4. Content inside its own `overflow-x`
  scroller or clipper passes; the failure names the elements past the edge.
  The page runs with its motion as shipped (Ship Gate never emulates reduced
  motion) and is measured after scrolling and letting animations finish. The
  narrow widths resize the already-loaded desktop page, so CSS breakpoints apply
  but script that reads the width only at load sees 1440.
- **History** (desktop, v4.2.0): Back leaves the page. After the page has loaded,
  scrolled at each width and been tabbed through, with no click, its session
  history holds no entry it added itself (`history.pushState` or a hash change on
  load or scroll). Google treats such entries as back button hijacking, a spam
  policy under malicious practices enforced from 15 Jun 2026
  ([Google](https://developers.google.com/search/blog/2026/04/back-button-hijacking)),
  often from third-party ad or widget code. A redirect after load counts (the
  starting length is kept per tab), and so do same-origin iframes. Add entries
  only on a visitor's action, or use `history.replaceState`. No exemption.
  `verify` blocks third-party requests, so this sees first-party code only;
  website-audit's T-11 checks the live site with its third-party code. A page
  that redirects itself mid-test can also fail other checks ("Execution context
  was destroyed"), and when the redirect lands mid-scroll the `history:` line
  may not appear: "Execution context was destroyed" on load usually means a
  redirect after load.
- **CSP:** a page that sends a Content-Security-Policy (enforced or Report-Only)
  must load with zero violations.
- **Consent** (`consent-before-tracking` policy, desktop): before any
  interaction, no cookie is set beyond Cloudflare's essential ones and
  `consentEssentialCookies`, and nothing from a tracking vendor is requested
  or present in the markup: the `analytics`, `advertising`,
  `social_remarketing` and `session_replay` categories of `trackerVendors` in
  `standards/standards.json` (PostHog, HubSpot tracking, Clarity, Google
  Analytics/Tag Manager, DoubleClick, Meta, Hotjar, LinkedIn, TikTok, Segment,
  Mixpanel, Criteo, FullStory, LogRocket and the rest). Matching is by host (the
  host, a subdomain, or a run of its labels; `facebook.com/tr` also needs the
  path), never by path alone, so the site's own files named after a vendor
  pass, and HubSpot form embeds (`hsforms.net`) are allowed. With
  `posthog-hybrid` in a cookieless mode, PostHog may load before consent, but
  must write no `ph_` cookie and no `ph_`/`__ph` localStorage or
  sessionStorage key. With the npm embed and `"cookieless": "on_reject"`, a
  second test accepts (`posthog.opt_in_capturing()`) and expects PostHog to
  start storing its identity. With `analytics-always-on`, Google Analytics
  also runs before consent, but as a Zaraz tool: its hits go through the
  site's own `/cdn-cgi/zaraz/`, so a request to a Google host still means a
  direct tag, and a `_ga` cookie before consent still fails.

Other origins are blocked in the browser, so a vendor outage never fails a PR.
CSP still reports a disallowed URL before any request is made.

**Render checks** (`e2e/render.spec.ts`, desktop project, each page in
`e2ePages`; v4, moved in from website-audit). They are discovery rules with
`where: browser`, so their levels follow `discoveryOverrides`:

- `rendered-content` (warn): the page loaded with JavaScript off against the
  rendered page. Fewer than 70% of its words or 50% of its links without
  JavaScript (`buildChecks.renderedContent`) warns: crawlers for AI answers
  mostly do not run JavaScript. This replaces v3's 50-word floor in the build scan.
- `lazy-first-viewport` (warn): an `<img loading="lazy">` inside the first
  viewport, on desktop (1440×900) or on a Pixel 7, read at load. It delays the
  paint it seems to help, often the LCP image.
- `content-parity` (warn): the words of the main content (`<main>`, else the
  body without header, nav, footer and aside), case-folded, on a Pixel 7
  against desktop. Mobile missing 15% or more of desktop's words warns
  (`buildChecks.contentParity`). Text behind a disclosure control
  (`<details>`, a panel an `aria-controls` names, accordion or collapse
  classes) counts as present. Google indexes the mobile page.
- **Target size** needs nothing new: axe's `target-size` rule (WCAG 2.5.8,
  24×24 CSS px) runs under the `wcag22aa` tag the smoke test already uses.

With the `first-party-only` policy, every page the sitemap lists loads with no
request to another origin; `allowedOrigins` lists the exceptions (each one a
decision the site can explain, such as `https://challenges.cloudflare.com` for
Turnstile). The request is recorded before the gate aborts it, so the attempt
is the failure.

Once per run, the **edge** checks: every static `_redirects` rule answers with
its status and `Location`; every on-site destination answers 200 (no chains);
the home page sends `securityHeaders` (default `X-Content-Type-Options`,
`Referrer-Policy`, and `X-Frame-Options` or CSP `frame-ancestors`); `/_astro/`
assets are `immutable`; an unknown path answers 404 with the site's 404 page;
`.assetsignore` files are not served.

### Build-output scans

- **Structure** (every indexable page): exactly one `h1`; no skipped heading
  levels; `target="_blank"` carries `rel="noopener"`; a title (at most 75
  characters, or the site's `structure` band) and meta description, each unique
  across the site. Every file: no
  unrendered `{{token}}`. `_headers` and `_redirects` parse, with no
  merge-conflict markers. Every on-site link in `llms.txt` exists. Zero pages
  scanned is a failure.
- **Placeholder copy** (every indexable page): no `[Client name]`-style
  brackets, `TODO:`, `TBD`, `FIXME` or lorem ipsum in visible text. Citations
  like `[1]` and labels like `[PDF]` pass; `copyAllowlist` takes exact strings.
- **Client bundle** (`posthog-server-only` policy): no PostHog code or key in
  anything the browser downloads.
- **PostHog** (`posthog-hybrid` policy, "PostHog on every page" in the
  summary): the build runs with Ship Gate's CI-only project key in
  `PUBLIC_POSTHOG_KEY`, and every indexable page must carry it, inline (the
  snippet) or in a same-origin script the page loads, following its imports
  (the npm embed). Any other project key or a personal key (`phx_`) in client
  output fails. Every Content-Security-Policy that applies to a page, from
  `_headers` or a `<meta>` tag, must allow PostHog's assets host in
  `script-src`, its API and assets hosts in `connect-src`, `blob:` workers
  (session replay), and for the snippet `'unsafe-inline'` with no hashes. The
  snippet holds the key, so no one hash fits CI and production. A same-origin
  proxy (`posthog.apiHost` a path) needs only `'self'`. The browser tests
  abort PostHog's requests, to its hosts and to a same-origin proxy path alike
  (the static server has nothing behind the proxy), so lazily loaded replay and
  survey code would otherwise never meet the CSP before production.

### Discovery scan: SEO, AEO, GEO and AIO readiness

Whether search engines, answer engines and AI assistants can crawl the site,
understand it and quote it. It reads the built output (no browser, no network),
so it runs in seconds on every page and gives the same answer every run. The
rules marked *browser* run in the render checks above; the crawler lists, the
JSON-LD table, the llms.txt rules and the thresholds come from
`standards/standards.json`.

The four terms overlap, so each rule sits under the one it matters most to:

- **SEO**: search engines can crawl and index every page.
- **AEO** (answer engine optimisation): the page states its facts as
  schema.org JSON-LD, which answer engines and rich results read.
- **GEO** (generative engine optimisation): AI assistants such as ChatGPT,
  Claude and Perplexity can reach the page, read it without running JavaScript,
  and cite it with a title, summary and image.
- **AIO** (AI Overviews): Google's AI Overviews and AI Mode draw on the normal
  Search index, so a page qualifies by being indexed and snippet-eligible. Google
  documents no extra markup for them.
- **perf**: the page lays out and loads without avoidable shift or delay.

| Area | Rule | Default | Fails when |
|---|---|---|---|
| SEO | `robots-txt` | error | no `robots.txt` in the build, a line that doesn't parse, or no `User-agent` group; after deploy, also not 200 or not `text/plain` |
| SEO | `robots-sitemap` | error | `robots.txt` has no `Sitemap:` line on `siteUrl` |
| SEO | `robots-blocks-page` | error | an indexable page is disallowed for Googlebot or bingbot (the search engines in `groups.searchMustAllow`) |
| SEO | `sitemap` | error | no sitemap, or it doesn't parse, lists another origin, or has a malformed `lastmod`; sitemap indexes are followed |
| SEO | `sitemap-coverage` | error | an indexable, self-canonical page is missing, or the sitemap lists a noindex, redirecting, canonicalised or missing URL |
| SEO | `sitemap-lastmod` | warn | a URL has no `lastmod`, or one in the future |
| SEO | `sitemap-lastmod-bulk` | warn | of 10 or more URLs that carry a `lastmod`, 90% share one value (a bulk stamp; missing ones are `sitemap-lastmod`'s), unless that value is the repository's first commit date or the site derives `lastmod` from git (`src/data/lastmod.json`, web-baseline's `gen-lastmod`); or a `lastmod` carries the build's own time (within 2 minutes of the sitemap being written) |
| SEO | `sitemap-xml` | warn | `/sitemap.xml` is neither built nor redirected to the sitemap (agents probe that path without reading `robots.txt`) |
| SEO | `sitemap-live` | error | after deploy: a sitemap named in production `robots.txt` doesn't answer 200 with XML |
| SEO | `canonical` | error | not exactly one canonical, not on `siteUrl`, or it names a URL that redirects or is not an indexable page |
| SEO | `html-lang` | error | `<html>` has no valid `lang` |
| SEO | `viewport` | error | no `width=device-width` viewport |
| SEO | `internal-links` | error | an `<a href>` on the site resolves to no built file and no `_redirects` rule |
| SEO | `orphan-pages` | warn | no other indexable page in the build links to the page (one static `_redirects` hop is followed); pages canonicalised elsewhere are left out |
| SEO | `click-depth` | warn | a page is more than 3 clicks from `/` over the built links, or is linked only from pages `/` can't reach |
| SEO | `redirect-permanence` | warn | a `_redirects` rule answers 302 or 307, a temporary move (302 is Cloudflare's default when a rule names no status) |
| SEO | `rtl-direction` | error | a page in a right-to-left language (`ar`, `he`, `fa`, `ur`, `ps`, `yi`, `ckb` and others) has no `dir="rtl"` on `<html>` or `<body>` |
| SEO | `hreflang-pairs` | warn | an `hreflang` alternate names a URL on the site that isn't an indexable page, or a page that doesn't link back |
| SEO | `content-parity` | warn | *browser*: a content block visible on desktop is missing on mobile (Browser checks) |
| AEO | `structured-data` | error | JSON-LD doesn't parse, lacks a schema.org `@context` or `@type`, or lacks key properties (below) |
| AEO | `site-entity` | error | the home page declares no Organization, LocalBusiness or Person, or its `url` is off-site |
| AEO | `entity-sameas` | warn | that entity has no `sameAs` profile links |
| AEO | `faq-visible` | error | a FAQPage question is not visible on the page (structured data must describe visible content). Text is read as rendered, so inline markup such as `CuSO<sub>4</sub>` matches `CuSO4` |
| AEO | `faq-markup-missing` | warn | a visible FAQ with no FAQPage JSON-LD: 2 or more question-and-answer pairs (an h2–h4 ending in `?`, then answer text) in `<main>` (or the body), outside header, nav, footer and aside. An "FAQ" heading alone is not one. Google retired FAQ rich results on 7 May 2026; answer engines still read the pairs |
| AEO | `breadcrumbs` | warn | a page two or more levels deep has no BreadcrumbList |
| GEO | `ai-search-crawlers` | error | `robots.txt` blocks an AI search or user-fetch crawler from an indexable page: the rest of `groups.searchMustAllow` (OAI-SearchBot, Claude-SearchBot, PerplexityBot, Applebot, DuckAssistBot, Amzn-SearchBot, MistralAI-Index) and `groups.userFetchShouldAllow` (ChatGPT-User, Claude-User, Perplexity-User) |
| GEO | `ai-training` | error | a token in `groups.trainingOnly` (GPTBot, ClaudeBot, Google-Extended, Applebot-Extended, CCBot, MistralAI-Training) can fetch `/`, or a `Content-Signal` says `ai-train=yes`; with `"aiTraining": "reserve"`, a training token that can fetch `/` is governed by a group with no `ai-train=no` signal; with `"aiTraining": "allow"`, the reverse of the default |
| GEO | `ai-training-optout-scope` | warn | a line naming `__usage_ai-training` sits in a group for `User-agent: *`, where it has no effect: the AI-preferences opt-out is read from its own `User-agent: __usage_ai-training` group |
| GEO | `ai-uses-allowed` | error | a `Content-Signal` sets `search=no` or `ai-input=no` |
| GEO | `ai-crawler-rules` | warn | no `User-agent` group names an AI crawler (GPTBot, OAI-SearchBot, ClaudeBot, Claude-SearchBot, Google-Extended, …) |
| GEO | `content-signals` | warn | `robots.txt` has no `Content-Signal` line, or one that doesn't declare all of `search`, `ai-input` and `ai-train` ([contentsignals.org](https://contentsignals.org)) |
| GEO | `content-signals-format` | error | a `Content-Signal` entry isn't `search`, `ai-input` or `ai-train` `=yes`/`=no`, or sits before any `User-agent` line |
| GEO | `link-headers` | warn | `_headers` gives `/` no `Link` header with rel `api-catalog`, `service-desc`, `service-doc` or `describedby` (RFC 8288, RFC 9727), a value doesn't parse, or an on-site target isn't built |
| GEO | `open-graph` | error | no `og:title`, `og:description` or absolute `og:image`, an `og:image` on the site that the build lacks, or an off-site `og:url` |
| GEO | `article-dates` | warn | an Article has no `dateModified` |
| GEO | `rendered-content` | warn | *browser*: without JavaScript the page has under 70% of its words or 50% of its links (Browser checks) |
| GEO | `llms-txt` | warn | no `/llms.txt` (`llmsTxt.missingLevel`) |
| GEO | `llms-txt-format` | error | `/llms.txt` lacks the `# Name` heading, `> summary` line or links ([llmstxt.org](https://llmstxt.org); `## Section` headings are optional, per `llmsTxt`) |
| GEO | `markdown-mirrors` | warn | a `.md` or `.txt` file linked from `llms.txt` has no `X-Robots-Tag: noindex` (or canonical `Link`) header in `_headers` |
| AIO | `snippet-controls` | warn | an indexable page sets `nosnippet` or `max-snippet:0` |
| AIO | `image-preview` | warn | an indexable page sets `max-image-preview:none` |
| SEO | `html-size` | error | an indexable page is over `buildChecks.htmlSize.maxBytes` (Googlebot reads the first 2 MB of a URL, response headers included, and drops the rest); names the title, canonical, meta robots or JSON-LD past the cut |
| perf | `img-dimensions` | error | a local `<img>` (on `siteUrl`, or a `data:` URL) has no `width` or no `height`, so the page shifts as it loads. Remote images and `<noscript>` fallbacks are not checked |
| perf | `lazy-first-viewport` | warn | *browser*: an image in the first viewport is `loading="lazy"` (Browser checks) |

`markdown-negotiation` is gone in v4: Markdown negotiation happens at the edge,
so website-audit checks it on production. A `discoveryOverrides` entry naming it
warns and is ignored.

**Key properties** checked by `structured-data` are `jsonLdRequired` in
`standards/standards.json`: Article types (Article, NewsArticle, BlogPosting,
TechArticle, and Report and ScholarlyArticle under the Article row) need
`headline`, `datePublished` and `author`. Organization needs `name` and `url`
(v4; v3 needed `name` only), Person `name`, and LocalBusiness types `name` and
`address`. `jsonLdScope` says where a row applies: the Organization and
LocalBusiness rows only at the top of a JSON-LD block (or its `@graph`) and in
`publisher`, so a nested reference such as a Person's `worksFor` or `alumniOf`
needs no `url`; the Offer row only in a Product's or Event's `offers`. Every schema.org subtype counts (Hotel, Dentist, Attorney, Plumber…
answer to LocalBusiness; other Organization subtypes to Organization), from
`scripts/schema-org-types.json`; regenerate it with
`node tools/schema-org-types.mjs` after a schema.org release. WebSite needs `name` and
`url`. Product needs `name` plus `offers`, `review` or `aggregateRating`, and
its Offer `price` and `priceCurrency`, directly or in a `priceSpecification`
that carries both (an Offer in `makesOffer` describes a service, and is not
checked). Event needs `name`, `startDate` and
`location`. FAQPage needs Questions with `name` and `acceptedAnswer` (with
`text`), and BreadcrumbList needs `position`, `name` and `item`. Service needs
`name`. Recipe and VideoObject get Google's required properties.

**AI training is off by default; everything else is on.** `ai-training` fails
unless `robots.txt` disallows `/` for every token in `groups.trainingOnly`:
GPTBot, ClaudeBot, Google-Extended, Applebot-Extended, CCBot and
MistralAI-Training. meta-externalagent (training and Meta's indexing) and
Bytespider (undocumented) are the site's choice; blocking them is fine. Every
other crawler stays allowed: blocking a search crawler fails
`robots-blocks-page`, and blocking an AI search or user-fetch crawler such as
OAI-SearchBot or PerplexityBot fails `ai-search-crawlers`, because it removes the
site from that product's answers. `ai-uses-allowed` fails a `Content-Signal` that
turns off `search` or `ai-input`. Google-Extended controls Gemini training and
grounding only; blocking it does not affect Google Search or AI Overviews.

A site that wants its content used for training says so once, with no expiry
date; `ai-training` then fails if any training token is blocked or the signal
says `ai-train=no`:

```json
"discovery": { "aiTraining": "allow" }
```

A site that lets training crawlers fetch but reserves training in its terms
sets `"reserve"`. Fetching is then allowed; `ai-training` fails unless every
training token that can fetch `/` is governed by a group whose
`Content-Signal` says `ai-train=no`: its own named group if it has one (a bot
with its own group ignores the `*` group), otherwise the `*` group. A governing
group with no `ai-train` signal fails, and any `ai-train=yes` fails. A token
that is disallowed from `/` also passes: stricter is allowed. Cocoon and
Playway do this, with `Content-Signal: search=yes, ai-input=yes, ai-train=no`
in every group, backed by their terms:

```json
"discovery": { "aiTraining": "reserve" }
```

```
User-agent: *
Content-Signal: search=yes, ai-input=yes, ai-train=no
Allow: /

User-agent: GPTBot
User-agent: ClaudeBot
Content-Signal: search=yes, ai-input=yes, ai-train=no
Allow: /
```

**Other search engines.** `robots-blocks-page` always checks Googlebot and
bingbot. A site that serves China, Korea or Russia adds their crawlers to the
build scan:

```json
"discovery": { "searchCrawlers": ["Baiduspider", "Yeti", "YandexBot"] }
```

`Yeti` is Naver's crawler. Some checklists give Naver title and description
limits of 40 and 80 characters. A site that wants them tightens the existing
band, `"structure": { "titleMax": 40, "descMax": 80 }`; the gate doesn't
hard-code them.

**Markdown mirrors.** Plain-text copies of pages for AI tools (`/llms/about.md`)
duplicate the HTML. A `robots.txt` `Disallow` does not keep a URL out of the
index: a blocked URL can still be indexed from links, and the crawler never
sees a `noindex` it isn't allowed to fetch. Send the header instead, for a
folder of mirrors:

```
/llms/*
  X-Robots-Tag: noindex
```

**What it does not claim.** `llms.txt` is a proposal: some AI tools read it,
but Google Search does not use it, so it only warns. No markup guarantees a
citation in an AI answer; these rules make sure nothing on the site prevents
one.

The result table goes to the job summary, `reports/discovery.md` and
`reports/discovery.json` in the build artifact. Error findings fail the step and warnings are annotated.
`discoveryOverrides` raises or lowers a rule, the same way thresholds are
overridden:

```json
"discoveryOverrides": [
  { "rule": "llms-txt", "level": "error" },
  { "rule": "open-graph", "level": "warn",
    "reason": "Social images ship with the redesign", "restoreBy": "2026-12-31" }
]
```

**An explicit AI policy.** A bot with its own `User-agent` group ignores the
`*` group entirely, so a named group must repeat every `Disallow` that bot
should obey. `Claude-Web` and `anthropic-ai` are retired tokens; the scan notes
them. A minimal file that passes every robots rule:

```
User-agent: *
Content-Signal: search=yes, ai-input=yes, ai-train=no
Allow: /

User-agent: GPTBot
User-agent: ClaudeBot
User-agent: Google-Extended
User-agent: Applebot-Extended
User-agent: CCBot
User-agent: meta-externalagent
User-agent: Bytespider
User-agent: MistralAI-Training
Disallow: /

Sitemap: https://example.com/sitemap-index.xml
```

With `@astrojs/sitemap`, add `/sitemap.xml /sitemap-index.xml 301` to
`public/_redirects`, and give agents a `Link` in `public/_headers`:

```
/
  Link: </llms.txt>; rel="describedby"; type="text/markdown"
```

The post-deploy check (`scripts/post-deploy.sh`) runs inside the Workers Builds
deploy command, straight after the deploy, through
`templates/caller/scripts/ship-gate-after-deploy.sh`, so no Actions runner is
used. The post-deploy action runs the same script; the caller's
`post-deploy.yml` keeps it as a manual fallback. A site deployed some other way
triggers that workflow on `push`, and `sha` defaults to the triggering commit.

After deploy, the post-deploy check proves **deploy health** and nothing
more (v4). It first waits (up to `wait-minutes`) until production's home page
carries that commit (`sha`) in its `build-sha` meta tag, and fails if it never
does. Every page it inspects is fetched in full before it is searched, so a
match can't be lost to a closed pipe. Then:

- every smoke path answers 200;
- `robots.txt` answers 200 as `text/plain` with a `User-agent` group (a 404
  warns: every crawler is then allowed), and every sitemap it names answers
  200 with XML that is a sitemap (`robots-txt`, `sitemap-live`, at the site's
  discovery levels);
- `/`, `/robots.txt` and the smoke paths don't answer **403 or 429** to a plain
  request: a WAF rule or rate limit that refuses ordinary traffic refuses
  crawlers too, and AI platforms treat the site as unreachable. It never spoofs
  a crawler's user agent: a correctly configured WAF blocks spoofed bots, so
  that test would fail good sites;
- the PostHog key policy holds.

With `posthog-server-only` it fails when production's home page carries
PostHog client code or a project key, and when that page can't be fetched at
all. With `posthog-hybrid` it fails when production's home page (or a
same-origin script it loads) carries no PostHog project key, carries Ship
Gate's CI key or a personal key, or carries a key PostHog doesn't know: one
read-only GET of the project's remote config (`/array/<key>/config.js`), which
answers 404 for an unknown key. With a same-origin proxy (`posthog.apiHost` a
path such as `"/ph"`), it also fetches `<siteUrl><apiHost>/static/recorder.js`
and fails unless that answers 200 with a JavaScript content type: an HTML 404
page or a redirect means the proxy isn't reaching PostHog. A plain-text 404 is
the proxy refusing `/static/` on purpose (a site with session replay off keeps
`recorder.js` from ever loading through its own origin), so it warns instead;
the remote config, which must not come back as HTML, already proved the proxy
reaches PostHog's assets host.

**Live behaviour is website-audit's** (v4). What production tells crawlers
beyond answering (which crawlers its served `robots.txt` lets in, the training
rules as served, the home page's `Link` header, `Accept: text/markdown`), the
`ETag`/`Last-Modified` freshness headers, field Core Web Vitals from the Chrome
UX Report, and whether Zaraz is on production can change between deploys
without a commit (a CDN's managed robots.txt, "block AI bots", a transform
rule, a Zaraz setting). website-audit checks them on production; post-deploy
no longer does, and the `crux-api-key` input is gone.

**Not checked: DNS-AID.** DNS for AI Discovery
(`_index._agents.example.com` SVCB records) is an individual Internet-Draft,
not adopted by an IETF working group, and only applies to sites that run agent
endpoints. It is left out until it is adopted.

### Results for website-audit

Every `verify` run, pull request or full sweep, green or red, writes
`reports/results.json` in the run's Ship Gate folder (`$SHIP_GATE_DIR`,
`$RUNNER_TEMP/ship-gate` by default) as its last step (`scripts/results.mjs`).
The step never fails the gate. website-audit reads the latest one instead of
re-testing what the build proves; the caller `full-sweep.yml` uploads it as the
**`ship-gate-results`** artifact on every run, kept 35 days, so the newest can
be fetched through the GitHub API (`GET /repos/{owner}/{repo}/actions/artifacts?name=ship-gate-results`).
A failed run also carries it in the usual reports artifact.

```json
{
  "shipGate": "v4.0.0",
  "stage": "full",
  "siteUrl": "https://example.com",
  "commit": "<sha the gate checked: the PR head, or the pushed commit>",
  "finishedAt": "2026-12-01T03:41:07.512Z",
  "checks": [
    { "id": "canonical", "category": "SEO", "level": "error", "status": "pass", "count": 0, "samples": [] },
    { "id": "rendered-content", "category": "GEO", "level": "warn", "status": "warn", "count": 1, "samples": ["/pricing/"] }
  ]
}
```

| Field | Meaning |
|---|---|
| `shipGate` | The Ship Gate version that ran (the newest `CHANGELOG.md` heading of the pinned tag) |
| `stage` | `full`, `browser` or `scans` (the action's `stage` input) |
| `siteUrl`, `commit`, `finishedAt` | The site, the commit checked, and when the run finished (ISO 8601, UTC) |
| `checks[].id` | A discovery rule id (`canonical`, `img-dimensions`, …), `first-party-only`, `guard:<id>` (each guard `guards.sh` can raise: `guard:env-file`, `guard:node-pin`, `guard:direct-tags`, …), `structure:<check>` (`one-h1`, `heading-order`, `noopener`, `title`, `meta-description`, `title-unique`, `meta-description-unique`, `template-token`, `edge-files`, `llms-links`), `browser:<check>` for the page test's checks (`smoke`, `axe`, `consent`, `csp`, `keyboard`, `reflow`, `history`, `posthog`, `turnstile`; a failed assertion is sorted by its message) and the `edge` and `on-demand` specs, `lighthouse:<audit>` (a failed Lighthouse assertion), or `step:<name>` (each row of the summary table: `step:contract`, `step:guards`, `step:build`, `step:browser`, `step:lighthouse`, …) |
| `checks[].category` | `SEO`, `AEO`, `GEO`, `AIO`, `perf`, `structure`, `a11y`, `security`, `policy`, `build` or `site` |
| `checks[].level` | `error` (fails the gate) or `warn`; a rule a site turned off reports its default level with status `not-run` |
| `checks[].status` | `pass`, `fail`, `warn`, or `not-run` (an earlier failure, the stage, a live-only rule, a rule turned off, a policy the site doesn't use, or a guard its standard checks). A render test that failed before recording its page (the page didn't load) reads `fail` for every rule it owns, never `pass` |
| `checks[].count`, `samples` | How many findings, and up to 10 pages or files they are on |

### Stack policies

Off unless the site lists them in `policies`. Each one turns on its guards and
checks:

| Policy | What it enforces |
|---|---|
| `posthog-server-only` | `posthog-node` only inside `src/lib/server`, `src/pages/api`, `src/actions` or `src/middleware`; EU host; the key is never `PUBLIC_` and never hard-coded; every event tagged with `__DEPLOY_ENV__`; no PostHog in the client bundle, in browser requests, or in production HTML. Markdown content (`src/content/**/*.md`, `*.mdx`) may name `posthog.com` in prose, as a privacy policy's disclosure does ("PostHog Privacy Policy: posthog.com/privacy"); `posthog-node`, `POSTHOG_`, `new PostHog(`, `posthog.init` and ingestion hosts (`i.posthog.com`, `eu.i.posthog.com`, `us-assets.i.posthog.com`) still fail there. The client-bundle and production-HTML checks look for `posthog-js`, `posthog.init`, ingestion hosts and keys, so the disclosure passes them too |
| `tags-via-zaraz` | No tag loads directly. GTM (loader URLs and inline `GTM-XXXX` ids), Google Analytics, Meta, Hotjar, LinkedIn, TikTok, Microsoft Clarity and HubSpot tracking (`hs-scripts`, `hs-analytics`) go through Cloudflare Zaraz. HubSpot form embeds (`js-*.hsforms.net`) are allowed: they are the portfolio's form standard until HubSpot's forms API is available. They render their own form, so list only Turnstile forms in `formPages`. A tag host that loads nothing passes: `_headers` comment lines and `Content-Security-Policy` values (a client-side Zaraz tool such as Clarity needs its hosts in the CSP), and a bare `www.clarity.ms` in prose or a link. Clarity's loader (`clarity.ms/tag`) still fails |
| `turnstile-forms` | Every `<form>` carries Cloudflare Turnstile (a non-public form opts out with `<!-- turnstile-exempt: reason -->`), and the widget renders on every `formPages` page. The site's Turnstile env vars get Cloudflare's always-pass test keys. When a page carries the widget, a wrangler config without `secrets.required` listing the `turnstileEnv` secret warns, so a deploy without it fails instead of rejecting every submission |
| `workers-builds-only` | No Pages config (`pages_build_output_dir`), and no workflow holds a Cloudflare API token or runs a `wrangler` write. Workers Builds is the only deployer |
| `market-cn` | No page, stylesheet or script in the build loads from a host blocked in mainland China: `chinaBlockedHosts` in `standards/standards.json` (Google, its Fonts, Maps, reCAPTCHA and tags, YouTube, Facebook, Instagram, WhatsApp, X/Twitter, LinkedIn, Vimeo, Gravatar, Typekit, Dropbox, Medium, Slack, Notion, Figma, WordPress.org and others; v4 adds website-audit's hosts to v3's). A blocked font or script stalls the page until it times out. Only resources count: the URL attributes of loading elements (`script`, `img`, `iframe`, `source`, `video`, `audio`, `embed`, `object`, and `link` with a loading `rel` such as `stylesheet` or `preload`), CSS `@import` and `url()` (in files, `<style>` and `style=""`), and in script a URL passed to `fetch()`, `import()`, `importScripts()`, `sendBeacon()`, `new Worker()` or `EventSource`, assigned to `.src`, or named by a static `import`/`export … from`. In a hand-written inline `<script>`, any blocked URL fails unless it is a link: in `open()`, an `href` (including `setAttribute("href", …)`), `location`, a `share…` name, or a share or intent URL (`/intent/`, `sharer`, `share-offsite`, `/share`, `/shareArticle`). A blocked URL in a script comment counts too. Links (`<a href>`, `data-href`, JSON-LD `sameAs`, social meta) load nothing and pass; in a bundle, any other blocked URL warns. `chinaUnreliableHosts` (jsDelivr, unpkg) warn; non-ASCII URLs warn |
| `rtl-logical-css` | Warns with a count of physical `left`/`right` declarations in the built CSS (`margin-left`, `padding-right`, `left:`, `text-align: left`, `float: right`, `border-left`), which don't mirror under `dir="rtl"`. Use logical properties (`margin-inline-start`, `inset-inline-start`, `text-align: start`). Never fails: some physical values are right |
| `posthog-hybrid` | PostHog in the browser on every page **and** on the server, every feature on, EU Cloud. `posthog-node` is a dependency and stays in server paths, flushing, with `__DEPLOY_ENV__` on every event; a component in `src` calls `posthog.init(` and registers `environment: __DEPLOY_ENV__`; with `"embed": "npm"`, `posthog-js` is a dependency. Only `PUBLIC_POSTHOG_KEY` is public: a `PUBLIC_POSTHOG_*PERSONAL*`/`*SECRET*` variable, a US host, or a hard-coded `phc_`/`phx_` key fails. A wrangler config without `secrets.required` listing `POSTHOG_API_KEY` (and, with `turnstile-forms` and a Turnstile form in `src`, the `turnstileEnv` secret) fails (`posthog-secrets`, an error from v4; exemptible with a date). Then the PostHog scan, the browser checks and the post-deploy check above. Can't be combined with `posthog-server-only`. See PostHog in the browser and on the server |
| `consent-before-tracking` | The browser consent check: no non-essential cookie and no tracker (the consent-sensitive `trackerVendors` categories) before the visitor chooses. Strictly necessary cookies go in `consentEssentialCookies` |
| `first-party-only` | Every page the sitemap lists loads only first-party resources (Browser checks). Third-party origins the site needs go in `allowedOrigins`. With `turnstile-forms` that list must hold `https://challenges.cloudflare.com`, and with `posthog-hybrid` `posthog.apiHost` must be a same-origin proxy path |
| `analytics-always-on` | Google Analytics and PostHog load on every page, with or without consent, and neither stores anything until the visitor accepts. Needs `posthog-hybrid` (with `posthog.cookieless` `"on_reject"` or `"always"`) and `tags-via-zaraz`. GA4 is a Zaraz tool with no consent purpose, in Google Consent Mode v2 with every signal denied by default. See Analytics on every page |

```json
"policies": ["posthog-server-only", "tags-via-zaraz", "turnstile-forms", "workers-builds-only"]
```

`market-cn` checks what a gate can see in the build. Serving mainland China
also needs an ICP licence and mainland hosting or CDN, which are outside any
build check.

A portfolio that shares a stack puts the same list in every site's config.

### PostHog in the browser and on the server (`posthog-hybrid`)

PostHog loads on every page, with or without consent, and the server sends its
own events into the same visitor's session. The files to copy are in
`templates/caller/posthog/`; the fixture's `analytics-always-on` variant (this
policy plus the consent bridge) builds from these same files, so CI proves them on every Ship Gate change.

| Template | Put it at | What it does |
|---|---|---|
| `src/lib/posthog-options.ts` | same path | Every browser feature on: `defaults: '2026-08-30'`, `person_profiles: 'always'`, autocapture, `capture_pageview: 'history_change'`, page leave, heatmaps, dead clicks, exceptions, web vitals and network timing, session replay (cross-origin iframes, console logs), surveys and feature flags, `cross_subdomain_cookie`, and `cookieless_mode: 'on_reject'` with `opt_out_capturing_by_default` |
| `src/components/PostHog.astro` | same path, in the base layout's `<head>` | The npm embed: `posthog-js` loads lazily, a dynamic `import()` once the page has loaded and the browser is idle (1 s at most), so its ~95 KB gzip stays out of the first-screen JS; the key stays in the small same-origin `/_astro/` entry script. It initialises once (`<ClientRouter>`-safe), adds `tracing_headers` for the site's own host, registers `environment: __DEPLOY_ENV__`, and registers it again after every `opt_in_capturing()` and `opt_out_capturing()` (opting in moves posthog-js to cookie storage, which drops the tag; every event after consent would then slip past the "not production" filter), then fires `posthog:ready` on `document`. A visitor who leaves within about a second of the page loading sends no pageview |
| `src/components/PostHogSnippet.astro` | instead of `PostHog.astro` | The snippet from PostHog's Astro guide, EU host, same options and the same re-tagging after consent, no npm dependency; needs `'unsafe-inline'` under a CSP |
| `src/lib/server/analytics.ts` | same path | `posthog-node` for Workers: `track`, `trackError` (error tracking) and `flag` (feature flags), flushed with `waitUntil`, tagged with `environment`. Each joins the browser's visitor through, in order: the `X-POSTHOG-DISTINCT-ID`/`X-POSTHOG-SESSION-ID` tracing headers, the ids the form sent in its body (`posthog: { distinctId, sessionId }` from `window.posthog`, read with `browserIds(body)` and passed as the last argument; the tracing headers come from a lazily loaded extension, so the first form post often lacks them), then the PostHog cookie's `distinct_id` and `$sesid[1]`. With none, a random id with `$process_person_profile: false`, so anonymous visitors never merge into one person. Logs `[analytics] sending <event> key phc_xxxx… (N chars)` and PostHog's own errors (`shutdown()` hides them), and warns once with the Worker's binding names (never values) when `POSTHOG_API_KEY` is missing |
| `src/env.d.ts` | merge | Declares `__BUILD_SHA__`, `__DEPLOY_ENV__`, `PUBLIC_POSTHOG_KEY` and `window.posthog` |
| `csp.txt` | merge into `public/_headers` | The CSP sources PostHog needs |
| `src/lib/server/posthog-proxy.ts` and `src/worker.ts` | same paths; wrangler `"main": "./src/worker.ts"` | Optional same-origin reverse proxy at `/ph`, so ad blockers don't drop events and CSP needs only `'self'`. It runs in the Worker entry before Astro, so it needs no on-demand rendering and `trailingSlash: 'always'` never redirects PostHog's POSTs. `/ph/static/*` and `/ph/array/*` go to `eu-assets.i.posthog.com`, the rest to `eu.i.posthog.com`; the site's cookies and PostHog's `Set-Cookie` are dropped, and `CF-Connecting-IP` goes on as `X-Forwarded-For` so PostHog still geolocates. A site with its own `worker.ts` adds the import and `posthogProxy(request) ?? handle(request, env, ctx)`. Then set `apiHost` to `/ph` in both the options file and the config. Unit-tested in `test/posthog-proxy.test.mjs`; the fixture (a static site) doesn't build it |
| `optional/src/components/PostHogZarazConsent.astro` | same path, right after the PostHog component | Zaraz consent → PostHog and Google Analytics: on `zarazConsentAPIReady`, `zarazConsentChoicesUpdated` and `posthog:ready` (a choice made before PostHog loaded), the purpose's `true` calls `opt_in_capturing()` and grants `analytics_storage` (`zaraz.set('google_consent_update', …)`); `false` calls `opt_out_capturing()` and denies it. Does nothing until `zaraz.consent.APIReady`, so a returning visitor who said yes is never opted out on first paint. Set `PURPOSE_ID`. Astro inlines a script this small, which a CSP without `'unsafe-inline'` blocks without an error, so add `vite: { build: { assetsInlineLimit: (file) => (/ZarazConsent/.test(file) ? false : undefined) } }` to `astro.config.mjs` to keep it a same-origin file |
| `optional/src/lib/hubspot-conversion.ts` | same path | `trackHubSpotForm(formId, event)`: on a HubSpot embed's `hsFormCallback`/`onFormSubmitted` for that form, `zaraz.track` and `posthog.capture` the event with the form ID only |

```json
"policies": ["posthog-hybrid", "consent-before-tracking"],
"posthog": { "embed": "npm", "cookieless": "on_reject", "apiHost": "https://eu.i.posthog.com" }
```

Consent. With `"cookieless": "on_reject"` (the default), PostHog loads and
captures on every page before any choice, counting visitors with PostHog's
daily-salted server hash, and writes no cookie or storage until the visitor
accepts (`posthog.opt_in_capturing()` from the site's banner). The npm embed
loads PostHog lazily, so `window.posthog` is undefined for up to a second after
the page loads: a banner that may answer sooner applies the choice on
`posthog:ready` too, as `PostHogZarazConsent.astro` does. Then it uses
cookies as usual. `"always"` never stores anything and needs no banner. `"off"`
(remove both consent lines from the options file) sets cookies from the first
page view without asking. That is not lawful in the EU without consent, so it is
refused together with `consent-before-tracking`. Cookieless events need
*Cookieless server hash mode* in the PostHog project; without consent, visitors
count as new people each day, and GeoIP and bot enrichment are lost. Keep
`posthog.cookieless` and `posthog.apiHost` in step with the options file: with
the npm embed the smoke test compares them.

Consent copy: in one short test, session replay started only after opt-in.
That isn't confirmed yet, so adoption guides and cookie-policy text must not
claim replay runs before consent.

### Analytics on every page (`analytics-always-on`)

Google Analytics and PostHog load on every page, with or without consent.
Neither stores anything in the browser until the visitor accepts analytics in
the Zaraz consent modal.

- **PostHog:** `posthog-hybrid` with `"cookieless": "on_reject"`, as above.
- **Google Analytics 4:** a Zaraz tool assigned to **no** consent purpose, so it
  always loads. Zaraz's *Set Google Consent Mode v2 state* setting has every
  signal denied by default. GA then sends hits without cookies, and sets
  `_ga`/`_ga_*` only after `PostHogZarazConsent.astro` grants
  `analytics_storage`.
- **Ads and marketing tools** (Meta, LinkedIn, TikTok, HubSpot tracking) stay
  on a Marketing purpose and load only after consent.

| Template | What it is |
|---|---|
| `templates/caller/analytics/zaraz-setup.md` | The Zaraz dashboard checklist: GA4 tool, Consent Mode default, purposes, and a one-time check on production |
| `templates/caller/legal/analytics-disclosure.md` | Paste-ready cookie and privacy policy text for GA4 and PostHog before and after consent, with the choices section. Not legal advice: review it with counsel |
| `templates/caller/posthog/optional/src/components/PostHogZarazConsent.astro` | The consent bridge (see the PostHog table) |

```json
"policies": ["posthog-hybrid", "tags-via-zaraz", "consent-before-tracking", "analytics-always-on"],
"posthog": { "embed": "npm", "cookieless": "on_reject" }
```

The gate can't see Zaraz: it runs only on Cloudflare's edge. Before merge,
Ship Gate checks the config, the consent test (no `_ga` or `ph_` storage
before consent) and the consent bridge's build. Whether the Zaraz loader is on
production is live behaviour, which website-audit checks (v4; v3's post-deploy
warned). Cloudflare doesn't document whether the Zaraz
GA4 tool sets any cookie while `analytics_storage` is denied. So do the
checklist's production check once per site before its cookie policy says "no
cookies before consent".

Legal note: some EU and UK regulators consider measuring visitors before
consent unlawful even without cookies. The lawful basis and the policy wording
are the site owner's decisions.

**PostHog project settings.**
- *Cookieless server hash mode* = 2 (stateful), under Settings → Web analytics.
  Without it, events captured before consent are dropped.
- Turn on session replay (with console logs and network), heatmaps,
  autocapture, web vitals, exception autocapture, dead clicks and surveys.
- Add *`environment` is not `production`* to the internal and test account
  filter.

**Where each key goes** (Cloudflare dashboard, the Worker):
- `PUBLIC_POSTHOG_KEY`: Settings → Build → *Build variables*. It is read at
  build time and baked into the pages.
- `POSTHOG_API_KEY`, and with a Turnstile form the Turnstile secret: Settings
  → *Variables and Secrets*, type **Secret**. A plaintext variable there is
  wiped by the next deploy (the wrangler config owns plaintext vars).
- Both PostHog keys are the same `phc_` project key. A `phx_` personal key is
  refused by PostHog without an error, and it's a personal credential that must
  never sit in a site.
- List every runtime secret under `secrets.required` in the wrangler config:
  ```jsonc
  "secrets": { "required": ["POSTHOG_API_KEY", "TURNSTILE_SECRET_KEY"] }
  ```
  `wrangler deploy` and `wrangler versions upload` (every preview) then fail
  when one is unset, instead of shipping a Worker that silently sends nothing.
  Once `secrets` is set, `wrangler dev` loads only the secrets listed, so list
  all of them. Ship Gate fails when the list is missing (`posthog-secrets`; it
  warned before v4). The Turnstile secret is required only when a form in `src` uses
  Turnstile (`cf-turnstile` or `<Turnstile`); a site with no form lists `POSTHOG_API_KEY` alone.

CI never needs a real key: Ship Gate builds with its own CI-only key, and
post-deploy fails if that one reaches production.

Testing a form by hand: a Turnstile token works for one submission only, so
reload the page before submitting again.

### Guards

These apply to every site:

- **No committed `.env` or `.dev.vars` files**, anywhere in the repository, even
  outside the site directory. `.example` files are fine.
- **Node pinned** in `.nvmrc` or `.node-version`, at 22.12.0 or later (Astro
  7's floor). A pin that isn't an exact `major.minor.patch` (a bare `24`, or
  `24.21`) warns: pin the exact version, the same as `NODE_VERSION` in Workers
  Builds, so CI and deploys agree.
- **Tailwind 4 without a leftover JS config.** A `tailwind.config.*` file beside
  Tailwind 4 or later warns, unless a stylesheet in `src` loads it with
  `@config`: Tailwind 4 reads its theme from CSS (`@theme`) and ignores the file.
- **No workflow pushes to `main`.** Pushing to `main` skips the PR and its
  checks. There is no exemption; a bot opens a PR like anyone else.
- **Lighthouse reports stay private.** Temporary public storage fails.
- **One dependency bot.** Dependabot and Renovate together warn: every update
  would arrive twice.

**Delegated to web-baseline** (v4). A site that runs the web-baseline standard
says so, and Ship Gate stops running a source guard web-baseline's own
`conform:check` enforces without exception, so the check has one owner:

```json
"standard": "web-baseline",
"checks": { "postBuild": ["conform:check"] }
```

with `"conform:check": "node scripts/standard/conform.mjs --ci --final"` in
`package.json`. The contract check fails when neither `checks.preBuild` nor
`checks.postBuild` lists `conform:check` (the scans stage and the Workers Builds
fast stage run no browser phase), or when its script is not the conform call
alone: `node scripts/standard/conform.mjs` with `--final` (`--ci` alone enforces
only the run's current phase), no `--report` (it makes conform exit 0), and
nothing chained after it (`|| true`, `; exit 0`, `&& …`). Only
`node-pin` is delegated: web-baseline pins the portfolio's Node line, and no
recorded deviation can waive it. The other overlaps stay Ship Gate guards,
because a deviation (`docs/baseline/deviations.json`) can accept them in
web-baseline: `tailwind-config` (a forbidden path), `posthog-secrets` and the
PostHog layout wiring (required content). `env-file` is never delegated: a
committed secret is never exemptible. The log names the skipped guard. This is
not an exemption: the check still runs, inside this gate, as one of the site's
checks.

The contract check also refuses any script CI runs that writes to production:
`build`, `check`, `lint`, `test`, `preview`, the install scripts `npm ci` runs
(`preinstall`, `install`, `postinstall`, `prepare`) and site checks. Production
writes are `wrangler deploy`/`secret`/`versions deploy`, R2 or KV writes,
`--remote`, remote migrations, `git push` and IndexNow submissions. It follows
the `pre`/`post` scripts npm runs around each one, calls through `npm`, `pnpm`,
`yarn`, `run-s`, `run-p` and `npm-run-all` (globs included), and reads the Node
and shell files a script starts, with their comments stripped first: a JSDoc
line or `# …` comment that names `wrangler deploy` is prose, not a command
(`/* … */` and `//` comments in Node files, but never the `//` of a URL or
anything inside a string; whole-line and trailing ` #` comments in shell
files). So `"verify": "npm run deploy"`,
`"postbuild": "node scripts/ping-indexnow.mjs"` and `execSync('wrangler deploy')`
in a Node file are caught too. CI builds every PR; a
merge gate must be read-only.

### Guard exemptions

A site that breaks a guard today can adopt the gate now and fix it on a
deadline:

```json
"guardExemptions": [
  { "guard": "node-pin", "reason": "Node upgrade lands with the Astro bump",
    "restoreBy": "2026-11-30" }
]
```

The guard then warns on every run instead of failing, until `restoreBy`, when
the build fails again. Core guards: `node-pin`, `public-lighthouse`. Policy
guards, exemptible only when the site uses the policy:

- `posthog-server-only`: `posthog-client` (SDK, snippet, direct use outside
  server paths, client bundle, browser calls), `posthog-public-var`,
  `posthog-us-host` and `posthog-env-tag`
- `posthog-hybrid`: `posthog-missing` (no browser init, or a page without it),
  `posthog-server` (`posthog-node` missing or outside server paths),
  `posthog-csp`, `posthog-secrets` (`secrets.required` incomplete), `posthog-public-var`, `posthog-us-host` and `posthog-env-tag`
- `tags-via-zaraz`: `direct-tags`
- `turnstile-forms`: `turnstile`
- `workers-builds-only`: `pages-config` and `cloudflare-in-workflows`
- `market-cn`: `blocked-in-cn`
- `consent-before-tracking`: `consent`
- `analytics-always-on`: no guards of its own; it relies on `tags-via-zaraz`'s
  `direct-tags`, the `consent` check, and `posthog-hybrid`'s guards

Never exemptible: a committed env file, a workflow pushing to `main`, and (with
`posthog-server-only` or `posthog-hybrid`) a hard-coded PostHog key.

## Site configuration

`ship-gate.config.json` in the site directory:

| Field | Default | Meaning |
|---|---|---|
| `siteUrl` | required | Production origin, e.g. `https://example.com` |
| `pages` | required | One path per key template: home, service or product, contact, article |
| `policies` | `[]` | Stack policies this site follows; see Stack policies |
| `standard` | none | `"web-baseline"`: hands `node-pin` to web-baseline's `conform:check` (Guards → Delegated to web-baseline); `conform:check` must be listed in `checks.preBuild` or `checks.postBuild` and be the conform call alone (`node scripts/standard/conform.mjs … --final`, no `--report`, nothing chained after it) |
| `allowedOrigins` | `[]` | With `first-party-only`: third-party https origins the site may load, e.g. `"https://challenges.cloudflare.com"` |
| `formPages` | `[]` | Every page with a public form (the `turnstile-forms` policy checks the widget there) |
| `smokePaths` | `/`, `/robots.txt`, `/sitemap-index.xml` | Checked on production after deploy |
| `server` | `static` | `static` serves the built files (handles `dist/client` from the Cloudflare adapter); `preview` runs the site's Worker with `npm run preview`, local bindings only (see The gate → Pages rendered on request) |
| `onDemand.signInPath` | none | With `"server": "preview"`: where a gated page redirects a visitor without a session, e.g. `"/signin/"` |
| `distDir` | `dist` | The build output folder |
| `lighthouseUrls` | same as `pages` | A list of paths, or `"all"` for every indexable page the build emits (one URL per route on pull requests) |
| `e2ePages` | same as `pages` | Pages for smoke, axe, reflow and CSP; a list or `"all"` |
| `lighthouseBlockedUrls` | `[]` | Extra URL patterns to block during Lighthouse, e.g. `"*/relay/*"` |
| `structure` | `{ "titleMax": 75 }` | Title and description bands: `titleMin`, `titleMax` (≤ 75), `descMin`, `descMax` |
| `copyAllowlist` | `[]` | Exact strings the placeholder scan allows, e.g. `"[Your Name]"` |
| `securityHeaders` | see Browser checks | Headers the home page must send; add to the list, never remove |
| `reflowWidths` | `[320, 360, 390]` | Narrow widths for the reflow check; must include 320 |
| `keyboard` | `warn` | `error` makes keyboard findings fail the gate |
| `consentEssentialCookies` | `[]` | With `consent-before-tracking`: cookie names that are strictly necessary and may be set before consent |
| `checks.preBuild` | `[]` | npm script names to run before the build (`test` already runs if present) |
| `checks.postBuild` | `[]` | npm script names to run against the built output |
| `checks.browser` | `[]` | npm script names run against the served build; they get `SHIP_GATE_BASE_URL` and `BASE_URL`, and use the site's own Playwright |
| `guardExemptions` | `[]` | See Guard exemptions |
| `discoveryOverrides` | `[]` | Raise or lower a discovery rule; see Discovery scan |
| `discovery.sitemap` | from `robots.txt`, else `/sitemap-index.xml` or `/sitemap.xml` | The sitemap's path |
| `discovery.ignoreLinks` | `[]` | Path prefixes the Worker serves rather than the static build, e.g. `"/api/"`; the link check skips them |
| `discovery.aiTraining` | `"block"` | `"block"`: AI training crawlers must be disallowed. `"reserve"`: they may fetch, but the group governing each must say `Content-Signal: ai-train=no`. `"allow"`: they must not be disallowed. See Discovery scan |
| `discovery.searchCrawlers` | `[]` | Crawler tokens that must reach every indexable page besides Googlebot and bingbot, e.g. `"Baiduspider"`, `"Yeti"` |
| `python` | none | `{ "version": "3.11", "packages": ["fonttools"] }` for Python checks |
| `posthog.embed` | `"snippet"` | With `posthog-hybrid`: `"snippet"` (the inline loader from PostHog's Astro guide) or `"npm"` (`posthog-js` bundled) |
| `posthog.cookieless` | `"on_reject"` | With `posthog-hybrid`: `"on_reject"`, `"always"` or `"off"`; must match `cookieless_mode` in the options file |
| `posthog.apiHost` | `"https://eu.i.posthog.com"` | With `posthog-hybrid`: EU Cloud, or a same-origin proxy path such as `"/ph"` (the proxy template's default) |
| `turnstileEnv` | `PUBLIC_TURNSTILE_SITE_KEY`, `TURNSTILE_SECRET_KEY` | With `turnstile-forms`: env names that receive Cloudflare's always-pass test keys |
| `thresholdOverrides` | `[]` | See below |

Site checks are npm script names only, never raw commands. A check that needs
arguments gets its own script, e.g. `"lastmod:check": "node scripts/gen-lastmod.mjs --check"`.

## Threshold overrides

A site may make any standard **stricter** with no reason needed:

```json
"thresholdOverrides": [
  { "audit": "categories:performance", "level": "error" },
  { "audit": "categories:accessibility", "minScore": 1 },
  { "audit": "categories:best-practices", "minScore": 1 }
]
```

A site may make one **looser** only with a reason and a restore date:

```json
"thresholdOverrides": [
  { "audit": "largest-contentful-paint", "maxNumericValue": 5000,
    "reason": "Hero video pending re-encode", "restoreBy": "2026-12-31" }
]
```

The gate rejects a loosening with no reason, one past its restore date, one
that changes nothing, and any audit not in the standard. An expired override
fails the build until the standard is restored or the override is renewed.
The v1 form `{ "category": "performance", ... }` is still accepted.

## One-time setup of this repo

1. **Make it public** (v3.10.0) so sites, Workers Builds and Dependabot read it
   with no token. Settings → Danger zone → Change visibility. While it was
   private, sites needed this instead:
   **Allow the site repos to use it**.
   Settings → Actions → General → Access → *Accessible from repositories
   owned by* this account or organisation. Without this, every site's `verify`
   fails to download the action.
2. **Protect `main`.** Settings → Rules → Rulesets: require a pull request,
   require the `self-test` check, block force pushes and deletions. Settings →
   General: turn on **Allow auto-merge** and **Automatically delete head
   branches**, so a green PR merges itself and its branch goes away.
3. **Releases are automatic.** The `release` job in `self-test.yml` publishes
   the tag and GitHub release for the newest `CHANGELOG.md` version on the first
   green push to `main` that carries it (see Changing Ship Gate). Nothing to do
   by hand; site templates pin these tags. If a push run was cancelled before
   it released, run the Self-test workflow on `main` by hand (Actions → Self-test
   → Run workflow). It re-runs every check, then publishes the missing release.
   Never create a release tag by hand: only green commits are tagged.

## What stays in the site repo

Checks about one brand or one site's content stay in the site repo and run
through `checks`: brand-token contrast, font glyph coverage, design-drift
scans, copy canon, price wording, voice lint, image budgets, motion and
navigation scripts. Ship Gate never learns a brand's name, colours or voice.
(`docs/portfolio-ci-audit-2026-09-24.md` is the dated audit of the first
portfolio that adopted the gate, kept as history.)

Never in the gate, whatever the site: deploys, `wrangler` against production,
remote D1 migrations, R2 or KV writes, Worker secrets, IndexNow submissions,
content syncs that commit, and paid API calls. Checks against production
belong in `post-deploy.yml` or a scheduled workflow.

## AI-native SDLC

Ship Gate works the way Anthropic's *AI-Native SDLC Playbook* describes (Louis
Claxton, Anthropic):
- each stage commits an artifact the next stage reads;
- guardrails run as code;
- Claude works up to the production gate and never past it.

The sites get the same playbook from **web-baseline**: `docs/intent/`,
`REVIEW.md`, `.claude/` hooks, agents and skills, `maintain-loop.yml`,
`revert-on-red.yml` and `critical-gate.yml`. Those are web-baseline's standard
files, so the caller templates here never ship them.

Ship Gate follows web-baseline's rules too:
- the same layout (`docs/intent/`, a `TALLY:` line in `REVIEW.md`);
- **no model in CI and no Anthropic key**. Review, failed-run triage and evals
  are cloud-session work. Self-test fails if a workflow or action calls Claude.

| Play | In Ship Gate (v4.0.0) |
|---|---|
| Plan, Design, Build: `intent.md`, `spec.md`, `plan.md` | `docs/intent/<date>-<name>/`, from `_template/`. `plan.md` is committed before code and updated with it |
| Build: `CLAUDE.md` | Commands with their healthy output, how a change starts, conventions, and "Things Claude gets wrong" |
| Build: hooks as guardrails | `.claude/settings.json` wires three hooks: `guard-bash.sh`, `protect-tests.sh` and `lint-shell.sh`. `protect-tests.sh` asks before an existing test in `.claude/protected-tests.txt` changes, through an edit or a shell command such as `sed -i`, a redirect or `rm`. `lint-shell.sh` runs ShellCheck on edit |
| Build: subagents | `verifier` runs the checks and reports. `reviewer` runs the `REVIEW.md` passes, and adversarially on a risky change. Neither edits anything |
| Test: feedback loop | `self-test`, ShellCheck, the README check and the fixture suite, all run before a task is done |
| Test: evals | `evals/*.json` are real Ship Gate tasks with deterministic checks. `bash evals/run.sh` runs them in a cloud session when `CLAUDE.md`, `REVIEW.md` or `.claude/` change, and the pass rate must reach `evals/threshold` |
| Deploy: PR review | The `reviewer` subagent runs before the first push, and the push waits for `TALLY: important=0`. Codex reviews the PR. `CODEOWNERS` names the approver |
| Deploy: hooks as approval gates | `guard-bash.sh` blocks pushes to main (including a bare `git push origin` while on main), force pushes (including combined short flags such as `-fu`), `--no-verify`, tags (with or without a `v`, and pre-release tags such as `v1.2.3-rc.1`), releases and `gh pr merge --admin`. Heredoc bodies and message flags are text, not commands; `<<` starts a heredoc only outside quotes, arithmetic, `${ }` and array subscripts, with a plain word; the rest of its line is still checked, and a heredoc that never ends is checked as commands. It also blocks wrangler production writes (`wrangler versions secret put` included) and creating or deleting Cloudflare buckets, namespaces and databases. Only the release job tags |
| Deploy: CI/CD | A red run is fixed from a cloud session, as on the sites (`/babysit-pr`) |
| Maintain: closing the loop | `ci-health.yml` runs `ci-health/` (`scripts/ci-health.mjs`) weekly: control bands over Self-test |

**CI health.** `scripts/ci-health.mjs` is deterministic and unit tested
(`test/ci-health.test.mjs`). It reads the last 30 completed runs and takes the
mean and σ of the earlier ones as the baseline (σ at least 0.5 min). It then
applies:
- Western Electric rule 1: one of the latest 3 runs beyond 3σ;
- Western Electric rule 2: two of the latest 3 beyond 2σ;
- a near-timeout rule: a run within 20% of the job timeout (a `timed_out` run counts as a failure too);
- a failure-rate band: the latest 10 runs against the rest, beyond 3 binomial σ and at least 30%.

Tier 1 logs. Tier 2 and 3 open one issue, or comment on the open one, written as
an `intent.md`. A cloud session then diagnoses the issue read-only. No model runs
in the workflow.

Any repo can call it. The job needs `permissions: { actions: read, issues: write }`:

```yaml
- uses: pauljosephdp/Ship-Gate/ci-health@v4.2.1
  with:
    workflow: ci.yml        # the workflow to watch
    timeout-minutes: 30     # its job timeout
    event: pull_request     # only runs of this event (push for a main-only workflow)
```

On the sites' real run history the bands flag Playway, with three runs at
27.8–30.4 minutes, and pass Cocoon and MinuJoseph. web-baseline's
`maintain-loop.yml` already bands the CI failure rate, but not CI duration. The
duration bands are proposed to web-baseline, alongside adopting this release.

**Not adopted, on purpose.**
- **Rollback rehearsal in staging.** The sites deploy production only, and
  `workers-builds-only` keeps Cloudflare tokens out of workflows. Instead,
  Ship Gate's `self-test` exercises the rollback path (`SHIP_GATE_ROLLBACK=1`)
  against a stub `wrangler` on every change, and web-baseline's
  `revert-on-red.yml` is the runbook.
- **Account-admin steps.** Org-wide managed settings, Claude Tag and
  OpenTelemetry export are set at the account level, outside this repo.

## Adopting it in a site repo

1. Copy `templates/caller/` into the repo. The workflows and `dependabot.yml`
   go at the repo root; `ship-gate.config.json` goes in the site directory. Add
   `gitignore-additions.txt` to the site's `.gitignore`.
2. If the site is not at the repo root, set `working-directory` in both
   workflow files and the npm `directory` in `dependabot.yml`.
3. Delete what Ship Gate now owns: old kit copies (`scripts/guards.sh`,
   `scripts/check-dist.sh`) and the site's own `lighthouserc.*`. Move any
   stricter Lighthouse thresholds into `thresholdOverrides` first.
4. Move the site's existing CI checks into `checks`, then delete the old
   workflow steps they replace. Keep scheduled operational workflows (IndexNow,
   content sync) as they are, unless a guard flags them.
5. Fill in `pages`, and `policies` if the site follows any stack policy
   (`formPages` too with `turnstile-forms`).
6. Make the site discoverable, or the discovery scan lists what is missing: a
   `robots.txt` with a `Sitemap:` line, a sitemap (`@astrojs/sitemap`), one
   canonical, Open Graph tags and `lang` in the base layout, and Organization or
   Person JSON-LD on the home page. Run the scan in a Claude Code cloud
   session (below) before the first PR.
7. Keep the standard script names `check` and `build`, and `preview` if
   `server` is `preview`. Ship Gate installs its own Playwright, axe and
   Lighthouse CI; the site needs none of them for the gate.
8. Pin Node 22.12.0 or later in `.nvmrc` or `.node-version`, and set the same
   `NODE_VERSION` build variable in Workers Builds.
9. Add the build-time markers to `astro.config.mjs`:
   ```js
   vite: {
     define: {
       __BUILD_SHA__: JSON.stringify(process.env.WORKERS_CI_COMMIT_SHA ?? 'local'),
       __DEPLOY_ENV__: JSON.stringify(
         process.env.WORKERS_CI_BRANCH === 'main' ? 'production'
           : process.env.WORKERS_CI ? 'preview' : 'local'),
     },
   },
   ```
   Declare both in `src/env.d.ts` and put
   `<meta name="build-sha" content={__BUILD_SHA__} />` in the base layout
   `<head>`. With `posthog-server-only`, also add `environment: __DEPLOY_ENV__`
   to every event in `src/lib/server/analytics.ts`; the wrapper must send
   nothing when `POSTHOG_API_KEY` is absent.
   With `posthog-hybrid`, copy `templates/caller/posthog/` and follow PostHog in
   the browser and on the server.
10. With `posthog-server-only` or `posthog-hybrid`, in the site's PostHog project, add *`environment` is not `production`* to
   the internal and test account filter, applied by default.
11. Ruleset on the site's `main`: require a pull request, require the `verify`
    check (only that, with production-only delivery; a site that builds previews
    and sets `skip-fast: true` also requires "Workers Builds: <worker>", the fast
    stage `skip-fast` relies on), block force pushes and deletions. Leave "require
    the branch to be up to date" off: with it, every push to `main` stalls
    each open auto-merge until someone updates the branch and `verify` runs
    again. The post-deploy check and the rollback catch the rare break that
    two separately green PRs make together. Required approvals: 0 while one
    person is the only committer.
12. Workers Builds: production branch `main`, non-production branch builds
    **off** (production-only delivery; turn them on, with preview URLs, only for a
    site that uses `skip-fast: true`). Then set the build command and deploy
    command as in "Where the gate runs", plus, with previews on, the build variable
    `SHIP_GATE_REQUIRE_FAST=1` (needed for `skip-fast`) and, to roll back on a
    failed post-deploy check, `SHIP_GATE_ROLLBACK=1` with the optional
    `AUTOMATION_TOKEN` build secret.
13. Turn on secret scanning, push protection and Dependabot alerts.
14. Nothing to do for Dependabot: Ship Gate is public (v3.10.0), so the
    template's `dependabot.yml` sees its release tags without a registry or a
    token. A site still carrying a `ship-gate` registry and a
    `SHIP_GATE_READ_TOKEN` Dependabot secret can drop both when it next
    re-copies the template.
15. Let routine Dependabot bumps merge themselves. Turn on Settings → General → **Allow
    auto-merge** and **Automatically delete head branches**. `dependabot-auto-merge.yml` then queues each Dependabot PR
    that raises the Ship Gate pin by a minor or patch version, and each npm PR
    whose update type is patch (`gh pr merge --auto --squash`); it merges when
    `verify` passes. A major Ship Gate release, a group that also carries
    another action's major, and npm minor and major updates wait for a person.
    Add an `AUTOMATION_TOKEN` secret under **Dependabot** secrets (a workflow
    started by Dependabot cannot read Actions secrets) so the merge starts
    `main`'s own workflows; without it the workflow token queues the merge, and
    with an expired or under-scoped token the step fails and the PR stays open. The workflow runs on `pull_request_target` from
    `main` and never checks out the PR. The ruleset does not require an up-to-date
    branch (step 11), so a bump merges even after `main` moved. If the site's ruleset allows
    only merge commits, change `--squash` to `--merge`.

Claude Code prompt for steps 1–9:

> Adopt Ship Gate v4.2.1 in this repo following pauljosephdp/Ship-Gate README
> "Adopting it in a site repo", steps 1–9. Carry every existing CI check into
> `checks` rather than dropping it. Run `npm run check` and `npm run build`
> in the session, then the discovery scan, and fix or list every failure. Open a PR
> titled "chore: adopt ship gate v4.2.1". Do not change deploy configuration
> or Cloudflare settings.

Run the discovery scan in a Claude Code cloud session after `npm run build`, from the site directory,
with a checkout of Ship Gate beside it:

```sh
node ../Ship-Gate/scripts/prepare.mjs after-build && node ../Ship-Gate/scripts/check-discovery.mjs
```

## Changing Ship Gate

Every change goes through a PR to this repo, and `self-test` must pass.
`scripts/self-test.sh` builds fixture sites at run time and proves each guard,
config rule, scan, server behaviour and generated Lighthouse setting still fires
on bad input and passes on good input. Add a case there for every new rule. It
also runs the template unit tests (`node --test test/*.test.mjs`, which import
the `.ts` templates through Node 22's type stripping).

The `fixture` jobs then run the whole action, end to end, against
`test/fixture-site` (a tiny Astro site) and against copies broken one way each
by `test/break-fixture.sh`: missing alt text, a too-wide element, a CSP
violation, a dead redirect, two `h1`s, a directly loaded tag, an AI search
crawler blocked in `robots.txt`, invalid JSON-LD, an Arabic page without
`dir="rtl"`, a Google Fonts stylesheet (`market-cn`), a link with its focus
ring removed, a tracking cookie before consent, PostHog missing from some pages
or blocked by the CSP (`posthog-hybrid`). The conforming
run, one that shows a site file named after a tracking vendor, and
`analytics-always-on` (the fixture switched to `posthog-hybrid` plus the consent
bridge, built from `templates/caller/posthog/` with `posthog-js` and
`posthog-node` installed at the versions `break-fixture.sh` pins) must pass;
each broken run must fail on the check that owns the fault (`test/expect-gate.sh`).
Each variant stops at the stage that owns its fault (`expect-gate.sh --stage`),
passed as the action's `stage` input, so every fixture run exercises the same
input the caller template uses for drafts: `scans` variants stop after the
post-build scans, `browser` variants skip Lighthouse, and only the conforming
run does everything. Skipped checks read "➖ not run" in the summary, and
`expect-gate.sh` asserts that too. Fixture runs upload no reports; the
summary table in the log is what `expect-gate.sh` reads. Three jobs share the variants,
`fixture (browser)`, `fixture (scans)` and `fixture (worker)` (the Worker fixture,
whose variants are named `worker-*`); a new variant goes in a free `vN`
slot, and `self-test` fails until it has an expectation, a stage and a slot.
The fixture jobs exercise the verify action only, so they run when a change
touches it: `action.yml`, `scripts/` (not `self-test.sh`, `release.sh`,
`check-readme.sh` or the post-deploy `check-*-live.mjs`), `e2e/`, `tools/`,
`test/`, the Playwright and Lighthouse configs, or `self-test.yml`. Pull
requests skip them while in draft and when they touch none of those (docs,
`post-deploy/`, `templates/`). A push to `main` skips them when it touches none
of those since the previous `main` commit, or when its pull request already
passed both fixture jobs on the exact same tree (each passing job uploads a
`fixtures-passed-<tree>-<group>` artifact); if `main` moved in between, or on
a manual run, everything runs.
Within a fixture job, only the first variant installs. `break-fixture.sh` keeps
the fixture's and the test tools' `node_modules`, and the action, again only
from this repo's own checkout, reuses them: no `npm ci`, no npm or Playwright
cache restore. Sites always install from scratch.

Open a PR as a draft and push to it freely: only `self-test` runs (about a
minute). Mark it ready for review once the work is final; the fixture jobs
then run once. Ship Gate's own `.github/dependabot.yml` groups each ecosystem's
updates into one PR and does not rebase open PRs when `main` moves, since each
push to a Dependabot PR runs the whole suite. Comment `@dependabot rebase` on
one that conflicts.

**README.md stays current.** `scripts/check-readme.sh` runs in `self-test` and
fails when:
- a PR changes what Ship Gate does (`action.yml`, `post-deploy/`, `scripts/`,
  `e2e/`, `templates/`, `tools/`, workflows) without changing this README;
- a version this README or the caller templates tell sites to pin is not the
  newest `CHANGELOG.md` version.

Changes to tests, `CLAUDE.md`, `CHANGELOG.md` and `docs/` alone need no README
change.

Every PR that should ship adds a section at the top of `CHANGELOG.md`, headed
`## vX.Y.Z — YYYY-MM-DD`. When the PR merges and `self-test` passes on
`main`, with every `fixture` job passed there or on the same tree in the PR, the `release` job (`scripts/release.sh`)
creates the tag and a GitHub release with that section as its notes. A version
already released, or a heading marked `(not released)`, publishes nothing (the
`release` job does not even start a runner), so
a PR that changes only docs or CI can leave the changelog alone. A red `main`
never releases. Choose the version by its effect on site repos:

- **Major** (v2.0.0): a site must change something to stay green. A new failing
  guard, a new required script, a stricter standard.
- **Minor** (v1.2.0): new warnings, new optional config, new checks that a
  conforming site already passes.
- **Patch** (v1.1.1): fixes that make no conforming site fail.

Dependabot then opens a PR in each site repo (monthly), and that PR
runs through the site's own `verify` before merging. Minor and patch bumps
merge themselves once `verify` passes (step 15); a major waits for a person.
A bad release fails on one PR instead of breaking every site at once.

## Out of scope

Some items on common SEO and GEO checklists are not checked by the gate. Each
is left out for a reason:

- **Content quality for AI answers:** self-contained "answer island"
  paragraphs, statistics density, expert quotes, fluency, keyword density.
  These are editorial judgements. A heuristic would fail good pages, and no
  search or AI vendor documents a threshold for them. Keep them in editorial
  review, or in a site's own `checks`.
- **WAF and bot management:** allowlisting AI crawlers' published IP ranges,
  reverse-DNS verification, rate-limit exceptions, blocking crawlers that send
  no user agent. These live in the CDN, where a CI runner can't see them.
  Post-deploy catches the symptom (403/429 to a plain request). On Cloudflare,
  allow verified bots in bot management and rate-limiting rules rather than
  matching user-agent strings, which anyone can spoof.
- **Legal and regional compliance:** prohibited content, VAT logic, ICP
  licensing, privacy-policy accuracy.
- **Accessibility overlays:** text-to-speech toggles, contrast widgets and
  reading guides are not WCAG conformance. The gate tests the page itself
  (axe, keyboard, reflow).
- **IndexNow submission:** a write to a search engine. The contract forbids it
  in the gate; keep it in a scheduled workflow.
- **Live behaviour** (v4): field Core Web Vitals, crawler rules and headers as
  production serves them, Markdown negotiation, Zaraz, Search Console data. They
  need production over time, not one build: website-audit owns them, reading the
  same `standards/standards.json`.

## Open items

- **[TO CONFIRM]** `WORKERS_CI_COMMIT_SHA` and `WORKERS_CI_BRANCH` are present
  in production builds, so the post-deploy SHA check and environment tagging
  both work.
- `"server": "preview"` is proven with `@astrojs/cloudflare` only. Another
  adapter's `npm run preview` may need its own local-only settings.
- The v4 checks (the render spec, `first-party-only`, the moved-in build rules)
  are proven by `self-test` and a run of the browser suite on the fixture, but
  have no `fixture` variant yet: `test/break-fixture.sh` and `test/expect-gate.sh`
  are protected tests, so adding variants needs a person's approval.
