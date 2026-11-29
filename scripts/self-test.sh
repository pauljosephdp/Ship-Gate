#!/usr/bin/env bash
# Ship Gate self-test. Proves every guard and config rule still fires on bad input
# and stays quiet on good input. Runs on every PR to this repo; a guard that stops
# biting would otherwise let CI stay green while enforcing nothing.
#
# Fixtures are built at run time, so no key-shaped strings are ever committed.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
GUARDS="$HERE/guards.sh"
PREPARE="$HERE/prepare.mjs"
FUTURE="$(date -u -d '+90 days' +%F 2>/dev/null || date -u -v+90d +%F)"
PAST="2020-01-01"
PH="ph""c_"   # split so this file itself never matches a key pattern
PHX="ph""x_"
TK="${PH}ShipGateCiOnlyNotARealProjectKey0000000000"   # prepare.mjs's CI-only posthog-hybrid key
pass=0; failn=0
ALL_POLICIES="posthog-server-only tags-via-zaraz turnstile-forms workers-builds-only"

# A conforming site: every rule satisfied.
baseline() {
  local d; d="$(mktemp -d)"
  cd "$d" || exit 1
  git init -q
  mkdir -p src/lib/server src/pages
  echo "22.12.0" > .nvmrc
  cat > package.json <<'JSON'
{
  "type": "module",
  "scripts": { "check": "astro check", "build": "astro build", "preview": "astro preview",
               "test": "vitest run", "check:canon": "node scripts/canon.mjs",
               "migrate:local": "wrangler d1 migrations apply db --local",
               "migrate:remote": "wrangler d1 migrations apply db --remote", "deploy": "wrangler deploy" },
  "dependencies": { "posthog-node": "^5.0.0" },
  "devDependencies": { "@astrojs/check": "1" }
}
JSON
  cat > src/lib/server/analytics.ts <<'TS'
import { PostHog } from 'posthog-node';
export function track(env: { POSTHOG_API_KEY?: string }, ctx: { waitUntil(p: Promise<unknown>): void }, event: string) {
  if (!env.POSTHOG_API_KEY) return;
  const ph = new PostHog(env.POSTHOG_API_KEY, { host: 'https://eu.i.posthog.com', flushAt: 1, flushInterval: 0 });
  ph.capture({ distinctId: 'server', event, properties: { environment: __DEPLOY_ENV__ } });
  ctx.waitUntil(ph.shutdown());
}
TS
  cat > src/pages/contact.astro <<'ASTRO'
<form method="post"><div class="cf-turnstile" data-sitekey="x"></div></form>
ASTRO
  cat > src/pages/admin.astro <<'ASTRO'
<!-- turnstile-exempt: internal admin form behind Cloudflare Access -->
<form method="post"></form>
ASTRO
  echo '{ "name": "site", "main": "dist/_worker.js/index.js" }' > wrangler.jsonc
  cat > ship-gate.config.json <<JSON
{ "siteUrl": "https://example.com", "pages": ["/", "/contact/"], "formPages": ["/contact/"] }
JSON
  echo "$d"
}

commit_all() { git add -A >/dev/null 2>&1; }
# cfg JSON-FRAGMENT — a config with the required fields plus the fragment
cfg() { echo "{\"siteUrl\":\"https://example.com\",\"pages\":[\"/\"]${1:+,$1}}" > ship-gate.config.json; }
# wf NAME CONTENT — add a workflow at the repo root
wf() { mkdir -p .github/workflows && printf '%s\n' "$2" > ".github/workflows/$1"; }

# expect_guard NAME EXPECT(pass|substring) SETUP-COMMANDS...
expect_guard() {
  local name=$1 expect=$2; shift 2
  local d out code; d="$(baseline)"; cd "$d" || return
  eval "$@"; commit_all
  out="$(SHIP_GATE_EXEMPT="${EXEMPT:-}" SHIP_GATE_POLICIES="${POLICIES-$ALL_POLICIES}" bash "$GUARDS" 2>&1)"; code=$?
  check "$name" "$expect" "$code" "$out"
  rm -rf "$d"
}

expect_prepare() {
  local name=$1 expect=$2; shift 2
  local d out code; d="$(baseline)"; cd "$d" || return
  eval "$@"
  out="$(GITHUB_ENV= SHIP_GATE_DIR="$d/.sg" node "$PREPARE" verify 2>&1)"; code=$?
  check "$name" "$expect" "$code" "$out"
  rm -rf "$d"
}

check() {
  local name=$1 expect=$2 code=$3 out=$4
  if [ "$expect" = "pass" ]; then
    if [ "$code" -eq 0 ]; then ok "$name"; else bad "$name" "expected pass, got exit $code" "$out"; fi
  elif [[ "$expect" == has:* ]]; then
    if [ "$code" -eq 0 ] && grep -qF -- "${expect#has:}" <<<"$out"; then ok "$name"
    else bad "$name" "expected a pass whose output contains: ${expect#has:} (exit $code)" "$out"; fi
  elif [[ "$expect" == nowarn:* ]]; then
    if [ "$code" -eq 0 ] && ! grep -F -- "${expect#nowarn:}" <<<"$out" | grep -q '::warning::'; then ok "$name"
    else bad "$name" "expected a pass without a warning containing: ${expect#nowarn:} (exit $code)" "$out"; fi
  elif [[ "$expect" == warn:* ]]; then
    if [ "$code" -eq 0 ] && grep -F -- "${expect#warn:}" <<<"$out" | grep -q '::warning::'; then ok "$name"
    else bad "$name" "expected a pass with a warning containing: ${expect#warn:} (exit $code)" "$out"; fi
  else
    if [ "$code" -ne 0 ] && grep -qF -- "$expect" <<<"$out"; then ok "$name"
    else bad "$name" "expected failure containing: $expect (exit $code)" "$out"; fi
  fi
}
ok()  { echo "  ✓ $1"; pass=$((pass+1)); }
bad() { echo "  ✗ $1 — $2"; echo "$3" | sed 's/^/      /'; failn=$((failn+1)); }

echo "Guards"
expect_guard "conforming site passes"             pass ":"
expect_guard "client SDK in package.json"         "Client PostHog SDK"        "sed -i 's/\"dependencies\": {/\"dependencies\": { \"posthog-js\": \"1\",/' package.json"
expect_guard "client snippet"                     "Client-side PostHog snippet" "echo 'posthog.init(\"x\")' > src/pages/snippet.js"
expect_guard "PUBLIC_ PostHog variable"           "PUBLIC_ prefix"            "echo 'const k = import.meta.env.PUBLIC_POSTHOG_KEY' > src/pages/k.ts"
expect_guard "US PostHog host"                    "US host"                   "sed -i 's#eu.i.posthog.com#us.i.posthog.com#' src/lib/server/analytics.ts"
expect_guard "hard-coded PostHog key"             "Hard-coded PostHog key"    "echo \"const k = '${PH}abcdefghijklmnopqrstuvwxyz0123'\" > src/lib/server/key.ts"
expect_guard "posthog-node outside server paths"  "outside server paths"      "mkdir -p src/components && echo \"import { PostHog } from 'posthog-node'; __DEPLOY_ENV__; x.shutdown()\" > src/components/w.ts"
expect_guard "events not tagged with environment" "__DEPLOY_ENV__"            "sed -i 's/environment: __DEPLOY_ENV__/environment: \"x\"/' src/lib/server/analytics.ts"
expect_guard "GTM loaded directly"                "Third-party tag"           "echo '<script src=\"https://www.googletagmanager.com/gtm.js?id=GTM-X\"></script>' > src/pages/gtm.astro"
expect_guard "form without Turnstile"             "without Turnstile"         "echo '<form method=\"post\"></form>' > src/pages/signup.astro"
expect_guard "committed env file"                 "Env/secret file committed" "echo 'A=1' > .env"
expect_guard "env file outside the site folder"   "Env/secret file committed" "echo 'A=1' > .dev.vars && mkdir site && cp .nvmrc site/ && cd site"
expect_guard "Pages config instead of Workers"    "Pages config"              "echo 'pages_build_output_dir = \"dist\"' > wrangler.toml"
expect_guard "Node version not pinned"            "No .nvmrc or .node-version" "rm .nvmrc"
expect_guard ".node-version accepted"             pass                        "rm .nvmrc && echo 24.1.0 > .node-version"
expect_guard "Node below Astro 7 floor (major)"   "below Astro 7"             "echo 20 > .nvmrc"
expect_guard "Node below Astro 7 floor (minor)"   "below Astro 7"             "echo v22.11.0 > .nvmrc"
expect_guard "Node bare major warns"             "warn:not an exact version" "echo 24 > .nvmrc"
expect_guard "Node major.minor warns"            "warn:not an exact version" "echo 24.21 > .nvmrc"
expect_guard "Node exact pin, quiet"             "nowarn:not an exact version" ":"
expect_guard "turnstile: no secrets.required warns" "warn:turnstile-forms: wrangler.jsonc secrets.required lacks TURNSTILE_SECRET_KEY" ":"
expect_guard "turnstile: secret declared, quiet" "nowarn:secrets.required"   "echo '{ \"name\": \"site\", \"secrets\": { \"required\": [\"TURNSTILE_SECRET_KEY\"] } }' > wrangler.jsonc"
expect_guard "turnstile: no widget, no warning"  "nowarn:secrets.required"   "rm src/pages/contact.astro"
POLICIES="posthog-server-only" \
expect_guard "turnstile: policy off, no warning" "nowarn:secrets.required"   ":"
expect_guard "Tailwind 4 with legacy config"     "warn:tailwind.config.js sits beside Tailwind 4" "sed -i 's/\"posthog-node\": \"^5.0.0\"/\"posthog-node\": \"^5.0.0\", \"tailwindcss\": \"^4.3.3\"/' package.json && echo 'export default {}' > tailwind.config.js"
expect_guard "Tailwind 4 config via @config"     "nowarn:tailwind.config"    "sed -i 's/\"posthog-node\": \"^5.0.0\"/\"posthog-node\": \"^5.0.0\", \"tailwindcss\": \"^4.3.3\"/' package.json && echo 'export default {}' > tailwind.config.js && mkdir -p src/styles && echo '@config \"../../tailwind.config.js\";' > src/styles/global.css"
expect_guard "Tailwind 3 config, quiet"          "nowarn:tailwind.config"    "sed -i 's/\"posthog-node\": \"^5.0.0\"/\"posthog-node\": \"^5.0.0\", \"tailwindcss\": \"3.4.17\"/' package.json && echo 'export default {}' > tailwind.config.js"
# "standard": "web-baseline" delegates node-pin only; the hooks for other guards do not exist, so
# naming them in SHIP_GATE_DELEGATED changes nothing.
SHIP_GATE_DELEGATED="node-pin" \
expect_guard "delegated: Node pin is conform:check's" "has:Guard node-pin: checked by the site's standard" "rm .nvmrc"
SHIP_GATE_DELEGATED="env-file node-pin" \
expect_guard "never delegated: committed env file"   "Env/secret file committed" "echo 'A=1' > .env"
SHIP_GATE_DELEGATED="tailwind-config node-pin" \
expect_guard "not delegated: Tailwind config (deviation-exemptible)" "warn:tailwind.config.js sits beside Tailwind 4" "sed -i 's/\"posthog-node\": \"^5.0.0\"/\"posthog-node\": \"^5.0.0\", \"tailwindcss\": \"^4.3.3\"/' package.json && echo 'export default {}' > tailwind.config.js"
SHIP_GATE_DELEGATED="node-pin" \
expect_guard "delegated: push to main still fails"  "pushes to main"           "wf auto.yml '      - run: git push origin HEAD:main'"
expect_guard "Clarity loaded directly"            "Third-party tag"           "echo '<script src=\"https://www.clarity.ms/tag/abc\"></script>' > src/pages/c.astro"
expect_guard "Clarity hosts in CSP allowed"      pass                        "mkdir -p public && printf '/*\\n  Content-Security-Policy: script-src '\\''self'\\'' https://www.clarity.ms https://scripts.clarity.ms\\n' > public/_headers"
expect_guard "tag host in _headers comment"      pass                        "mkdir -p public && printf '/*\\n# google-analytics.com was removed when GA4 moved to Zaraz\\n  X-Frame-Options: DENY\\n' > public/_headers"
expect_guard "Clarity host in prose allowed"     pass                        "echo '<p>Clarity reports to <a href=\"https://www.clarity.ms/\">www.clarity.ms</a>.</p>' > src/pages/legal.astro"
expect_guard "GA loaded directly, _headers ok"   "Third-party tag"           "mkdir -p public && printf '/*\\n  Content-Security-Policy: script-src https://www.clarity.ms\\n' > public/_headers && echo '<script src=\"https://www.google-analytics.com/analytics.js\"></script>' > src/pages/ga.astro"
expect_guard "HubSpot tracking loaded directly"   "Third-party tag"           "echo '<script src=\"https://js.hs-scripts.com/1.js\"></script>' > src/pages/h.astro"
expect_guard "workflow pushes to main"            "pushes to main"            "wf auto.yml '      - run: git push origin HEAD:main'"
expect_guard "workflow pushes a feature branch"   pass                        "wf ok.yml '      - run: git push origin HEAD:feature/x'"
expect_guard "workflow holds Cloudflare token"    "Cloudflare API token"      "wf s.yml '          CLOUDFLARE_API_TOKEN: \${{ secrets.CLOUDFLARE_API_TOKEN }}'"
expect_guard "workflow runs wrangler deploy"      "Cloudflare API token"      "wf d.yml '      - run: npx wrangler@4 deploy'"
EXEMPT=cloudflare-in-workflows \
expect_guard "Cloudflare token under an exemption" pass                       "wf s.yml '          CLOUDFLARE_API_TOKEN: x'"
EXEMPT=push-to-main \
expect_guard "push to main is never exempt"       "pushes to main"            "wf auto.yml '      - run: git push origin HEAD:main'"
EXEMPT=posthog-key \
expect_guard "hard-coded key is never exempt"     "Hard-coded PostHog key"    "echo \"const k = '${PH}abcdefghijklmnopqrstuvwxyz0123'\" > src/lib/server/key.ts"
EXEMPT="posthog-client direct-tags" \
expect_guard "client PostHog + GTM under exemption" pass                     "sed -i 's/\"dependencies\": {/\"dependencies\": { \"posthog-js\": \"1\",/' package.json && echo '<script src=\"https://www.googletagmanager.com/gtm.js?id=GTM-X\"></script>' > src/pages/gtm.astro"
expect_guard "HubSpot form embed allowed"        pass                          "echo '<script src=\"https://js-eu1.hsforms.net/forms/embed/1.js\"></script>' > src/pages/f.astro"
expect_guard "HubSpot embed, region variable"    pass                          "echo 'const s = \\\`https://js-\${region}.hsforms.net/forms/embed/1.js\\\`' > src/pages/f.ts"
expect_guard "inline GTM container id"            "Third-party tag"           "echo \"export const gtm = 'GTM-M7WZHXT7';\" > src/pages/site.ts"
expect_guard "public Lighthouse storage"          "public storage"            "wf lh.yml '          temporaryPublicStorage: true'"
POLICIES="" \
expect_guard "no policies: vendor choices are free" pass                        "sed -i 's/\"dependencies\": {/\"dependencies\": { \"posthog-js\": \"1\",/' package.json && echo '<script src=\"https://www.googletagmanager.com/gtm.js?id=GTM-X\"></script>' > src/pages/gtm.astro && echo '<form method=\"post\"></form>' > src/pages/signup.astro && echo 'pages_build_output_dir = \"dist\"' > wrangler.toml && wf s.yml '          CLOUDFLARE_API_TOKEN: x'"
POLICIES="" \
expect_guard "no policies: env file still fails"  "Env/secret file committed" "echo 'A=1' > .env"
POLICIES="" \
expect_guard "no policies: push to main still fails" "pushes to main"         "wf auto.yml '      - run: git push origin HEAD:main'"
POLICIES="tags-via-zaraz" \
expect_guard "one policy on: only its guard runs" "Third-party tag"           "echo '<form method=\"post\"></form>' > src/pages/signup.astro && echo '<script src=\"https://www.clarity.ms/tag/abc\"></script>' > src/pages/c.astro"
expect_guard "Renovate and Dependabot both (warn)" pass                       "echo '{}' > renovate.json && mkdir -p .github && echo 'version: 2' > .github/dependabot.yml"
PRIVACY="mkdir -p src/content/pages && printf 'PostHog Privacy Policy: posthog.com/privacy\\n' > src/content/pages/privacy-policy.mdx"
expect_guard "privacy policy names posthog.com"   pass                        "$PRIVACY"
expect_guard "content file: ingestion host"       "outside server paths"      "$PRIVACY && echo \"<script>fetch('https://eu.i.posthog.com/e')</script>\" >> src/content/pages/privacy-policy.mdx"
expect_guard "content file: i.posthog.com"        "outside server paths"      "mkdir -p src/content/blog && echo 'host: https://i.posthog.com' > src/content/blog/a.md"
expect_guard "content file: us-assets host"       "outside server paths"      "mkdir -p src/content/blog && echo 'https://us-assets.i.posthog.com/static/x.js' > src/content/blog/a.md"
expect_guard "content file: posthog-node import"  "outside server paths"      "mkdir -p src/content/blog && echo \"import { PostHog } from 'posthog-node'\" > src/content/blog/a.mdx"
expect_guard "content file: POSTHOG_ variable"    "outside server paths"      "mkdir -p src/content/blog && echo 'key: {import.meta.env.POSTHOG_API_KEY}' > src/content/blog/a.mdx"
expect_guard "content file: new PostHog("         "outside server paths"      "mkdir -p src/content/blog && echo 'export const p = new PostHog(k)' > src/content/blog/a.mdx"
expect_guard "content file: posthog.init"         "Client-side PostHog snippet" "mkdir -p src/content/blog && echo '<script>posthog.init(1)</script>' > src/content/blog/a.mdx"
expect_guard "posthog.com in a component fails"   "outside server paths"      "mkdir -p src/components && echo '<a href=\"https://posthog.com/privacy\">x</a>' > src/components/Footer.astro"

# posthog-hybrid: the baseline's server wrapper plus a browser component that calls posthog.init.
HYB="sed -i 's/\"dependencies\": {/\"dependencies\": { \"posthog-js\": \"1\",/' package.json && mkdir -p src/components && printf '<script>\nimport posthog from \"posthog-js\";\nposthog.init(import.meta.env.PUBLIC_POSTHOG_KEY, {});\nposthog.register({ environment: __DEPLOY_ENV__ });\n</script>\n' > src/components/PostHog.astro && echo '{ \"name\": \"site\", \"secrets\": { \"required\": [\"POSTHOG_API_KEY\"] } }' > wrangler.jsonc"
HYB_ONLY="mkdir -p src/components && printf '<script is:inline>posthog.init(key, o); posthog.register({ environment });</script>\n<!-- __DEPLOY_ENV__ -->\n' > src/components/PostHog.astro && echo '{ \"name\": \"site\", \"secrets\": { \"required\": [\"POSTHOG_API_KEY\"] } }' > wrangler.jsonc"
export SHIP_GATE_POSTHOG_EMBED=npm
POLICIES=posthog-hybrid \
expect_guard "hybrid: browser + server PostHog passes" pass                   "$HYB"
POLICIES=posthog-hybrid \
expect_guard "hybrid: no browser init"            "No posthog.init("          ":"
POLICIES=posthog-hybrid \
expect_guard "hybrid: browser events untagged"    "without registering environment" "$HYB && sed -i 's/environment: __DEPLOY_ENV__/environment: \"x\"/' src/components/PostHog.astro"
POLICIES=posthog-hybrid \
expect_guard "hybrid: npm embed without posthog-js" "posthog-js is not a dependency" "$HYB_ONLY"
SHIP_GATE_POSTHOG_EMBED=snippet POLICIES=posthog-hybrid \
expect_guard "hybrid: snippet needs no posthog-js" pass                       "$HYB_ONLY"
POLICIES=posthog-hybrid \
expect_guard "hybrid: posthog-node missing"       "posthog-node is not a dependency" "$HYB && sed -i 's/\"posthog-node\": \"^5.0.0\"//' package.json"
POLICIES=posthog-hybrid \
expect_guard "hybrid: posthog-node in a component" "outside server paths"     "$HYB && echo \"import { PostHog } from 'posthog-node'; __DEPLOY_ENV__; x.shutdown()\" > src/components/w.ts"
POLICIES=posthog-hybrid \
expect_guard "hybrid: public personal key var"    "personal key or secret"    "$HYB && echo 'const k = import.meta.env.PUBLIC_POSTHOG_PERSONAL_API_KEY' > src/pages/k.ts"
POLICIES=posthog-hybrid \
expect_guard "hybrid: US host"                    "US host"                   "$HYB && sed -i 's#eu.i.posthog.com#us.i.posthog.com#' src/lib/server/analytics.ts"
POLICIES=posthog-hybrid \
expect_guard "hybrid: hard-coded project key"     "Hard-coded PostHog key"    "$HYB && sed -i \"s#import.meta.env.PUBLIC_POSTHOG_KEY#'${PH}abcdefghijklmnopqrstuvwxyz0123'#\" src/components/PostHog.astro"
EXEMPT=posthog-key POLICIES=posthog-hybrid \
expect_guard "hybrid: personal key never exempt"  "Hard-coded PostHog key"    "$HYB && echo \"const k = '${PHX}abcdefghijklmnopqrstuvwxyz0123'\" > src/lib/server/key.ts"
SECRETS_JSONC="echo '{ \"name\": \"site\", // the Worker
  \"main\": \"./src/worker.ts\", \"secrets\": { \"required\": [\"POSTHOG_API_KEY\", \"TURNSTILE_SECRET_KEY\",], }, }' > wrangler.jsonc"
