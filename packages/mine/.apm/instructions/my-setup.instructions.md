---
description: The user's machines, accounts, servers and limits.
---

# My setup

<!-- TEMPLATE. The installing agent fills this in from ANSWERS.md: replace every <…>, delete
lines that don't apply, delete this comment. Keep it under a page: it loads in every
session. Write what the user said, not what seems sensible. -->

- Talk to me in <language>. <Short answers / explain as you go>.
- Code lives in <folder>. My tasks live in <GitHub issues / … / nowhere fixed>.
- **Accounts:** <which agent on which account; work and private kept apart how>.
- **Completion-check reviewer:** <a different agent or model from the one that wrote the
  change, e.g. Codex with `codex exec review --base <base branch>`. With one agent only: the
  `reviewer` helper agent in a fresh session, on a different model>.
- **Git:** <branches or straight to main>. Commit on your own: <yes/no>. Push on your own:
  <yes/no>. Commits are <signed/not signed>.

## Servers

- **Agent hosts** (you may write and run code there): <nicknames, or none yet>.
- **All other servers are managed servers.** <Never log in to them. / Log in only to look,
  and only when I ask for it in this task. / Changes need my yes each time.>
- Before you run anything on a server, name the server and show the command. One server at a
  time, never a loop over several, unless I ask for exactly that.
- Never restart services, reboot, update packages, change firewall, SSH or user settings, or
  delete data without my yes for that one command. Say first how to undo it.
- Changes to servers go through <Ansible repo / compose files / …> where it covers them, not by
  hand on the machine.

## Never touch

- <anything from question 26>
