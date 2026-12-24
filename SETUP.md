# Setup

Follow [CLAUDE.md](CLAUDE.md) throughout. Do the phases in order and skip those whose module
wasn't chosen. Each ends with "done when" checks; record them in `LOG.md`.

| Folder | What |
|---|---|
| `packages/` | The modules, one [APM](https://microsoft.github.io/apm/) package each. APM copies rules, skills, helper agents and hooks to where each coding agent looks for them |
| `templates/` | Files to fill in: package list, Claude settings, Paseo profiles, services |
| `tests/` | Tests for the hook scripts |

## Phase 1: look around (read-only)

Find out, and write a short list to `LOG.md`:

- System and version (on Windows read [WINDOWS.md](WINDOWS.md) now: is this WSL 2 or Windows
  itself, and which does the user want?), shell, free disk space, whether this is a server or someone's desk.
- If this folder has an `ANSWERS.md` from another of the user's computers, start from it: check
  each answer against this machine and ask only what differs.
- Tools: `git`, `jq`, `python3`, `perl`, `rsync`, `curl`, `node`, `npm`, `gh`, `gitleaks`,
  `osv-scanner`, `semgrep`, and on Linux `bwrap` and `socat`. Versions only.
- Agents: `claude`, `codex`, `opencode`, `paseo`, `apm`, and whether each is logged in, from
  its own status command. No tokens, no account addresses in the log.
- What is already set up in `~/.claude` (rules, skills, agents, hooks, `CLAUDE.md`),
  `~/.codex`, `~/.config/opencode`, `~/.apm/apm.yml`, `~/.paseo`. Names only.
- Global git config: signing, `core.hooksPath`, `hook.*` entries.
- Where code seems to live, and roughly how many repos.
- Server names only if the user agrees that you read the `Host` lines of `~/.ssh/config`.

Done when: the user has seen the list and corrected it.

## Phase 2: questions

Ask what [QUESTIONS.md](QUESTIONS.md) says, in rounds. Write `ANSWERS.md`.

Done when: the user agrees that `ANSWERS.md` is right.

## Phase 3: plan, and one yes

Write `PLAN.md`, one page:

- the modules, and in a line each why they fit the answers;
- every program to install, with its source and version;
- every file outside this folder that is created or changed;
- conflicts with what's already there, and what you suggest;
- the text of the user's own rules, filled in from
  `packages/mine/.apm/instructions/my-setup.instructions.md`;
- what is left out, and what needs the user's own hands.

If the honest answer is "you need less than you asked for", say so. If the user only wanted a
look, stop here.

Done when: the user has said yes to `PLAN.md`.

## Phase 4: tools

If a tool is already there, use it as it is: don't upgrade, downgrade or reinstall it without a
separate yes, and note in `LOG.md` that it was there. Install only what the chosen modules need. On macOS use Homebrew if it's there, on Linux the
system's packages or `~/.local/bin`.

| Tool | Needed for | Notes |
|---|---|---|
| `git`, `jq`, `python3`, `perl`, `curl` | the hooks | `git-guard` needs git 2.54 or newer; older ones ignore it silently |
| `apm` 0.40.1 | all packages | `curl -sSL https://aka.ms/apm-unix \| sh -s -- @v0.40.1`, or see the [install page](https://microsoft.github.io/apm/getting-started/installation/) |
| Node 22 or newer | `paseo` on servers, `memory`, `ui` | nvm is fine |
| `gitleaks`, `rsync` | `guards`: secret scan | without gitleaks the scan is skipped with a note |
| `osv-scanner`, `semgrep` | `guards`: vulnerable packages, code scan | optional, skipped if missing |
| `bwrap`, `socat` | Claude's sandbox on Linux | on Ubuntu it may also need an AppArmor profile, see the [troubleshooting page](https://code.claude.com/docs/en/sandbox-troubleshooting.md) |

Done when: each tool answers with its version in a new shell.

## Phase 5: packages

1. `guards` only: run the tests first, from this folder: `bash tests/git-hooks.sh`,
   `bash tests/quality-gate.sh`; for a yes to question 13 also `bash tests/git-guard.sh`, which
   needs git 2.54. With `memory` also
   `bash tests/memory-health.sh`, with `paseo` also `bash tests/paseo-worktree.sh`. They use
   throwaway folders but may need to run outside the sandbox. A failure on this system means
   that hook isn't ready here: find the cause or leave it out, and tell the user.
2. If the user commits straight to `main` (question 10): in this kit, take `main|master|` out
   of `PROTECTED` in `packages/guards/.apm/hooks/scripts/git-push-guard.py` and `git-guard`,
   and change the protected-branch line in `packages/base/.apm/instructions/git.instructions.md`.
   Do this after the tests, since they expect the original.
3. Apply the edits from question 24 to the base rules, and put the approved text into
   `packages/mine/`. No `<…>` may be left in it.
4. Copy `packages/` to `~/.local/share/agent-kit/packages/`. That is the user's own copy from
   now on: to change a rule later, edit it there and run step 8 again.
5. Back up `~/.apm/apm.yml`, `~/.claude/settings.json` and, where they exist, `~/.codex` hooks
   and config. Create or merge `~/.apm/apm.yml` from `templates/apm.yml` with only the chosen
   packages and agents. With `base` but without `mine`, name the completion-check reviewer in
   the user's copy of the base rules instead.
6. `guards` only, **before** installing: the quality gate runs repos' own lint and test
   scripts, outside the sandbox, and only below folders the user trusts. Write those to
   `~/.config/agent-kit/trusted-folders`, on one line, full paths with `:` between them: the
   code folder from question 9. Ask before you add `<home>/.paseo/worktrees`, where Paseo keeps
   its worktrees. Never the home folder itself. All agents read this file; without it no repo is checked.
7. Look for name clashes yourself, because `apm install -g --dry-run` doesn't show them: does
   the user already have a rule, skill, helper agent or hook folder with the same name as one in
   the chosen packages (`git.md`, for example)? APM keeps the user's file and skips the kit's.
   Agree on a new name for the kit's file, and never use `--force`.
8. `cd ~ && apm install -g`, and read the output for "skipped". Then `apm compile -g`, which
   writes the rules for Codex and OpenCode into one `AGENTS.md` each. If the user already has
   `~/.codex/AGENTS.md` or `~/.config/opencode/AGENTS.md`, APM leaves it alone and that agent
   gets **no rules** from the kit: show the user, and suggest moving their text into
   `packages/mine/` so that APM can write the file.
9. Codex only: Codex runs new hooks only after the user has trusted them. Let them open
   `codex` and check `/hooks`.
10. Restart the session (see CLAUDE.md) so rules and hooks load.

Done when, in the new session: the chosen rules are there next to the user's old ones, in
`~/.claude/rules` for Claude and in `AGENTS.md` for Codex and OpenCode; with `mine`, the agent answers "What do my rules say about servers?" from `my-setup`; with
`guards` and Claude Code, `git switch -c feature/probe` is blocked in a throwaway clone of a
local bare repo that has never been fetched. Try it once with the Bash tool and, only for this
probe, without the fetch that the git rules ask for. This hook is only tested with Claude Code.

## Phase 5b: `git-guard`

Only if question 13 was a clear yes. It needs `guards` and works with any agent or none. It
applies to every git command on this machine, the user's own included. Check `git --version` is 2.54 or newer and that no `hook.*`
or `core.hooksPath` setting of theirs gets in the way. The push guard stops agents from
changing hook settings, so the user runs this in their own terminal:

```bash
g="$HOME/.local/share/agent-kit/packages/guards/.apm/hooks/scripts/git-guard"
for ev in pre-commit pre-merge-commit prepare-commit-msg commit-msg applypatch-msg pre-applypatch pre-rebase pre-push; do
  git config --global "hook.agent-kit-guard-$ev.command" "'$g' $ev"
  git config --global "hook.agent-kit-guard-$ev.event" "$ev"
done
```

Check that the file `$g` exists first, then try a commit on `main` in a throwaway repo: it must
be blocked, unless `main` was taken out in phase 5. For a deliberate exception the user can
prefix one command with `GIT_GUARD_ALLOW_PROTECTED=main`.

## Phase 6: Claude Code settings

1. Merge `templates/claude-settings.json` into `~/.claude/settings.json` with `jq`: add to
   lists, don't replace them. Skip this phase if they don't use Claude Code.
2. `sandbox.network.allowedDomains`: the git hosts and package registries the user works with.
   `failIfUnavailable: true` means Claude won't start when the sandbox can't. Leave the whole
   `sandbox` part out if it doesn't work on this system, and say what that means.
3. Permission mode from question 8 as `permissions.defaultMode`: careful `default`, balanced
   `acceptEdits`, free `auto`.
4. The deny list stops Claude's own file tools and the sandbox from reading keys. Programs run
   outside the sandbox can still read them. Tell the user.

Done when, in a new session: `/status` shows the right account, and a sandboxed
`touch ~/sandbox-probe` fails.

## Phase 7: Paseo on the main machine

1. If Paseo is already installed, keep it and go on with 2; ask before changing any of its
   settings. Otherwise install the desktop app from [paseo.sh/download](https://paseo.sh/download) (checked with
   0.22). On a main machine without a screen use `npm install -g @getpaseo/cli`. The app starts
   its own daemon; don't run a second one.
2. Keep `daemon.listen` on `127.0.0.1:6767`. Never use `0.0.0.0`.
3. New installs only: the user sets a password in their own terminal, `paseo daemon
   set-password`. On a Paseo they already had, leave the password alone; changing it locks out
   devices that use the old one.
4. Phone access only if question 20 was yes. Either the relay (`paseo daemon pair --relay`,
   end-to-end encrypted, works anywhere), or Tailscale if they already use it. The user runs
   the pairing command in their own terminal: the QR code and link work like a password.
5. Profiles: fill in `templates/paseo-profiles.json` and save it in a new file from `mktemp`,
   which only the user can read. Delete that file after the import.
   - Keep only agents the user has. With one agent, keep two or three profiles; the
     orchestrator pays off with several.
   - `SUBSCRIPTIONS` and `SCARCE_AND_SPARE` from questions 5 and 6, in the user's words.
   - `CLAUDE_MODE` from question 8 as in phase 6. For Codex, OpenCode and all model names, use
     what `paseo provider ls` and `paseo provider models <provider> --thinking` show; the names
     in the template may be out of date.
   - `paseo daemon config set` replaces the whole list. If `paseo daemon config get
     daemon.agentProfiles` shows any, back them up and merge.
   - `paseo daemon config set daemon.agentProfiles "$(cat <that file>)"`
6. Projects: one per repo, or one on a parent folder that holds related repos.
7. Plugins, only those the user picked. They run with the user's full rights. For each: open
   its page, read the code with the user's question in mind ("what does it run, what does it
   send?"), then install that exact version. They need
   `paseo daemon config set pluginsEnabled true`. The fresh-worktrees line wasn't tried in this
   exact form: check the installed version with `paseo plugin ls`.

   | Plugin | What it does | Install |
   |---|---|---|
   | fresh-worktrees | updates the base branch before a new worktree | `paseo plugin install npm:@omercnet/paseo-fresh-worktrees@5.0.0` |
   | git-status | shows each repo's git state | `paseo plugin install git:zzeitt/paseo-git-status --ref 939f57316989ce056f68ae6d4d9bd8c9c5be9f26` |
   | better-inline-diff | readable diffs, also on the phone | `paseo plugin install git:tlikai/better-inline-diff --ref 9f03c14b7d217ef41a551879d21b4dd84ae5b222` |
   | tree-sidebar | projects as a tree in the sidebar | `paseo plugin install git:NightWatcher314/paseo-tree-sidebar --ref 4b7fda0dea97004a30c01b0f3b68181323e7c5f1` |
   | host-monitor | load of the machine a daemon runs on | `paseo plugin install git:a31521424/paseo-kit:plugins/host-monitor --ref 14e6ac03d78c7430c054894557062426acd3f2e9` |
   | continuity | goes on with another agent when one runs out of quota; useful with two or more subscriptions. This is a fork that installs on current Paseo | `paseo plugin install git:mustafasoylu/paseo-continuity --ref 76aee2d1fc81a30ca6a562b725a72bf2ee0e4267` |

Done when: `paseo daemon status` is healthy and shows only the loopback address (plus Tailscale
if chosen); `paseo provider ls` shows the user's agents; the profiles appear in the app and a
short read-only session works; with phone access, that session is visible on the phone.

## Phase 8: memory

1. If question 23 named any project, do this first, also when agentmemory was already here:
   - Name those projects in `~/.local/share/agent-kit/packages/memory/.apm/instructions/memory.instructions.md`
     as "never save anything about".
   - Look for agentmemory hooks in each agent's hook settings. They record every project. If
     there are any, tell the user and let them decide whether to take them out.
2. If agentmemory is already installed, change nothing about it: only add the rule and skills
   (step 6), after a look at whether its version has them. Otherwise `npm install -g @agentmemory/agentmemory@0.9.35` (the version this kit was used with), then
   `agentmemory init`. It needs no API key and listens on this machine only.
3. Start it once by hand in the user's terminal, so any first-run question shows up there.
   See whether the command stays in the foreground. Stop it with `agentmemory stop`.
4. As a service. Fill in the paths of `node` and `agentmemory` separately (`command -v` each),
   and don't replace a service file that already exists.
   - macOS: `templates/launchd/dev.agentmemory.plist` to `~/Library/LaunchAgents/`, then
     `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/dev.agentmemory.plist`, and
     `launchctl print gui/$(id -u)/dev.agentmemory` to check.
   - Linux: `templates/systemd/agentmemory.service` to `~/.config/systemd/user/`, then
     `systemctl --user daemon-reload && systemctl --user enable --now agentmemory`, and
     `systemctl --user status agentmemory` to check.

   Neither file has been tested in exactly this form, and Linux not at all: check that the
   server is still up after a new login.
5. Connect the agents. Back up their settings first. `agentmemory connect claude-code
   --with-hooks` (and `connect codex --with-hooks`) records **every** session on this machine;
   it can skip single tools, not single projects. If question 23 named any project, leave out
   `--with-hooks`: agents can then still look things up and save on request, but nothing is
   recorded by itself. Check afterwards that no agentmemory
   hook was added.
6. Uncomment the memory lines in `~/.apm/apm.yml`, then `apm install -g && apm compile -g`.
   Check that the kit's hooks are still in the settings, and agentmemory's too if step 5 added them.

Done when: `curl -fsS http://localhost:3111/agentmemory/livez` answers; a test memory saved in
one session is found in a new one after a restart of the server; the ports are on loopback only.

## Phase 8b: `ui`

Only with that module, and with its own yes: it downloads Playwright and Chromium to
`~/.local/share/ui-audit`. If that folder was there before the kit, skip the setup and only try
whether it works: `setup` would overwrite it. Otherwise note in `LOG.md` that the kit creates it;
if the download breaks off, just run `setup` again.

1. The user or you, outside the sandbox: `~/.claude/skills/ui-audit/scripts/ui-audit setup`
   (Codex: `~/.agents/skills/…`).
2. On Linux, Chromium may need system libraries. `cd ~/.local/share/ui-audit &&
   node node_modules/playwright/cli.js install-deps chromium --dry-run` lists them; the user installs them with `sudo`.

Done when: `<that path>/ui-audit run --url` on a local test page writes `audit.json`. This also shows that
the browser starts, which `setup` alone doesn't.

## Phase 9: servers (its own session, one server at a time)

Leave this for later unless the user wants it now. **Managed servers need no setup**: they are
covered by the `Servers` part of the user's rules. Read that part to the user once more.

For one **agent host**, a test or build machine first, never production. This needs the `paseo`
module; without it, leave out Paseo in step 3, stop after step 4, and the user works there over
SSH.

1. The user names the server and confirms that `ssh <server>` works with a key. Ask whether
   agents should run there as their own user without `sudo` and without keys to other servers.
   Recommend that: whatever the agent's user can reach, the agent can reach.
2. Look (read-only): system, Node, free disk and memory, what else runs there. Show the list of
   what would be installed and wait for a yes.
3. On the server, as that user: Node 22 or newer, the agent CLIs and, with the
   `paseo` module, `npm install -g @getpaseo/cli`. Keep what is already there. The user logs in to the agents there themselves.
4. Agree on which packages this server gets; usually `base`, `mine` and `guards`. Write its own
   `my-setup` here first: it names this server and what may be done on it, and leaves out other
   machines, accounts and clients. Show it, copy only those packages plus `templates/` and `tests/` over, and install them as
   in phases 5 and 6.
5. Service: `templates/systemd/paseo.service` to `~/.config/systemd/user/`, unless a Paseo
   service or daemon is already there (then use that one). Then
   `systemctl --user daemon-reload && systemctl --user enable --now paseo`. To keep it running
   without a login, the user runs `sudo loginctl enable-linger <that user>`. Note in
   `LOG.md` if it was already on (`loginctl show-user <that user> -p Linger`).
6. For a new daemon the user sets a password there: `paseo daemon set-password`. No firewall change, no
   relay, no public address.
7. In the Paseo app on the main machine: **Settings → Add host → Remote SSH**,
   `ssh://<user>@<server>`, with the daemon password. The daemon stays on loopback; Paseo goes
   through SSH ([docs](https://paseo.sh/docs/server/remote-access)).
8. Optional, and a separate yes: `paseo host add ssh://<user>@<server> --label "<nickname>"`
   lets **agents** on the main machine start agents on that server by themselves. Without it
   only the user can, from the app.

Done when, without Paseo: over SSH, the agent on the server names its hostname and its server
rules. With Paseo: `ss -ltnp` on the server shows 6767 on `127.0.0.1` only; a read-only session started
from the main machine runs on the server and names its hostname; it survives closing the app.

Then use it for a week before adding the next one.

## Phase 10: finish

1. A small real task in a repo the user picks, start to finish, so they see the rules at work.
2. Go through `LOG.md` together: what is installed, what was skipped, what's left for them.
3. Show where to change things: rules in `~/.local/share/agent-kit/packages/`, then
   `cd ~ && apm install -g && apm compile -g`.
4. Show [UNINSTALL.md](UNINSTALL.md), and suggest a date in two weeks to throw out what they
   didn't use.