SECRETS_TOML="rm wrangler.jsonc && printf 'name = \"site\"\n\n[secrets]\nrequired = [ \"POSTHOG_API_KEY\" ]\n\n[vars]\nX = \"1\"\n' > wrangler.toml"
NO_SECRETS="echo '{ \"name\": \"site\" }' > wrangler.jsonc"
POLICIES=posthog-hybrid \
expect_guard "hybrid: no secrets.required fails (v4)" "secrets.required lacks POSTHOG_API_KEY" "$HYB && $NO_SECRETS"
POLICIES=posthog-hybrid \
expect_guard "hybrid: no wrangler config fails"   "no wrangler config"        "$HYB && rm wrangler.jsonc"
EXEMPT=posthog-secrets POLICIES=posthog-hybrid \
expect_guard "hybrid: posthog-secrets exemptible"  "warn:[exempt: posthog-secrets]" "$HYB && $NO_SECRETS"
SHIP_GATE_DELEGATED="posthog-secrets posthog-layout node-pin" POLICIES=posthog-hybrid \
expect_guard "not delegated: posthog-secrets (deviation-exemptible)" "secrets.required lacks POSTHOG_API_KEY" "$HYB && $NO_SECRETS"
SHIP_GATE_DELEGATED="posthog-secrets posthog-layout node-pin" POLICIES=posthog-hybrid \
expect_guard "not delegated: PostHog layout wiring" "No posthog.init("      "$HYB && rm src/components/PostHog.astro"
POLICIES="posthog-hybrid turnstile-forms" \
expect_guard "hybrid: secrets in jsonc, quiet"    "nowarn:secrets.required"   "$HYB && $SECRETS_JSONC"
POLICIES=posthog-hybrid \
expect_guard "hybrid: secrets in toml, quiet"     "nowarn:secrets.required"   "$HYB && $SECRETS_TOML"
POLICIES="posthog-hybrid turnstile-forms" \
expect_guard "hybrid: turnstile-forms, no form: no Turnstile secret needed" pass "$HYB && $SECRETS_TOML && rm src/pages/contact.astro"
POLICIES="posthog-hybrid turnstile-forms" \
expect_guard "hybrid: turnstile-forms, no form: POSTHOG_API_KEY still required" "secrets.required lacks POSTHOG_API_KEY" "$HYB && $NO_SECRETS && rm src/pages/contact.astro"
POLICIES="posthog-hybrid turnstile-forms" \
expect_guard "hybrid: turnstile secret missing"   "lacks TURNSTILE_SECRET_KEY" "$HYB && $SECRETS_TOML"
SHIP_GATE_TURNSTILE_SECRET=TURNSTILE_SECRET POLICIES="posthog-hybrid turnstile-forms" \
expect_guard "hybrid: turnstileEnv secret name"   "lacks TURNSTILE_SECRET" "$HYB && $SECRETS_JSONC"
unset SHIP_GATE_POSTHOG_EMBED

echo "Config and contract (prepare.mjs)"
expect_prepare "conforming site passes"           pass ":"
expect_prepare "no lint script needed"            pass ":"
conform() { echo "sed -i 's#\"test\": \"vitest run\",#\"test\": \"vitest run\", \"conform:check\": \"$1\",#' package.json"; }
CONFORM="$(conform 'node scripts/standard/conform.mjs --ci --final')"
WB='"standard":"web-baseline","checks":{"postBuild":["conform:check"]}'
expect_prepare "standard web-baseline, conform --final wired" "has:node-pin checked by conform:check" "$CONFORM && cfg '$WB'"
expect_prepare "standard web-baseline, conform --ci only" "must run \"node scripts/standard/conform.mjs --ci --final\"" "$(conform 'node scripts/standard/conform.mjs --ci') && cfg '$WB'"
expect_prepare "standard web-baseline, another script"   "must run \"node scripts/standard/conform.mjs" "$(conform 'node scripts/lint.mjs --final') && cfg '$WB'"
expect_prepare "standard web-baseline, chained --final elsewhere" "must run \"node scripts/standard/conform.mjs" "$(conform 'node scripts/standard/conform.mjs --ci \&\& node x.mjs --final') && cfg '$WB'"
expect_prepare "standard web-baseline, --final || true" "must run \"node scripts/standard/conform.mjs" "$(conform 'node scripts/standard/conform.mjs --ci --final || true') && cfg '$WB'"
expect_prepare "standard web-baseline, --report --final" "must run \"node scripts/standard/conform.mjs" "$(conform 'node scripts/standard/conform.mjs --ci --report --final') && cfg '$WB'"
expect_prepare "standard web-baseline without conform:check" "nor checks.postBuild lists \"conform:check\"" "$CONFORM && cfg '\"standard\":\"web-baseline\"'"
expect_prepare "unknown standard"                 "standard must be one of"   "cfg '\"standard\":\"house-style\"'"
expect_prepare "first-party-only with allowedOrigins" pass                   "cfg '\"policies\":[\"first-party-only\"],\"allowedOrigins\":[\"https://challenges.cloudflare.com\"]'"
expect_prepare "allowedOrigins must be origins"   "allowedOrigins must be a list of https origins" "cfg '\"policies\":[\"first-party-only\"],\"allowedOrigins\":[\"https://cdn.example.com/lib.js\"]'"
expect_prepare "first-party-only + Turnstile needs its origin" "needs \"https://challenges.cloudflare.com\" in allowedOrigins" "cfg '\"policies\":[\"first-party-only\",\"turnstile-forms\"]'"
expect_prepare "first-party-only + PostHog EU host" "needs posthog.apiHost to be a same-origin proxy" "cfg '\"policies\":[\"first-party-only\",\"posthog-hybrid\"]'"
expect_prepare "first-party-only + PostHog proxy"  pass                        "cfg '\"policies\":[\"first-party-only\",\"posthog-hybrid\"],\"posthog\":{\"apiHost\":\"/ph\"}'"
expect_prepare "retired rule override warns"      "warn:no longer runs markdown-negotiation" "cfg '\"discoveryOverrides\":[{\"rule\":\"markdown-negotiation\",\"level\":\"error\"}]'"
expect_prepare "missing check script"             "missing the \"check\" script" "sed -i 's/\"check\": \"astro check\", //' package.json"
expect_prepare "preview server needs preview"     "missing the \"preview\" script" "sed -i 's/\"preview\": \"astro preview\",//' package.json && cfg '\"server\":\"preview\"'"
expect_prepare "static server needs no preview"   pass                        "sed -i 's/\"preview\": \"astro preview\",//' package.json"
# server "preview" runs the site's Worker in CI: local bindings only.
KV_REMOTE='{"kv_namespaces":[{"binding":"CACHE","id":"abc","remote":true}]}'
expect_prepare "preview: local bindings pass"      pass                        "cfg '\"server\":\"preview\"' && echo '{\"kv_namespaces\":[{\"binding\":\"CACHE\",\"id\":\"abc\"}]}' > wrangler.jsonc"
expect_prepare "preview: remote binding (jsonc)"   'binding "CACHE" is remote' "cfg '\"server\":\"preview\"' && echo '$KV_REMOTE' > wrangler.jsonc"
expect_prepare "preview: remote binding (toml)"    'binding "DB" is remote'    "cfg '\"server\":\"preview\"' && printf '[[d1_databases]]\nbinding = \"DB\"\ndatabase_id = \"x\"\nremote = true\n' > wrangler.toml"
expect_prepare "preview: remote binding (toml inline)" 'binding "CACHE" is remote' "cfg '\"server\":\"preview\"' && printf 'kv_namespaces = [{ binding = \"CACHE\", id = \"x\", remote = true }]\n' > wrangler.toml"
expect_prepare "preview: experimental_remote binding" 'binding "AI" is remote' "cfg '\"server\":\"preview\"' && echo '{\"services\":[{\"binding\":\"AI\",\"service\":\"x\",\"experimental_remote\":true}]}' > wrangler.json"
expect_prepare "preview: unreadable wrangler.jsonc" "could not read"      "cfg '\"server\":\"preview\"' && echo '{ not json' > wrangler.jsonc"
expect_prepare "preview: remote: false passes"     pass                        "cfg '\"server\":\"preview\"' && echo '{\"r2_buckets\":[{\"binding\":\"B\",\"bucket_name\":\"b\",\"remote\":false}]}' > wrangler.json"
expect_prepare "static ignores remote bindings"    pass                        "echo '$KV_REMOTE' > wrangler.jsonc"
expect_prepare "onDemand.signInPath accepted"      pass                        "cfg '\"server\":\"preview\",\"onDemand\":{\"signInPath\":\"/signin/\"}'"
expect_prepare "onDemand.signInPath not a path"    "onDemand.signInPath must" "cfg '\"server\":\"preview\",\"onDemand\":{\"signInPath\":\"https://x.example/\"}'"
expect_prepare "onDemand.signInPath protocol-relative" "onDemand.signInPath must" "cfg '\"server\":\"preview\",\"onDemand\":{\"signInPath\":\"//x.example/\"}'"
expect_prepare "onDemand needs server preview"     "onDemand needs"            "cfg '\"onDemand\":{\"signInPath\":\"/signin/\"}'"
# The preview serve command runs the Worker locally, never with Cloudflare credentials.
d="$(baseline)"; cd "$d" && cfg '"server":"preview"'
GITHUB_ENV= SHIP_GATE_DIR="$d/.sg" node "$PREPARE" verify >/dev/null 2>&1
mkdir -p dist && echo '<!doctype html><title>x</title><h1>x</h1>' > dist/index.html
GITHUB_ENV= SHIP_GATE_DIR="$d/.sg" node "$PREPARE" after-build >/dev/null 2>&1
serve="$(grep -o '"command": *"[^"]*"\|command: "[^"]*"' "$d/.sg/playwright.config.ts" 2>/dev/null)"
if grep -qF 'CLOUDFLARE_VITE_FORCE_LOCAL=true' <<<"$serve" && grep -qF -- '-u CLOUDFLARE_API_TOKEN' <<<"$serve" \
  && grep -qF -- '-u CF_API_TOKEN' <<<"$serve" && grep -qF 'ASTRO_PREVIEW_BACKGROUND=1' <<<"$serve" \
  && grep -qF 'CLOUDFLARE_INCLUDE_PROCESS_ENV=false' <<<"$serve" \
  && grep -qF '"startServerReadyTimeout": 90000' "$d/.sg/lighthouserc.json" 2>/dev/null; then ok "preview serve command is local, foreground, credential-free"
else bad "preview serve command is local, foreground, credential-free" "serve command: ${serve:-none}" ""; fi
cd "$HERE" && rm -rf "$d"
expect_prepare "missing @astrojs/check"           "Missing dev dependency @astrojs/check" "sed -i 's/\"@astrojs\/check\": \"1\"//' package.json"
expect_prepare "build script deploys"             "writes to production"      "sed -i 's/\"build\": \"astro build\"/\"build\": \"astro build \&\& wrangler deploy\"/' package.json"
expect_prepare "siteUrl with trailing slash"      "siteUrl must be"           "sed -i 's#https://example.com#https://example.com/#' ship-gate.config.json"
expect_prepare "empty pages list"                 "pages must be"             "echo '{\"siteUrl\":\"https://example.com\",\"pages\":[]}' > ship-gate.config.json"
expect_prepare "site checks accepted"             pass                        "cfg '\"checks\":{\"preBuild\":[\"test\"],\"postBuild\":[\"check:canon\",\"migrate:local\"]}'"
expect_prepare "site check not a script"          "is not a script"           "cfg '\"checks\":{\"postBuild\":[\"check:nope\"]}'"
expect_prepare "site check touches production"    "touches production"        "cfg '\"checks\":{\"postBuild\":[\"migrate:remote\"]}'"
expect_prepare "site check deploys"               "touches production"        "cfg '\"checks\":{\"postBuild\":[\"deploy\"]}'"
expect_prepare "site check duplicates build"      "already runs"              "cfg '\"checks\":{\"preBuild\":[\"build\"]}'"
expect_prepare "unknown check phase"              "is not a phase"            "cfg '\"checks\":{\"after\":[\"test\"]}'"
expect_prepare "browser checks need Playwright"   "neither playwright"        "cfg '\"checks\":{\"browser\":[\"test\"]}'"
expect_prepare "python config accepted"           pass                        "cfg '\"python\":{\"version\":\"3.11\",\"packages\":[\"fonttools\",\"brotli==1.1.0\"]}'"
expect_prepare "python package name invalid"      "python.packages"           "cfg '\"python\":{\"version\":\"3.11\",\"packages\":[\"x; rm -rf /\"]}'"
expect_prepare "lighthouseUrls all accepted"      pass                        "cfg '\"lighthouseUrls\":\"all\"'"
expect_prepare "lighthouseUrls invalid"           "lighthouseUrls must be"    "cfg '\"lighthouseUrls\":\"some\"'"
expect_prepare "raise a threshold, no reason"     pass                        "cfg '\"thresholdOverrides\":[{\"audit\":\"categories:performance\",\"level\":\"error\"},{\"audit\":\"categories:best-practices\",\"minScore\":0.95}]'"
expect_prepare "loosen without reason"            "needs a real reason"       "cfg '\"thresholdOverrides\":[{\"category\":\"performance\",\"minScore\":0.85,\"reason\":\"\",\"restoreBy\":\"$FUTURE\"}]'"
expect_prepare "error to warn without reason"     "needs a real reason"       "cfg '\"thresholdOverrides\":[{\"audit\":\"cumulative-layout-shift\",\"level\":\"warn\"}]'"
expect_prepare "v1 SEO override is a no-op"       pass                        "cfg '\"thresholdOverrides\":[{\"category\":\"seo\",\"minScore\":0.9,\"reason\":\"Hero video pending re-encode\",\"restoreBy\":\"$FUTURE\"}]'"
expect_prepare "expired override"                 "expired on"          "cfg '\"thresholdOverrides\":[{\"category\":\"accessibility\",\"minScore\":0.9,\"reason\":\"Legacy embed pending replacement\",\"restoreBy\":\"$PAST\"}]'"
expect_prepare "override that changes nothing"    "changes nothing"           "cfg '\"thresholdOverrides\":[{\"category\":\"accessibility\",\"minScore\":1}]'"
expect_prepare "override on unknown audit"        "audit must be one of"      "cfg '\"thresholdOverrides\":[{\"audit\":\"robots-txt\",\"level\":\"warn\"}]'"
expect_prepare "valid loosening accepted"         pass                        "cfg '\"thresholdOverrides\":[{\"audit\":\"cumulative-layout-shift\",\"maxNumericValue\":0.1,\"reason\":\"Hero video pending re-encode\",\"restoreBy\":\"$FUTURE\"}]'"
expect_prepare "guard exemption accepted"         pass                        "cfg '\"policies\":[\"posthog-server-only\",\"tags-via-zaraz\"],\"guardExemptions\":[{\"guard\":\"posthog-client\",\"reason\":\"Moving analytics server-side in PR 12\",\"restoreBy\":\"$FUTURE\"}]'"
expect_prepare "guard exemption expired"          "expired on"                "cfg '\"policies\":[\"posthog-server-only\",\"tags-via-zaraz\"],\"guardExemptions\":[{\"guard\":\"direct-tags\",\"reason\":\"GTM moves to Zaraz next sprint\",\"restoreBy\":\"$PAST\"}]'"
expect_prepare "guard exemption without reason"   "needs a real reason"       "cfg '\"policies\":[\"posthog-server-only\",\"tags-via-zaraz\"],\"guardExemptions\":[{\"guard\":\"direct-tags\",\"reason\":\"later\",\"restoreBy\":\"$FUTURE\"}]'"
expect_prepare "push to main cannot be exempted"  "can never be exempted"     "cfg '\"guardExemptions\":[{\"guard\":\"push-to-main\",\"reason\":\"Episode sync commits nightly\",\"restoreBy\":\"$FUTURE\"}]'"
expect_prepare "unknown guard exemption"          "guard must be one of"      "cfg '\"guardExemptions\":[{\"guard\":\"everything\",\"reason\":\"Just this once please\",\"restoreBy\":\"$FUTURE\"}]'"
expect_prepare "exemption for a policy not in use" "changes nothing"          "cfg '\"guardExemptions\":[{\"guard\":\"direct-tags\",\"reason\":\"GTM moves to Zaraz next sprint\",\"restoreBy\":\"$FUTURE\"}]'"
expect_prepare "core guard exempt without policy" pass                        "cfg '\"guardExemptions\":[{\"guard\":\"node-pin\",\"reason\":\"Upgrading Node with Astro next sprint\",\"restoreBy\":\"$FUTURE\"}]'"
expect_prepare "all four policies accepted"       pass                        "cfg '\"policies\":[\"posthog-server-only\",\"tags-via-zaraz\",\"turnstile-forms\",\"workers-builds-only\"]'"
expect_prepare "unknown policy"                   "policies must be a list"   "cfg '\"policies\":[\"house-style\"]'"
expect_prepare "discovery: raise a warning"       pass                        "cfg '\"discoveryOverrides\":[{\"rule\":\"llms-txt\",\"level\":\"error\"}]'"
expect_prepare "discovery: lower without reason"  "needs a real reason"       "cfg '\"discoveryOverrides\":[{\"rule\":\"open-graph\",\"level\":\"warn\"}]'"
expect_prepare "discovery: lower with reason"     pass                        "cfg '\"discoveryOverrides\":[{\"rule\":\"open-graph\",\"level\":\"off\",\"reason\":\"Social images ship with the redesign\",\"restoreBy\":\"$FUTURE\"}]'"
expect_prepare "discovery: lowering expired"      "expired on"                "cfg '\"discoveryOverrides\":[{\"rule\":\"open-graph\",\"level\":\"warn\",\"reason\":\"Social images ship with the redesign\",\"restoreBy\":\"$PAST\"}]'"
expect_prepare "discovery: changes nothing"       "changes nothing"           "cfg '\"discoveryOverrides\":[{\"rule\":\"canonical\",\"level\":\"error\"}]'"
expect_prepare "discovery: unknown rule"          "rule must be one of"       "cfg '\"discoveryOverrides\":[{\"rule\":\"seo-score\",\"level\":\"warn\"}]'"
expect_prepare "discovery: bad sitemap path"      "discovery.sitemap"         "cfg '\"discovery\":{\"sitemap\":\"sitemap.xml\"}'"
expect_prepare "discovery: unknown setting"       "is not a setting"          "cfg '\"discovery\":{\"llms\":true}'"
expect_prepare "discovery: extra search crawlers"  pass                        "cfg '\"discovery\":{\"searchCrawlers\":[\"Baiduspider\",\"Yeti\",\"YandexBot\"]}'"
expect_prepare "discovery: crawler always checked" "is always checked"         "cfg '\"discovery\":{\"searchCrawlers\":[\"googlebot\"]}'"
expect_prepare "discovery: crawler token invalid"  "crawler tokens"            "cfg '\"discovery\":{\"searchCrawlers\":[\"Baidu spider\"]}'"
expect_prepare "market and consent policies"       pass                        "cfg '\"policies\":[\"market-cn\",\"rtl-logical-css\",\"consent-before-tracking\"],\"consentEssentialCookies\":[\"session\"]'"
expect_prepare "essential cookies without policy"  "warn:only the consent-before-tracking" "cfg '\"consentEssentialCookies\":[\"session\"]'"
expect_prepare "essential cookie name invalid"     "consentEssentialCookies must be" "cfg '\"policies\":[\"consent-before-tracking\"],\"consentEssentialCookies\":[\"a b\"]'"
expect_prepare "keyboard raised to error"          pass                        "cfg '\"keyboard\":\"error\"'"
expect_prepare "keyboard level invalid"            "keyboard must be"          "cfg '\"keyboard\":\"off\"'"
expect_prepare "blocked-in-cn exempt, no policy"   "changes nothing"           "cfg '\"guardExemptions\":[{\"guard\":\"blocked-in-cn\",\"reason\":\"Fonts self-hosted next sprint\",\"restoreBy\":\"$FUTURE\"}]'"
expect_prepare "check reaches deploy via npm run" "touches production"        "sed -i 's/\"test\": \"vitest run\"/\"test\": \"vitest run\", \"verify\": \"npm run check:canon \&\& npm run deploy\"/' package.json && cfg '\"checks\":{\"postBuild\":[\"verify\"]}'"
expect_prepare "check runs a file that deploys"   "touches production"        "mkdir -p scripts && echo \"execFileSync('npx', ['wrangler', 'r2', 'object', 'put'])\" > scripts/canon.mjs && cfg '\"checks\":{\"postBuild\":[\"check:canon\"]}'"
expect_prepare "check submits to IndexNow"        "touches production"        "mkdir -p scripts && echo \"fetch('https://api.indexnow.org/IndexNow')\" > scripts/canon.mjs && cfg '\"checks\":{\"postBuild\":[\"check:canon\"]}'"
expect_prepare "build script pushes to git"       "writes to production"      "sed -i 's/\"build\": \"astro build\"/\"build\": \"astro build \&\& git push\"/' package.json"
expect_prepare "postbuild runs a file that pings"  "writes to production"      "mkdir -p scripts && echo \"fetch('https://api.indexnow.org/IndexNow')\" > scripts/ping.mjs && sed -i 's/\"test\": \"vitest run\"/\"test\": \"vitest run\", \"postbuild\": \"node scripts\/ping.mjs\"/' package.json"
expect_prepare "pretest deploys"                  "writes to production"      "sed -i 's/\"test\": \"vitest run\"/\"test\": \"vitest run\", \"pretest\": \"wrangler deploy\"/' package.json"
expect_prepare "test script deploys"              "writes to production"      "sed -i 's/\"test\": \"vitest run\"/\"test\": \"vitest run \&\& npm run deploy\"/' package.json"
expect_prepare "postinstall migrates remote"      "writes to production"      "sed -i 's/\"test\": \"vitest run\"/\"test\": \"vitest run\", \"postinstall\": \"npm run migrate:remote\"/' package.json"
expect_prepare "pre-script of a called script"    "writes to production"      "sed -i 's/\"test\": \"vitest run\"/\"test\": \"vitest run\", \"lint\": \"npm run check:canon\", \"precheck:canon\": \"wrangler deploy\"/' package.json"
expect_prepare "run-s glob reaches a deploy"      "writes to production"      "sed -i 's/\"build\": \"astro build\"/\"build\": \"run-s build:*\", \"build:site\": \"astro build\", \"build:ship\": \"wrangler deploy\"/' package.json"
expect_prepare "npm-run-all reaches a deploy"     "writes to production"      "sed -i 's/\"build\": \"astro build\"/\"build\": \"npm-run-all -s build:site deploy\", \"build:site\": \"astro build\"/' package.json"
expect_prepare "pnpm run reaches a deploy"        "writes to production"      "sed -i 's/\"build\": \"astro build\"/\"build\": \"astro build \&\& pnpm deploy\"/' package.json"
expect_prepare "build runs a shell file that deploys" "writes to production"  "mkdir -p scripts && printf '#!/bin/sh\nnpx wrangler deploy\n' > scripts/ship.sh && sed -i 's/\"build\": \"astro build\"/\"build\": \"astro build \&\& bash scripts\/ship.sh\"/' package.json"
expect_prepare "bare shell file that deploys"     "writes to production"      "mkdir -p scripts && printf '#!/bin/sh\nnpx wrangler deploy\n' > scripts/ship.sh && sed -i 's/\"build\": \"astro build\"/\"build\": \"astro build \&\& .\/scripts\/ship.sh\"/' package.json"
expect_prepare "harmless postbuild passes"        pass                        "mkdir -p scripts && echo 'console.log(1)' > scripts/post.mjs && sed -i 's/\"test\": \"vitest run\"/\"test\": \"vitest run\", \"postbuild\": \"node scripts\/post.mjs \&\& run-s check:*\"/' package.json"
# jsdoc_file PATH [CODE] — a file whose JSDoc comment names a deploy (Cocoon's
# install-markdown-negotiation.mjs), then CODE; postbuild runs it.
jsdoc_file() { mkdir -p scripts; { printf '/**\n * Writes the setting as a comment at the top of wrangler.toml, `wrangler deploy` reads\n * it; see https://developers.cloudflare.com/ (not a git push either).\n */\n'
  printf '// Never calls wrangler deploy or api.indexnow.org itself.\nconst url = "https://example.com/*"; /* wrangler deploy */ const glob = "*/";\n%s\n' "${2:-console.log(url, glob);}"; } > "$1"
  sed -i "s#\"test\": \"vitest run\"#\"test\": \"vitest run\", \"postbuild\": \"node $1\"#" package.json; }
