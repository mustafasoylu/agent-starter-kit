#!/usr/bin/env node
// ui-audit: viewports, accessibility, layout and runtime checks for a web page, and with
// login-run for one behind a login that the user does themselves. Rubric: skills/ui-audit/SKILL.md.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { axeFindings, inPage } from './lib/checks.mjs';
import { AuthLost, BROWSER_ARGS, addSecrets, confirm, isSignedIn, loginPlan, originProxy, refuseAgentStart, signIn, signOut, visibleMarker } from './lib/login.mjs';
import { UsageError, scrub, scrubText, webOrigin } from './lib/report.mjs';
import { MAX_ROUNDS, ignoreFolder, previousRound, refuseLinks, writeReport } from './lib/rounds.mjs';

const HELP = `usage:
  ui-audit setup                      install Playwright, axe and Chromium for this user
  ui-audit run --url URL [options]    audit one page
  ui-audit run --config FILE          audit the screens in a ui-audit.json
      --out DIR        default .ui-audit
      --must-not-show TEXT|css:SELECTOR (repeatable)
  ui-audit login-run --config FILE    the user only, in their own terminal: log in yourself,
                                      audit, log out; nothing of the login is saved
exit: 0 pass, 1 findings, 2 usage or setup, 3 not signed in or logout failed,
      4 fix loop used up`;

// No login is ever saved: login-run logs in for one run that the user starts themselves.
const NO_LOGIN = 'saved logins are not kept; the user runs "ui-audit login-run --config FILE" themselves';
const LOGIN_KEYS = ['login', 'logout', 'signedIn', 'origins'];

const VIEWPORTS = [[375, 812], [768, 1024], [1440, 900]];
const SCHEMES = ['light', 'dark'];
const MAX_SHOT_HEIGHT = 3000;
const here = path.dirname(fileURLToPath(import.meta.url));
const depsDir = () => path.join(os.homedir(), '.local', 'share', 'ui-audit');

function loadDeps() {
  const dir = depsDir();
  process.env.PLAYWRIGHT_BROWSERS_PATH = path.join(dir, 'browsers');
  const require = createRequire(path.join(dir, 'package.json'));
  try {
    return { chromium: require('playwright').chromium, axeSource: fs.readFileSync(require.resolve('axe-core/axe.min.js'), 'utf8') };
  } catch {
    throw new UsageError('Playwright is not installed; run: ui-audit setup');
  }
}

function setup() {
  const dir = depsDir();
  fs.mkdirSync(dir, { recursive: true });
  for (const f of ['package.json', 'package-lock.json']) fs.copyFileSync(path.join(here, f), path.join(dir, f));
  const env = { ...process.env, PLAYWRIGHT_BROWSERS_PATH: path.join(dir, 'browsers') };
  const opts = { cwd: dir, stdio: 'inherit', env };
  execFileSync('npm', ['ci', '--ignore-scripts', '--no-audit', '--no-fund'], opts);
  execFileSync(process.execPath, [path.join(dir, 'node_modules', 'playwright', 'cli.js'), 'install', 'chromium'], opts);
  console.log(`ui-audit is ready in ${dir}`);
}

function readConfig(file) {
  try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { throw new UsageError('cannot read the config as JSON'); }
}

