#!/usr/bin/env node
// Opens the Popcorn page in a hidden browser with made-up data and checks that it
// works, looks right, is readable, and ignores code hidden in titles.
// Usage: node tests/page-test.mjs [path to index.html]
// Needs Node 22 or newer and Chromium. Never touches real data.
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';

const file = process.argv[2] || path.join(import.meta.dirname, '../app/public/index.html');
// Filled in the way render_page.py does it, with the delete button on so it can be tested
const html = fs.readFileSync(file, 'utf8').replaceAll('__SITE_URL__', 'http://localhost:8088').replaceAll('__JELLYFIN_URL__', '')
  .replaceAll('__JELLYFIN_PORT__', '8096').replaceAll('__ALLOW_DELETE__', 'true')
  .replaceAll('__SITE_NAME__', 'Popcorn').replaceAll('__TITLE__', 'Popcorn')
  .replace('__THEMES__', () => fs.readFileSync(path.join(import.meta.dirname, '../app/themes.json'), 'utf8').replaceAll('{name}', 'Popcorn'));
const sleep = ms => new Promise(r => setTimeout(r, ms));
const failures = [];
function check(name, ok, detail = '') {
  console.log(`${ok ? '  ok  ' : ' FAIL '} ${name}${ok || detail === '' ? '' : ' → ' + detail}`);
  if (!ok) failures.push(name);
}

// ---- Made-up data. EVIL tries to run code through every text field. ----
const EVIL = `"'><img src=x onerror="window.__pwned=1" class="evil"><script>window.__pwned=1</script>\\');window.__pwned=1;//`;
const now = Date.now(), iso = ms => new Date(ms).toISOString();
const movie = i => ({ radarr_movie_id: i, radarr_history_id: i, title: `Movie ${i}`, year: 2000, tmdbId: 1000 + i, posterPath: '/a.jpg', gofile_link: `https://gofile.io/d/m${i}`, filepath: '/x', size_human: '1.0G', created: iso(now - i * 1000), expires: iso(now + (i % 9) * 86400000) });
const episode = (series, season, ep) => ({ sonarr_history_id: series * 1000 + season * 100 + ep, sonarr_series_id: series, media_type: 'tv', title: `Series ${series}`, season, episode: ep, episode_title: `Part ${ep}`, episode_overview: 'Something happens.', posterPath: 'https://example.invalid/p.jpg', gofile_link: `https://gofile.io/d/t${ep}`, size_human: '700M', created: iso(now), expires: iso(now + 86400000) });
const shares = [
  { sonarr_history_id: 1, expires: '2000-01-01T00:00:00+00:00', gofile_link: null },
  { ...movie(98), title: 'Gone movie', gone: true },
  ...Array.from({ length: 24 }, (_, i) => movie(24 - i)),
  { ...movie(50), title: EVIL, year: EVIL, size_human: EVIL, posterPath: EVIL, gofile_link: 'javascript:window.__pwned=1' },
  episode(1, 2, 2), episode(1, 1, 3), episode(1, 1, 1), episode(2, 0, 1),
  { ...episode(3, 1, 1), sonarr_series_id: EVIL, title: EVIL, season: EVIL, episode: EVIL, episode_title: EVIL, episode_overview: EVIL, size_human: EVIL },
];
const api = {
  '/arr-control/pending': [{ id: 7, type: 'movie', title: 'Waiting', year: '2020' }, { id: `1);window.__pwned=1;(`, title: EVIL, year: EVIL, posterPath: EVIL, seasonLabel: EVIL }],
  '/arr-control/downloads': { ok: true, paused: false, speed: '5000', active: [{ name: EVIL, pct: EVIL, eta: EVIL }], recent: [{ name: 'Done', status: 'Completed' }, { name: EVIL, status: EVIL }], tv_queue: [{ show: EVIL, season: EVIL, episode: 1, pct: 20, eta: EVIL }], tv_recent: [{ show: EVIL, season: 1, episode: 2, date: EVIL, gofile_link: 'javascript:window.__pwned=1' }] },
  '/arr-control/seerr/search': { ok: true, results: [{ id: 5, mediaType: 'tv', title: 'A show', year: '2001', posterPath: '/b.jpg', status: 0 }, { id: 6, mediaType: 'movie', title: EVIL, year: EVIL, posterPath: EVIL, status: 0 }, { id: `1);window.__pwned=1;(`, mediaType: `movie');window.__pwned=1;//`, title: 'x', year: '', status: 2 }] },
  '/arr-control/seerr/details': { ok: true, runtime: 90, rtScore: '80%', imdbScore: '7.1', tagline: EVIL, overview: EVIL, genres: ['Drama', EVIL], backdropPath: EVIL },
  '/arr-control/seerr/seasons': { ok: true, seasons: [{ number: 1, name: 'Season 1', episodeCount: 3 }, { number: 2, name: EVIL, episodeCount: EVIL }] },
  '/arr-control/seerr/episodes': { ok: true, episodes: [{ number: 1, name: EVIL }] },
  '/arr-control/shares/delete': { ok: true },
};
const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  const json = p === '/shares.json' ? { shares } : api[p];
  if (p === '/') res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' }).end(html);
  else if (/^\/fonts\/[\w-]+\.woff2$/.test(p) && fs.existsSync(path.join(path.dirname(file), p))) res.writeHead(200, { 'content-type': 'font/woff2' }).end(fs.readFileSync(path.join(path.dirname(file), p)));
  else if (json) res.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify(json));
  else res.writeHead(404).end('{}');
});
await new Promise(r => server.listen(0, '127.0.0.1', r));
const url = `http://127.0.0.1:${server.address().port}/`;