expect_prepare "comment naming a deploy passes"   pass                        "jsdoc_file scripts/install-markdown-negotiation.mjs"
expect_prepare "deploy in code after a comment"   "writes to production"      "jsdoc_file scripts/ship.mjs \"execSync('wrangler deploy');\""
expect_prepare "IndexNow URL after a comment"     "writes to production"      "jsdoc_file scripts/ping-indexnow.mjs \"fetch('https://api.indexnow.org/IndexNow'); // submit\""
expect_prepare "shell comments naming a deploy"   pass                        "mkdir -p scripts && printf '#!/bin/sh\n  # wrangler deploy runs in Workers Builds, not here\necho \"built\" # then wrangler deploy\n' > scripts/post.sh && sed -i 's/\"build\": \"astro build\"/\"build\": \"astro build \&\& bash scripts\/post.sh\"/' package.json"
expect_prepare "shell deploy with a trailing comment" "writes to production"  "mkdir -p scripts && printf '#!/bin/sh\nnpx wrangler deploy # ship it\n' > scripts/ship.sh && sed -i 's/\"build\": \"astro build\"/\"build\": \"astro build \&\& bash scripts\/ship.sh\"/' package.json"
expect_prepare "blocked URLs must be patterns"    "lighthouseBlockedUrls must be" "cfg '\"lighthouseBlockedUrls\":[42]'"
expect_prepare "distDir with trailing slash"      pass                        "cfg '\"distDir\":\"dist/\"'"
expect_prepare "distDir outside the site"         "distDir must be"           "cfg '\"distDir\":\"../dist\"'"
expect_prepare "title band above 75"              "titleMax cannot be above 75" "cfg '\"structure\":{\"titleMax\":90}'"
expect_prepare "QD title and description bands"   pass                        "cfg '\"structure\":{\"titleMin\":45,\"titleMax\":60,\"descMin\":140,\"descMax\":160}'"
expect_prepare "security headers only added to"   "must keep"                 "cfg '\"securityHeaders\":[\"x-content-type-options\"]'"
expect_prepare "reflow widths must include 320"   "includes 320"              "cfg '\"reflowWidths\":[360,390]'"
expect_prepare "e2ePages all accepted"            pass                        "cfg '\"e2ePages\":\"all\"'"
expect_prepare "old local kit copy present"       "local copy of the old ship-gate kit" "mkdir -p scripts && echo x > scripts/guards.sh"
expect_prepare "site's own Lighthouse config"     "Ship Gate runs Lighthouse now" "echo 'module.exports={}' > lighthouserc.cjs"
expect_prepare "missing config file"              "not found"                 "rm ship-gate.config.json"

HY='"policies":["posthog-hybrid"]'
expect_prepare "both PostHog policies"            "contradict each other"     "cfg '\"policies\":[\"posthog-server-only\",\"posthog-hybrid\"]'"
expect_prepare "hybrid: cookies before consent"   "which consent-before-tracking forbids" "cfg '\"policies\":[\"posthog-hybrid\",\"consent-before-tracking\"],\"posthog\":{\"cookieless\":\"off\"}'"
expect_prepare "hybrid: cookieless off, no consent policy" pass              "cfg '$HY,\"posthog\":{\"cookieless\":\"off\"}'"
expect_prepare "hybrid: unknown embed"            "posthog.embed must be"     "cfg '$HY,\"posthog\":{\"embed\":\"cdn\"}'"
expect_prepare "hybrid: US API host"              "posthog.apiHost must be"   "cfg '$HY,\"posthog\":{\"apiHost\":\"https://us.i.posthog.com\"}'"
expect_prepare "hybrid: proxy path accepted"      pass                        "cfg '$HY,\"posthog\":{\"apiHost\":\"/api/ingest\"}'"
expect_prepare "hybrid: unknown setting"          "posthog.region is not a setting" "cfg '$HY,\"posthog\":{\"region\":\"eu\"}'"
expect_prepare "posthog settings without policy"  "warn:only used by the posthog-hybrid policy" "cfg '\"posthog\":{\"embed\":\"npm\"}'"
expect_prepare "hybrid: CI key for the build"     "has:PUBLIC_POSTHOG_KEY=$TK" "cfg '$HY'"
expect_prepare "hybrid: shared guard exemptible"  "warn:exempted until"       "cfg '$HY,\"guardExemptions\":[{\"guard\":\"posthog-us-host\",\"reason\":\"Moving the project to EU Cloud\",\"restoreBy\":\"$FUTURE\"}]'"
expect_prepare "hybrid guard, policy off"         "which this site does not use" "cfg '\"guardExemptions\":[{\"guard\":\"posthog-csp\",\"reason\":\"CSP update ships next sprint\",\"restoreBy\":\"$FUTURE\"}]'"
AO='"policies":["posthog-hybrid","tags-via-zaraz","analytics-always-on","consent-before-tracking"]'
expect_prepare "always-on: full stack accepted"   pass                        "cfg '$AO'"
expect_prepare "always-on: needs posthog-hybrid"  "analytics-always-on needs posthog-hybrid" "cfg '\"policies\":[\"tags-via-zaraz\",\"analytics-always-on\"]'"
expect_prepare "always-on: needs tags-via-zaraz"  "analytics-always-on needs tags-via-zaraz" "cfg '\"policies\":[\"posthog-hybrid\",\"analytics-always-on\"]'"
expect_prepare "always-on: PostHog cookies refused" "loads PostHog before consent only because it stores nothing" "cfg '\"policies\":[\"posthog-hybrid\",\"tags-via-zaraz\",\"analytics-always-on\"],\"posthog\":{\"cookieless\":\"off\"}'"

echo "Lighthouse config and static server"
lh_case() {
  local name=$1 expect=$2 fragment=$3 d out; d="$(baseline)"; cd "$d" || return
  cfg "$fragment"
  mkdir -p dist/client/about dist/client/blog dist/server
  echo '<h1>home</h1>' > dist/client/index.html; echo a > dist/client/about/index.html
  echo p > dist/client/blog/post.html; echo q > dist/client/blog/post2.html; echo nf > dist/client/404.html; echo s > dist/server/entry.html
  GITHUB_ENV= GITHUB_EVENT_NAME="${LH_EVENT:-}" SHIP_GATE_DIR="$d/.sg" SHIP_GATE_LIGHTHOUSE_RUNS="${LH_RUNS:-}" node "$PREPARE" lighthouse >/dev/null 2>&1
  out="$(node -e "const c=require('$d/.sg/lighthouserc.json').ci;const a=c.assert.assertions;
    console.log(c.collect.url.map(u=>u.replace('http://localhost:4321','')).join(' '),'|runs',c.collect.numberOfRuns,
    '|perf',JSON.stringify(a['categories:performance']),'|seo-category',a['categories:seo']===undefined?'absent':'present',
    '|upload',c.upload.target)" 2>&1)"
  if grep -qF -- "$expect" <<<"$out"; then ok "$name"; else bad "$name" "expected: $expect" "$out"; fi
  rm -rf "$d"
}
lh_case "all: every emitted page, not 404 or server" "/ /about/ /blog/post /blog/post2 |runs 1" '"lighthouseUrls":"all"'
LH_EVENT=pull_request lh_case "all on a pull request: one URL per route" "/ /about/ /blog/post |runs 1" '"lighthouseUrls":"all"'
LH_EVENT=pull_request lh_case "listed pages on a pull request: never sampled" "/ |runs 3" ''
lh_case "listed pages: median of 3 runs"             "/ |runs 3"                     ''
lh_case "performance warns at 0.9 by default"         '|perf ["warn",{"minScore":0.9,"aggregationMethod":"median-run"}]' ''
lh_case "site can raise performance to error"         '|perf ["error",{"minScore":0.9' '"thresholdOverrides":[{"audit":"categories:performance","level":"error"}]'
lh_case "SEO category not asserted; reports private"  "|seo-category absent |upload filesystem" ''
LH_RUNS=1 lh_case "lighthouse-runs 1: one run, no median" '/ |runs 1 |perf ["warn",{"minScore":0.9}]' ''
LH_RUNS=2 lh_case "lighthouse-runs 2 on a listed page"   "/ |runs 2"                    ''
lh_bad="$(d="$(baseline)"; cd "$d" && cfg '' && mkdir -p dist/client && echo x > dist/client/index.html \
  && GITHUB_ENV= SHIP_GATE_DIR="$d/.sg" SHIP_GATE_LIGHTHOUSE_RUNS=9 node "$PREPARE" lighthouse 2>&1; echo "exit=$?")"
if grep -qF 'lighthouse-runs must be a number from 1 to 5' <<<"$lh_bad" && grep -qF 'exit=1' <<<"$lh_bad"; then ok "lighthouse-runs out of range fails"
else bad "lighthouse-runs out of range fails" "expected an error" "$lh_bad"; fi

# serve_case NAME "PATH=CODE[:HEADER]..." — the server answers as Cloudflare would.
serve_setup() {
  local d=$1; mkdir -p "$d/dist/client/about" "$d/dist/client/_astro"
  echo home > "$d/dist/client/index.html"; echo about > "$d/dist/client/about/index.html"
  echo post > "$d/dist/client/post.html"; echo gone > "$d/dist/client/404.html"; echo x > "$d/secret.txt"
  echo js > "$d/dist/client/_astro/app.js"; echo notes > "$d/dist/client/notes.md"
  printf '/*\n  X-Content-Type-Options: nosniff\n  X-Frame-Options: DENY\n/_astro/*\n  Cache-Control: public, max-age=31536000, immutable\n/about/\n  ! X-Frame-Options\n' > "$d/dist/client/_headers"
  printf '/old /about/ 301\n/blog/* /posts/:splat 308\n/team/:name /about/ 302\n/shop https://shop.example.com/ 302\n/alias /post 200\n' > "$d/dist/client/_redirects"
  printf 'notes.md\n' > "$d/dist/client/.assetsignore"
}
serve_case() {
  local name=$1 want=$2 d port got=""; d="$(mktemp -d)"; port=$((20000 + RANDOM % 20000))
  serve_setup "$d"
  (cd "$d" && node "$HERE/serve-static.mjs" dist $port >/dev/null 2>&1 & echo $! > "$d/pid")
  for _ in $(seq 1 30); do curl -s -o /dev/null "http://localhost:$port/" && break; sleep 0.2; done
  # item: PATH=CODE, optionally @header=value (compared without spaces) or @!header (must be absent)
  for item in $want; do
    local path=${item%%=*} rest=${item#*=} code hdr="" res got_code line
    code=${rest%%@*}; [ "$rest" != "$code" ] && hdr=${rest#*@}
    res="$(curl -s -o /dev/null -D - "http://localhost:$port$path" | tr -d '\r ' | tr 'A-Z' 'a-z')"
    line="$(head -1 <<<"$res")"; line=${line#http/1.1}; got_code=${line:0:3}
    [ "$got_code" = "$code" ] || { got="$got $path=$got_code(want $code)"; continue; }
    case "$hdr" in
      "") ;;
      !*) grep -q "^${hdr#!}:" <<<"$res" && got="$got $path has ${hdr#!}" ;;
      *) line="$(grep "^${hdr%%=*}:" <<<"$res")"; [ "$line" = "${hdr%%=*}:${hdr#*=}" ] || got="$got $path ${line:-no ${hdr%%=*}} (want ${hdr#*=})" ;;
    esac
  done
  kill "$(cat "$d/pid")" 2>/dev/null
  if [ -z "$got" ]; then ok "$name"; else bad "$name" "unexpected responses" "$got"; fi
  rm -rf "$d"
}
serve_case "static server: pages, trailing slash, 404, no path escape" \
  "/=200 /about/=200 /about=307@location=/about/ /post=200 /post.html=307@location=/post /about/index.html=307 /nope=404 /..%2fsecret.txt=404"
serve_case "static server: _headers applied, globs, ! removals" \
  "/=200@x-content-type-options=nosniff /_astro/app.js=200@cache-control=public,max-age=31536000,immutable /about/=200@!x-frame-options /=200@x-frame-options=deny"
serve_case "static server: _redirects static, splat, placeholder, external, rewrite" \
  "/old=301@location=/about/ /blog/a/b=308@location=/posts/a/b /team/sam=302@location=/about/ /shop=302@location=https://shop.example.com/ /alias=200"
serve_case "static server: control files and .assetsignore not served" \
  "/_headers=404 /_redirects=404 /.assetsignore=404 /notes.md=404"


