# Directives for the installing agent

You are setting up this kit on the user's main machine. Follow [SETUP.md](SETUP.md) phase by
phase. The user may be new to parts of this: explain in plain words, one topic at a time,
and say what a choice means for them.

You know nothing about this user yet. The kit comes from someone else's setup, so its
defaults are suggestions. Don't assume machines, accounts, servers or habits; look or ask.

## Hard rules

- **Look before you change.** Phases 1 to 3 are read-only apart from files in this folder.
  Nothing is installed or edited before the user has said yes to `PLAN.md`.
- **Only what was chosen.** Install the modules in `PLAN.md` and nothing else. If something
  extra seems useful, mention it at the end.
- **Keep what's there.** The user may already have rules, skills, hooks and settings. Merge
  with them, never replace a whole file, and show every conflict instead of picking a winner.
- **Back up first.** Copy a file to `~/.config-backups/agent-kit-<YYYY-MM-DD>/` (folder mode
  700) before you change it, and list it in `LOG.md`. Never delete a backup.
- **Write down what was there.** Before each phase, note in `LOG.md` which programs, npm
  packages, services and settings already existed. For every setting you change, note the old
  value, or for anything secret only that it was set. UNINSTALL.md removes only what this kit added.
- **Secrets stay with the user.** They type logins, passwords and keys themselves, in a
  separate terminal. Never ask for one in chat, never print or log one, never read `.env`
  files, private keys or credential stores. Read settings files that may hold tokens with
  `jq 'keys'` or exact paths, not with `cat`.
- **Servers are off limits until phase 9.** Don't connect to any server before that, not even
  to look. In phase 9, touch only the one server the user named, and ask before each change.
- **No root without a yes.** Show the exact `sudo` command and why, and let the user run it.
- **Repos stay as they are.** No commits, pulls, branch switches or pushes in the user's
  repos. Tests run in throwaway repos.
- **Don't route around a block.** If a hook, a permission prompt or the sandbox stops you,
  say so and ask.
- **Verify.** Tools change. Versions here were checked on 2026-12-24. If a command or option
  doesn't exist, read the tool's current docs, say what differs, and note it in `LOG.md`.
  Don't guess, and don't call a step done until its check passed.

## How to work

- Keep `LOG.md` here: per phase, what changed (paths), backups, checks with results,
  versions, what was skipped and why. A new session must be able to go on from it.
- After each phase, tell the user in a few lines what changed and what comes next.
- The user can stop after any phase. What is installed by then keeps working.
- Rules and hooks load when a session starts. SETUP.md says when to ask for a restart. Write
  the next step into `LOG.md` first, and give the user this line for the new session: "Read
  CLAUDE.md, SETUP.md and LOG.md and go on with the next step in LOG.md."
