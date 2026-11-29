// Ship Gate discovery rules — SEO, AEO, GEO and AIO readiness, and the parsers
// they need (robots.txt, sitemaps, JSON-LD). Shared by prepare.mjs (levels and
// overrides), check-discovery.mjs (the build scan), e2e/render.spec.ts (the rules that
// need a browser, through run.json) and check-live.mjs (what production serves after deploy).
// Crawler tokens, required JSON-LD properties and the llms.txt rules come from
// standards/standards.json (scripts/standards.mjs), the one rule file Ship Gate and
// website-audit share. No dependencies: Node built-ins only, plus the generated schema-org-types.json.

import { readFileSync } from 'node:fs';
import { escapeRe, attr, metaTags } from './site-files.mjs';
import {
  SEARCH_CRAWLERS, AI_SEARCH_CRAWLERS, AI_TRAINING_TOKENS, AI_AGENT_TOKENS, RETIRED_TOKENS, TRAINING_OPT_OUT,
  JSON_LD_REQUIRED, JSON_LD_SCOPE, LLMS_TXT, BUILD_CHECKS,
} from './standards.mjs';
export { SEARCH_CRAWLERS, AI_SEARCH_CRAWLERS, AI_TRAINING_TOKENS, AI_AGENT_TOKENS, RETIRED_TOKENS, LLMS_TXT, BUILD_CHECKS };