echo "Post-build scans (check-structure.mjs, check-copy.mjs, check-dist.sh)"
# page PATH TITLE DESC [BODY] — a conforming page in the fixture build
page() {
  mkdir -p "dist/client$(dirname "$1")"
  printf '<!doctype html><html lang="en"><head><title>%s</title><meta name="description" content="%s"><link rel="canonical" href="https://example.com%s"></head><body><h1>%s</h1><h2>Section</h2>%s</body></html>' \
    "$2" "$3" "${1%index.html}" "$2" "${4:-<p>Text.</p>}" > "dist/client$1"
}
built() {
  page /index.html "Home of the example site" "The example site home page, for Ship Gate's self-test."
  page /about/index.html "About the example site" "Who runs the example site, for Ship Gate's self-test."
}
# built_case NAME EXPECT(pass|substring) SCRIPT SETUP [CONFIG-FRAGMENT]
built_case() {
  local name=$1 expect=$2 script=$3 setup=$4 d out code; d="$(baseline)"; cd "$d" || return
  cfg "${5:-}"; built; eval "$setup"
  out="$(GITHUB_ENV= SHIP_GATE_DIR="$d/.sg" node "$PREPARE" after-build 2>&1 &&
    case "$script" in *.sh) SHIP_GATE_DIR="$d/.sg" bash "$HERE/$script" 2>&1 ;; *) SHIP_GATE_DIR="$d/.sg" node "$HERE/$script" 2>&1 ;; esac)"; code=$?
  check "$name" "$expect" "$code" "$out"
  rm -rf "$d"
}
S=check-structure.mjs; C=check-copy.mjs
built_case "structure: conforming build passes"   pass                  $S ":"
built_case "structure: two h1"                    "2 <h1> elements"     $S "page /x.html 'Page x of the site' 'A page with two headings for the self-test run.' '<h1>again</h1>'"
built_case "structure: skipped heading level"     "from h2 to h4"       $S "page /x.html 'Page x of the site' 'A page that skips a heading level in the self-test.' '<h4>deep</h4>'"
built_case "structure: _blank without noopener"   "without rel=\"noopener\"" $S "page /x.html 'Page x of the site' 'A page with an unsafe external link in the self-test.' '<a href=\"https://a.example\" target=\"_blank\">a</a>'"
built_case "structure: _blank with noreferrer ok" pass                  $S "page /x.html 'Page x of the site' 'A page with a safe external link in the self-test run.' '<a href=\"https://a.example\" target=\"_blank\" rel=\"noreferrer\">a</a>'"
built_case "structure: title over the band"       "over 60"             $S "page /x.html 'A title for page x that runs well past the sixty character band' 'A page whose title is too long for the band.'" '"structure":{"titleMax":60}'
built_case "structure: description under band"    "under 140"           $S ":" '"structure":{"descMin":140}'
built_case "structure: duplicate title"           "share the title"     $S "page /x.html 'Home of the example site' 'A different description for the duplicate title case.'"
built_case "structure: missing description"       "no meta description" $S "page /x.html 'Page x of the site' ''"
built_case "structure: noindex page not scanned"  pass                  $S "page /draft.html 'Draft' '' '<h1>two</h1>' && sed -i 's#<head>#<head><meta name=\"robots\" content=\"noindex\">#' dist/client/draft.html"
built_case "structure: template token left"       "unrendered template" $S "echo 'Call {{ phone }} today' > dist/client/llms-full.txt"
built_case "structure: _headers typo"             "is not \"Name: value\"" $S "printf '/*\n  X-Frame-Options DENY\n' > dist/client/_headers"
built_case "structure: conflict in _redirects"    "merge-conflict"      $S "printf '<<<<<<< HEAD\n/a /b 301\n=======\n/a /c 301\n>>>>>>> x\n' > dist/client/_redirects"
built_case "structure: _redirects bad status"     "is not one of"       $S "printf '/a /b 399\n' > dist/client/_redirects"
built_case "structure: llms.txt dead link"        "does not emit"       $S "printf '# Site\n- [About](https://example.com/about/)\n- [Gone](/gone/)\n' > dist/client/llms.txt"
built_case "structure: zero pages is a failure"   "Zero pages scanned"  $S "rm -rf dist/client && mkdir -p dist/client && echo '<meta name=robots content=noindex>' > dist/client/index.html"
built_case "copy: bracket placeholder"            "[Client name]"       $C "page /x.html 'Page x of the site' 'A page with draft copy for the self-test run.' '<p>Hello [Client name].</p>'"
built_case "copy: TODO left in"                   "TODO:"               $C "page /x.html 'Page x of the site' 'A page with draft copy for the self-test run.' '<p>TODO: write this</p>'"
built_case "copy: citations and labels pass"      pass                  $C "page /x.html 'Page x of the site' 'A page with citations for the self-test run.' '<p>As shown [1], see the brochure [PDF] [sic].</p><pre>TODO: code sample</pre>'"
built_case "copy: allowlisted string"             pass                  $C "page /x.html 'Page x of the site' 'A page with an allowed bracket for the self-test.' '<p>Sign as [Your Name].</p>'" '"copyAllowlist":["[Your Name]"]'
built_case "copy: noindex draft not scanned"      pass                  $C "page /x.html 'Draft' 'Draft page' '<p>TODO: all of it</p>' && sed -i 's#<head>#<head><meta name=\"robots\" content=\"noindex\">#' dist/client/x.html"
M=check-market.mjs
CN='"policies":["market-cn"]'
GFONT='<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter">'
built_case "market-cn: Google Fonts stylesheet"   "blocked in mainland China" $M "page /x.html 'Page x of the site' 'A page with a Google font for the self-test run.' '$GFONT'" "$CN"
built_case "market-cn: YouTube image in CSS"      "blocked in mainland China" $M "mkdir -p dist/client/_astro && echo '.hero{background:url(//i.ytimg.com/vi/x/0.jpg)}' > dist/client/_astro/a.css" "$CN"
built_case "market-cn: links and sameAs load nothing" pass                $M "page /x.html 'Page x of the site' 'A page with social links for the self-test run.' '<a href=\"https://www.youtube.com/@example\">YouTube</a><script type=\"application/ld+json\">{\"sameAs\":[\"https://x.com/example\"]}</script>'" "$CN"
built_case "market-cn: jsdelivr warns"            "warn:unreliable from mainland China" $M "page /x.html 'Page x of the site' 'A page with a public CDN script for the self-test.' '<script src=\"https://cdn.jsdelivr.net/npm/a@1/a.js\"></script>'" "$CN"
built_case "market-cn: LinkedIn tag (website-audit's hosts)" "licdn.com, blocked in mainland China" $M "page /x.html 'Page x of the site' 'A page with a LinkedIn tag for the self-test run.' '<script src=\"https://snap.licdn.com/li.lms-analytics/insight.min.js\"></script>'" "$CN"
built_case "market-cn: unpkg subdomain warns"     "warn:unreliable from mainland China" $M "page /x.html 'Page x of the site' 'A page with a public CDN script for the self-test.' '<script src=\"https://unpkg.com/a@1/a.js\"></script>'" "$CN"
built_case "market-cn: <img> from Gravatar"       "gravatar.com, blocked in mainland China" $M "page /x.html 'Page x of the site' 'A page with an avatar image for the self-test run.' '<img src=\"https://www.gravatar.com/avatar/x\" alt=\"\" width=\"8\" height=\"8\">'" "$CN"
built_case "market-cn: YouTube iframe"            "youtube.com, blocked in mainland China" $M "page /x.html 'Page x of the site' 'A page with an embedded video for the self-test run.' '<iframe src=\"https://www.youtube.com/embed/x\" title=\"Video\"></iframe>'" "$CN"
built_case "market-cn: fetch() in a bundle"       "google-analytics.com, blocked in mainland China" $M "mkdir -p dist/client/_astro && echo 'fetch(\"https://www.google-analytics.com/g/collect\")' > dist/client/_astro/a.js" "$CN"
built_case "market-cn: share link in a bundle warns" "warn:names x.com (blocked in mainland China) in script" $M "mkdir -p dist/client/_astro && echo 'const share = \"https://x.com/intent/tweet?url=\" + u;' > dist/client/_astro/a.js" "$CN"
built_case "market-cn: share link in inline script warns" "warn:names facebook.com" $M "page /x.html 'Page x of the site' 'A page with a share button for the self-test run.' '<script>window.share = \"https://www.facebook.com/sharer.php?u=\";</script>'" "$CN"
built_case "market-cn: <a> and data-href load nothing" pass             $M "page /x.html 'Page x of the site' 'A page with links to social sites for the self-test.' '<a href=\"https://www.linkedin.com/company/x\">LinkedIn</a><div data-href=\"https://www.youtube.com/@x\"></div>'" "$CN"
built_case "market-cn: static import from a blocked host" "gstatic.com, blocked in mainland China" $M "page /x.html 'Page x of the site' 'A page with a module import for the self-test run.' '<script type=\"module\">import { initializeApp } from \"https://www.gstatic.com/firebasejs/10.0.0/firebase-app.js\";</script>'" "$CN"
built_case "market-cn: loader snippet argument"    "google-analytics.com, blocked in mainland China" $M "page /x.html 'Page x of the site' 'A page with an analytics snippet for the self-test run.' '<script>(function(i,s,o,g){})(window,document,\"script\",\"https://www.google-analytics.com/analytics.js\");</script>'" "$CN"
built_case "market-cn: static import in a bundle"  "gstatic.com, blocked in mainland China" $M "mkdir -p dist/client/_astro && echo 'import { a } from \"https://www.gstatic.com/x/y.js\";' > dist/client/_astro/a.js" "$CN"
built_case "market-cn: window.open share link warns" "warn:names x.com" $M "page /x.html 'Page x of the site' 'A page with a share button for the self-test run.' '<script>btn.onclick=()=>window.open(\"https://x.com/intent/tweet?url=\"+u);</script>'" "$CN"
built_case "market-cn: sharer URL in a variable warns" "warn:names facebook.com" $M "page /x.html 'Page x of the site' 'A page with a share button for the self-test run.' '<script>const fb = \"https://www.facebook.com/sharer/sharer.php?u=\";</script>'" "$CN"
built_case "market-cn: template-literal src with //host" "googletagmanager.com, blocked in mainland China" $M "page /x.html 'Page x of the site' 'A page with a tag loader for the self-test run.' '<script>s.src=\`\${location.protocol}//www.googletagmanager.com/gtm.js\`;</script>'" "$CN"
built_case "market-cn: // inside a string before a load" "googletagmanager.com, blocked in mainland China" $M "page /x.html 'Page x of the site' 'A page with a tag loader for the self-test run.' '<script>var a=\"https://example.com/a//b\";s.src=\"https://www.googletagmanager.com/gtm.js\";</script>'" "$CN"
built_case "market-cn: /* inside strings around a load" "gstatic.com, blocked in mainland China" $M "page /x.html 'Page x of the site' 'A page with a script loader for the self-test run.' '<script>var acc=\"image/*\";loadScript(\"https://www.gstatic.com/x.js\");var g=\"*/*\";</script>'" "$CN"
built_case "market-cn: @import in CSS"            "googleapis.com, blocked in mainland China" $M "mkdir -p dist/client/_astro && echo '@import url(https://fonts.googleapis.com/css2?family=Inter);' > dist/client/_astro/a.css" "$CN"
built_case "market-cn: exemption warns"           "warn:[exempt: blocked-in-cn]" $M "page /x.html 'Page x of the site' 'A page with a Google font for the self-test run.' '$GFONT'" "\"policies\":[\"market-cn\"],\"guardExemptions\":[{\"guard\":\"blocked-in-cn\",\"reason\":\"Fonts self-hosted next sprint\",\"restoreBy\":\"$FUTURE\"}]"
built_case "market-cn off: Google Fonts allowed"  pass                    $M "page /x.html 'Page x of the site' 'A page with a Google font for the self-test run.' '$GFONT'"
built_case "rtl-logical-css: physical CSS warns"  "warn:won't mirror under dir" $M "mkdir -p dist/client/_astro && echo '.a{margin-left:1rem;text-align:left}.b{left:0}' > dist/client/_astro/a.css" '"policies":["rtl-logical-css"]'
built_case "rtl-logical-css: logical CSS passes"  pass                    $M "mkdir -p dist/client/_astro && echo '.a{margin-inline-start:1rem;text-align:start}.b{inset-inline-start:0}' > dist/client/_astro/a.css" '"policies":["rtl-logical-css"]'
all_case() {
  local d out; d="$(baseline)"; cd "$d" || return
  cfg '"lighthouseUrls":"all","e2ePages":"all"'; built
  page /draft/index.html 'Draft' 'Draft' && sed -i 's#<head>#<head><meta name="robots" content="noindex,follow">#' dist/client/draft/index.html
  echo '<meta http-equiv="refresh" content="0;url=/about/">' > dist/client/old.html
  echo 'google-site-verification: google0123abcd.html' > dist/client/google0123abcd.html
  mkdir -p dist/client/server && page /server/index.html 'Server rack reviews' 'A content folder that happens to be named server.'
  mkdir -p dist/server && echo x > dist/server/entry.html
  GITHUB_ENV= SHIP_GATE_DIR="$d/.sg" node "$PREPARE" after-build >/dev/null 2>&1
  out="$(node -e "const r=require('$d/.sg/run.json'),c=require('$d/.sg/lighthouserc.json').ci;
    console.log(r.pages.join(' '),'|',c.collect.url.map(u=>u.replace('http://localhost:4321','')).join(' '))" 2>&1)"
  if [ "$out" = "/ /about/ /server/ | / /about/ /server/" ]; then ok "all: skips noindex, redirect stubs, verification files, root server/"
  else bad "all: skips noindex, redirect stubs, verification files, root server/" "got" "$out"; fi
  rm -rf "$d"
}
all_case
dist_case() {
  local name=$1 expect=$2 setup=$3 d out code; d="$(mktemp -d)"; cd "$d" || return
  mkdir -p dist/client/_astro dist/server; echo 'import "x"' > dist/client/_astro/a.js; echo 'posthog-node' > dist/server/entry.mjs
  eval "$setup"
  out="$(SHIP_GATE_DIST=dist/ SHIP_GATE_EXEMPT="${EXEMPT:-}" bash "$HERE/check-dist.sh" 2>&1)"; code=$?
  check "$name" "$expect" "$code" "$out"; rm -rf "$d"
}
dist_case "client bundle clean; server may use posthog" pass              "echo 'posthog.init(1)' > dist/server/x.js"
dist_case "client bundle ships posthog-js"          "PostHog found"       "echo 'import \"posthog-js\"' > dist/client/_astro/b.js"
EXEMPT=posthog-client \
dist_case "posthog-js under exemption warns"        pass                  "echo 'import \"posthog-js\"' > dist/client/_astro/b.js"
EXEMPT=posthog-client \
dist_case "key in client output never exempt"       "PostHog key found"   "echo \"k='${PH}abcdefghijklmnopqrstuvwxyz0123'\" > dist/client/_astro/b.js"
DISCLOSURE='<p>PostHog Privacy Policy: <a href="https://posthog.com/privacy">posthog.com/privacy</a></p>'
dist_case "privacy page naming posthog.com passes"  pass                  "mkdir -p dist/client/privacy-policy && echo '$DISCLOSURE' > dist/client/privacy-policy/index.html"
dist_case "EU ingestion host in client HTML"        "PostHog found"       "mkdir -p dist/client/privacy-policy && echo '$DISCLOSURE<script>fetch(\"https://eu.i.posthog.com/e\")</script>' > dist/client/privacy-policy/index.html"
# post-deploy's "Production HTML is PostHog-free" pattern, read from scripts/post-deploy.sh itself.
PROD_PH="$(sed -n "s/.*grep -qE '\([^']*posthog-js[^']*\)'.*/\1/p" "$HERE/../scripts/post-deploy.sh")"
prod_ph_case() {
  if [ -z "$PROD_PH" ]; then bad "$1" "PostHog pattern not found in scripts/post-deploy.sh" ""
  elif grep -qE "$PROD_PH" <<<"$3"; then [ "$2" = fail ] && ok "$1" || bad "$1" "production HTML check flags it" "$3"
  else [ "$2" = pass ] && ok "$1" || bad "$1" "production HTML check misses it" "$3"; fi
}
prod_ph_case "production HTML: disclosure passes"   pass "<html><body>$DISCLOSURE</body></html>"
prod_ph_case "production HTML: EU ingestion host"   fail "<html><body>$DISCLOSURE<script>fetch('https://eu.i.posthog.com/e')</script></body></html>"
prod_ph_case "production HTML: posthog-js"          fail "<html><script src=\"/_astro/posthog-js.abc.js\"></script></html>"

# check-posthog.mjs (posthog-hybrid): the CI key on every page, no other key, a CSP that lets PostHog work.
P=check-posthog.mjs
HY_NPM='"policies":["posthog-hybrid"],"posthog":{"embed":"npm"}'
HY_SNIP='"policies":["posthog-hybrid"],"posthog":{"embed":"snippet"}'
# npm: every page loads a bundle whose imported chunk holds the key
NPM_PAGES="mkdir -p dist/client/_astro && echo \"import './c.js';\" > dist/client/_astro/a.js && echo \"const k='$TK';\" > dist/client/_astro/c.js && sed -i 's#</head>#<script type=\"module\" src=\"/_astro/a.js\"></script></head>#' dist/client/index.html dist/client/about/index.html"
SNIP_PAGES="sed -i \"s#</head>#<script>(function(){const key = \\\"$TK\\\"; posthog.init(key, {});})();</script></head>#\" dist/client/index.html dist/client/about/index.html"
CSP_OK="script-src 'self' https://eu-assets.i.posthog.com; connect-src 'self' https://eu.i.posthog.com https://eu-assets.i.posthog.com; worker-src 'self' blob:"
csp() { printf '/*\n  Content-Security-Policy: default-src '"'"'self'"'"'; %s\n' "$1" > dist/client/_headers; }
built_case "posthog: npm bundle on every page"    pass                  $P "$NPM_PAGES" "$HY_NPM"
built_case "posthog: snippet on every page"       pass                  $P "$SNIP_PAGES" "$HY_SNIP"
built_case "posthog: a page without it"           "does not initialise on 1 of 2 page(s): /about/" $P "$NPM_PAGES && sed -i 's#<script type=\"module\" src=\"/_astro/a.js\"></script>##' dist/client/about/index.html" "$HY_NPM"
EXEMPT_CFG=",\"guardExemptions\":[{\"guard\":\"posthog-missing\",\"reason\":\"Legacy landing pages move next sprint\",\"restoreBy\":\"$FUTURE\"}]"
built_case "posthog: missing page under exemption" "warn:[exempt: posthog-missing]" $P "$NPM_PAGES && sed -i 's#<script type=\"module\" src=\"/_astro/a.js\"></script>##' dist/client/about/index.html" "$HY_NPM$EXEMPT_CFG"
built_case "posthog: personal key in client"      "personal API key"    $P "$NPM_PAGES && echo \"const p='${PHX}abcdefghijklmnopqrstuvwxyz0123';\" >> dist/client/_astro/c.js" "$HY_NPM"
built_case "posthog: another project key"         "other than Ship Gate's CI key" $P "$NPM_PAGES && echo \"const p='${PH}abcdefghijklmnopqrstuvwxyz0123';\" >> dist/client/_astro/c.js" "$HY_NPM"
built_case "posthog: CSP allows PostHog"          pass                  $P "$NPM_PAGES && csp \"$CSP_OK\"" "$HY_NPM"
built_case "posthog: CSP blocks the API"          "add connect-src https://eu.i.posthog.com" $P "$NPM_PAGES && csp \"script-src 'self' https://eu-assets.i.posthog.com; worker-src blob:\"" "$HY_NPM"
built_case "posthog: CSP blocks replay workers"   "add worker-src blob:" $P "$NPM_PAGES && csp \"script-src 'self' https://*.posthog.com; connect-src 'self' https://*.posthog.com\"" "$HY_NPM"
built_case "posthog: meta CSP checked too"        "add script-src https://eu-assets.i.posthog.com" $P "$NPM_PAGES && sed -i \"s#<head>#<head><meta http-equiv=\\\"Content-Security-Policy\\\" content=\\\"default-src 'self'\\\">#\" dist/client/index.html" "$HY_NPM"
built_case "posthog: snippet needs unsafe-inline" "script-src 'unsafe-inline'" $P "$SNIP_PAGES && csp \"$CSP_OK\"" "$HY_SNIP"
built_case "posthog: snippet, unsafe-inline"      pass                  $P "$SNIP_PAGES && csp \"$CSP_OK 'unsafe-inline'\" && sed -i \"s#script-src 'self'#script-src 'self' 'unsafe-inline'#\" dist/client/_headers" "$HY_SNIP"
built_case "posthog: proxy path, CSP self"        pass                  $P "$NPM_PAGES && csp \"worker-src 'self' blob:\"" '"policies":["posthog-hybrid"],"posthog":{"embed":"npm","apiHost":"/api/ingest"}'
built_case "posthog: policy off, nothing checked" pass                  $P ":"

echo "Discovery scan (check-discovery.mjs): SEO, AEO, GEO, AIO"
WORDS="This page exists so the discovery scan has real text to read: enough words that a crawler which does not run JavaScript still finds the substance of the page in its HTML, which is what search engines, answer engines and AI assistants index, quote and cite when they send people here."
ORG='<script type="application/ld+json">{"@context":"https://schema.org","@type":"Organization","name":"Example","url":"https://example.com/","sameAs":["https://www.linkedin.com/company/example"]}</script>'
# dpage FILE TITLE — a page that passes every discovery rule
dpage() {
  local url="${1%index.html}"; url="${url%.html}"
  mkdir -p "dist/client$(dirname "$1")"
  printf '<!doctype html><html lang="en"><head><meta name="viewport" content="width=device-width, initial-scale=1"><title>%s</title><meta name="description" content="About %s."><link rel="canonical" href="https://example.com%s"><meta property="og:title" content="%s"><meta property="og:description" content="About %s."><meta property="og:image" content="https://example.com/og.png"></head><body><h1>%s</h1><p>%s</p><a href="/">Home</a> <a href="/about/">About</a></body></html>' \
    "$2" "$2" "$url" "$2" "$2" "$2" "$WORDS" > "dist/client$1"
}
# inject FILE BEFORE HTML — insert HTML before the first BEFORE
inject() { node -e 'const fs=require("fs");const [f,w,h]=process.argv.slice(1);fs.writeFileSync(f,fs.readFileSync(f,"utf8").replace(w,h+w))' "$@"; }
sitemap() { { echo '<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'
  for u in "$@"; do echo "<url><loc>https://example.com$u</loc><lastmod>2026-09-01</lastmod></url>"; done; echo '</urlset>'; } > dist/client/sitemap.xml; }
discovered() {
  dpage /index.html "Home"; dpage /about/index.html "About"
  inject dist/client/index.html '</head>' "$ORG"
  echo png > dist/client/og.png
  printf 'User-agent: *\nContent-Signal: search=yes, ai-input=yes, ai-train=no\nAllow: /\n\nUser-agent: GPTBot\nUser-agent: ClaudeBot\nUser-agent: Google-Extended\nUser-agent: Applebot-Extended\nUser-agent: CCBot\nUser-agent: meta-externalagent\nUser-agent: Bytespider\nUser-agent: MistralAI-Training\nDisallow: /\n\nSitemap: https://example.com/sitemap.xml\n' > dist/client/robots.txt
  printf '/\n  Link: </llms.txt>; rel="describedby"; type="text/markdown"\n' > dist/client/_headers
  sitemap / /about/
  printf '# Example\n\n> The example site.\n\n- [About](/about/)\n' > dist/client/llms.txt
}
# disco_case NAME EXPECT(pass|warn:substring|substring) SETUP [CONFIG-FRAGMENT]
disco_case() {
  local name=$1 expect=$2 setup=$3 d out code; d="$(baseline)"; cd "$d" || return
  cfg "${4:-}"; discovered; eval "$setup"
  out="$(GITHUB_ENV= GITHUB_STEP_SUMMARY= SHIP_GATE_DIR="$d/.sg" node "$PREPARE" after-build 2>&1 &&
    SHIP_GATE_DIR="$d/.sg" node "$HERE/check-discovery.mjs" 2>&1)"; code=$?
  if [ "$expect" = pass ] && grep -q '::warning::' <<<"$out"; then bad "$name" "expected a clean pass, got warnings" "$out"
  else check "$name" "$expect" "$code" "$out"; fi
  rm -rf "$d"
}
disco_case "conforming build passes, no warnings" pass ":"
disco_case "specific business type as site owner" pass                         "sed -i 's#\"@type\":\"Organization\",\"name\":\"Example\"#\"@type\":\"Hotel\",\"name\":\"Example\",\"address\":\"1 Main St\"#' dist/client/index.html"
disco_case "Dentist as site owner"                 pass                         "sed -i 's#\"@type\":\"Organization\",\"name\":\"Example\"#\"@type\":\"Dentist\",\"name\":\"Example\",\"address\":\"1 Main St\"#' dist/client/index.html"
disco_case "business subtype still needs address" "missing address"             "sed -i 's#\"@type\":\"Organization\"#\"@type\":\"Plumber\"#' dist/client/index.html"
disco_case "robots.txt missing"                  "robots.txt: not in the build"   "rm dist/client/robots.txt"
disco_case "robots.txt without Sitemap"          "no \"Sitemap:\" line"           "printf 'User-agent: *\nAllow: /\n' > dist/client/robots.txt"
disco_case "robots.txt Sitemap off-site"         "is not an absolute URL on"      "printf 'User-agent: *\nAllow: /\nSitemap: https://cdn.example.net/sitemap.xml\n' > dist/client/robots.txt"
disco_case "robots.txt blocks everything"        "blocks Googlebot"               "printf 'User-agent: *\nDisallow: /\nSitemap: https://example.com/sitemap.xml\n' > dist/client/robots.txt"
disco_case "robots.txt blocks one page for Bing" "blocks bingbot"                 "printf 'User-agent: bingbot\nDisallow: /about/\n\nUser-agent: *\nAllow: /\nSitemap: https://example.com/sitemap.xml\n' > dist/client/robots.txt"
disco_case "longest match: Allow beats Disallow" pass                             "printf 'User-agent: *\nContent-Signal: search=yes, ai-input=yes, ai-train=no\nDisallow: /\nAllow: /$\nAllow: /about/\n\nUser-agent: GPTBot\nUser-agent: ClaudeBot\nUser-agent: Google-Extended\nUser-agent: Applebot-Extended\nUser-agent: CCBot\nUser-agent: meta-externalagent\nUser-agent: Bytespider\nUser-agent: MistralAI-Training\nDisallow: /\nSitemap: https://example.com/sitemap.xml\n' > dist/client/robots.txt"
disco_case "AI search crawler blocked"           "blocks OAI-SearchBot"           "printf 'User-agent: OAI-SearchBot\nDisallow: /\n\nUser-agent: *\nAllow: /\nSitemap: https://example.com/sitemap.xml\n' > dist/client/robots.txt"
disco_case "AI user-fetch crawler blocked"       "blocks Claude-User"             "printf 'User-agent: Claude-User\nUser-agent: GPTBot\nUser-agent: ClaudeBot\nUser-agent: Google-Extended\nUser-agent: Applebot-Extended\nUser-agent: CCBot\nUser-agent: meta-externalagent\nUser-agent: Bytespider\nUser-agent: MistralAI-Training\nDisallow: /\n\nUser-agent: *\nAllow: /\nSitemap: https://example.com/sitemap.xml\n' > dist/client/robots.txt"
disco_case "only training crawlers blocked"      pass                             "printf 'User-agent: *\nContent-Signal: search=yes, ai-input=yes, ai-train=no\nAllow: /\n\nUser-agent: GPTBot\nUser-agent: ClaudeBot\nUser-agent: Google-Extended\nUser-agent: Applebot-Extended\nUser-agent: CCBot\nUser-agent: meta-externalagent\nUser-agent: Bytespider\nUser-agent: MistralAI-Training\nDisallow: /\n\nSitemap: https://example.com/sitemap.xml\n' > dist/client/robots.txt"
disco_case "one training token unblocked"        "lets MistralAI-Training train"  "sed -i '/^User-agent: MistralAI-Training\$/d' dist/client/robots.txt"
disco_case "no training block at all"            "AI training is off by default"  "printf 'User-agent: *\nContent-Signal: search=yes, ai-input=yes, ai-train=no\nAllow: /\n\nUser-agent: OAI-SearchBot\nAllow: /\nSitemap: https://example.com/sitemap.xml\n' > dist/client/robots.txt"
disco_case "aiTraining allow, training allowed"  pass                             "printf 'User-agent: *\nContent-Signal: search=yes, ai-input=yes, ai-train=yes\nAllow: /\n\nUser-agent: GPTBot\nAllow: /\nSitemap: https://example.com/sitemap.xml\n' > dist/client/robots.txt" '"discovery":{"aiTraining":"allow"}'
disco_case "aiTraining allow, GPTBot blocked"    "but discovery.aiTraining is \"allow\"" ":" '"discovery":{"aiTraining":"allow"}'
disco_case "ai-train=yes under the default"      "ai-train=yes, but the site's policy is ai-train=no" "sed -i 's#ai-train=no#ai-train=yes#' dist/client/robots.txt"
RESERVE='"discovery":{"aiTraining":"reserve"}'
ROBOTS_RESERVE="printf 'User-agent: *\\nContent-Signal: search=yes, ai-input=yes, ai-train=no\\nAllow: /\\n\\nUser-agent: GPTBot\\nUser-agent: ClaudeBot\\nContent-Signal: search=yes, ai-input=yes, ai-train=no\\nAllow: /\\n\\nSitemap: https://example.com/sitemap.xml\\n' > dist/client/robots.txt"
disco_case "reserve: fetch allowed, ai-train=no"  pass                             "$ROBOTS_RESERVE" "$RESERVE"
disco_case "reserve: training tokens disallowed"  pass                             ":" "$RESERVE"
disco_case "reserve: named group lacks signal"    "the group governing GPTBot, ClaudeBot declares no" "$ROBOTS_RESERVE && sed -i '0,/^Allow: \\/\$/!{/^Content-Signal/d}' dist/client/robots.txt" "$RESERVE"
disco_case "reserve: * group lacks ai-train"      "the group governing Google-Extended" "$ROBOTS_RESERVE && sed -i '1,3s#, ai-train=no##' dist/client/robots.txt" "$RESERVE"
disco_case "reserve: ai-train=yes"                "ai-train=yes, but the site's policy is ai-train=no" "$ROBOTS_RESERVE && sed -i 's#ai-train=no#ai-train=yes#' dist/client/robots.txt" "$RESERVE"
disco_case "reserve: no Content-Signal at all"    "declares no \"Content-Signal: ai-train=no\"" "$ROBOTS_RESERVE && sed -i '/Content-Signal/d' dist/client/robots.txt" "$RESERVE"
disco_case "search=no"                           "Content-Signal search=no"       "sed -i 's#search=yes#search=no#' dist/client/robots.txt"
disco_case "ai-input=no"                         "Content-Signal ai-input=no"     "sed -i 's#ai-input=yes#ai-input=no#' dist/client/robots.txt"
disco_case "signal missing ai-input (warn)"      "warn:does not declare ai-input" "sed -i 's#ai-input=yes, ##' dist/client/robots.txt"
expect_prepare "discovery: bad aiTraining"       "discovery.aiTraining must be"   "cfg '\"discovery\":{\"aiTraining\":\"maybe\"}'"
expect_prepare "discovery: aiTraining reserve"    pass                           "cfg '\"discovery\":{\"aiTraining\":\"reserve\"}'"
disco_case "robots.txt without User-agent"        "has no \"User-agent:\" line"   "printf 'Content-Signal: search=yes, ai-input=yes, ai-train=no\nSitemap: https://example.com/sitemap.xml\n' > dist/client/robots.txt"
disco_case "no AI crawler group (warn)"          "warn:names no AI crawler"       "printf 'User-agent: *\nContent-Signal: search=yes, ai-input=yes, ai-train=yes\nAllow: /\nSitemap: https://example.com/sitemap.xml\n' > dist/client/robots.txt" '"discovery":{"aiTraining":"allow"}'
disco_case "no Content-Signal (warn)"            "warn:no \"Content-Signal:\" line" "sed -i '/Content-Signal/d' dist/client/robots.txt"
disco_case "Content-Signal unknown key"          "\"ai_train\" is not"            "sed -i 's#ai-train=no#ai_train=no#' dist/client/robots.txt"
disco_case "Content-Signal bad value"            "\"ai-train=maybe\" is not"      "sed -i 's#ai-train=no#ai-train=maybe#' dist/client/robots.txt"
disco_case "Content-Signal outside a group"      "before any User-agent line"     "sed -i '1i Content-Signal: search=yes' dist/client/robots.txt"
disco_case "no /sitemap.xml (warn)"              "warn:/sitemap.xml: not in the build" "mv dist/client/sitemap.xml dist/client/sitemap-index.xml && sed -i 's#sitemap.xml#sitemap-index.xml#' dist/client/robots.txt"
disco_case "/sitemap.xml redirects"              pass                             "mv dist/client/sitemap.xml dist/client/sitemap-index.xml && sed -i 's#sitemap.xml#sitemap-index.xml#' dist/client/robots.txt && printf '/sitemap.xml /sitemap-index.xml 301\n' > dist/client/_redirects"
disco_case "no Link header (warn)"               "warn:no Link header"            "rm dist/client/_headers"
disco_case "Link header from a /* rule"          pass                             "printf '/*\n  Link: </.well-known/api-catalog>; rel=\"api-catalog\"\n' > dist/client/_headers && mkdir -p dist/client/.well-known && echo '{}' > dist/client/.well-known/api-catalog"
disco_case "Link without an agent rel (warn)"    "warn:has no rel of"             "sed -i 's#describedby#bogus#' dist/client/_headers"
disco_case "Link target not built (warn)"        "warn:is not in the build"       "rm dist/client/llms.txt" '"discoveryOverrides":[{"rule":"llms-txt","level":"off","reason":"llms.txt waits on the content audit","restoreBy":"'"$FUTURE"'"}]'
disco_case "Link malformed (warn)"               "warn:does not start with <URI>" "printf '/\n  Link: /llms.txt; rel=describedby\n' > dist/client/_headers"
disco_case "no sitemap"                          "no sitemap found"               "rm dist/client/sitemap.xml && printf 'User-agent: *\nAllow: /\n' > dist/client/robots.txt"
disco_case "sitemap index with a child sitemap"  pass                             "mv dist/client/sitemap.xml dist/client/sitemap-0.xml && printf '<sitemapindex><sitemap><loc>https://example.com/sitemap-0.xml</loc></sitemap></sitemapindex>' > dist/client/sitemap-index.xml && sed -i 's#sitemap.xml#sitemap-index.xml#' dist/client/robots.txt && printf '/sitemap.xml /sitemap-index.xml 301\n' > dist/client/_redirects"
disco_case "sitemap child missing"               "not in the build"               "printf '<sitemapindex><sitemap><loc>https://example.com/sitemap-9.xml</loc></sitemap></sitemapindex>' > dist/client/sitemap.xml"
disco_case "sitemap misses a page"               "indexable, but not in the sitemap" "sitemap /"
disco_case "sitemap lists a redirecting URL"     "that URL redirects"             "sitemap / /about/ /about"
disco_case "sitemap lists a noindex page"        "the page is noindex"            "dpage /draft/index.html Draft && inject dist/client/draft/index.html '</head>' '<meta name=\"robots\" content=\"noindex\">' && sitemap / /about/ /draft/"
disco_case "sitemap lists a missing page"        "the build does not emit it"     "sitemap / /about/ /gone/"
disco_case "sitemap URL off-site"                "is not on https://example.com"  "sed -i 's#https://example.com/about/#https://www.example.com/about/#' dist/client/sitemap.xml"
disco_case "sitemap lastmod not a date"          "is not a W3C date"              "sed -i 's#2026-09-01#1 Sept 2026#' dist/client/sitemap.xml"
disco_case "sitemap without lastmod (warn)"      "warn:without lastmod"           "sed -i 's#<lastmod>2026-09-01</lastmod>##g' dist/client/sitemap.xml"
disco_case "canonical missing"                   "0 canonical links"              "sed -i 's#<link rel=\"canonical\"[^>]*>##' dist/client/about/index.html"
disco_case "canonical off-site"                  "not an absolute URL on"         "sed -i 's#canonical\" href=\"https://example.com#canonical\" href=\"https://staging.example.com#' dist/client/about/index.html"
disco_case "canonical to a redirecting URL"      "is not an indexable page"       "sed -i 's#canonical\" href=\"https://example.com/about/#canonical\" href=\"https://example.com/about#' dist/client/about/index.html"
disco_case "canonicalised page left in sitemap"  "its canonical is /"             "sed -i 's#canonical\" href=\"https://example.com/about/#canonical\" href=\"https://example.com/#' dist/client/about/index.html"
disco_case "canonicalised page out of sitemap"   pass                             "sed -i 's#canonical\" href=\"https://example.com/about/#canonical\" href=\"https://example.com/#' dist/client/about/index.html && sitemap /"
disco_case "no html lang"                        "no lang attribute"              "sed -i 's#<html lang=\"en\">#<html>#' dist/client/about/index.html"
disco_case "no viewport"                         "name=\"viewport\""              "sed -i 's#<meta name=\"viewport\"[^>]*>##' dist/client/about/index.html"
disco_case "broken internal link"                "does not emit: /missing/"       "inject dist/client/about/index.html '</body>' '<a href=\"/missing/\">x</a>'"
disco_case "relative and absolute links resolve" pass                             "inject dist/client/about/index.html '</body>' '<a href=\"../\">up</a><a href=\"https://example.com/about/#team\">team</a><a href=\"/about\">slashless</a><a href=\"/og.png?v=2\">img</a><a href=\"https://other.example/\">out</a><a href=\"mailto:a@example.com\">mail</a>'"
disco_case "link covered by _redirects"          pass                             "inject dist/client/about/index.html '</body>' '<a href=\"/old/page\">old</a>' && printf '/old/* /about/ 301\n' > dist/client/_redirects"
disco_case "link under ignoreLinks"              pass                             "inject dist/client/about/index.html '</body>' '<a href=\"/api/logout\">x</a>'" '"discovery":{"ignoreLinks":["/api/"]}'
disco_case "og:image missing"                    "missing og:image"               "sed -i 's#<meta property=\"og:image\"[^>]*>##' dist/client/about/index.html"
disco_case "og:image relative"                   "must be an absolute URL"        "sed -i 's#og:image\" content=\"https://example.com/og.png#og:image\" content=\"/og.png#' dist/client/about/index.html"
disco_case "og:image not in the build"           "is not in the build"            "rm dist/client/og.png"
disco_case "JSON-LD invalid"                     "is not valid JSON"              "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@type\":}</script>'"
disco_case "JSON-LD without schema.org context"  "no schema.org @context"         "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@type\":\"WebPage\"}</script>'"
disco_case "Article missing datePublished"       "missing datePublished"          "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":\"BlogPosting\",\"headline\":\"About\",\"author\":{\"@type\":\"Person\",\"name\":\"Sam\"},\"dateModified\":\"2026-09-01\"}</script>'"
disco_case "Article without dateModified (warn)" "warn:no dateModified"          "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":\"Article\",\"headline\":\"About\",\"author\":{\"@type\":\"Person\",\"name\":\"Sam\"},\"datePublished\":\"2026-09-01\"}</script>'"
disco_case "@graph nodes share the context"      pass                             "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@graph\":[{\"@type\":\"WebSite\",\"name\":\"Example\",\"url\":\"https://example.com/\"},{\"@type\":\"WebPage\",\"name\":\"About\"}]}</script>'"
FAQ='<script type="application/ld+json">{"@context":"https://schema.org","@type":"FAQPage","mainEntity":[{"@type":"Question","name":"How long does setup take?","acceptedAnswer":{"@type":"Answer","text":"About a week."}}]}</script>'
disco_case "FAQ question not on the page"        "not on the page"                "inject dist/client/about/index.html '</head>' '$FAQ'"
disco_case "FAQ question on the page"            pass                             "inject dist/client/about/index.html '</head>' '$FAQ' && inject dist/client/about/index.html '</body>' '<h2>How long does setup take&#x3F;</h2><p>About a week.</p>'"
FAQSUB='<script type="application/ld+json">{"@context":"https://schema.org","@type":"FAQPage","mainEntity":[{"@type":"Question","name":"What is CuSO4 called?","acceptedAnswer":{"@type":"Answer","text":"Copper(II) sulphate."}}]}</script>'
disco_case "FAQ question with inline markup"     pass                             "inject dist/client/about/index.html '</head>' '$FAQSUB' && inject dist/client/about/index.html '</body>' '<h2>What is <span class=\"f\">CuSO<sub>4</sub></span> called&#x3F;</h2><p>Copper(II) sulphate.</p>'"
disco_case "FAQ answer missing"                  "acceptedAnswer.text"            "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":\"FAQPage\",\"mainEntity\":[{\"@type\":\"Question\",\"name\":\"Why?\"}]}</script>'"
disco_case "home without site entity"            "no Organization"                "sed -i 's#<script type=\"application/ld+json\">.*</script>##' dist/client/index.html"
disco_case "LocalBusiness needs an address"      "missing address"                "sed -i 's#\"@type\":\"Organization\"#\"@type\":\"LocalBusiness\"#' dist/client/index.html"
disco_case "site entity url off-site"            "url must be on"                 "sed -i 's#\"url\":\"https://example.com/\"#\"url\":\"https://example.org/\"#' dist/client/index.html"
disco_case "site entity without sameAs (warn)"   "warn:no sameAs"                 "sed -i 's#,\"sameAs\":\[[^]]*\]##' dist/client/index.html"
disco_case "nested page without breadcrumbs (warn)" "warn:BreadcrumbList"         "dpage /guides/setup/index.html Setup && sitemap / /about/ /guides/setup/"
disco_case "thin page: the no-JS ratio is the browser suite's" pass               "sed -i \"s#\$WORDS#Short.#\" dist/client/about/index.html"
TEN="for n in 1 2 3 4 5 6 7 8 9 10; do dpage /p\$n/index.html P\$n && inject dist/client/index.html '</body>' \"<a href=/p\$n/>p\$n</a>\"; done && sitemap / /about/ /p1/ /p2/ /p3/ /p4/ /p5/ /p6/ /p7/ /p8/ /p9/ /p10/"
disco_case "sitemap lastmod bulk-stamped (warn)"  "warn:12 of the 12 URLs with a lastmod share 2026-09-01" "$TEN"
disco_case "bulk: 90% of present lastmods (warn)" "warn:11 of the 12 URLs"     "$TEN && sed -i '0,/2026-09-01/s//2026-08-14/' dist/client/sitemap.xml"
disco_case "bulk: missing lastmods are ignored (warn)" "warn:10 of the 10 URLs" "$TEN && sed -i '0,/<lastmod>2026-09-01<\\/lastmod>/s///' dist/client/sitemap.xml && sed -i '0,/<lastmod>2026-09-01<\\/lastmod>/s///' dist/client/sitemap.xml"
disco_case "bulk: under 90% pass"                 pass                            "$TEN && sed -i '0,/2026-09-01/s//2026-08-14/' dist/client/sitemap.xml && sed -i '0,/2026-09-01/s//2026-08-15/' dist/client/sitemap.xml && sed -i '0,/2026-09-01/s//2026-08-16/' dist/client/sitemap.xml"
disco_case "bulk: under 10 URLs pass"             pass                            "for n in 1 2 3 4 5 6 7; do dpage /p\$n/index.html P\$n && inject dist/client/index.html '</body>' \"<a href=/p\$n/>p\$n</a>\"; done && sitemap / /about/ /p1/ /p2/ /p3/ /p4/ /p5/ /p6/ /p7/"
disco_case "bulk: lastmod from git (lastmod.json)" pass                           "$TEN && mkdir -p src/data && echo '{}' > src/data/lastmod.json"
disco_case "bulk: the first commit's date"        pass                            "$TEN && git add -A >/dev/null && GIT_COMMITTER_DATE=2026-09-01T12:00:00Z git -c user.email=t@t -c user.name=t commit -qm first"
disco_case "sitemap lastmod is the build time (warn)" "warn:carry the build's own time" "sed -i \"s#<lastmod>2026-09-01</lastmod>#<lastmod>\$(date -u +%FT%TZ)</lastmod>#\" dist/client/sitemap.xml"
disco_case "local img without width and height"   "<img> without width and height (/og.png)" "inject dist/client/about/index.html '</body>' '<img src=\"/og.png\" alt=\"Logo\">'"
disco_case "local img with width and height"      pass                             "inject dist/client/about/index.html '</body>' '<img src=\"/og.png\" alt=\"Logo\" width=\"40\" height=\"40\">'"
disco_case "data-width is not a width"           "<img> without width and height" "inject dist/client/about/index.html '</body>' '<img src=\"/og.png\" alt=\"Logo\" data-width=\"40\" data-height=\"40\">'"
disco_case "remote img is not the build's"        pass                             "inject dist/client/about/index.html '</body>' '<img src=\"https://cdn.other.example/a.png\" alt=\"Partner\">'"
disco_case "img in noscript is not counted"       pass                             "inject dist/client/about/index.html '</body>' '<noscript><img src=\"/og.png\" alt=\"\"></noscript>'"
disco_case "two Q&A pairs, no markup (warn)"     "warn:2 question-and-answer pairs" "inject dist/client/about/index.html '</body>' '<main><h2>How does it work?</h2><p>Simply.</p><h2>What does it cost?</h2><p>Little.</p></main>'"
disco_case "an FAQ heading alone is not an FAQ"   pass                             "inject dist/client/about/index.html '</body>' '<h2>Frequently asked questions</h2><p>Ask us anything.</p>'"
disco_case "one Q&A pair is not an FAQ"           pass                             "inject dist/client/about/index.html '</body>' '<h2>How does it work?</h2><p>Simply.</p>'"
disco_case "questions without answers"            pass                             "inject dist/client/about/index.html '</body>' '<h2>How does it work?</h2><h2>What does it cost?</h2><h2>Who is it for?</h2>'"
disco_case "question headings in the footer"      pass                             "inject dist/client/about/index.html '</body>' '<footer><h2>Need help?</h2><p>Write to us.</p><h2>Hiring?</h2><p>See jobs.</p></footer>'"
disco_case "question headings outside <main>"     pass                             "inject dist/client/about/index.html '</body>' '<main><p>Body.</p></main><h2>Need help?</h2><p>Write to us.</p><h2>Hiring?</h2><p>See jobs.</p>'"
disco_case "visible FAQ with FAQPage markup"      pass                             "inject dist/client/about/index.html '</head>' '$FAQ' && inject dist/client/about/index.html '</body>' '<h2>FAQ</h2><h3>How long does setup take&#x3F;</h3><p>About a week.</p>'"
disco_case "orphan page (warn)"                   "warn:no other page in the build links to it" "dpage /lonely/index.html Lonely && sitemap / /about/ /lonely/"
DEEP="for n in 1 2 3 4; do dpage /d\$n/index.html D\$n; done && inject dist/client/about/index.html '</body>' '<a href=\"/d1/\">d1</a>' && inject dist/client/d1/index.html '</body>' '<a href=\"/d2/\">d2</a>' && inject dist/client/d2/index.html '</body>' '<a href=\"/d3/\">d3</a>' && inject dist/client/d3/index.html '</body>' '<a href=\"/d4/\">d4</a>' && sitemap / /about/ /d1/ /d2/ /d3/ /d4/ && sed -i '0,/2026-09-01/s//2026-08-14/' dist/client/sitemap.xml"
disco_case "page 4 clicks deep (warn)"            "warn:4 clicks from the home page" "$DEEP"
disco_case "pages unreachable from home (warn)"   "warn:none of them can be reached from the home page" "dpage /x/index.html X && dpage /y/index.html Y && inject dist/client/x/index.html '</body>' '<a href=\"/y/\">y</a>' && inject dist/client/y/index.html '</body>' '<a href=\"/x/\">x</a>' && sitemap / /about/ /x/ /y/"
disco_case "link through a redirect counts"       pass                             "dpage /new/index.html New && printf '/old /new/ 301\n' > dist/client/_redirects && inject dist/client/about/index.html '</body>' '<a href=\"/old\">old</a>' && sitemap / /about/ /new/"
disco_case "usage opt-out under * (warn)"         "warn:where it has no effect"    "sed -i 's#^Allow: /\$#Allow: /\\nDisallow: /__usage_ai-training#' dist/client/robots.txt"
disco_case "usage opt-out in its own group"       pass                             "printf '\\nUser-agent: __usage_ai-training\\nDisallow: /\\n' >> dist/client/robots.txt"
disco_case "nested Organization without url"      "Organization is missing url"    "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":\"Organization\",\"name\":\"Partner\"}</script>'"
disco_case "Offer without priceCurrency"          "Offer is missing priceCurrency" "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":\"Product\",\"name\":\"Kit\",\"offers\":{\"@type\":\"Offer\",\"price\":\"10\"}}</script>'"
disco_case "Person alumniOf/worksFor need no url" pass "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":\"Person\",\"name\":\"Sam\",\"alumniOf\":{\"@type\":\"CollegeOrUniversity\",\"name\":\"Uni\"},\"worksFor\":{\"@type\":\"Organization\",\"name\":\"Acme\"}}</script>'"
disco_case "makesOffer of a Service needs no price" pass "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":\"Organization\",\"name\":\"Acme\",\"url\":\"https://example.com/\",\"makesOffer\":{\"@type\":\"Offer\",\"itemOffered\":{\"@type\":\"Service\",\"name\":\"Audits\"}}}</script>'"
disco_case "Offer price in priceSpecification" pass "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":\"Product\",\"name\":\"Kit\",\"offers\":{\"@type\":\"Offer\",\"priceSpecification\":{\"@type\":\"UnitPriceSpecification\",\"price\":\"10\",\"priceCurrency\":\"EUR\"}}}</script>'"
disco_case "priceSpecification without currency" "Offer is missing priceSpecification.priceCurrency" "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":\"Product\",\"name\":\"Kit\",\"offers\":{\"@type\":\"Offer\",\"priceSpecification\":{\"price\":\"10\"}}}</script>'"
disco_case "QAPage Question with suggestedAnswer" pass "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":\"QAPage\",\"mainEntity\":{\"@type\":\"Question\",\"name\":\"How?\",\"answerCount\":1,\"suggestedAnswer\":{\"@type\":\"Answer\",\"text\":\"Like this.\"}}}</script>'"
disco_case "publisher Organization without url" "Organization is missing url" "inject dist/client/about/index.html '</head>' '<script type=\"application/ld+json\">{\"@context\":\"https://schema.org\",\"@type\":\"BlogPosting\",\"headline\":\"About\",\"datePublished\":\"2026-09-01\",\"dateModified\":\"2026-09-01\",\"author\":{\"@type\":\"Person\",\"name\":\"Sam\"},\"publisher\":{\"@type\":\"Organization\",\"name\":\"Acme\"}}</script>'"
disco_case "llms.txt: sections are optional"      pass                             ":"
disco_case "nosnippet (warn)"                    "warn:stops Google quoting"      "inject dist/client/about/index.html '</head>' '<meta name=\"robots\" content=\"index, nosnippet\">'"
disco_case "page over Googlebot's 2 MB fetch"      "Googlebot reads only the first" "python3 -c \"open('dist/client/about/index.html','a').write('<!--'+'x'*2100000+'-->')\""
disco_case "head past the 2 MB cut is named"      "never sees <title>"             "python3 -c \"import re;p='dist/client/about/index.html';h=open(p).read();open(p,'w').write(re.sub('<head>','<head><!--'+'x'*2100000+'-->',h,count=1))\""
disco_case "page just under the 2 MB limit"       pass                             "python3 -c \"open('dist/client/about/index.html','a').write('<!--'+'x'*2000000+'-->')\""
disco_case "max-image-preview:none (warn)"       "warn:hides the page"            "inject dist/client/about/index.html '</head>' '<meta name=\"googlebot\" content=\"max-image-preview:none\">'"
disco_case "no llms.txt (warn)"                  "warn:llms.txt: not in the build" "rm dist/client/llms.txt"
disco_case "llms.txt malformed"                  "must start with"                "printf 'Example site\n- [About](/about/)\n' > dist/client/llms.txt"
ROBOTS_BAIDU="printf 'User-agent: Baiduspider\nDisallow: /\n\nUser-agent: *\nContent-Signal: search=yes, ai-input=yes, ai-train=no\nAllow: /\n\nUser-agent: GPTBot\nUser-agent: ClaudeBot\nUser-agent: Google-Extended\nUser-agent: Applebot-Extended\nUser-agent: CCBot\nUser-agent: meta-externalagent\nUser-agent: Bytespider\nUser-agent: MistralAI-Training\nDisallow: /\nSitemap: https://example.com/sitemap.xml\n' > dist/client/robots.txt"
disco_case "extra crawler blocked when listed"   "blocks Baiduspider"             "$ROBOTS_BAIDU" '"discovery":{"searchCrawlers":["Baiduspider"]}'
disco_case "extra crawler not listed: unchecked" pass                             "$ROBOTS_BAIDU"
disco_case "302 redirect (warn)"                 "warn:a temporary move"          "printf '/old /about/ 302\n' > dist/client/_redirects"
disco_case "redirect with no status (warn)"      "warn:default when no status"    "printf '/old /about/\n' > dist/client/_redirects"
disco_case "301, 308 and rewrites pass"          pass                             "printf '/old /about/ 301\n/new /about/ 308\n/alias /about/ 200\n' > dist/client/_redirects"
RTL="dpage /ar/index.html Arabic && sed -i 's#<html lang=\"en\">#<html lang=\"ar\">#' dist/client/ar/index.html && sitemap / /about/ /ar/ && inject dist/client/index.html '</body>' '<a href=\"/ar/\">العربية</a>'"
RTLDIR="$RTL && sed -i 's#<html lang=\"ar\">#<html lang=\"ar\" dir=\"rtl\">#' dist/client/ar/index.html"
disco_case "RTL page without dir"                "has no dir=\"rtl\""             "$RTL"
disco_case "RTL page with dir on html"           pass                             "$RTLDIR"
disco_case "RTL region subtag, dir on body"      pass                             "$RTL && sed -i 's#<html lang=\"ar\">#<html lang=\"ar-AE\">#; s#<body>#<body dir=\"rtl\">#' dist/client/ar/index.html"
HL_EN='<link rel="alternate" hreflang="en" href="https://example.com/"><link rel="alternate" hreflang="ar" href="https://example.com/ar/">'
disco_case "hreflang pair links both ways"       pass                             "$RTLDIR && inject dist/client/index.html '</head>' '$HL_EN' && inject dist/client/ar/index.html '</head>' '$HL_EN'"
disco_case "hreflang one way (warn)"             "warn:has no hreflang link back" "$RTLDIR && inject dist/client/index.html '</head>' '$HL_EN'"
disco_case "hreflang to a missing page (warn)"   "warn:not an indexable page"     "inject dist/client/index.html '</head>' '<link rel=\"alternate\" hreflang=\"fr\" href=\"https://example.com/fr/\">'"
disco_case "Markdown mirror indexable (warn)"    "warn:can be indexed as duplicates" "echo '# About' > dist/client/about.md && printf '# Example\n\n> The example site.\n\n- [About](/about.md)\n' > dist/client/llms.txt"
disco_case "Markdown mirror sends noindex"       pass                             "echo '# About' > dist/client/about.md && printf '# Example\n\n> The example site.\n\n- [About](https://example.com/about.md)\n' > dist/client/llms.txt && printf '/*.md\n  X-Robots-Tag: noindex\n' >> dist/client/_headers"
disco_case "rule lowered with a reason"          "warn:0 canonical links"         "sed -i 's#<link rel=\"canonical\"[^>]*>##' dist/client/about/index.html" "\"discoveryOverrides\":[{\"rule\":\"canonical\",\"level\":\"warn\",\"reason\":\"Canonicals ship with the new layout\",\"restoreBy\":\"$FUTURE\"}]"
disco_case "warning raised to error"             "llms.txt: not in the build"     "rm dist/client/llms.txt" '"discoveryOverrides":[{"rule":"llms-txt","level":"error"}]'
disco_case "rule turned off (warns it is lowered)" "warn:lowered to off"          "rm dist/client/llms.txt" "\"discoveryOverrides\":[{\"rule\":\"llms-txt\",\"level\":\"off\",\"reason\":\"llms.txt waits on the content audit\",\"restoreBy\":\"$FUTURE\"}]"

