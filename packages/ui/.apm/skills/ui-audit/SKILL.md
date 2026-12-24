---
name: ui-audit
description: Rubric for UI changes - viewports, accessibility, overflow, states, hierarchy, must-not-show. Read before changing, reviewing or accepting any UI (web pages, components, app screens).
---

# UI audit

A UI change is done when the screen serves its primary user job and passes this rubric
at every required viewport. Screenshots are evidence for the auditor only: verdicts
travel, images don't.

## Run the checks
`scripts/ui-audit` in this skill's folder (for example
`~/.claude/skills/ui-audit/scripts/ui-audit`) is the same command in every client and
a terminal; call it by that path; a link to it from elsewhere doesn't work.
The examples below shorten that path to `ui-audit`. It measures 375, 768 and 1440 px in light and dark: axe, overflow and clipped
text, touch targets, the primary action, must-not-show items, design tokens, console
errors and failed requests, and density. It writes `.ui-audit/audit.json` and
screenshots, and prints a short summary.

```sh
ui-audit setup                      # once per machine: Playwright, axe, Chromium
ui-audit run --url http://localhost:5173/page --must-not-show "debug"
ui-audit run --config ui-audit.json
```

```json
{"baseUrl": "http://localhost:5173",
 "screens": [{"name": "invite", "path": "/invite", "job": "Invite a teammate",
              "primaryAction": "#send", "waitFor": "form"}],
 "mustNotShow": [{"text": "debug"}, {"selector": ".internal-id"}],
 "tokens": {"colors": ["#111111", "#ffffff"], "fontSizes": ["16px"], "radii": ["8px"]}}
```

Without `tokens`, the page's own CSS custom properties are the palette and misses are
warnings. Exit: 0 pass, 1 findings, 2 usage or setup, 4 fix loop used up.
Chromium cannot start inside an agent's command sandbox: run ui-audit outside it,
through the client's normal approval. Chromium keeps its own sandbox there.

`--out DIR` (default `.ui-audit`) holds `audit.json`, a `.gitignore` that ignores the
folder, and one `round-N/` folder of screenshots per run. Keep it under the current
folder: ui-audit refuses an `--out`, round folder or parent folder below the current
one that is a symbolic link and writes nothing then; for an `--out` outside the current
folder only that folder and its round folder are checked, not its parents.

Then, in Claude Code, start the `ui-auditor` subagent with the path of
`audit.json` and, per screen, the primary user job, must-not-show and states.

## Screens behind a login
Only the user audits these, with `ui-audit login-run`, in their own terminal, one run at a
time. No login is ever saved (`login`, `logout`, `sessions` and `--profile` refuse).
- An agent writes the config and asks the user to run it on a commit they have reviewed:
  `ui-audit login-run --config ui-audit.json` from the app's clean checkout. Add to the
  config `"login": "/path"` (where they log in), `"signedIn": "#who"` (shown only when
  signed in), `"logout": {"path": "/logout", "click": "#sign-out"}` (`click` optional) and,
  when the login provider is elsewhere, `"origins": ["https://idp.example"]`.
- What it does: it shows the commit, origins, screens and must-not-show items and waits
  for them to type `yes`. Then it opens a browser window, they log in, the audit runs in
  that one tab, the tool logs out (which ends the session on the server) and drops the
  browser. Logout counts only when its pages answer below 400 and the first screen then
  loads without `signedIn`; otherwise exit 3 and they log out by hand. Ctrl-C or a closed
  terminal still logs out. It refuses
  in an agent session, without a terminal, from a checkout's copy of the tool, or with
  uncommitted changes. A screen without `signedIn` stops the run with exit 3, before any
  screenshot.
- The browser reaches only the listed origins, through ui-audit's proxy (WebRTC and
  loopback included); service workers are blocked. An `https` origin is reached only
  over TLS, so its secure WebSockets go to the same approved server; plain-text
  connections to it are dropped. In login-run, selectors use only
  tags, `#ids` and `.classes`, must-not-show items are text only, what pages print is
  withheld, and the cookie and storage values the tool sees are removed from its output.
- Residual risk to know about: code the agent changed in the app
  can still read the login while it runs and leak it through the app's own server or
  through what it renders on a screenshot. No redaction can stop that, so the
  conditions are the boundary: the user starts each run themselves, only on a reviewed
  commit, only for approved origins. Production accounts are allowed when an audit
  needs one. The checks against an agent start are guard rails, not a boundary: only
  the user knows the login.
- Agents: never start `login-run`, never log in yourself, never put credentials or
  cookies in a command, a config or your context, and don't audit the login page as a
  stand-in. The screen isn't done until the user's audit, or the user, passes it.
- Reports and screenshots of an app with real data stay on the account the project allows,
  and are never committed (`.ui-audit/` ignores itself).

## Who looks at images
- Only the auditor reads screenshots: the `ui-auditor` subagent inside the task session
  (Claude only). The main agent never reads images; it gets the
  auditor's verdict as text with file:line or selector references.
- Without a Claude auditor (a Codex session, a model without vision), run the automated
  checks, judge the text-checkable rules, and hand the screenshot paths to the user for
  the visual rules; the task isn't done until they or an auditor pass them.

## Inputs (from the task card)
- Primary user job: the one thing this screen must let the user do, fast.
- Must not show: elements, data or states that would be wrong here (debug output,
  placeholder text, other tenants' data, internal IDs, duplicate controls).
- Screens and states to check.

## Rubric
For each screen at 375, 768 and 1440 px wide, in light and dark mode where the app has
both:
1. Job: the primary action is visible without scrolling at 1440 and reachable at 375;
   nothing competes with it visually.
2. Hierarchy: one clear heading and order; related controls grouped; nothing unneeded
   for the job (flag each element that could be removed).
3. Must-not-show: none of the listed items appear.
4. Layout: no horizontal overflow, clipped or overlapping text, or content off-screen;
   long values (names, numbers, translations) wrap or truncate with a full value
   available.
5. States: empty, loading, error and long-data states exist and say what to do next.
6. Accessibility: axe has no serious or critical violations; text contrast at least
   4.5:1 (3:1 for large text); touch targets at least 44×44 px on mobile; every control
   has a label; focus is visible and keyboard order follows the layout.
7. Consistency: colours, spacing, type and radii come from the project's design tokens
   or components, not one-off values.
8. Runtime: no console errors or failed requests on load and on the primary action.
9. Density: no wasted full-width space on desktop, no cramped tap areas on mobile.

## Verdict
Report per screen and viewport: `PASS` or `FAIL` with each finding as rule number,
selector or file:line, what is wrong and the expected result. Fix loop: at most three
audit-fix rounds; if findings remain, stop and hand the remaining findings and the
screenshot paths (not the images) to the user.
`ui-audit` counts the rounds per `--out` folder and refuses a fifth run of a failing
audit (the first plus three); don't delete the folder or change `--out` to get more.

For what `ui-audit` cannot reach (a native app, focus order, states without a URL), use
the repo's own browser or test tooling and say which rules were checked by hand.