function plan(opts, login) {
  const config = opts.config ? readConfig(opts.config) : {};
  // A config written for a login must not quietly audit the logged-out page.
  if (config.profile !== undefined || config.screens?.some?.((x) => x.loggedIn !== undefined)) throw new UsageError(NO_LOGIN);
  if (!login && LOGIN_KEYS.some((k) => config[k] !== undefined)) throw new UsageError('this config is for login-run, which the user starts themselves');
  if (login && !opts.config) throw new UsageError('login-run needs --config');
  const base = opts.url ?? config.baseUrl;
  const screens = opts.url ? [{ name: 'page', path: opts.url }] : config.screens;
  if (!base || !Array.isArray(screens) || !screens.length) throw new UsageError('give --url, or a config with baseUrl and screens');
  const listed = [...(config.mustNotShow ?? []), ...(opts['must-not-show'] ?? []).map((v) => (v.startsWith('css:') ? { selector: v.slice(4) } : { text: v }))];
  const schemes = config.schemes ?? SCHEMES;
  if (!Array.isArray(schemes) || !schemes.length || schemes.some((x) => !SCHEMES.includes(x)))
    throw new UsageError('schemes must be a non-empty list of "light" and "dark"');
  const p = {
    schemes,
    tokens: config.tokens,
    timeout: config.timeoutMs ?? 15000,
    screens: screens.map((s) => {
      if (!/^[a-z0-9][a-z0-9_-]{0,63}$/i.test(s.name ?? '')) throw new UsageError('every screen needs a name of letters, digits, "-" or "_"');
      const url = new URL(s.path ?? '', base).href;
      webOrigin(url);
      return { ...s, url, mustNotShow: [...listed, ...(s.mustNotShow ?? [])] };
    }),
  };
  if (login) p.login = loginPlan(config, base, p.screens);
  return p;
}

async function auditOne(context, axeSource, p, screen, [width, height], scheme, secrets, tab) {
  // login-run keeps its one tab (see signIn); otherwise every view gets a fresh one.
  const page = tab ?? await context.newPage();
  const runtime = [];
  const problem = (check, selector, detail) => runtime.push({ rule: 8, check, severity: 'error', selector, detail, expected: 'no console errors or failed requests' });
  // Behind a login, what a page prints is not reported: it is where an app shows a token.
  const said = (text) => (p.login ? '(text withheld in login-run)' : text);
  const listeners = {
    console: (m) => { if (m.type() === 'error') problem('console-error', m.location().url || '-', said(m.text())); },
    pageerror: (e) => problem('page-error', '-', said(e.message)),
    requestfailed: (r) => { if (r.failure()?.errorText !== 'net::ERR_ABORTED') problem('request-failed', r.url(), r.failure()?.errorText ?? 'failed'); },
    response: (r) => { if (r.status() >= 400) problem('http-error', r.url(), `status ${r.status()}`); },
  };
  for (const [event, fn] of Object.entries(listeners)) page.on(event, fn);
  // A signed-out view is never measured or shot: checked after load, after waitFor and
  // right before the screenshot.
  const stillIn = async () => {
    if (!p.login) return;
    for (const frame of page.frames())
      addSecrets(secrets, await frame.evaluate(() => [...Object.values(localStorage), ...Object.values(sessionStorage)]).catch(() => []));
    if (!(await isSignedIn(page, p))) throw new AuthLost(`not signed in on ${screen.name} (no ${p.login.signedIn}); nothing of this view was shot`);
  };
  // After a stop (login-run, Ctrl-C) every step gives up at once and no new navigation
  // starts: the tab is left to the logout, with nothing of the audit still driving it.
  const step = (op) => (p.halt ? Promise.race([op, p.halt.signal]) : op);
  try {
    await step(page.setViewportSize({ width, height }));
    await step(page.emulateMedia({ colorScheme: scheme, reducedMotion: 'reduce' }));
    if (p.halt?.stopped) throw new UsageError('stopped');
    await step(page.goto(screen.url, { waitUntil: 'load', timeout: p.timeout }));
    await step(page.waitForLoadState('networkidle', { timeout: 5000 }).catch(() => {}));
    if (p.login) await step(visibleMarker(page, p).waitFor({ timeout: p.timeout }).catch(() => {}));
    await step(stillIn());
    if (screen.waitFor) {
      try { await step(page.locator(screen.waitFor).first().waitFor({ timeout: p.timeout })); } catch (e) { await step(stillIn()); throw e; }
      await step(stillIn());
    }
    const dom = await step(page.evaluate(inPage, {
      mobile: width < 500, wide: width >= 1200, mustNotShow: screen.mustNotShow, primaryAction: screen.primaryAction ?? null, tokens: p.tokens ?? null,
    }));
    const axe = await step(axeFindings(page, axeSource));
    const size = await step(page.evaluate(() => document.documentElement.scrollHeight));
    await step(stillIn());
    const shot = await step(page.screenshot({ fullPage: true, animations: 'disabled', clip: { x: 0, y: 0, width, height: Math.min(MAX_SHOT_HEIGHT, Math.max(height, size)) } }));
    return { findings: [...dom.findings, ...axe, ...runtime], metrics: dom.metrics, shot };
  } finally {
    if (tab) for (const [event, fn] of Object.entries(listeners)) page.off(event, fn);
    else await page.close();
  }
}