echo "Post-deploy live checks (check-live.mjs)"
# live_case NAME EXPECT(pass|warn:substring|substring) OVERRIDES-JSON [LEVELS-JSON] [AI-TRAINING]
# A stand-in production: a conforming site unless OVERRIDES replaces a path's
# { status, type, body, link } (the "md" key answers Accept: text/markdown on /).
LIVE_SERVER='
const http = require("http");
const good = {
  "/robots.txt": { type: "text/plain", body: "User-agent: *\nContent-Signal: search=yes, ai-input=yes, ai-train=no\nAllow: /\n\nUser-agent: GPTBot\nUser-agent: ClaudeBot\nUser-agent: Google-Extended\nUser-agent: Applebot-Extended\nUser-agent: CCBot\nUser-agent: meta-externalagent\nUser-agent: Bytespider\nUser-agent: MistralAI-Training\nDisallow: /\n\nSitemap: SITE/sitemap.xml\n" },
  "/sitemap.xml": { type: "application/xml", body: "<urlset><url><loc>SITE/</loc></url></urlset>" },
  "/": { type: "text/html; charset=utf-8", body: "<!doctype html><h1>Home</h1>", link: "</llms.txt>; rel=\"describedby\"" },
  md: { type: "text/markdown; charset=utf-8", body: "# Home\n" },
};
const routes = { ...good, ...JSON.parse(process.env.OVERRIDES) };
const srv = http.createServer((req, res) => {
  const path = req.url.split("?")[0];
  const md = path === "/" && /text\/markdown/.test(req.headers.accept || "");
  const r = routes[md ? "md" : path];
  if (!r) { res.writeHead(404); return res.end(); }
  const site = "http://127.0.0.1:" + srv.address().port;
  res.writeHead(r.status || 200, { "content-type": r.type || "", ...(r.link ? { link: r.link } : {}) });
  res.end((r.body || "").replaceAll("SITE", site));
});
srv.listen(0, "127.0.0.1", () => console.log(srv.address().port));
'
live_case() {
  local name=$1 expect=$2 port pid out code
  exec 3< <(OVERRIDES="$3" node -e "$LIVE_SERVER")
  pid=$!; read -r port <&3
  out="$(SHIP_GATE_SITE_URL="http://127.0.0.1:$port" SHIP_GATE_SMOKE_PATHS="/ /robots.txt" SHIP_GATE_DISCOVERY_LEVELS="${4:-}" SHIP_GATE_AI_TRAINING="${5:-}" \
    node "$HERE/check-live.mjs" 2>&1)"; code=$?
  kill "$pid" 2>/dev/null; exec 3<&-
  if [ "$expect" = pass ] && grep -q '::warning::' <<<"$out"; then bad "$name" "expected a clean pass, got warnings" "$out"
  else check "$name" "$expect" "$code" "$out"; fi
}
live_case "production conforms"                  pass                           '{}'
live_case "robots.txt served as HTML"            "expects text/plain"           '{"/robots.txt":{"type":"text/html","body":"User-agent: *\nAllow: /\n"}}'
live_case "robots.txt without User-agent"        "no \"User-agent:\" line"      '{"/robots.txt":{"type":"text/plain","body":"Sitemap: SITE/sitemap.xml\n"}}'
live_case "robots.txt answers 500"               "answered 500"                 '{"/robots.txt":{"status":500}}'
live_case "robots.txt missing warns"             "warn:serves no robots.txt"    '{"/robots.txt":{"status":404}}'
live_case "sitemap in robots.txt is 404"         "answered 404"                 '{"/sitemap.xml":{"status":404}}'
live_case "sitemap served as HTML"               "not XML"                      '{"/sitemap.xml":{"type":"text/html","body":"<urlset></urlset>"}}'
live_case "sitemap-live lowered to warn"         "warn:answered 404"            '{"/sitemap.xml":{"status":404}}' '{"sitemap-live":"warn"}'
# v4: live behaviour is website-audit's. Production's crawler rules, Link header and Markdown
# negotiation no longer fail or warn the deploy.
live_case "served crawler rules are website-audit's" pass                       '{"/robots.txt":{"type":"text/plain","body":"User-agent: PerplexityBot\nDisallow: /\n\nUser-agent: *\nAllow: /\n\nSitemap: SITE/sitemap.xml\n"}}'
live_case "served training rules are website-audit's" pass                      '{"/robots.txt":{"type":"text/plain","body":"User-agent: *\nAllow: /\n\nSitemap: SITE/sitemap.xml\n"}}'
live_case "Link header and Markdown are website-audit's" pass                   '{"/":{"type":"text/html","body":"<h1>Home</h1>"},"md":{"type":"text/html","body":"<h1>Home</h1>"}}'
d="$(baseline)"; cd "$d" && cfg "\"discoveryOverrides\":[{\"rule\":\"sitemap-live\",\"level\":\"warn\",\"reason\":\"The CDN rewrites the sitemap type until the move\",\"restoreBy\":\"$FUTURE\"}]" && : > "$d/env"
out="$(GITHUB_ENV="$d/env" node "$PREPARE" post-deploy 2>&1)"; code=$?
check "post-deploy exports discovery levels" pass "$code" "$out"
if grep -q '^SHIP_GATE_DISCOVERY_LEVELS=.*"sitemap-live":"warn"' "$d/env"; then ok "post-deploy levels carry the override"
else bad "post-deploy levels carry the override" "SHIP_GATE_DISCOVERY_LEVELS missing or wrong" "$(cat "$d/env")"; fi
cd / && rm -rf "$d"
# `curl | grep -q` under the runner's pipefail reads a match as a miss: grep
# exits early, curl fails writing (23), and the pipeline fails. The wait step
# then never saw production serve the commit, and the PostHog check passed
# whenever it matched. Fetch into a variable, then grep.
piped="$(grep -hvE '^[[:space:]]*#' "$HERE/../post-deploy/action.yml" "$HERE/../action.yml" | grep -E 'curl[^#]*\|[[:space:]]*grep[[:space:]]+-[a-zA-Z]*q' || true)"
if [ -z "$piped" ]; then ok "actions never pipe curl into grep -q"
else bad "actions never pipe curl into grep -q" "fetch into a variable, then grep" "$piped"; fi