// ---- Hidden browser ----
const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'popcorn-test-'));
const browser = spawn(process.env.CHROMIUM || 'chromium', ['--headless=new', '--disable-gpu', `--user-data-dir=${profile}`, '--remote-debugging-port=0', 'about:blank'], { stdio: 'ignore' });
let finished = false;
function finish(code) {
  if (finished) return;
  finished = true;
  browser.once('exit', () => {
    // The browser can still be closing. A leftover temporary folder is not a failed check.
    try { fs.rmSync(profile, { recursive: true, force: true, maxRetries: 20, retryDelay: 200 }); } catch {}
    process.exit(code);
  });
  browser.kill();
  setTimeout(() => process.exit(code), 15000);
}
setTimeout(() => { console.log(' FAIL  the test took too long'); finish(1); }, 110000).unref();
process.on('unhandledRejection', e => { console.log(' FAIL ', e); finish(1); });

let port;
for (let i = 0; i < 100 && !port; i++) {
  try { port = fs.readFileSync(path.join(profile, 'DevToolsActivePort'), 'utf8').split('\n')[0]; } catch { await sleep(200); }
}
const target = await (await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: 'PUT' })).json();
const ws = new WebSocket(target.webSocketDebuggerUrl);
await new Promise(r => ws.onopen = r);
let id = 0; const waiting = {}, errors = [];
ws.onmessage = e => {
  const m = JSON.parse(e.data);
  if (m.id) waiting[m.id]?.(m.result);
  if (m.method === 'Runtime.exceptionThrown') errors.push(m.params.exceptionDetails.exception?.description || m.params.exceptionDetails.text);
};
const send = (method, params = {}) => new Promise(r => { waiting[++id] = r; ws.send(JSON.stringify({ id, method, params })); });
async function run(fn, ...args) {
  const r = await send('Runtime.evaluate', { expression: `(${fn})(...${JSON.stringify(args)})`, awaitPromise: true, returnByValue: true });
  if (r.exceptionDetails) errors.push(r.exceptionDetails.exception?.description);
  return r.result?.value;
}
async function until(fn, tries = 40) { for (let i = 0; i < tries; i++) { if (await run(fn)) return true; await sleep(250); } return false; }
const count = sel => run(s => document.querySelectorAll(s).length, sel);

await send('Runtime.enable');
await send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
await send('Page.navigate', { url });

