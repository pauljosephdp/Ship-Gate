// Regression tests for parser edge cases found in a bug hunt (docs/intent/2026-11-29-bug-hunt-fixes/).
// Each test failed before its fix.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
import { decode, parseLinkHeader } from '../scripts/discovery.mjs';
import { assetsIgnore, attr } from '../scripts/site-files.mjs';
import { STANDARDS_DELEGATED } from '../scripts/gate-rules.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));

test('decode: an out-of-range numeric entity becomes U+FFFD instead of throwing', () => {
  assert.equal(decode('a&#99999999;b'), 'a�b');
  assert.equal(decode('&#x110000;'), '�');
  assert.equal(decode('&#x10FFFF;'), '\u{10FFFF}');
});

test('parseLinkHeader: a semicolon inside a quoted parameter is not a separator', () => {
  const [link] = parseLinkHeader('<https://example.com/a>; rel="describedby"; title="a;b"');
  assert.deepEqual(link.problems, []);
  assert.deepEqual(link.rels, ['describedby']);
});

test('assetsIgnore: "dir/" matches that directory at any depth, as in gitignore', () => {
  const root = mkdtempSync(join(tmpdir(), 'assetsignore-'));
  try {
    writeFileSync(join(root, '.assetsignore'), 'drafts/\n/private/\n');
    const { ignored } = assetsIgnore(root);
    assert.equal(ignored('drafts/x.html'), true);
    assert.equal(ignored('blog/drafts/x.html'), true);
    assert.equal(ignored('private/x.html'), true);
    assert.equal(ignored('blog/private/x.html'), false);
  } finally { rmSync(root, { recursive: true, force: true }); }
});

test('attr: data-name is not read as name', () => {
  assert.equal(attr('<meta data-name="x" name="description">', 'name'), 'description');
  assert.equal(attr('<link data-href="/a" href="/b">', 'href'), '/b');
  assert.equal(attr('<html lang="en">', 'lang'), 'en');
  // Minified HTML drops the space between attributes; browsers still read them.
  assert.equal(attr('<a href="https://x.com"target="_blank">', 'target'), '_blank');
  assert.equal(attr('<meta content="noindex"name="robots">', 'name'), 'robots');
  assert.equal(attr('<html xml:lang="fr">', 'lang'), undefined);
});

test('conform run: a command chained by newline or substitution does not count as the conform call', () => {
  const { run } = STANDARDS_DELEGATED[Object.keys(STANDARDS_DELEGATED)[0]];
  assert.equal(run.test('node scripts/standard/conform.mjs --ci --final'), true);
  assert.equal(run.test('node scripts/standard/conform.mjs --ci --final\nexit 0'), false);
  assert.equal(run.test('node scripts/standard/conform.mjs --ci --final $(true)'), false);
  assert.equal(run.test('node scripts/standard/conform.mjs --ci --final `true`'), false);
});

test('serve-static: a redirect to a non-ASCII directory is percent-encoded and the server stays up', async () => {
  const root = mkdtempSync(join(tmpdir(), 'serve-'));
  mkdirSync(join(root, '日本'));
  writeFileSync(join(root, '日本', 'index.html'), 'hi');
  writeFileSync(join(root, 'index.html'), 'root');
  const port = 20000 + Math.floor(Math.random() * 20000);
  const srv = spawn(process.execPath, [join(HERE, '..', 'scripts', 'serve-static.mjs'), root, String(port)], { stdio: 'ignore' });
  try {
    let up = false;
    for (let i = 0; i < 50 && !up; i++) {
      try { await fetch(`http://127.0.0.1:${port}/`); up = true; } catch { await new Promise((r) => setTimeout(r, 100)); }
    }
    assert.ok(up, 'server did not start');
    const res = await fetch(`http://127.0.0.1:${port}/%E6%97%A5%E6%9C%AC`, { redirect: 'manual' });
    assert.equal(res.status, 307);
    assert.equal(res.headers.get('location'), '/%E6%97%A5%E6%9C%AC/');
    assert.equal((await fetch(`http://127.0.0.1:${port}/`)).status, 200);
  } finally { srv.kill(); rmSync(root, { recursive: true, force: true }); }
});