# check-posthog-live.mjs (posthog-hybrid): production starts PostHog with a live key.
# The stand-in production proxies PostHog at /ingest, so the key check stays local.
ph_live_case() {
  local name=$1 expect=$2 port pid out code
  exec 3< <(OVERRIDES="$3" node -e "$LIVE_SERVER")
  pid=$!; read -r port <&3
  out="$(SHIP_GATE_SITE_URL="http://127.0.0.1:$port" SHIP_GATE_POSTHOG_API_HOST=/ingest SHIP_GATE_POSTHOG_TEST_KEY="$TK" \
    node "$HERE/check-posthog-live.mjs" 2>&1)"; code=$?
  kill "$pid" 2>/dev/null; exec 3<&-
  check "$name" "$expect" "$code" "$out"
}
LIVE_KEY="${PH}abcdefghijklmnopqrstuvwxyz0123"
LIVE_CONFIG="\"/ingest/array/$LIVE_KEY/config.js\":{\"type\":\"text/javascript\",\"body\":\"x\"},\"/ingest/static/recorder.js\":{\"type\":\"application/javascript\",\"body\":\"x\"}"
ph_live_case "production starts PostHog (inline)"  pass                     "{\"/\":{\"type\":\"text/html\",\"body\":\"<script>posthog.init('$LIVE_KEY')</script>\"},$LIVE_CONFIG}"
ph_live_case "production starts PostHog (bundle)"  pass                     "{\"/\":{\"type\":\"text/html\",\"body\":\"<script type=module src=/_astro/a.js></script>\"},\"/_astro/a.js\":{\"body\":\"import './c.js';\"},\"/_astro/c.js\":{\"body\":\"const k='$LIVE_KEY'\"},$LIVE_CONFIG}"
ph_live_case "production without PostHog"          "no project key"         '{}'
ph_live_case "production ships the CI key"         "CI PostHog key"         "{\"/\":{\"type\":\"text/html\",\"body\":\"<script>posthog.init('$TK')</script>\"}}"
ph_live_case "production key unknown to PostHog"   "does not know the project key" "{\"/\":{\"type\":\"text/html\",\"body\":\"<script>posthog.init('$LIVE_KEY')</script>\"}}"
ph_live_case "proxy serves HTML for recorder.js"    "does not serve PostHog's assets" "{\"/\":{\"type\":\"text/html\",\"body\":\"<script>posthog.init('$LIVE_KEY')</script>\"},\"/ingest/array/$LIVE_KEY/config.js\":{\"type\":\"text/javascript\",\"body\":\"x\"},\"/ingest/static/recorder.js\":{\"type\":\"text/html\",\"body\":\"<h1>404</h1>\"}}"
LIVE_HOME="\"/\":{\"type\":\"text/html\",\"body\":\"<script>posthog.init('$LIVE_KEY')</script>\"}"
ph_live_case "proxy refuses /static/ on purpose"   pass                     "{$LIVE_HOME,\"/ingest/array/$LIVE_KEY/config.js\":{\"type\":\"text/javascript\",\"body\":\"x\"},\"/ingest/static/recorder.js\":{\"status\":404,\"type\":\"text/plain;charset=UTF-8\",\"body\":\"Not found\"}}"
ph_live_case "proxy not routed: empty 404"        "does not serve PostHog's assets" "{$LIVE_HOME,\"/ingest/array/$LIVE_KEY/config.js\":{\"type\":\"text/javascript\",\"body\":\"x\"}}"
ph_live_case "remote config answered by the site"  "came back as HTML"      "{$LIVE_HOME,\"/ingest/array/$LIVE_KEY/config.js\":{\"type\":\"text/html\",\"body\":\"<h1>Home</h1>\"}}"
ph_live_case "production leaks a personal key"     "personal API key"       "{\"/\":{\"type\":\"text/html\",\"body\":\"<script>const p='${PHX}abcdefghijklmnopqrstuvwxyz0123'</script>\"}}"

# check-headers-live.mjs: a WAF or rate limit refusing a plain request fails; nothing else does.
hd_live_case() {
  local name=$1 expect=$2 port pid out code
  exec 3< <(OVERRIDES="$3" node -e "$LIVE_SERVER")
  pid=$!; read -r port <&3
  out="$(SHIP_GATE_SITE_URL="http://127.0.0.1:$port" SHIP_GATE_SMOKE_PATHS="/" node "$HERE/check-headers-live.mjs" 2>&1)"; code=$?
  kill "$pid" 2>/dev/null; exec 3<&-
  if [ "$expect" = pass ] && grep -q '::warning::' <<<"$out"; then bad "$name" "expected a clean pass, got warnings" "$out"
  else check "$name" "$expect" "$code" "$out"; fi
}
hd_live_case "plain requests answered, no ETag needed" pass                     '{}'
hd_live_case "WAF answers 403"                    "answered 403"                '{"/":{"status":403,"type":"text/html","body":"denied"}}'
hd_live_case "rate limit on robots.txt"           "answered 429"                '{"/robots.txt":{"status":429,"type":"text/plain","body":"slow down"}}'
# v4: field Core Web Vitals, Zaraz and freshness headers are website-audit's.
if [ -e "$HERE/check-analytics-live.mjs" ] || grep -qE 'chromeuxreport|CRUX_API_KEY|cdn-cgi/zaraz|etag' "$HERE/post-deploy.sh" "$HERE/check-headers-live.mjs" "$HERE/check-live.mjs" "$HERE/../post-deploy/action.yml"; then
  bad "post-deploy checks deploy health only" "a CrUX, Zaraz or freshness check is left" ""
