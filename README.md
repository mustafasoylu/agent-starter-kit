# Agent starter kit

A working setup for coding with AI agents, packed so you can look at it, take the parts you
like and skip the rest. An agent does the installing: it looks at your machine, asks you
some questions, shows you a plan, and changes nothing until you say yes.

It comes from a setup in daily use on two machines. That setup was built for one person's
habits, so treat every part as a suggestion.

## What's in it

You choose per module. Nothing depends on taking all of it.

| Module | What you get | Worth it if |
|---|---|---|
| `base` | Working rules for agents (check the repo first, small tasks with a clear "done", say what wasn't checked), two helper agents (`reviewer`, `scout`), and two skills: `completion-check` (a second model reviews finished work) and `papercut` (agents report broken tools) | you use coding agents at all |
| `guards` | Hooks that stop common accidents: force pushes, branching from old code, leaked secrets, "done" while tests fail | agents commit in repos you care about |
| `paseo` | [Paseo](https://paseo.sh): run and steer agents on all your machines from one app, phone included. Ready-made agent profiles, optional plugins, and a skill for worktrees | you run several agents, or work on several machines |
| `memory` | [agentmemory](https://github.com/rohitg00/agentmemory): agents remember corrections and decisions between sessions | you keep explaining the same things |
| `ui` | `ui-audit`: checks web pages at three screen sizes for layout and accessibility problems | you build web interfaces |
| `mine` | Your own rules, written from your answers: your machines, accounts, servers and limits | always |

`base` and `mine` are the small start. Everything else can be added later.

## Have a look first (installs nothing)

- The rules agents would follow: [base rules](packages/base/.apm/instructions/), short
  Markdown files.
- What you'd be asked: [QUESTIONS.md](QUESTIONS.md).
- What the installer would do: [SETUP.md](SETUP.md).
- How to get rid of it again: [UNINSTALL.md](UNINSTALL.md).

## What you need

- Windows, macOS or Linux on the main machine. **On Windows, start with
  [WINDOWS.md](WINDOWS.md)**: the full kit runs in WSL 2, a smaller part in Windows itself. It
  also covers setting up several PCs.
- A subscription or API access for at least one coding agent. Claude Code is the best
  tested here. Codex and OpenCode work too, with fewer of the hooks.
- About an hour for the full set, much less for `base` and `mine` alone.

## Start

On your **main machine**, not on a server (on Windows see [WINDOWS.md](WINDOWS.md) first):

```bash
git clone https://github.com/mustafasoylu/agent-starter-kit.git ~/agent-starter-kit
```

Or [download it](https://github.com/mustafasoylu/agent-starter-kit/archive/refs/heads/main.zip)
and unpack it there. Your answers, plan and log stay in that folder and are ignored by git. You
need one coding agent to start with. If you have none, this installs
Claude Code:

```bash
curl -fsSL https://claude.ai/install.sh | bash
```

Then start your agent in that folder (`claude`, `codex` or `opencode`):

```bash
cd ~/agent-starter-kit && claude
```

Then say:

> Read CLAUDE.md and SETUP.md and start with phase 1.

Want to talk it through first? Say: "Explain what this kit would change on my machine.
Don't install anything."

## Your servers

Start with the main machine only. Servers come last, one at a time, and most need nothing
installed. The kit sorts them into two kinds:

- **Agent hosts:** servers where agents should work on code. They get a coding agent and a
  Paseo daemon that listens only on the server itself. Your main machine reaches it over
  your normal SSH, with no new open ports.
- **Managed servers:** everything else, production above all. Nothing is installed there.
  Your rules tell agents to stay off them unless you ask.

A rule is an instruction, not a lock. An agent that runs as you can use your SSH keys. If a
server really matters, keep its key off the machine where agents run, or use a key that
needs your confirmation.

## Good to know before you say yes

- The hooks run on your machine with your rights, outside the agent's sandbox. The quality
  gate runs the lint and test scripts of repos under your code folder. Only put repos there
  that you trust.
- Paseo plugins also run with your full rights. They are optional, and each gets its own yes.
- The guards catch honest mistakes. They are no protection against a hostile program.
- No passwords, keys or accounts are in this kit. You type your own, in your own terminal.
- agentmemory stores what agents do in your sessions, on your machine.

## What has been tested

[Automatic tests](https://github.com/mustafasoylu/agent-starter-kit/actions) run on every change:

- **macOS, Ubuntu, and Ubuntu in WSL 2 on Windows:** all tests in `tests/`, and installing,
  reinstalling and uninstalling all packages.
- **Windows itself:** installing, reinstalling and uninstalling the smaller set.

These check that the files land in the right place and that the hook scripts work. **Not
tested:** a coding agent using the kit on Linux or Windows, Paseo on Windows and in WSL, the
server steps, the background service for agentmemory, `ui-audit` as packaged here, and the plugin install commands. The
installing agent is told to check each step and stop when something doesn't fit.

## Licence

[MIT](LICENSE). Paseo, agentmemory, APM and the plugins are other people's projects with their
own licences; this kit only links to them.