console.log('Loading and layout');
check('movies load', await until(() => document.querySelectorAll('#shares>.card').length > 0));
check('layout helpers work', await run(() => getComputedStyle(document.querySelector('#shares .flex') || document.body).display === 'flex'));
const source = html;
// The canonical link is skipped: it only names the page's own address and loads nothing
check('no scripts, styles or fonts from other sites', !/<script[^>]+src=/.test(source) && !/<link(?! rel="canonical")[^>]+href="http/.test(source) && !/url\(['"]?http/.test(source));
check('both fonts load', await until(() => ['Alfa Slab One', 'Inter'].every(f => [...document.fonts].some(x => x.family.replace(/"/g, '') === f && x.status === 'loaded'))));
// Class names that only mark elements for the scripts and need no style
const markers = ['evil', 'rating-slot', 'series', 'sp-body', 'sp-chev', 'sp-ep-cb', 'sp-eps', 'sp-season', 'sp-season-cb', 'sp-seasons'];
const styles = [...source.matchAll(/<style>([\s\S]*?)<\/style>/g)].map(m => m[1].replace(/\\/g, '')).join('\n');
const classes = new Set([...source.matchAll(/class="((?:\$\{[^}]*\}|[^"])*)"/g), ...source.matchAll(/posterImg\([^,]+, '([^']+)'\)/g)]
  .flatMap(m => m[1].replace(/\$\{[^}]*\}/g, ' ').split(/\s+/)).filter(Boolean));
const unstyled = [...classes].filter(c => !markers.includes(c) && !styles.split('.' + c).slice(1).some(rest => /^[^\w.-]/.test(rest) || /^\.[a-z]/.test(rest)));
check('every class has a style', unstyled.length === 0, unstyled.join(' '));
await run(() => { window.confirm = () => true; });
const look = await run(() => {
  const s = (sel, prop) => { const e = document.querySelector(sel); return e ? getComputedStyle(e)[prop] : 'missing'; };
  return { border: s('#shares>.card', 'borderTopWidth'), radius: s('#shares>.card', 'borderRadius'), stripe: s('#shares .card-accent', 'height'), button: s('#shares .rent-btn', 'backgroundColor'), buttonFont: s('#shares .rent-btn', 'fontFamily'), pop: s('.popcorn-pop', 'animationName'), tab: s('.share-tab', 'cursor') };
});
check('cards, buttons, tabs and popcorn are styled', look.border === '3px' && look.radius === '14px' && look.stripe === '8px' && look.button !== 'rgba(0, 0, 0, 0)' && look.buttonFont.includes('Alfa') && look.pop === 'popcorn-pop' && look.tab === 'pointer', JSON.stringify(look));
const lost = await run(() => {
  const rules = [...document.styleSheets].flatMap(s => { try { return [...s.cssRules]; } catch { return []; } });
  const text = rules.map(r => r.cssText).join('\n');
  const need = ['.card-panel', '.card-pending', '.card--compact', '#req-results', '.cd-backdrop-wrap', '.cd-body', '.cd-meta', '.cd-pill', '.cd-genre', '.cd-overview', '.ep-row', '.season-label', '.series-arrow', '.theme-toggle', '.spook-particle', '@keyframes popcorn-pop', '@keyframes spook-fly', '@keyframes cd-shimmer'];
  return need.filter(n => !text.includes(n));
});
check('no styles are missing', lost?.length === 0, String(lost));
check('nothing is wider than the screen', await run(() => document.documentElement.scrollWidth <= innerWidth));

console.log('Lists');
check('starts with 10 movies', await count('#shares>.card') === 10, await count('#shares>.card'));
for (let i = 0; i < 5; i++) { await run(() => scrollTo(0, document.body.scrollHeight)); await sleep(400); }
check('scrolling loads all 25', await count('#shares>.card') === 25, await count('#shares>.card'));
check('dead and deleted shares are hidden', await run(() => !document.getElementById('shares').innerText.includes('Gone movie') && !document.getElementById('shares').innerText.includes('undefined')));
await run(() => document.querySelectorAll('#shares>.card')[3].querySelector('button').click());
await sleep(1200);
check('deleting removes one movie', await count('#shares>.card') === 24, await count('#shares>.card'));
await run(() => document.getElementById('tab-tv').click());
check('TV is grouped into 3 series, closed', await run(() => document.querySelectorAll('.series').length === 3 && !document.querySelector('.series[open]')));
await run(() => document.querySelectorAll('.series').forEach(d => { if (!d.open) d.querySelector('summary').click(); }));
check('episodes are in order', (await run(() => [...document.querySelectorAll('.series')].find(d => d.textContent.includes('Series 1')).innerText.match(/S\d\dE\d\d/g).join(' '))) === 'S01E01 S01E03 S02E02');

console.log('Search, seasons and menu');
await run(() => { document.getElementById('req-input').value = 'show'; searchMovies(); });
check('search shows results', await until(() => document.querySelectorAll('#req-results .card').length === 3));
await run(() => { window.__results = document.getElementById('req-results').innerHTML; document.querySelector('#req-results button').click(); });
check('season picker opens', await until(() => document.querySelectorAll('.sp-season').length === 2));
await run(() => document.querySelector('.sp-season [onclick^=spToggle]').click());
check('episodes open in the picker', await until(() => document.querySelectorAll('.sp-ep-cb').length === 1));
await run(() => { document.getElementById('req-results').innerHTML = window.__results; openMenu(); });
check('activity menu fills in', await until(() => document.querySelectorAll('#menu-tv a').length === 1));

console.log('Readable text (7 seasons, light and dark, both tabs)');
await run(() => { const s = document.createElement('style'); s.textContent = '*{transition:none!important}'; document.head.append(s); });
const audit = () => {
  const rgb = s => { const m = s.match(/[\d.]+/g).map(Number); return [m[0], m[1], m[2], m[3] ?? 1]; };
  const hex = h => /^#[0-9a-f]{6}$/i.test(h.trim()) ? [1, 3, 5].map(i => parseInt(h.trim().slice(i, i + 2), 16)) : null;
  const lum = c => { const [r, g, b] = c.map(v => (v /= 255) <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4); return 0.2126 * r + 0.7152 * g + 0.0722 * b; };
  const ratio = (a, b) => { const x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };
  const root = getComputedStyle(document.documentElement);
  const page = ['--bg', '--glow-top', '--glow-bottom'].map(k => hex(root.getPropertyValue(k))).filter(Boolean);
  const bad = [];
  const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  while (walk.nextNode()) {
    const text = walk.currentNode.textContent.trim(), el = walk.currentNode.parentElement;
    if (!/[a-z0-9×↓▸▶▼]/i.test(text) || /SCRIPT|STYLE/.test(el.tagName) || !el.getClientRects().length) continue;
    const st = getComputedStyle(el);
    let bg = null, faded = false;
    for (let q = el; q && q !== document.documentElement; q = q.parentElement) {
      const z = getComputedStyle(q);
      if (+z.opacity < 0.99) faded = true;
      if (!bg && q !== document.body) { const b = rgb(z.backgroundColor); if (b[3] > 0.99) bg = b.slice(0, 3); }
    }
    const size = parseFloat(st.fontSize), big = size >= 24 || (size >= 18.6 && +st.fontWeight >= 700);
    const worst = Math.min(...(bg ? [bg] : page).map(b => ratio(rgb(st.color).slice(0, 3), b)));
    if (worst < (big ? 3 : 4.5) || faded) bad.push(`"${text.slice(0, 20)}" ${worst.toFixed(1)}`);
  }
  const box = document.getElementById('req-input'), hint = ratio(rgb(getComputedStyle(box, '::placeholder').color).slice(0, 3), rgb(getComputedStyle(box).backgroundColor).slice(0, 3));
  if (hint < 4.5) bad.push(`search hint ${hint.toFixed(1)}`);
  return bad;
};
const themes = await run(() => Object.keys(THEMES));
const unreadable = [];
for (const tab of ['tv', 'movies']) {
  await run(t => document.getElementById('tab-' + t).click(), tab);
  await sleep(800);
  for (const theme of themes) for (const mode of ['light', 'dark']) {
    await run((t, m) => { _activeTheme = t; document.documentElement.dataset.theme = m; applyColors(); }, theme, mode);
    await sleep(40);
    const bad = await run(audit);
    if (!bad || bad.length) unreadable.push(`${theme} ${mode} ${tab}: ${bad ? bad.slice(0, 3).join(', ') : 'could not check'}`);
  }
}
check(`all text is readable in ${themes?.length} seasons`, themes?.length >= 7 && unreadable.length === 0, unreadable.slice(0, 5).join(' | '));

console.log('Hidden code in titles');
await sleep(500);
// Press everything a hostile item could have attached itself to
await run(() => { const el = document.getElementById('pending'); [...el.querySelectorAll('button')].forEach(b => b.click()); });
await run(() => { document.querySelectorAll('#req-results button').forEach(b => b.click()); });
await sleep(800);
check('hidden code never runs', await run(() => window.__pwned === undefined));
check('hidden tags stay plain text', await run(() => !document.querySelector('.evil, #shares script, #pending script, #menu-drawer script')));
check('no unsafe links', await run(() => ![...document.querySelectorAll('a')].some(a => a.protocol === 'javascript:')));

console.log('Light and dark mode');
await run(() => localStorage.clear());
await send('Page.reload'); await sleep(500);
await until(() => document.querySelectorAll('#shares>.card').length > 0);
const mode = () => run(() => document.documentElement.dataset.theme);
check('starts in light mode', await mode() === 'light', await mode());
await run(() => document.getElementById('theme-toggle').click());
await send('Page.reload'); await sleep(500);
await until(() => document.querySelectorAll('#shares>.card').length > 0);
check('dark mode is remembered', await mode() === 'dark', await mode());

check('no script errors', errors.length === 0, errors.slice(0, 3).join(' | '));
console.log(failures.length ? `\n${failures.length} check(s) failed.` : '\nAll page checks passed.');
finish(failures.length ? 1 : 0);
