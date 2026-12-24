# Questions

For the user: this is what you'll be asked. You can read ahead, or fill in answers here
before you start. "Don't know" is a fine answer; you then get the default.

For the agent: how to ask.

- Skip what phase 1 already answered. Say what you found and let the user correct it.
- Ask a few at a time, round by round, with your question tool if you have one. Put the
  default first and say in one line what each choice means for this user.
- Skip rounds for modules the user doesn't want.
- Write the answers to `ANSWERS.md`. No passwords, keys, tokens or addresses that the user
  wants kept private. Server nicknames are enough.

## Round 1: you and your goal

| # | Question | Default | What it decides |
|---|---|---|---|
| 1 | What do you want agents to do for you? (write code, look after servers, both, just trying it out) | trying it out | which modules make sense |
| 2 | What annoys you most about working with agents today? | none | what to set up first |
| 3 | How much do you want now? **Small:** `base` + `mine`. **Medium:** plus `guards` and `paseo`. **Full:** plus `memory` and, for web work, `ui`. Or pick modules | small | the modules |
| 4 | Is this machine only yours, and may you install software on it? Any employer or client rules about AI tools? | yours, no rules | whether to go on at all, and limits in your rules |
| 4b | Windows only: **WSL 2** (the full kit, code lives in Linux) or **Windows itself** (no safety hooks, no sandbox)? See WINDOWS.md | WSL 2, unless your projects need Windows | which steps apply |

## Round 2: agents and accounts

| # | Question | Default | What it decides |
|---|---|---|---|
| 5 | Which agents do you have? (Claude Code, Codex, OpenCode, others) Subscription or pay per use? | what phase 1 found | where rules are installed, Paseo profiles |
| 6 | Which one runs out first, and which has room to spare? | don't know | which profile gets which work |
| 7 | Work and private on separate accounts? | one account | separation in your rules |
| 8 | How freely may agents act? **Careful:** ask before changes. **Balanced:** edit alone, ask before risky commands. **Free:** the agent's automatic mode | balanced | permission mode in settings and profiles |

## Round 3: code and git

| # | Question | Default | What it decides |
|---|---|---|---|
| 9 | Which folder holds your code? | what phase 1 found | the only place the quality gate runs repo scripts |
| 10 | Do you commit straight to `main`, or work on branches? | branches | whether the guards protect `main` |
| 11 | May agents commit on their own? Push on their own? | commit on branches yes, push no | your git rules |
| 12 | Are your commits signed? | what git config says | your git rules |
| 13 | Should git itself enforce the rules, also for you in a normal terminal (`git-guard`)? It blocks commits to `main`, force pushes, secrets, branch names outside `feature/…`, `bugfix/…` and so on, and "Co-Authored-By: Claude" lines, in **every** repo on this machine | no | the `git-guard` step |
| 14 | Where do your tasks live? (GitHub issues, Jira, a notes file, nowhere) | nowhere | your rules |

## Round 4: your machines

| # | Question | Default | What it decides |
|---|---|---|---|
| 14b | Which other computers do you work on (Windows, macOS, Linux)? Which should get the kit, and which one first? | only this one | one PC at a time, see "More than one PC" in WINDOWS.md; which machines your rules name |
| 15 | List your servers by nickname, with system and purpose. Rough groups are fine ("6 web servers, 1 test box") | none | your rules, phase 9 |
| 16 | On which of them should agents **write and run code**? Best is a test or build machine | none | agent hosts |
| 17 | May agents log in to the other servers at all? **Never**, **only to look, when I ask**, or **changes too, with my yes each time** | never | the server rules |
| 18 | How do you manage them? (by hand, Ansible, Docker, Kubernetes, a panel) | by hand | your rules; agents should change the config repo, not the server |
| 19 | How do you reach them? (SSH keys, a VPN such as Tailscale, a jump host) | SSH keys | how Paseo connects |

## Round 5: Paseo (only with that module)

| # | Question | Default | What it decides |
|---|---|---|---|
| 20 | Do you want to steer agents from your phone? At home only, or from anywhere? | no | relay or Tailscale; without a yes both stay off |
| 21 | Does the main machine stay on? | no | where long jobs should run |
| 22 | Which plugins? See the list in SETUP.md phase 7 | none | plugins, one yes each |

## Round 6: memory (only with that module)

| # | Question | Default | What it decides |
|---|---|---|---|
| 23 | Agents' work gets recorded on this machine. Are there projects where that isn't allowed? | none | whether it may record by itself: agentmemory can't leave out single projects, so any "yes" here means saving by hand only |

## Round 7: how you like to work

| # | Question | Default | What it decides |
|---|---|---|---|
| 24 | Read the base rules together (two pages). Anything you'd never want, or that is missing? | keep all | edits to your copy |
| 25 | In which language should agents talk to you, and how detailed? | your language, short | your rules |
| 26 | Anything agents must never touch? | none | hard limits in your rules |
