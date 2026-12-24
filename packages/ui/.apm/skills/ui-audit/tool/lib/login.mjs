// login-run: an audit behind a login that the user starts in their own terminal, for one run.
// They log in themselves in a browser window; the audit runs; the tool logs out and drops the
// browser. Nothing of the login is saved. Design and accepted residual risk: skills/ui-audit/SKILL.md.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import net from 'node:net';
import path from 'node:path';
import { UsageError, webOrigin } from './report.mjs';

export class AuthLost extends Error { exitCode = 3; }

// Guard rails against an agent starting a login by accident. They are not the boundary: the
// boundary is that only the user knows the login, nothing is kept, and the network is locked.
const AGENT_ENV = /^(CLAUDECODE|CLAUDE_CODE_|CODEX_)/;

function inCheckout(p) {
  for (let d = fs.realpathSync(p); ; d = path.dirname(d)) {
    if (fs.existsSync(path.join(d, '.git'))) return d;
    if (path.dirname(d) === d) return null;
  }
}

export function refuseAgentStart({ env, stdin, stdout, tool, deps }) {
  const agent = Object.keys(env).find((k) => AGENT_ENV.test(k));
  if (agent) throw new UsageError(`login-run is for the user's own terminal; ${agent} says this is an agent session`);
  if (!stdin.isTTY || !stdout.isTTY) throw new UsageError('login-run needs a terminal');
  // A checkout can be edited by an agent; the installed copy and its dependencies cannot.
  for (const p of [tool, deps]) {
    const repo = fs.existsSync(p) && inCheckout(p);
    if (repo) throw new UsageError(`login-run runs only the installed copy; ${p} resolves into the checkout ${repo}`);
  }
}