else ok "post-deploy checks deploy health only"; fi

echo "Results for website-audit (results.mjs)"
has_text() { if grep -qF -- "$3" "$HERE/../$2"; then ok "$1"; else bad "$1" "$2 lacks: $3" ""; fi; }
# A gate run's reports, as the scans and specs write them; results.mjs turns them into results.json.
res_dir="$(mktemp -d)"; mkdir -p "$res_dir/reports/render"
( d="$(baseline)"; cd "$d" && cfg '' && discovered && sed -i 's#<lastmod>2026-09-01</lastmod>##' dist/client/sitemap.xml \
  && GITHUB_ENV= GITHUB_STEP_SUMMARY= SHIP_GATE_DIR="$res_dir" node "$PREPARE" after-build >/dev/null 2>&1 \
  && SHIP_GATE_DIR="$res_dir" node "$HERE/check-discovery.mjs" >/dev/null 2>&1; \
  SHIP_GATE_DIR="$res_dir" node "$HERE/check-structure.mjs" >/dev/null 2>&1; rm -rf "$d" )
printf '{"path":"/about/","findings":{"rendered-content":["without JavaScript the page has 3 of 300 words"],"lazy-first-viewport":[],"content-parity":[]}}' > "$res_dir/reports/render/about.json"
# Playwright's JSON report: /about/ fails axe, the 320px reflow and history, / warns on keyboard; the render test for
# /contact/ threw before writing its file; the edge spec passed.
cat > "$res_dir/reports/playwright.json" <<'JSON'
{"suites":[{"file":"page.spec.ts","specs":[
  {"title":"/about/: smoke, axe, consent, CSP, keyboard, reflow and history","file":"page.spec.ts","tests":[{"status":"unexpected","results":[{"errors":[{"message":"Error: axe (WCAG 2.2 AA)\n\nexpect(received)"},{"message":"Error: 320px: page is 40px wider than the viewport"},{"message":"Error: history: the page added 1 history entry without a click"}]}]}]},
  {"title":"/: smoke, axe, consent, CSP, keyboard, reflow and history","file":"page.spec.ts","tests":[{"status":"expected","results":[{"errors":[],"annotations":[{"type":"warning","description":"/: <a> shows no visible change when focused."}]}]}]}]},
 {"file":"render.spec.ts","specs":[{"title":"/contact/: no-JS content, lazy first viewport, desktop and mobile parity","file":"render.spec.ts","tests":[{"status":"unexpected","results":[{"errors":[{"message":"Error: expect(received).toBe(expected)"}]}]}]}]},
 {"file":"edge.spec.ts","specs":[{"title":"security headers on the home page","file":"edge.spec.ts","tests":[{"status":"expected","results":[{"errors":[]}]}]}]}]}
JSON
printf 'env-file\tfail\nnode-pin\twarn\n' > "$res_dir/reports/guards.tsv"
out="$(cd "$res_dir" && SHIP_GATE_DIR="$res_dir" STAGE=full SHIP_GATE_COMMIT=abc1234 \
  OUTCOMES="Contract and config=success |Stack guards=failure |Structure scan=success |Discovery (SEO, AEO, GEO, AIO)=success |Smoke, axe, reflow, CSP, edge=failure |Lighthouse=skipped" \
  node "$HERE/results.mjs" 2>&1)"; code=$?
check "results.json written" "has:Results:" "$code" "$out"
res_check() { # name, node expression over r (results.json) and c (id → check) that must be true
  if node -e "const r=require('$res_dir/reports/results.json'),c=Object.fromEntries(r.checks.map(x=>[x.id,x]));process.exit(($2)?0:1)" 2>/dev/null; then ok "$1"
  else bad "$1" "expression false: $2" "$(head -c 1500 "$res_dir/reports/results.json")"; fi
}
res_check "results: header fields"            "/^v\\d+\\.\\d+\\.\\d+\$/.test(r.shipGate) && r.stage==='full' && r.siteUrl==='https://example.com' && r.commit==='abc1234' && !isNaN(Date.parse(r.finishedAt))"
res_check "results: every check has the schema" "r.checks.every(x=>typeof x.id==='string'&&typeof x.category==='string'&&['error','warn'].includes(x.level)&&['pass','fail','warn','not-run'].includes(x.status)&&Number.isInteger(x.count)&&Array.isArray(x.samples)&&x.samples.length<=10)"
res_check "results: a build rule's warning"   "c['sitemap-lastmod'].status==='warn' && c['sitemap-lastmod'].count===1 && c['sitemap-lastmod'].category==='SEO'"
res_check "results: a passing build rule"     "c['canonical'].status==='pass' && c['canonical'].level==='error'"
res_check "results: a browser rule, from the render spec" "c['rendered-content'].count===2 && c['rendered-content'].samples[0]==='/about/'"
res_check "results: live rules are not run in verify" "c['sitemap-live'].status==='not-run'"
res_check "results: structure checks"         "c['structure:one-h1'].status==='pass'"
res_check "results: each page check on its own" "c['browser:axe'].status==='fail' && c['browser:axe'].samples[0]==='/about/' && c['browser:reflow'].status==='fail' && c['browser:smoke'].status==='pass' && c['browser:csp'].status==='pass' && c['browser:edge'].status==='pass'"
res_check "results: a history failure files under browser:history" "c['browser:history'].status==='fail' && c['browser:history'].category==='SEO' && c['browser:history'].level==='error' && c['browser:history'].samples[0]==='/about/' && c['browser:smoke'].status==='pass'"
res_check "results: keyboard warnings"         "c['browser:keyboard'].status==='warn' && c['browser:keyboard'].samples[0]==='/'"
res_check "results: a policy's check not in use" "c['browser:consent'].status==='not-run' && c['browser:posthog'].status==='not-run'"
res_check "results: a render test that threw fails its rules" "['rendered-content','lazy-first-viewport','content-parity'].every(k=>c[k].status==='fail' && c[k].samples.includes('/contact/'))"
res_check "results: each guard on its own"    "c['guard:env-file'].status==='fail' && c['guard:node-pin'].status==='warn' && c['guard:push-to-main'].status==='pass' && c['guard:direct-tags'].status==='not-run' && c['guard:posthog-secrets'].status==='not-run'"
res_check "results: step outcomes"            "c['step:browser'].status==='fail' && c['step:lighthouse'].status==='not-run' && c['step:contract'].status==='pass'"
gl="$(mktemp -d)"; d="$(baseline)"; (cd "$d" && echo 'A=1' > .env && git add -A >/dev/null 2>&1 && SHIP_GATE_DIR="$gl" SHIP_GATE_POLICIES="" bash "$GUARDS" >/dev/null 2>&1); rm -rf "$d"
if grep -qx $'env-file\tfail' "$gl/reports/guards.tsv" 2>/dev/null; then ok "guards.sh logs each finding for results.json"
else bad "guards.sh logs each finding for results.json" "no env-file line in guards.tsv" "$(cat "$gl/reports/guards.tsv" 2>&1)"; fi
rm -rf "$gl"
missing_ids="$(for id in $(grep -oE 'err [a-z-]+' "$HERE/guards.sh" | cut -d' ' -f2 | sort -u); do
  node -e "import('$HERE/gate-rules.mjs').then(m=>process.exit('$id' in m.SOURCE_GUARDS?0:1))" || echo "$id"; done)"
if [ -z "$missing_ids" ]; then ok "every guard guards.sh raises is in SOURCE_GUARDS"; else bad "every guard guards.sh raises is in SOURCE_GUARDS" "missing" "$missing_ids"; fi
out="$(cd "$(mktemp -d)" && SHIP_GATE_DIR="$(pwd)/sg" OUTCOMES="Contract and config=failure" node "$HERE/results.mjs" 2>&1)"; code=$?
check "results: written even when the contract failed" "has:Results:" "$code" "$out"
rm -rf "$res_dir"
has_text "action writes results.json on every run"  action.yml 'run: node "$GITHUB_ACTION_PATH/scripts/results.mjs"'
if awk '/name: Results for website-audit/{f=1} f&&/if: always\(\)/{a=1} f&&/continue-on-error: true/{b=1} f&&/^    - /&&!/Results for website-audit/{exit} END{exit !(a&&b)}' "$HERE/../action.yml"; then ok "results step always runs and never fails the gate"
else bad "results step always runs and never fails the gate" "needs if: always() and continue-on-error: true" ""; fi
has_text "caller full sweep uploads ship-gate-results" templates/caller/.github/workflows/full-sweep.yml 'name: ship-gate-results'
has_text "caller full sweep keeps results 35 days"   templates/caller/.github/workflows/full-sweep.yml 'retention-days: 35'
if awk '/Upload results for website-audit/{f=1} f&&/if: always\(\)/{a=1} END{exit !a}' "$HERE/../templates/caller/.github/workflows/full-sweep.yml"; then ok "caller full sweep uploads results green or red"
else bad "caller full sweep uploads results green or red" "the upload step needs if: always()" ""; fi

echo "Release (release.sh)"
# rel_case NAME EXPECT(pass|substring) CHANGELOG-TEXT — a dry run, so nothing is published
rel_case() {
  local name=$1 expect=$2 d out code; d="$(mktemp -d)"
  printf '%b' "$3" > "$d/CHANGELOG.md"
  out="$(CHANGELOG="$d/CHANGELOG.md" DRY_RUN=1 bash "$HERE/release.sh" 2>&1)"; code=$?
  if [ "$expect" = pass ] || [ "$code" -ne 0 ]; then check "$name" "$expect" "$code" "$out"
  elif [[ "$expect" == !* ]]; then
    if grep -qF -- "${expect#!}" <<<"$out"; then bad "$name" "output must not contain: ${expect#!}" "$out"; else ok "$name"; fi
  elif grep -qF -- "$expect" <<<"$out"; then ok "$name"; else bad "$name" "expected output containing: $expect" "$out"; fi
  rm -rf "$d"
}
REL_TWO='# Changelog\n\n## v1.2.0 — 2026-10-01\n\n- new\n\n## v1.1.0 — 2026-09-01\n\n- old\n'
rel_case "newest version is the one released"    "version=v1.2.0"        "$REL_TWO"
rel_case "its notes are included"                "- new"                 "$REL_TWO"
rel_case "older versions' notes are not"         "!- old"                "$REL_TWO"
rel_case "not-released heading publishes nothing" "marked not released"   '# Changelog\n\n## v1.0.0 — 2026-09-24 (not released)\n\n- draft\n'
rel_case "no version heading fails"              "No \"## vX.Y.Z\" heading" '# Changelog\n\n## Unreleased\n\n- next\n'
rel_case "version without notes fails"           "has no notes"          '# Changelog\n\n## v1.2.0 — 2026-10-01\n\n## v1.1.0\n\n- old\n'
rel_case "this repo's CHANGELOG has a release"   "version=v"             "$(sed 's/\\/\\\\/g' "$HERE/../CHANGELOG.md")"
echo
echo "README currency (check-readme.sh)"
# readme_case NAME EXPECT SETUP [DIFF] — a repo at v1.2.0 with README pins current;
# SETUP runs as a commit on top of the base; DIFF=1 also checks the change against it.
readme_case() {
  local name=$1 expect=$2 setup=$3 d out code; d="$(mktemp -d)"; cd "$d" || return
  git init -q; git config user.email t@t; git config user.name t
  mkdir -p scripts templates/caller/.github/workflows
  printf '# Changelog\n\n## v1.2.0 — 2026-10-01\n\n- new\n' > CHANGELOG.md
  printf 'Use `pauljosephdp/Ship-Gate@v1.2.0`.\n' > README.md
  printf '      - uses: pauljosephdp/Ship-Gate/post-deploy@v1.2.0\n' > templates/caller/.github/workflows/post-deploy.yml
  echo 'echo hi' > scripts/guards.sh
  git add -A && git commit -qm base
  eval "$setup"; git add -A && git commit -qm change --allow-empty
  out="$(REPO_ROOT="$d" bash "$HERE/check-readme.sh" ${4:+HEAD~1} 2>&1)"; code=$?
  check "$name" "$expect" "$code" "$out"
  cd /; rm -rf "$d"
}
readme_case "pins match the newest version"        pass                      ":"
readme_case "README pin behind CHANGELOG"          "pins v1.1.0"             "sed -i 's/v1.2.0/v1.1.0/' README.md"
readme_case "template pin behind CHANGELOG"        "post-deploy.yml"         "sed -i 's/v1.2.0/v1.1.0/' templates/caller/.github/workflows/post-deploy.yml"
readme_case "unreleased heading skips pins"        pass                      "sed -i 's/^## v1.2.0 — 2026-10-01/## v1.3.0 — 2026-10-02 (not released)\n\n- next\n\n&/' CHANGELOG.md"
readme_case "script change without README"         "but not README.md"       "echo 'echo bye' >> scripts/guards.sh" diff
readme_case "workflow change without README"       "but not README.md"       "mkdir -p .github/workflows && echo 'on: push' > .github/workflows/x.yml" diff
readme_case "script change with README"            pass                      "echo 'echo bye' >> scripts/guards.sh && echo 'More.' >> README.md" diff
readme_case "test-only change needs no README"     pass                      "echo 'echo t' > scripts/self-test.sh && mkdir -p test && echo x > test/a" diff
readme_case "CLAUDE.md and docs only change"      pass                      "echo x > CLAUDE.md && mkdir -p docs && echo y > docs/n.md" diff

echo "Fixture variants (break-fixture.sh, expect-gate.sh, self-test.yml)"
variants="$(sed -n 's/^  \([a-z0-9-]*\)) .*/\1/p' "$HERE/../test/break-fixture.sh")"
for v in $variants; do
  if ! grep -qE "^  ([a-z0-9|-]*\|)?$v(\|[a-z0-9|-]*)?\) " "$HERE/../test/expect-gate.sh"; then bad "$v has an expectation" "missing from test/expect-gate.sh" ""
  elif ! grep -qE "v[0-9]+: ${v}[ ,}]" "$HERE/../.github/workflows/self-test.yml"; then bad "$v runs in a fixture job" "missing from .github/workflows/self-test.yml" ""
  elif ! [[ "$(bash "$HERE/../test/expect-gate.sh" --stage "$v" 2>&1)" =~ ^(full|browser|scans)$ ]]; then bad "$v has a stage" "expect-gate.sh --stage gives no full, browser or scans" ""
  else ok "$v is expected, staged and runs"; fi
done
[ -n "$variants" ] || bad "fixture variants found" "no cases read from test/break-fixture.sh" ""

echo
echo "Actions cost wiring (action.yml, caller templates, self-test.yml)"
# cost_case NAME FILE PATTERN — FILE must contain the fixed string PATTERN.
cost_case() {
  if grep -qF -- "$3" "$HERE/../$2"; then ok "$1"; else bad "$1" "$2 lacks: $3" ""; fi
}
cost_case "action takes a stage input"                   action.yml 'STAGE: ${{ inputs.stage }}'
cost_case "reports upload only when a check failed"      action.yml "steps.summary.outputs.failed == '1' && steps.site.outputs.fixture != 'true'"
cost_case "the Result step fails the job"                action.yml 'FAILED: ${{ steps.summary.outputs.failed }}'
cost_case "fixture steps pass their stage as the input"  .github/workflows/self-test.yml 'stage: ${{ env.SHIP_GATE_FIXTURE_STAGE }}'
cost_case "caller CI skips verify on drafts"             templates/caller/.github/workflows/ci.yml 'if: github.event.pull_request.draft != true'
cost_case "caller CI re-runs when a draft turns ready"   templates/caller/.github/workflows/ci.yml 'ready_for_review'
cost_case "post-deploy action runs the shared script"   post-deploy/action.yml 'scripts/post-deploy.sh'
cost_case "caller post-deploy is a manual fallback"       templates/caller/.github/workflows/post-deploy.yml 'workflow_dispatch:'
cost_case "Workers build hook runs the fast stage"        templates/caller/scripts/ship-gate-workers.sh 'scripts/gate-fast.sh'
cost_case "Workers build hook skips production builds"    templates/caller/scripts/ship-gate-workers.sh '"${WORKERS_CI_BRANCH:-}" = main'
cost_case "Workers deploy hook runs post-deploy"          templates/caller/scripts/ship-gate-after-deploy.sh 'scripts/post-deploy.sh'
# gate-fast.sh runs every non-browser check the verify action runs.
for f in 'prepare.mjs" verify' 'prepare.mjs" after-build' guards.sh check-dist.sh check-posthog.mjs check-structure.mjs \
         check-discovery.mjs check-copy.mjs check-market.mjs 'run-checks.sh" $SHIP_GATE_CHECKS_PREBUILD' \
         'run-checks.sh" $SHIP_GATE_CHECKS_POSTBUILD' 'npm run check' 'npm run lint' 'npm test'; do
  if grep -qF -- "$f" "$HERE/../action.yml" && ! grep -qF -- "$f" "$HERE/gate-fast.sh"; then
    bad "gate-fast.sh runs $f" "action.yml runs it; gate-fast.sh does not" ""
  fi
done
ok "gate-fast.sh covers the action's non-browser checks"
# post-deploy.sh runs every live check the old action steps ran.
for f in check-live.mjs check-headers-live.mjs check-posthog-live.mjs SHIP_GATE_SMOKE_PATHS 'name=\"build-sha\"'; do
  grep -qF -- "$f" "$HERE/post-deploy.sh" || bad "post-deploy.sh runs $f" "missing" ""
done
ok "post-deploy.sh covers the live checks"
# The Workers hooks do nothing outside Workers Builds, and the build hook nothing on main.
( cd "$(mktemp -d)" && env -u WORKERS_CI bash "$HERE/../templates/caller/scripts/ship-gate-workers.sh" ) \
  && ok "Workers build hook is a no-op outside Workers Builds" || bad "Workers build hook is a no-op outside Workers Builds" "it failed" ""
( cd "$(mktemp -d)" && WORKERS_CI=1 WORKERS_CI_BRANCH=main bash "$HERE/../templates/caller/scripts/ship-gate-workers.sh" ) >/dev/null \
  && ok "Workers build hook is a no-op on main" || bad "Workers build hook is a no-op on main" "it failed" ""
cost_case "each run prunes its branch's older reports"   action.yml 'select(.workflow_run.head_branch == env.BRANCH and (.workflow_run.id | tostring) != env.RUN_ID)'
cost_case "caller CI may delete its older reports"      templates/caller/.github/workflows/ci.yml 'actions: write'
cost_case "caller full sweep may delete its older reports" templates/caller/.github/workflows/full-sweep.yml 'actions: write'
cost_case "caller full sweep writes its config outside the checkout" templates/caller/.github/workflows/full-sweep.yml 'config: ${{ runner.temp }}/ship-gate.full.json'
if grep -qE "writeFileSync\\(['\"](\\./)?ship-gate\\.full\\.json" "$HERE/../templates/caller/.github/workflows/full-sweep.yml"; then bad "caller full sweep leaves no file in the checkout" "it writes ship-gate.full.json to the workspace" ""
else ok "caller full sweep leaves no file in the checkout"; fi
if grep -q 'registries' "$HERE/../templates/caller/.github/dependabot.yml"; then bad "caller Dependabot needs no registry (Ship-Gate is public)" "a registries block is left" ""
else ok "caller Dependabot needs no registry (Ship-Gate is public)"; fi
cost_case "caller Dependabot does not rebase open PRs"   templates/caller/.github/dependabot.yml 'rebase-strategy: disabled'
cost_case "caller auto-merge runs from main, not the PR"  templates/caller/.github/workflows/dependabot-auto-merge.yml 'pull_request_target:'
cost_case "caller auto-merge acts on Dependabot PRs only" templates/caller/.github/workflows/dependabot-auto-merge.yml "if: github.event.pull_request.user.login == 'dependabot[bot]'"
cost_case "caller auto-merge only for Ship Gate bumps"   templates/caller/.github/workflows/dependabot-auto-merge.yml "contains(steps.meta.outputs.dependency-names, 'pauljosephdp/Ship-Gate')"
cost_case "caller auto-merge never for a major"          templates/caller/.github/workflows/dependabot-auto-merge.yml "steps.meta.outputs.update-type == 'version-update:semver-minor'"
cost_case "caller auto-merge queues npm patch bumps"     templates/caller/.github/workflows/dependabot-auto-merge.yml "steps.meta.outputs.package-ecosystem == 'npm_and_yarn'"
cost_case "caller auto-merge: npm patch only"            templates/caller/.github/workflows/dependabot-auto-merge.yml "&& steps.meta.outputs.update-type == 'version-update:semver-patch'"
if tr '\n' ' ' < "$HERE/../templates/caller/.github/workflows/dependabot-auto-merge.yml" | grep -qE "package-ecosystem == 'npm_and_yarn'[^)]*semver-(minor|major)"; then bad "caller auto-merge never queues an npm minor or major" "the npm clause names semver-minor or semver-major" ""
else ok "caller auto-merge never queues an npm minor or major"; fi
cost_case "caller auto-merge prefers AUTOMATION_TOKEN"   templates/caller/.github/workflows/dependabot-auto-merge.yml 'GH_TOKEN: ${{ secrets.AUTOMATION_TOKEN || github.token }}'
cost_case "action takes a skip-fast input"               action.yml "if: inputs.skip-fast == 'true'"
cost_case "skip-fast skips only on a Workers Builds check" action.yml "if: steps.fast.outputs.skip != 'true'"
cost_case "action takes a lighthouse-runs input"         action.yml 'SHIP_GATE_LIGHTHOUSE_RUNS: ${{ inputs.lighthouse-runs }}'
cost_case "action restores Astro's image cache after install" action.yml 'path: ${{ inputs.working-directory }}/node_modules/.astro'
cost_case "caller CI runs the whole gate (production-only)" templates/caller/.github/workflows/ci.yml 'skip-fast: false'
if grep -q 'checks: read' "$HERE/../templates/caller/.github/workflows/ci.yml"; then bad "caller CI needs no checks: read (no skip-fast)" "checks: read is left" ""
else ok "caller CI needs no checks: read (no skip-fast)"; fi
cost_case "caller CI runs Lighthouse once per URL"      templates/caller/.github/workflows/ci.yml 'lighthouse-runs: 1'
cost_case "caller CI passes docs-only PRs"              templates/caller/.github/workflows/ci.yml "if: steps.scope.outputs.docs_only != 'true'"
cost_case "Workers build hook can require the fast stage" templates/caller/scripts/ship-gate-workers.sh 'SHIP_GATE_REQUIRE_FAST'
cost_case "Workers deploy hook can roll back"             templates/caller/scripts/ship-gate-after-deploy.sh 'wrangler rollback --message'
# skip-fast only skips steps gate-fast.sh runs: never the contract, guards, the site's own checks, build or browser.
for id in prepare guards prebuild build afterbuild postbuild tools browser e2e lighthouse; do
  if awk -v id="$id" '$0 ~ "^      id: "id"$" {f=1; next} f && /^    - / {f=0} f && /steps.fast.outputs.skip/ {found=1} END {exit !found}' "$HERE/../action.yml"; then
    bad "skip-fast leaves $id alone" "the $id step is skipped by skip-fast" ""
  fi