// Every rule, its category and its default level. A site may raise a warning to an
// error freely; turning a rule down needs a reason and a restore date.
//   SEO  — search engines can crawl, index and understand every page
//   AEO  — answer engines can read the page as structured facts (schema.org JSON-LD)
//   GEO  — generative engines (ChatGPT, Claude, Perplexity…) can reach, read and cite it
//   AIO  — Google AI Overviews and AI Mode can quote it (indexed and snippet-eligible)
//   perf — the page lays out and loads without avoidable delay or shift
//   where: 'build' (the build scan, the default), 'browser' (e2e/render.spec.ts, against the
//   served build) or 'live' (post-deploy, against production).
// Ship Gate owns what the build or the build served on localhost can prove; website-audit owns
// what needs production, the edge, field data or Search Console (standards/standards.json).
export const RULES = {
  'robots-txt':         { category: 'SEO', level: 'error', title: 'robots.txt exists, parses and has a User-agent group (after deploy: answers 200 as text/plain)' },
  'robots-sitemap':     { category: 'SEO', level: 'error', title: 'robots.txt names the sitemap on siteUrl' },
  'robots-blocks-page': { category: 'SEO', level: 'error', title: 'No indexable page is blocked for Googlebot or bingbot' },
  sitemap:              { category: 'SEO', level: 'error', title: 'Sitemap exists, parses and lists only siteUrl' },
  'sitemap-coverage':   { category: 'SEO', level: 'error', title: 'Sitemap lists every indexable page and nothing else' },
  'sitemap-lastmod':    { category: 'SEO', level: 'warn',  title: 'Every sitemap URL has a plausible lastmod' },
  'sitemap-lastmod-bulk': { category: 'SEO', level: 'warn', title: 'lastmod tracks real changes, not one bulk stamp or the build time' },
  'sitemap-xml':        { category: 'SEO', level: 'warn',  title: '/sitemap.xml is served or redirects to the sitemap' },
  'sitemap-live':       { category: 'SEO', level: 'error', where: 'live', title: 'Every sitemap in production robots.txt answers 200 with XML' },
  canonical:            { category: 'SEO', level: 'error', title: 'One canonical per page, pointing at an indexable page' },
  'html-lang':          { category: 'SEO', level: 'error', title: 'The html element sets lang' },
  viewport:             { category: 'SEO', level: 'error', title: 'Mobile viewport meta tag' },
  'internal-links':     { category: 'SEO', level: 'error', title: 'Every internal link resolves' },
  'orphan-pages':       { category: 'SEO', level: 'warn',  title: 'Every indexable page is linked from another page' },
  'click-depth':        { category: 'SEO', level: 'warn',  title: 'Every indexable page is at most 3 clicks from the home page' },
  'redirect-permanence':{ category: 'SEO', level: 'warn',  title: 'Static redirects are permanent (301/308)' },
  'rtl-direction':      { category: 'SEO', level: 'error', title: 'Right-to-left pages set dir="rtl"' },
  'hreflang-pairs':     { category: 'SEO', level: 'warn',  title: 'hreflang alternates exist and link back' },
  'content-parity':     { category: 'SEO', level: 'warn',  where: 'browser', title: 'Content visible on desktop is not missing on mobile' },
  'structured-data':    { category: 'AEO', level: 'error', title: 'JSON-LD parses, uses schema.org and has the key properties' },
  'site-entity':        { category: 'AEO', level: 'error', title: 'Home page declares the Organization or Person behind the site' },
  'entity-sameas':      { category: 'AEO', level: 'warn',  title: 'The site entity links its profiles (sameAs)' },
  'faq-visible':        { category: 'AEO', level: 'error', title: 'FAQ markup matches questions visible on the page' },
  'faq-markup-missing': { category: 'AEO', level: 'warn',  title: 'A visible FAQ carries FAQPage markup' },
  breadcrumbs:          { category: 'AEO', level: 'warn',  title: 'Nested pages carry BreadcrumbList markup' },
  'ai-search-crawlers': { category: 'GEO', level: 'error', title: 'AI search and user-fetch crawlers are not blocked' },
  'ai-training':        { category: 'GEO', level: 'error', title: 'AI training follows the site\'s policy (blocked by default; discovery.aiTraining "reserve" or "allow")' },
  'ai-training-optout-scope': { category: 'GEO', level: 'warn', title: 'A __usage_ai-training rule sits in its own group, not under User-agent: *' },
  'ai-uses-allowed':    { category: 'GEO', level: 'error', title: 'Content-Signal keeps search and AI input enabled' },
  'ai-crawler-rules':   { category: 'GEO', level: 'warn',  title: 'robots.txt states an explicit policy for AI crawlers' },
  'content-signals':    { category: 'GEO', level: 'warn',  title: 'robots.txt declares Content-Signal preferences' },
  'content-signals-format': { category: 'GEO', level: 'error', title: 'Content-Signal lines follow contentsignals.org' },
  'link-headers':       { category: 'GEO', level: 'warn',  title: 'Home page sends Link headers for agent discovery (RFC 8288), per _headers' },
  'open-graph':         { category: 'GEO', level: 'error', title: 'Open Graph title, description and image' },
  'article-dates':      { category: 'GEO', level: 'warn',  title: 'Articles carry dateModified' },
  'rendered-content':   { category: 'GEO', level: 'warn',  where: 'browser', title: 'Page text and links are in the HTML, not rendered by JavaScript (no-JS ratio)' },
  'llms-txt':           { category: 'GEO', level: LLMS_TXT.missingLevel, title: '/llms.txt exists' },
  'llms-txt-format':    { category: 'GEO', level: 'error', title: '/llms.txt follows the llmstxt.org format' },
  'markdown-mirrors':   { category: 'GEO', level: 'warn',  title: 'Markdown and text mirrors stay out of the search index' },
  'snippet-controls':   { category: 'AIO', level: 'warn',  title: 'Indexable pages allow text snippets' },
  'image-preview':      { category: 'AIO', level: 'warn',  title: 'Indexable pages allow image previews' },
  'html-size':          { category: 'SEO', level: 'error', title: "Every HTML page fits Googlebot's 2 MB fetch" },
  'img-dimensions':     { category: 'perf', level: 'error', title: 'Every local <img> sets width and height' },
  'lazy-first-viewport':{ category: 'perf', level: 'warn',  where: 'browser', title: 'No image in the first viewport is loading="lazy"' },
};
// Rules Ship Gate no longer runs. website-audit owns them now (live behaviour); a
// discoveryOverrides entry naming one warns and is ignored.
export const RETIRED_RULES = {
  'markdown-negotiation': 'Markdown negotiation happens at the edge, so website-audit checks it on production',
};
export const LEVELS = { off: 0, warn: 1, error: 2 };