// Selectors from a repo run in the logged-in page. Only tags, ids and classes: an attribute
// or pseudo-class could probe a token in the page one character at a time.
const SIMPLE = /^[\w#. >-]+$/;
export function simpleSelector(s, what) {
  if (s == null) return s;
  if (typeof s !== 'string' || !SIMPLE.test(s)) throw new UsageError(`${what} must use only tags, #ids and .classes in login-run`);
  return s;
}

export function loginPlan(config, base, screens) {
  const at = (p, what) => { if (typeof p !== 'string') throw new UsageError(`login-run needs ${what}`); return new URL(p, base).href; };
  const login = at(config.login, '"login": the page to log in at');
  const logout = { url: at(config.logout?.path, '"logout": {"path", optional "click"}'), click: simpleSelector(config.logout?.click, 'logout.click') };
  const signedIn = simpleSelector(config.signedIn, 'signedIn');
  if (!signedIn) throw new UsageError('login-run needs "signedIn": an element only a signed-in page shows');
  const extra = config.origins ?? [];
  if (!Array.isArray(extra)) throw new UsageError('"origins" is a list of URLs (for example the login provider)');
  const origins = [...new Set([login, logout.url, ...screens.map((s) => s.url), ...extra].map(webOrigin))];
  for (const s of screens) {
    simpleSelector(s.waitFor, 'waitFor');
    simpleSelector(s.primaryAction, 'primaryAction');
    if (s.mustNotShow.some((m) => m.selector !== undefined)) throw new UsageError('must-not-show items are text only in login-run');
  }
  return { login, logout, signedIn, origins };
}

function commit(cwd) {
  const git = (...a) => execFileSync('git', ['-C', cwd, ...a], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
  try { git('rev-parse', '--show-toplevel'); } catch { return null; }
  if (git('status', '--porcelain')) throw new UsageError('the checkout has uncommitted changes; login-run audits only a reviewed commit');
  try { return git('rev-parse', 'HEAD'); } catch { throw new UsageError('the checkout has no commit; login-run audits only a reviewed commit'); }
}

export async function confirm(p, lines, cwd) {
  const head = commit(cwd);
  const say = (s) => process.stdout.write(`${s}\n`);
  say('ui-audit login-run: you log in yourself; nothing of the login is saved.');
  say(`  commit     ${head ?? '(not a git checkout)'}: audit only a commit you have reviewed`);
  say(`  origins    ${p.login.origins.join(' ')}`);
  say('             (the only places the browser can reach)');
  for (const s of p.screens) say(`  screen     ${s.name}: ${s.url}`);
  say(`  signed in  ${p.login.signedIn}`);
  say(`  log out    ${p.login.logout.url}${p.login.logout.click ? ` then click ${p.login.logout.click}` : ''}`);
  const texts = [...new Set(p.screens.flatMap((s) => s.mustNotShow.map((m) => m.text)))];
  if (texts.length) say(`  must not show  ${texts.map((t) => JSON.stringify(t)).join(' ')}`);
  process.stdout.write('Type yes to open the browser: ');
  if ((await next(lines)).trim() !== 'yes') throw new UsageError('not confirmed');
}

export async function next(lines) {
  const r = await lines.next();
  if (r.done) throw new UsageError('no answer from the terminal');
  return r.value;
}

export const BROWSER_ARGS = [
  // WebRTC would otherwise send UDP around the proxy.
  '--force-webrtc-ip-handling-policy=disable_non_proxied_udp',
  '--disable-quic',
];

// The one way out of the logged-in browser: whatever opens a connection (tab, popup,
// worker, socket, frame) reaches only the approved origins. A tunnel (https, wss) is
// opened only to an https origin, so the same host and port can't be reached in another
// scheme. Chromium routes loopback through it too (bypass "<-loopback>").
export async function originProxy(origins) {
  const port = (u) => u.port || (u.protocol === 'https:' ? '443' : '80');
  const bare = (hostname) => hostname.replace(/^\[|\]$/g, '');
  const tunnels = new Set(origins.filter((o) => o.startsWith('https:')).map((o) => `${new URL(o).hostname}:${port(new URL(o))}`));
  const open = new Set();
  const keep = (socket) => { open.add(socket); socket.on('close', () => open.delete(socket)).on('error', () => socket.destroy()); };
  const server = http.createServer((req, res) => {
    let url;
    try { url = new URL(req.url); } catch { return req.socket.destroy(); }
    if (url.protocol !== 'http:' || !origins.includes(url.origin)) return req.socket.destroy();
    const up = http.request({ host: bare(url.hostname), port: port(url), method: req.method, path: url.pathname + url.search, headers: req.headers });
    up.on('response', (answer) => { res.writeHead(answer.statusCode, answer.rawHeaders); answer.pipe(res); });
    up.on('error', () => req.socket.destroy());
    req.pipe(up);
  });
  server.on('connect', (req, client, head) => {
    keep(client);
    let to;
    try { to = new URL(`https://${req.url}`); } catch { return client.destroy(); }
    if (!tunnels.has(`${to.hostname}:${to.port || '443'}`)) return client.destroy();
    client.write('HTTP/1.1 200 Connection Established\r\n\r\n');
    // Chromium also tunnels plain-text WebSockets this way. Only TLS (a handshake record, 0x16) goes
    // on, so nothing in clear text reaches an endpoint approved for https.
    const first = (chunk) => {
      if (!chunk.length) return void client.once('data', first);
      if (chunk[0] !== 0x16) return client.destroy();
      client.pause();
      const up = net.connect(Number(to.port || 443), bare(to.hostname), () => {
        up.write(chunk);
        up.pipe(client);
        client.pipe(up);
        client.resume();
      });
      keep(up);
      up.on('close', () => client.destroy());
      client.on('close', () => up.destroy());
    };
    first(head);
  });
  server.on('connection', keep);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  return {
    server: `http://127.0.0.1:${server.address().port}`,
    close: () => { for (const socket of open) socket.destroy(); server.close(); },
  };
}

// Values the tool can see are removed from everything it reports. The app's own code can
// still show or send the login: that is the accepted residual risk.
export function addSecrets(set, values) {
  for (const v of values) if (typeof v === 'string' && v.length >= 2) set.add(v);
}

// The tab the user logs in with is the one tab of the run: an app that keeps its login in
// sessionStorage, or rotates it in a frame, keeps it for every viewport and the logout.
export async function signIn(page, p, lines, secrets) {
  await page.goto(p.login.login, { waitUntil: 'load', timeout: p.timeout }).catch(() => {});
  process.stdout.write('Log in in the browser window, then press Enter here: ');
  await next(lines);
  addSecrets(secrets, (await page.context().cookies()).map((c) => c.value));
}

// Only a visible marker counts: an app that hides it on sign-out is signed out.
export const visibleMarker = (page, p) => page.locator(`${p.login.signedIn} >> visible=true`).first();
export const isSignedIn = (page, p) => page.locator(`${p.login.signedIn} >> visible=true`).count().then((n) => n > 0, () => false);

// Wait until the page has had no request open for a second (at least a second after the
// click), so a logout request still running is never cut off by the recheck.
async function settle(page, open, deadline) {
  let quiet = Date.now();
  for (;;) {
    await new Promise((resolve) => { setTimeout(resolve, 100); });
    // Looked at last, right before returning: a request that just started keeps it waiting.
    if (open.size) quiet = Date.now();
    else if (Date.now() - quiet >= 1000) return;
    if (Date.now() > deadline) throw new Error('logout requests did not finish');
  }
}

// Done only when every logout answer was below 400, every logout request finished, and the
// first screen then loads (below 400) and does not show the signed-in marker within 5 s.
// A server that keeps the session shows the marker. Bounded even when timeoutMs is 0.
export async function signOut(page, p) {
  const timeout = p.timeout > 0 ? Math.min(p.timeout, 30000) : 30000;
  const answer = await page.goto(p.login.logout.url, { waitUntil: 'load', timeout });
  if (!answer || answer.status() >= 400) throw new Error(`the logout page answered ${answer?.status() ?? 'nothing'}`);
  if (p.login.logout.click) {
    const failed = [];
    const open = new Set();
    const listeners = {
      request: (r) => open.add(r),
      requestfinished: (r) => open.delete(r),
      requestfailed: (r) => {
        open.delete(r);
        // An abort is a navigation taking over; the recheck below still decides.
        if (r.failure()?.errorText !== 'net::ERR_ABORTED') failed.push(r.failure()?.errorText ?? 'failed');
      },
      response: (r) => { if (r.status() >= 400) failed.push(r.status()); },
    };
    for (const [event, fn] of Object.entries(listeners)) page.on(event, fn);
    try {
      await page.locator(p.login.logout.click).first().click({ timeout });
      await settle(page, open, Date.now() + timeout);
    } finally {
      for (const [event, fn] of Object.entries(listeners)) page.off(event, fn);
    }
    if (failed.length) throw new Error(`a logout request answered ${failed[0]}`);
  }
  const check = await page.goto(p.screens[0].url, { waitUntil: 'load', timeout });
  if (!check || check.status() >= 400) throw new Error(`the first screen answered ${check?.status() ?? 'nothing'} after logout`);
  // Any visible match counts, not just the first one (a hidden mobile copy comes first).
  const shown = await visibleMarker(page, p).waitFor({ timeout: 5000 }).then(() => true, () => false);
  if (shown) throw new Error('the app still shows the signed-in marker after logout');
}