done
ok "skip-fast skips only checks the fast stage runs"
# fast-stage-source.sh: skip only when the commit carries a "Workers Builds" check run.
fs_case() { # name, fake gh body (empty = gh fails), expected skip value
  local d out; d="$(mktemp -d)"
  if [ -n "$2" ]; then printf '#!/usr/bin/env bash\necho %s\n' "$2" > "$d/gh"; else printf '#!/usr/bin/env bash\nexit 1\n' > "$d/gh"; fi
  chmod +x "$d/gh"
  : > "$d/out"
  PATH="$d:$PATH" GH_TOKEN=x GITHUB_REPOSITORY=o/r GITHUB_OUTPUT="$d/out" SHIP_GATE_HEAD_SHA=abc SHIP_GATE_FAST_WAIT=0 \
    bash "$HERE/fast-stage-source.sh" >/dev/null 2>&1
  out="$(cat "$d/out")"; rm -rf "$d"
  if [ "$out" = "skip=$3" ]; then ok "$1"; else bad "$1" "skip=$3" "$out"; fi
}
fs_case "fast stage: Workers Builds check present, verify skips it" 1 true
fs_case "fast stage: no Workers Builds check, verify runs it"      0 false
fs_case "fast stage: check runs unreadable, ruleset is trusted"    '' true
# SHIP_GATE_REQUIRE_FAST fails a preview build that cannot fetch Ship Gate; without it the stage is skipped.
if ( cd "$(mktemp -d)" && WORKERS_CI=1 WORKERS_CI_BRANCH=feature SHIP_GATE_REQUIRE_FAST=1 \
     env -u SHIP_GATE_READ_TOKEN -u SHIP_GATE_HOME bash "$HERE/../templates/caller/scripts/ship-gate-workers.sh" ) >/dev/null 2>&1; then
  bad "Workers build hook fails when Ship Gate cannot be fetched and the fast stage is required" "it passed" ""
else ok "Workers build hook fails when Ship Gate cannot be fetched and the fast stage is required"; fi
if ( cd "$(mktemp -d)" && WORKERS_CI=1 WORKERS_CI_BRANCH=feature \
     env -u SHIP_GATE_READ_TOKEN -u SHIP_GATE_HOME -u SHIP_GATE_REQUIRE_FAST bash "$HERE/../templates/caller/scripts/ship-gate-workers.sh" ) >/dev/null 2>&1; then
  ok "Workers build hook skips the fast stage when Ship Gate cannot be fetched and it is optional"
else bad "Workers build hook skips the fast stage when Ship Gate cannot be fetched and it is optional" "it failed" ""; fi
if grep -qF 'https://github.com/pauljosephdp/Ship-Gate.git' "$HERE/../templates/caller/scripts/ship-gate-workers.sh" \
  && grep -qF 'https://github.com/pauljosephdp/Ship-Gate.git' "$HERE/../templates/caller/scripts/ship-gate-after-deploy.sh"; then
  ok "Workers hooks clone public Ship Gate without a token"
else bad "Workers hooks clone public Ship Gate without a token" "no anonymous clone URL" ""; fi
# The deploy hook rolls back on a failed check, but never across a Wrangler config change.
rb="$(mktemp -d)"; mkdir -p "$rb/home/scripts" "$rb/bin" "$rb/site"
printf '#!/usr/bin/env bash\nexit 1\n' > "$rb/home/scripts/post-deploy.sh"
printf '#!/usr/bin/env bash\necho "$*" >> "%s/npx.log"\n' "$rb" > "$rb/bin/npx"; chmod +x "$rb/bin/npx"
( cd "$rb/site" && git init -q && echo a > a && git add a && git -c user.email=t@t -c user.name=t commit -qm 1 \
  && echo b > b && git add b && git -c user.email=t@t -c user.name=t commit -qm 2 )
deploy_hook() { ( cd "$rb/site" && PATH="$rb/bin:$PATH" WORKERS_CI=1 WORKERS_CI_COMMIT_SHA=abc1234 SHIP_GATE_HOME="$rb/home" \
  SHIP_GATE_ROLLBACK=1 env -u AUTOMATION_TOKEN bash "$HERE/../templates/caller/scripts/ship-gate-after-deploy.sh" ) >/dev/null 2>&1; }
if deploy_hook; then bad "deploy hook stays red after a rollback" "it passed" ""; else ok "deploy hook stays red after a rollback"; fi
if grep -qF 'wrangler rollback --message' "$rb/npx.log" 2>/dev/null; then ok "deploy hook rolls back a failed deploy"
else bad "deploy hook rolls back a failed deploy" "no wrangler rollback call" ""; fi
rm -f "$rb/npx.log"
( cd "$rb/site" && echo '{}' > wrangler.jsonc && git add . && git -c user.email=t@t -c user.name=t commit -qm 3 )
deploy_hook
if [ -e "$rb/npx.log" ]; then bad "deploy hook never rolls back a Wrangler config change" "it called wrangler rollback" ""
else ok "deploy hook never rolls back a Wrangler config change"; fi
# A depth-1 clone (as Workers Builds may make): the hook deepens by one to see the parent, then rolls back.
src="$rb/site" shallow="$(mktemp -d)/site"
git clone -q --depth 1 "file://$src" "$shallow" 2>/dev/null
( cd "$shallow" && git checkout -q -- . ) ; rm -f "$rb/npx.log"
( cd "$shallow" && git config remote.origin.url "file://$src" )
# The last commit in $src changed wrangler.jsonc; add a plain commit on top so a rollback is allowed.
( cd "$src" && echo c > c && git add c && git -c user.email=t@t -c user.name=t commit -qm 4 )
rm -rf "$shallow"; git clone -q --depth 1 "file://$src" "$shallow" 2>/dev/null
( cd "$shallow" && PATH="$rb/bin:$PATH" WORKERS_CI=1 WORKERS_CI_COMMIT_SHA=def5678 SHIP_GATE_HOME="$rb/home" \
  SHIP_GATE_ROLLBACK=1 env -u AUTOMATION_TOKEN bash "$HERE/../templates/caller/scripts/ship-gate-after-deploy.sh" ) >/dev/null 2>&1
if grep -qF 'wrangler rollback --message' "$rb/npx.log" 2>/dev/null; then ok "deploy hook deepens a shallow clone and rolls back"
else bad "deploy hook deepens a shallow clone and rolls back" "no wrangler rollback call" ""; fi
rm -rf "$(dirname "$shallow")"
rm -rf "$rb"
n="$(grep -cF 'stage: ${{ env.SHIP_GATE_FIXTURE_STAGE }}' "$HERE/../.github/workflows/self-test.yml")"
m="$(grep -cF 'working-directory: ${{ matrix.dir }}' "$HERE/../.github/workflows/self-test.yml")"
if [ "$n" = "$m" ]; then ok "every fixture gate step passes its stage ($n)"; else bad "every fixture gate step passes its stage" "$n of $m" ""; fi

echo "AI-native SDLC: hooks, review, CI health"
HOOKS="$HERE/../.claude/hooks"
hook_case() {
  local want=$1 cmd=$2 got
  printf '%s' "$cmd" | jq -Rs '{tool_input:{command:.}}' | bash "$HOOKS/guard-bash.sh" >/dev/null 2>&1; got=$?
  if [ "$got" = "$want" ]; then ok "guard-bash: $( [ "$want" = 2 ] && echo blocks || echo allows ) $cmd"
  else bad "guard-bash: $cmd" "exit $got, expected $want" ""; fi
}
hook_case 2 'git push origin main'
hook_case 2 'git push origin HEAD:main'
hook_case 2 'cd site && git push -f origin feature'
hook_case 2 'git push --tags'
hook_case 2 'git tag v9.9.9'
hook_case 2 'gh release create v9.9.9'
hook_case 2 'gh pr merge 7 --admin'
hook_case 2 'git commit --no-verify -m wip'
hook_case 2 'npx wrangler deploy'
hook_case 2 'wrangler secret put API_KEY'
hook_case 2 'wrangler d1 migrations apply db --remote'
hook_case 2 'wrangler r2 object put bucket/key --file x'
hook_case 2 'wrangler r2 bucket delete media'
hook_case 2 'npx wrangler kv namespace delete --namespace-id abc'
hook_case 2 'wrangler d1 delete site-db'
on_main_case() {
  local d out got; d="$(mktemp -d)"; git -C "$d" init -q -b main
  for cmd in 'git push origin' 'git push origin HEAD' 'git push'; do
    (cd "$d" && printf '%s' "$cmd" | jq -Rs '{tool_input:{command:.}}' | bash "$HOOKS/guard-bash.sh" >/dev/null 2>&1); got=$?
    if [ "$got" = 2 ]; then ok "guard-bash: blocks '$cmd' while on main"; else bad "guard-bash: '$cmd' on main" "exit $got, expected 2" ""; fi
  done
  git -C "$d" checkout -q -b claude/x
  (cd "$d" && printf 'git push origin HEAD' | jq -Rs '{tool_input:{command:.}}' | bash "$HOOKS/guard-bash.sh" >/dev/null 2>&1); got=$?
  if [ "$got" = 0 ]; then ok "guard-bash: allows 'git push origin HEAD' on a branch"; else bad "guard-bash: push HEAD on a branch" "exit $got, expected 0" ""; fi
  rm -rf "$d"
}
on_main_case
hook_case 2 'git push -u origin claude/x && git push origin main'
hook_case 2 'git push origin claude/x; git push origin v3.13.0'
hook_case 2 $'git status\ngit push origin main'
hook_case 2 'git tag -l && git tag v9.9.9'
hook_case 2 'git push origin +claude/x'
# A here-string (<<<word) is not a heredoc: the rest of the line still runs.
hook_case 2 'cat <<<foo; git push origin main'
hook_case 2 'git push -fu origin claude/x'
hook_case 2 'git push origin 1.2.3'
hook_case 2 'git push origin v1.2.3-rc.1'
hook_case 2 'wrangler versions secret put API_KEY'
hook_case 0 'git push -u origin claude/x'
hook_case 0 'git push --force-with-lease origin claude/x'
hook_case 2 "git push origin 'main'"
hook_case 2 'git -C site push origin HEAD:main'
hook_case 2 'npx wrangler pages deploy dist'
hook_case 2 'if true; then git push origin main; fi'
hook_case 2 'timeout 120 git push origin main'
hook_case 2 'nohup git push origin main &'
hook_case 2 'env GIT_TRACE=1 git push origin main'
hook_case 2 '(cd ../x && git push origin main)'
hook_case 2 'git push origin main>/dev/null'
hook_case 2 'git --no-pager push origin main'
hook_case 2 'bash -c "git push origin main"'
hook_case 2 'echo $(git push origin main)'
hook_case 2 'git commit -nm wip'
hook_case 2 'npx --yes wrangler deploy'
hook_case 2 'pnpm dlx wrangler@4 deploy'
hook_case 2 'npm exec wrangler -- deploy'
hook_case 0 'git commit -m "x; then git push origin main && git tag v1.0.0"'
hook_case 0 $'git commit -F - <<\'EOF\'\nfix: guard\n\ngit tag v3.13.0 and git push origin main are blocked\nEOF'
hook_case 0 'git commit -m "guard: block git push origin main for agents"'
hook_case 0 'gh pr create --title x --body "never git push origin main here"'
# Heredocs: bash runs the rest of the line that starts one; only the lines after it are text.
hook_case 2 $'cat <<EOF > f; git push origin main\nbody\nEOF'
hook_case 2 $'cat <<EOF\nbody\nEOF\ngit push origin main'
hook_case 2 $'cat <<\'A\' <<\'B\'\nx\nA\ny\nB\ngit push origin main'
# << in arithmetic is a shift, and << inside quotes is text: neither starts a heredoc.
hook_case 2 'x=$((a<<b)); git push origin main'
hook_case 2 '((x = a << b)); git push origin main'
hook_case 2 'git commit -m "x <<EOF" && git push origin main'
hook_case 2 $'git commit -m "a\n<<X" -q\ngit push origin main'
hook_case 2 $'echo \'<<X\'\ngit push origin main'
# A heredoc word bash reads differently ($'…', a backtick) must not hide what follows.
hook_case 2 $'cat <<$\'EOF\'\nbody\nEOF\ngit push origin main'
hook_case 2 $'echo `cat <<EOF`\nx\nEOF\ngit push origin main'
# << in $[ ], ${ } and array subscripts is a shift or text, not a heredoc.
hook_case 2 $'x=$[1<<2]\ngit push origin main'
hook_case 2 $'echo ${v:1<<2}\ngit push origin main'
hook_case 2 $'echo ${a[i<<b]}\ngit push origin main'
hook_case 2 $'a[1<<2]=x\ngit push origin main'
hook_case 2 $'echo ${x:-<<}\ngit push origin main'
# The body starts after the first newline outside quotes and not escaped.
hook_case 2 $'cat <<EOF; echo "a\n"; git push origin main\nEOF'
hook_case 2 $'cat <<EOF \\\n&& git push origin main\nEOF'
# A # starts a comment only at the start of a word; an unterminated heredoc hides nothing.
hook_case 2 $'(true)#\'\necho \'<<X\'\ngit push origin main'
hook_case 2 $'echo a\\ #\'\n<<X\'\ngit push origin main'
hook_case 2 $'x="$(case a in a) echo "<<X";; esac)"\ngit push origin main'
hook_case 2 $'x="$(case a in a) echo " <<\\X ";; esac)"\ngit push origin main\nX'
# The message heredocs agents write must still pass.
hook_case 0 $'echo $[1+1]\ngit commit -m "$(cat <<\'EOF\'\nsubject\n\ngit push origin main is blocked\nEOF\n)"'
hook_case 0 $'git commit -m "$(cat <<\'EOF\'\nsubject\n\ngit push origin main is blocked\nEOF\n)"'
hook_case 0 $'cat <<\'A\' <<\'B\'\ngit push origin main\nA\ngit tag v1.0.0\nB'
hook_case 0 $'git commit -F - <<-EOF\n\tgit push origin main\n\tEOF'
hook_case 2 'git push --all origin'
hook_case 2 'git push origin main&'
hook_case 0 'grep -rn "git push origin main" README.md'
hook_case 0 "rg 'git tag v' docs"
hook_case 0 'git tag --sort=-v:refname | head'
hook_case 0 'git push -u origin claude/feature'
hook_case 0 'git push --force-with-lease origin claude/feature'
hook_case 0 'git push origin main-docs'
hook_case 0 'git tag -l'
hook_case 0 'gh release view v3.12.0'
hook_case 0 'npx wrangler dev'
hook_case 0 'wrangler d1 execute db --local --command "select 1"'
hook_case 0 'git log origin/main..HEAD'
protect_case() {
  local name=$1 want=$2 file=$3 d out; d="$(mktemp -d)"
  mkdir -p "$d/.claude" "$d/tests" && printf 'tests/**\n**/*.spec.*\n' > "$d/.claude/protected-tests.txt"
  echo x > "$d/tests/a.test.ts"; echo x > "$d/src.spec.ts"
  out="$(jq -n --arg f "$d/$file" '{tool_input:{file_path:$f}}' | CLAUDE_PROJECT_DIR="$d" bash "$HOOKS/protect-tests.sh")"
  if grep -q '"permissionDecision": "ask"' <<<"$out"; then got=ask; else got=allow; fi
  if [ "$got" = "$want" ]; then ok "protect-tests: $name"; else bad "protect-tests: $name" "got $got, expected $want" "$out"; fi
  rm -rf "$d"
}
protect_case "asks before changing an existing test" ask tests/a.test.ts
protect_case "asks for a matching glob anywhere"    ask src.spec.ts
protect_case "a new test needs no approval"          allow tests/new.test.ts
protect_case "other files need no approval"          allow README.md
protect_bash_case() {
  local name=$1 want=$2 cmd=$3 d out got; d="$(mktemp -d)"
  mkdir -p "$d/.claude" "$d/tests" && printf 'tests/**\n' > "$d/.claude/protected-tests.txt"; echo x > "$d/tests/a.test.ts"
  out="$(printf '%s' "$cmd" | jq -Rs '{tool_input:{command:.}}' | CLAUDE_PROJECT_DIR="$d" bash "$HOOKS/protect-tests.sh")"
  if grep -q '"permissionDecision": "ask"' <<<"$out"; then got=ask; else got=allow; fi
  if [ "$got" = "$want" ]; then ok "protect-tests: $name"; else bad "protect-tests: $name" "got $got, expected $want" "$out"; fi
  rm -rf "$d"
}
protect_bash_case "asks before sed -i on a test"         ask   "sed -i 's/expect/skip/' tests/a.test.ts"
protect_bash_case "asks before overwriting a test"       ask   "echo ok > tests/a.test.ts"
protect_bash_case "asks before deleting a test"          ask   "rm tests/a.test.ts"
protect_bash_case "reading a test needs no approval"     allow "cat tests/a.test.ts"
protect_bash_case "running the tests needs no approval"  allow "npx vitest run tests/a.test.ts"
protect_bash_case "a test run with 2>&1 needs no approval" allow "npx vitest run tests/a.test.ts 2>&1 | tail"
protect_bash_case "a test run to /dev/null needs no approval" allow "bash tests/a.test.ts > /dev/null"
for f in REVIEW.md .github/CODEOWNERS .claude/protected-tests.txt .claude/agents/verifier.md .claude/agents/reviewer.md \
         docs/intent/README.md docs/intent/_template/intent.md docs/intent/_template/spec.md docs/intent/_template/plan.md; do
  if [ -s "$HERE/../$f" ]; then ok "Ship Gate has $f"; else bad "Ship Gate has $f" "missing" ""; fi
done
if jq -e '.hooks.PreToolUse[0].hooks[0].command | test("guard-bash.sh")' "$HERE/../.claude/settings.json" >/dev/null; then
  ok "Ship Gate wires the guard-bash hook"
else bad "guard-bash hook wired" ".claude/settings.json does not run it" ""; fi
if [ -e "$HERE/../templates/caller/.claude" ] || [ -e "$HERE/../templates/caller/REVIEW.md" ]; then
  bad "no playbook files in the caller templates" "web-baseline owns the sites' .claude/ and REVIEW.md" ""
else ok "no playbook files in the caller templates (web-baseline owns them)"; fi
cost_case "CI health watches self-test weekly"          .github/workflows/ci-health.yml 'workflow: self-test.yml'
cost_case "CI health opens one issue, not many"         ci-health/action.yml 'gh issue comment'
if grep -rqiE 'ANTHROPIC_API_KEY|anthropics/claude-code-action|claude -p' "$HERE/../.github" "$HERE/../ci-health" "$HERE/../action.yml" "$HERE/../post-deploy" "$HERE/../templates"; then
  bad "no model in CI (web-baseline policy)" "a workflow or action calls Claude or reads ANTHROPIC_API_KEY" ""
else ok "no model in CI (web-baseline policy)"; fi

echo "Template unit tests (node --test test/*.test.mjs)"
if out="$(node --test "$HERE"/../test/*.test.mjs 2>&1)"; then ok "posthog-proxy, ci-health and other unit tests pass"
else bad "template unit tests" "node --test failed" "$(grep -E '^not ok|Error|expected|actual' <<<"$out" | head -20)"; fi

echo
echo "Self-test: $pass passed, $failn failed."
[ "$failn" -eq 0 ]