// Languages written right to left (ISO 639 primary subtags). A page in one of them needs
// dir="rtl", or browsers lay it out left to right and screen readers misread it.
export const RTL_LANGS = ['ar', 'arc', 'ckb', 'dv', 'fa', 'he', 'ps', 'sd', 'ug', 'ur', 'yi'];
// Other search engines' crawler tokens a site may add to robots-blocks-page with
// discovery.searchCrawlers (e.g. Baiduspider, Yeti for Naver, YandexBot, DuckDuckBot).
export const CRAWLER_TOKEN = /^[A-Za-z][A-Za-z0-9._-]{1,40}$/;

// ── Text ──
const NAMED = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', rsquo: '’', lsquo: '‘', rdquo: '”',
  ldquo: '“', ndash: '–', mdash: '—', hellip: '…', copy: '©', reg: '®', trade: '™' };
export const decode = (s) => s.replace(/&#(\d+);/g, (_, n) => (+n <= 0x10ffff ? String.fromCodePoint(+n) : '\ufffd'))
  .replace(/&#x([0-9a-f]+);/gi, (_, n) => (parseInt(n, 16) <= 0x10ffff ? String.fromCodePoint(parseInt(n, 16)) : '\ufffd'))
  .replace(/&([a-z]+);/gi, (m, n) => NAMED[n.toLowerCase()] ?? m);
// The words a reader sees: no scripts, styles, templates, comments, SVG or tags.
export const visibleText = (html) => decode((html.match(/<body\b[\s\S]*<\/body>/i)?.[0] ?? html)
  .replace(/<!--[\s\S]*?-->/g, ' ')
  .replace(/<(script|style|template|svg|noscript)\b[\s\S]*?<\/\1>/gi, ' ')
  // Inline elements don't break a word as rendered: CuSO<sub>4</sub> reads "CuSO4".
  .replace(/<\/?(a|abbr|b|bdi|bdo|cite|code|data|dfn|em|i|kbd|mark|q|s|samp|small|span|strong|sub|sup|time|u|var|wbr)\b[^>]*>/gi, '')
  .replace(/<[^>]+>/g, ' ')).replace(/\s+/g, ' ').trim();
// For "does this sentence appear on the page": letters and digits only.
export const normalise = (s) => s.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();

export const ogContent = (html, prop) => {
  const tag = metaTags(html).find((t) => (attr(t, 'property') ?? attr(t, 'name') ?? '').toLowerCase() === prop);
  return tag === undefined ? undefined : decode(attr(tag, 'content') ?? '').trim();
};
// Directives from <meta name="robots"> and <meta name="googlebot">, lower-cased.
export const robotsDirectives = (html) => metaTags(html)
  .filter((t) => /^(robots|googlebot)$/i.test(attr(t, 'name') ?? ''))
  .flatMap((t) => (attr(t, 'content') ?? '').toLowerCase().split(',').map((d) => d.trim()).filter(Boolean));

// ── robots.txt (RFC 9309) ──
// Returns { groups: [{ agents, rules: [{ allow, path }] }], sitemaps, fields: [{ field, value, line, group }], problems }.
// A field's group is the index of the group it sits in, or null before the first User-agent line.
export function parseRobots(text) {
  const groups = [], sitemaps = [], fields = [], problems = [];
  let cur = null, inAgents = false;
  text.split(/\r?\n/).forEach((raw, i) => {
    const line = raw.replace(/#.*$/, '').trim();
    if (!line) return;
    const m = line.match(/^([A-Za-z][A-Za-z-]*)\s*:\s*(.*)$/);
    if (!m) { problems.push(`line ${i + 1}: "${line.slice(0, 60)}" is not "field: value"`); return; }
    const field = m[1].toLowerCase(), value = m[2].trim();
    if (field === 'user-agent') {
      if (!inAgents) { cur = { agents: [], rules: [] }; groups.push(cur); }
      cur.agents.push(value.toLowerCase());
      inAgents = true;
      return;
    }
    if (field === 'sitemap') { sitemaps.push(value); return; }
    inAgents = false;
    if (field === 'allow' || field === 'disallow') {
      if (!cur) { problems.push(`line ${i + 1}: ${m[1]} before any User-agent line`); return; }
      if (value) cur.rules.push({ allow: field === 'allow', path: value });
      return;
    }
    fields.push({ field, value, line: i + 1, group: cur ? groups.length - 1 : null }); // Crawl-delay, Content-Signal and others: crawlers ignore what they don't know
  });
  return { groups, sitemaps, fields, problems };
}

const ruleRe = (p) => {
  const anchored = p.endsWith('$');
  return new RegExp('^' + (anchored ? p.slice(0, -1) : p).split('*').map(escapeRe).join('.*') + (anchored ? '$' : ''));
};
// The indexes of the groups that govern a crawler: its own named groups, else the * groups.
export function governingGroups(robots, agent) {
  const ids = (ua) => robots.groups.flatMap((g, i) => (g.agents.includes(ua) ? [i] : []));
  const own = ids(agent.toLowerCase());
  return own.length ? own : ids('*');
}
// May this crawler fetch this path? Its governing groups decide; the longest
// matching rule wins, and Allow wins a tie.
export function robotsAllows(robots, agent, path) {
  let best = null;
  for (const r of governingGroups(robots, agent).flatMap((i) => robots.groups[i].rules)) {
    if (!ruleRe(r.path).test(path)) continue;
    if (!best || r.path.length > best.path.length || (r.path.length === best.path.length && r.allow)) best = r;
  }
  return best ? best.allow : true;
}

// ── Content Signals (contentsignals.org, draft-romm-aipref-contentsignals) ──
export const CONTENT_SIGNALS = ['search', 'ai-input', 'ai-train'];
// "search=yes, ai-train=no" → { entries: { search: 'yes', … }, problems }.
export function parseContentSignal(value) {
  const entries = {}, problems = [];
  for (const part of value.split(',').map((x) => x.trim()).filter(Boolean)) {
    const m = part.match(/^([\w-]+)\s*=\s*(yes|no)$/i);
    if (!m) { problems.push(`"${part}" is not "signal=yes" or "signal=no"`); continue; }
    const key = m[1].toLowerCase();
    if (!CONTENT_SIGNALS.includes(key)) { problems.push(`"${m[1]}" is not a signal (use ${CONTENT_SIGNALS.join(', ')})`); continue; }
    if (key in entries) problems.push(`"${key}" is set twice`);
    entries[key] = m[2].toLowerCase();
  }
  if (!Object.keys(entries).length && !problems.length) problems.push('is empty');
  return { entries, problems };
}

// The default AI policy: model training off, every other use on. discovery.aiTraining
// "allow" flips training on; "reserve" lets training crawlers fetch but requires the
// group governing each of them to declare Content-Signal ai-train=no (a Disallow: / is
// also fine: stricter is allowed). Returns [{ rule, msg }] for ai-training and
// ai-uses-allowed, for the build scan and the post-deploy check alike.
export const AI_TRAINING_MODES = ['block', 'allow', 'reserve'];
export function trainingPolicy(robots, mode = 'block') {
  const out = [];
  const blocked = AI_TRAINING_TOKENS.filter((t) => !robotsAllows(robots, t, '/'));
  if (mode === 'block') {
    const open = AI_TRAINING_TOKENS.filter((t) => !blocked.includes(t));
    if (open.length) out.push({ rule: 'ai-training', msg: `lets ${open.join(', ')} train on the site. AI training is off by default: add a group with ${open.map((t) => `"User-agent: ${t}"`).join(', ')} and "Disallow: /". Set discovery.aiTraining to "reserve" to let them fetch with "Content-Signal: ai-train=no", or "allow" to opt in to training.` });
  } else if (mode === 'allow' && blocked.length) {
    out.push({ rule: 'ai-training', msg: `blocks ${blocked.join(', ')}, but discovery.aiTraining is "allow". Remove those Disallow lines, or set aiTraining to "block".` });
  } else if (mode === 'reserve') {
    const unsignalled = [];
    for (const t of AI_TRAINING_TOKENS.filter((x) => !blocked.includes(x))) { // Disallow: / is stricter, so fine
      const groups = governingGroups(robots, t);
      const train = robots.fields.filter((f) => f.field === 'content-signal' && groups.includes(f.group))
        .map((f) => parseContentSignal(f.value).entries['ai-train']).filter(Boolean);
      // ai-train=yes is reported per line below; here, a group that never says ai-train=no.
      if (!train.includes('no') && !train.includes('yes')) unsignalled.push(t);
    }
    if (unsignalled.length) out.push({ rule: 'ai-training', msg: `the group governing ${unsignalled.join(', ')} declares no "Content-Signal: ai-train=no", but discovery.aiTraining is "reserve". Add "Content-Signal: search=yes, ai-input=yes, ai-train=no" to every group they fall under (a bot with its own group ignores the * group), or disallow them.` });
  }
  const want = mode === 'allow' ? 'yes' : 'no';
  for (const f of robots.fields.filter((x) => x.field === 'content-signal')) {
    const { entries } = parseContentSignal(f.value);
    if (entries['ai-train'] && entries['ai-train'] !== want)
      out.push({ rule: 'ai-training', msg: `line ${f.line}: Content-Signal ai-train=${entries['ai-train']}, but the site's policy is ai-train=${want} (discovery.aiTraining "${mode}").` });
    for (const k of ['search', 'ai-input']) if (entries[k] === 'no')
      out.push({ rule: 'ai-uses-allowed', msg: `line ${f.line}: Content-Signal ${k}=no. Only training is off by default; search and AI input stay on. Use ${k}=yes.` });
  }
  return out;
}

// The IETF AI-preferences draft reads a training opt-out from its own group,
// "User-agent: __usage_ai-training" with Disallow lines; a rule under "User-agent: *" does not
// apply to it. Returns [{ line, text }] for each line that names the usage token inside a group
// that applies to * and not to the token itself, so it has no effect.
export const USAGE_TRAINING_TOKEN = TRAINING_OPT_OUT.usageGroup;
export function usageScopeProblems(text) {
  const out = [];
  let agents = [], inAgents = false;
  text.split(/\r?\n/).forEach((raw, i) => {
    const line = raw.replace(/#.*$/, '').trim();
    if (!line) return;
    const m = line.match(/^user-agent\s*:\s*(.*)$/i);
    if (m) { if (!inAgents) agents = []; agents.push(m[1].trim().toLowerCase()); inAgents = true; return; }
    inAgents = false;
    if (line.toLowerCase().includes(USAGE_TRAINING_TOKEN) && agents.includes('*') && !agents.includes(USAGE_TRAINING_TOKEN))
      out.push({ line: i + 1, text: line.slice(0, 80) });
  });
  return out;
}

// ── Link header (RFC 8288) ──
// Relation types that point an agent at machine-readable descriptions (RFC 9727 §3, RFC 8631).
export const AGENT_LINK_RELS = ['api-catalog', 'service-desc', 'service-doc', 'describedby'];
// One Link field value → [{ target, rels, problems }]. Commas split links only outside <…> and quotes.
export function parseLinkHeader(value) {
  const parts = [];
  let buf = '', inUri = false, inQuote = false;
  for (const ch of value) {
    if (inQuote) { if (ch === '"') inQuote = false; buf += ch; continue; }
    if (ch === '"' && !inUri) inQuote = true;
    else if (ch === '<') inUri = true;
    else if (ch === '>') inUri = false;
    else if (ch === ',' && !inUri) { parts.push(buf); buf = ''; continue; }
    buf += ch;
  }
  parts.push(buf);
  return parts.map((p) => p.trim()).filter(Boolean).map((p) => {
    const m = p.match(/^<([^>]*)>\s*(.*)$/);
    if (!m) return { target: null, rels: [], problems: [`"${p.slice(0, 60)}" does not start with <URI>`] };
    const params = {};
    const problems = [];
    for (const raw of (m[2].match(/(?:[^;"]|"[^"]*")+/g) ?? []).map((x) => x.trim()).filter(Boolean)) {
      const pm = raw.match(/^([A-Za-z0-9!#$&+.^_`|~*-]+)\s*(?:=\s*("([^"]*)"|[^\s";]+))?$/);
      if (!pm) { problems.push(`<${m[1]}>: parameter "${raw.slice(0, 40)}" does not parse`); continue; }
      const k = pm[1].toLowerCase();
      if (!(k in params)) params[k] = pm[3] ?? pm[2] ?? '';
    }
    if (m[2].trim() && !m[2].trim().startsWith(';')) problems.push(`<${m[1]}>: parameters must follow ";"`);
    if (!params.rel) problems.push(`<${m[1]}> has no rel parameter`);
    return { target: m[1], rels: (params.rel ?? '').toLowerCase().split(/\s+/).filter(Boolean), problems };
  });
}

// ── Sitemaps ──
const xmlText = (s) => decode(s.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, '$1')).trim();
// Returns { kind: 'index'|'urlset'|null, entries: [{ loc, lastmod }] }.
export function parseSitemap(xml) {
  const kind = /<sitemapindex\b/i.test(xml) ? 'index' : /<urlset\b/i.test(xml) ? 'urlset' : null;
  const tag = kind === 'index' ? 'sitemap' : 'url';
  const entries = [...xml.matchAll(new RegExp(`<${tag}\\b[^>]*>([\\s\\S]*?)</${tag}>`, 'gi'))].map((m) => ({
    loc: xmlText(m[1].match(/<loc\b[^>]*>([\s\S]*?)<\/loc>/i)?.[1] ?? ''),
    lastmod: m[1].match(/<lastmod\b[^>]*>([\s\S]*?)<\/lastmod>/i)?.[1]?.trim(),
  }));
  return { kind, entries };
}
export const W3C_DATE = /^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:\d{2}))?$/;

// ── JSON-LD ──
export const typesOf = (node) => [].concat(node?.['@type'] ?? []).filter((t) => typeof t === 'string')
  .map((t) => t.replace(/^.*[/:#]/, ''));
// Every JSON-LD block on the page. Returns { tops: [{ node, context }], all: [typed nodes],
// placed: [{ node, top, key, parentTypes }] (each typed node and where it sits), problems }.
export function jsonLd(html) {
  const tops = [], all = [], placed = [], problems = [];
  const blocks = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)]
    .filter((m) => /^application\/ld\+json$/i.test((attr(`<x ${m[1]}>`, 'type') ?? '').trim()));
  blocks.forEach((m, i) => {
    let data;
    try { data = JSON.parse(m[2]); } catch (e) { problems.push(`JSON-LD block ${i + 1} is not valid JSON (${e.message.slice(0, 80)})`); return; }
    for (const top of [].concat(data)) {
      if (!top || typeof top !== 'object') { problems.push(`JSON-LD block ${i + 1} holds a non-object`); continue; }
      const context = top['@context'];
      for (const node of Array.isArray(top['@graph']) ? top['@graph'] : [top]) tops.push({ node, context: node?.['@context'] ?? context });
    }
  });
  // A node's place: top of its block (or @graph), or the value of `key` on a parent of parentTypes.
  // An untyped wrapper passes its own place on, so an array or a plain object adds no level.
  const walk = (v, place) => {
    if (Array.isArray(v)) return v.forEach((x) => walk(x, place));
    if (!v || typeof v !== 'object') return;
    const types = typesOf(v);
    if (types.length) { all.push(v); placed.push({ node: v, ...place }); }
    for (const [k, x] of Object.entries(v)) if (k !== '@context')
      walk(x, types.length ? { top: false, key: k, parentTypes: types } : place);
  };
  tops.forEach((t) => walk(t.node, { top: true, key: null, parentTypes: [] }));
  return { tops, all, placed, problems };
}

const has = (v) => v !== undefined && v !== null && !(typeof v === 'string' && !v.trim()) && !(Array.isArray(v) && v.length === 0);
const ARTICLE = ['Article', 'BlogPosting', 'NewsArticle', 'TechArticle', 'Report', 'ScholarlyArticle'];
// Every schema.org Organization and LocalBusiness subtype (Hotel, Dentist, Plumber…),
// generated by tools/schema-org-types.mjs.
const SCHEMA_TYPES = JSON.parse(readFileSync(new URL('./schema-org-types.json', import.meta.url), 'utf8'));
export const LOCAL_BUSINESS = SCHEMA_TYPES.localBusiness;
export const isEntity = (t) => t === 'Person' || SCHEMA_TYPES.organization.includes(t)
  || /Organization$|Corporation$|Business$|^NGO$|^OnlineStore$/.test(t);
export const isArticle = (t) => ARTICLE.includes(t);

// The properties a node needs before it is useful to an answer engine: jsonLdRequired in
// standards/standards.json (Google's required properties where it defines them, otherwise the ones
// that identify the thing). A subtype answers to its family's row: Article types to Article,
// LocalBusiness types (Hotel, Dentist…) to LocalBusiness, other Organization types to Organization.
// "a|b" means at least one of them. jsonLdScope limits a row to some positions (inScope): a nested
// Organization in worksFor or alumniOf is a reference, and an Offer outside a Product's or Event's
// offers is not a priced item.
const rowFor = (t) => (JSON_LD_REQUIRED[t] ? t : isArticle(t) ? 'Article' : LOCAL_BUSINESS.includes(t) ? 'LocalBusiness'
  : t !== 'Person' && isEntity(t) ? 'Organization' : null);
const anyOf = (alts) => (alts.length > 1 ? `${alts.slice(0, -1).join(', ')} or ${alts.at(-1)}` : alts[0]);
const inScope = (row, place) => {
  const scope = JSON_LD_SCOPE[row];
  if (!scope || !place) return true;
  return scope.at.some((at) => (at === 'top' ? place.top : !place.top && place.key === at))
    && (!scope.of || scope.of.some((t) => place.parentTypes.includes(t)));
};
export function missingProps(node, place) {
  const types = typesOf(node), miss = new Set();
  for (const row of new Set(types.map(rowFor).filter(Boolean))) {
    if (!inScope(row, place)) continue;
    // An Offer may state its price in priceSpecification, which then needs both parts.
    if (row === 'Offer' && has(node.priceSpecification)) {
      const spec = [].concat(node.priceSpecification)[0];
      for (const k of ['price', 'priceCurrency']) if (!has(node[k]) && !has(spec?.[k])) miss.add(`priceSpecification.${k}`);
      continue;
    }
    for (const req of JSON_LD_REQUIRED[row]) {
      const alts = req.split('|');
      if (!alts.some((k) => has(node[k]))) miss.add(anyOf(alts));
    }
  }
  if (types.includes('FAQPage')) {
    const qs = [].concat(node.mainEntity ?? []);
    if (qs.length === 0) miss.add('mainEntity');
    qs.forEach((q, i) => {
      if (!typesOf(q).includes('Question') || !has(q.name)) miss.add(`mainEntity[${i}] Question name`);
      const a = [].concat(q?.acceptedAnswer ?? [])[0];
      if (!has(a?.text)) miss.add(`mainEntity[${i}] acceptedAnswer.text`);
    });
  }
  if (types.includes('BreadcrumbList')) {
    const items = [].concat(node.itemListElement ?? []);
    if (items.length === 0) miss.add('itemListElement');
    items.forEach((it, i) => {
      if (!has(it?.position)) miss.add(`itemListElement[${i}].position`);
      if (!has(it?.name) && !has(it?.item?.name)) miss.add(`itemListElement[${i}].name`);
      if (i < items.length - 1 && !has(it?.item)) miss.add(`itemListElement[${i}].item`);
    });
  }
  return [...miss];
}