async function run(opts, login = false) {
  if (login) refuseAgentStart({ env: process.env, stdin: process.stdin, stdout: process.stdout, tool: fileURLToPath(import.meta.url), deps: depsDir() });
  const p = plan(opts, login);
  const rl = login ? readline.createInterface({ input: process.stdin, terminal: false }) : null;
  const lines = rl?.[Symbol.asyncIterator]();
  let browser, context, proxy, tab;
  const secrets = new Set();
  // Ctrl-C (or a closed terminal) stops the audit at once, even in the middle of a wait;
  // the run then logs out as usual. Playwright must not close the browser first
  // (handleSIGINT is off below).
  const halt = { stopped: false };
  halt.signal = new Promise((resolve, reject) => { halt.fire = () => { halt.stopped = true; reject(new UsageError('stopped')); }; });
  halt.signal.catch(() => {});
  if (login) p.halt = halt;
  const stop = () => { rl?.close(); halt.fire(); };
  if (login) for (const sig of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(sig, stop);
  if (login) await confirm(p, lines, process.cwd());
  const out = path.resolve(opts.out ?? '.ui-audit');
  refuseLinks(out);
  const last = previousRound(out);
  const round = last.status === 'fail' ? last.round + 1 : 1;
  if (round > MAX_ROUNDS) {
    console.log(`fix loop used up (${MAX_ROUNDS - 1} rounds): hand the user the findings in ${out}/audit.json and the screenshot paths in round-${last.round}/`);
    return 4;
  }
  const roundDir = path.join(out, `round-${round}`);
  refuseLinks(roundDir);
  let code, failure;
  try {
    const { chromium, axeSource } = loadDeps();
    fs.mkdirSync(roundDir, { recursive: true });
    ignoreFolder(out);
    // Chromium keeps its own sandbox: ui-audit runs outside the agent's, and Playwright turns it off by default.
    const launch = { chromiumSandbox: true };
    if (login) {
      proxy = await originProxy(p.login.origins);
      // Headed so the user can log in; headless only for the test fixture, which logs in by itself.
      Object.assign(launch, {
        headless: process.env.UI_AUDIT_HEADLESS === '1', args: BROWSER_ARGS, proxy: { server: proxy.server, bypass: '<-loopback>' },
        handleSIGINT: false, handleSIGTERM: false, handleSIGHUP: false,
      });
    }
    browser = await chromium.launch(launch);
    context = await browser.newContext(login ? { serviceWorkers: 'block' } : {});
    if (login) {
      // From here on the run always tries to log out, whatever stops it.
      tab = await context.newPage();
      await Promise.race([signIn(tab, p, lines, secrets), halt.signal]);
    }
    const found = new Map();
    const screens = [];
    for (const screen of p.screens) {
      const shots = [];
      const metrics = {};
      for (const viewport of VIEWPORTS) {
        let light;
        for (const scheme of p.schemes) {
          if (halt.stopped) throw new UsageError('stopped');
          const at = `${viewport[0]}/${scheme}`;
          const r = await auditOne(context, axeSource, p, screen, viewport, scheme, secrets, tab);
          metrics[at] = r.metrics;
          // An app without a dark mode gives the auditor the same picture twice.
          if (light?.equals(r.shot)) shots.push({ at, sameAs: `${viewport[0]}/${p.schemes[0]}` });
          else {
            const file = path.join(roundDir, `${screen.name}-${viewport[0]}-${scheme}.png`);
            fs.rmSync(file, { force: true });
            fs.writeFileSync(file, r.shot, { flag: 'wx' });
            shots.push({ at, file });
          }
          light ??= r.shot;
          for (const f of r.findings) {
            const key = [screen.name, f.rule, f.check, f.selector, f.expected].join('|');
            if (!found.has(key)) found.set(key, { screen: screen.name, ...f, where: [] });
            if (!found.get(key).where.includes(at)) found.get(key).where.push(at);
          }
        }
      }
      screens.push({ name: screen.name, url: screen.url, job: screen.job ?? null, mustNotShow: screen.mustNotShow, shots, metrics });
    }
    const findings = [...found.values()].sort((a, b) => (a.severity === b.severity ? a.rule - b.rule : a.severity === 'error' ? -1 : 1));
    const errors = findings.filter((f) => f.severity === 'error').length;
    if (login) addSecrets(secrets, (await context.cookies()).map((c) => c.value));
    const report = scrub({ version: 1, status: errors ? 'fail' : 'pass', round, errors, warnings: findings.length - errors, findings, screens: screens.map(({ shots, ...s }) => s) }, secrets);
    // File paths are the tool's own and must stay usable.
    report.screens.forEach((s, i) => { s.shots = screens[i].shots; });
    for (const f of report.findings) f.detail = f.detail.slice(0, 300); // after scrubbing, so no half secret survives
    writeReport(out, report);
    console.log(`ui-audit ${report.status}: ${errors} error(s), ${report.warnings} warning(s), round ${round}/${MAX_ROUNDS}`);
    for (const f of report.findings.slice(0, 30)) console.log(`  ${f.severity === 'error' ? 'E' : 'w'} ${f.screen} rule ${f.rule} ${f.check} ${f.selector}: ${f.detail} [${f.where.join(' ')}]`);
    if (report.findings.length > 30) console.log(`  ... ${report.findings.length - 30} more in audit.json`);
    console.log(`report: ${path.join(out, 'audit.json')}\nscreenshots (for the ui-auditor only): ${roundDir}`);
    code = errors ? 1 : 0;
  } catch (e) {
    // After Ctrl-C, whatever the closing browser broke is just the stop.
    if (halt.stopped) failure = new UsageError('stopped');
    else failure = e instanceof UsageError || e instanceof AuthLost ? e : new Error(safeText(e.message, secrets));
  } finally {
    // Logging out ends the session on the server, so nothing left behind still works.
    if (tab) {
      try { await signOut(tab, p); console.log('logged out'); } catch (e) {
        console.error(`ui-audit: logout failed (${safeText(e.message, secrets)}); log out in the app by hand now`);
        code = 3;
        if (failure) failure.exitCode = 3;
      }
    }
    await browser?.close().catch(() => {});
    proxy?.close();
    for (const sig of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.off(sig, stop);
  }
  if (failure) throw failure;
  return code;
}

// For messages about a failure: scrubbed, short, and never a failure itself.
function safeText(text, secrets) {
  try { return scrubText(text, secrets).split('\n').slice(0, 4).join('\n'); } catch { return '(message withheld)'; }
}

const OPTIONS = {
  url: { type: 'string' }, config: { type: 'string' }, out: { type: 'string' },
  'must-not-show': { type: 'string', multiple: true }, help: { type: 'boolean', short: 'h' },
};

async function main(argv) {
  // Looked for loosely first, so any older command line gets the reason and not "unknown option".
  const loose = parseArgs({ args: argv, options: OPTIONS, strict: false, allowPositionals: true });
  if (['login', 'logout', 'sessions'].includes(loose.positionals[0]) || 'profile' in loose.values) throw new UsageError(NO_LOGIN);
  const { values, positionals } = parseArgs({ args: argv, allowPositionals: true, options: OPTIONS });
  const [command] = positionals;
  if (values.help || !command) { console.log(HELP); return command || values.help ? 0 : 2; }
  if (command === 'setup') { setup(); return 0; }
  if (command === 'run') return run(values);
  if (command === 'login-run') {
    // The answers come from the terminal; let go of it so the process can end.
    try { return await run(values, true); } finally { process.stdin.destroy(); }
  }
  throw new UsageError(`unknown command\n${HELP}`);
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).then(
    (code) => { process.exitCode = code; },
    (e) => { console.error(`ui-audit: ${e.message}`); process.exitCode = e.exitCode ?? 2; },
  );
}
