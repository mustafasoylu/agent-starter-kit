# Windows

There are two ways. For both, automatic tests install and uninstall the packages; for WSL 2 they
also run all hook tests. Nobody has used the kit day to day on Windows yet: the author uses
macOS. The steps for Paseo, agentmemory and the sandbox are untested here, so the installing
agent checks each one.

| | WSL 2 (recommended) | Windows itself |
|---|---|---|
| What it is | a Linux inside Windows; agents and code live there | agents run directly in Windows |
| `base`, `mine` | yes | yes, without the repo-state line at session start |
| `guards`, `git-guard` | yes | **no**: the hooks need Linux tools and Linux paths |
| Claude's sandbox | yes | no, Claude Code has none there |
| `paseo` | yes | yes, desktop app; without the worktree skill |
| `memory` | yes | yes, see its [Windows notes](https://github.com/rohitg00/agentmemory#windows) |
| `ui` | yes | not tried |
| Pick it if | you want the full kit, or your code runs on Linux servers | your projects need Windows (.NET, Windows-only tools) |

## WSL 2

In PowerShell as administrator, then restart Windows:

```powershell
wsl --install
```

Open **Ubuntu** from the Start menu. From here on it is Linux: follow the README and SETUP.md as
written, in that window.

- Keep code in the Linux home folder (`~/code`), not under `/mnt/c`: it is much faster there,
  and file permissions work.
- Git, SSH keys and agent logins in WSL are separate from the ones in Windows.
- **Install the tools inside Ubuntu, even if Windows has them.** WSL also finds Windows programs,
  and a Windows `npm` or `git` used from Linux fails in confusing ways. For the installing agent:
  `command -v node npm git gh claude codex` must not show a path under `/mnt/`.
- Ubuntu's own `git` and Node are often too old. `git-guard` needs git 2.54, from Ubuntu's
  [git-core PPA](https://launchpad.net/~git-core/+archive/ubuntu/ppa); `paseo`, `memory` and `ui`
  need Node 22, for example with nvm.
- Services need systemd. `systemctl --user status` should answer; if it doesn't, see
  [Microsoft's page](https://learn.microsoft.com/windows/wsl/systemd). WSL stops when nothing
  uses it, so long jobs belong on a machine that stays on.
- **Paseo:** the agents are in WSL, so the daemon must run there too: `npm install -g
  @getpaseo/cli` and `templates/systemd/paseo.service`, as on an agent host (SETUP.md phase 9,
  steps 3, 5 and 6). The Windows app starts its own daemon on port 6767. Give the one in WSL
  another port in the service file (`PASEO_LISTEN=127.0.0.1:6768`) and add it in the Windows
  app under **Settings → Add host** as `localhost:6768`.

## Windows itself

1. Install [Git for Windows](https://git-scm.com/downloads/win); Claude Code uses its Bash.
2. An agent, in PowerShell, for example Claude Code: `irm https://claude.ai/install.ps1 | iex`
3. Get the kit in PowerShell, then start the agent in it:

   ```powershell
   git clone https://github.com/mustafasoylu/agent-starter-kit.git $HOME\agent-starter-kit
   ```

For the installing agent, what differs from SETUP.md:

- **Phase 4:** APM comes from `$env:VERSION = "v0.40.1"; irm https://aka.ms/apm-windows | iex`.
- **Phase 5:** leave out `guards`, `git-guard` and the `paseo` package. Delete
  `packages/base/.apm/hooks` and `packages/memory/.apm/hooks` from the user's copy: those hooks
  need Bash, `jq`, `perl` and `python3`. Write full paths with forward slashes
  (`C:/…`) in `apm.yml`.
- **Phase 6:** leave the `sandbox` part out of the settings and say what that means: commands run
  with the user's full rights, so recommend the careful or balanced mode. The deny list still
  covers Claude's own file tools. In the backup step, folder modes such as `700` don't apply.
- **Phase 7:** the desktop app from [paseo.sh/download](https://paseo.sh/download).
- **Phase 8:** use agentmemory's own Windows notes. The service templates here are for macOS and
  Linux only.
- Tell the user plainly that nothing blocks a force push or a leaked secret here: the rules ask
  agents not to, but no hook checks it.

Servers (phase 9) work the same from both.

## More than one PC

Do one PC completely, use it for a week, then the next. Each PC can go its own way: WSL 2 on
one, Windows itself on another.

1. On the next PC, get the kit again and copy `ANSWERS.md` from the first one into the folder.
   The agent starts from it and asks only what is different. Don't copy `PLAN.md` or `LOG.md`:
   they describe the other PC.
2. If you changed rules, also copy `~/.local/share/agent-kit/packages` from the first PC into the
   kit folder on the next one, as `packages-from-other-pc`. For the installing agent: compare it
   with the kit's `packages/`, show the user the differences, and put the ones they want into
   `packages/` before step 4 of phase 5. Never copy it over the installed packages. `mine` names
   the other PC, so adapt it. If the hooks are missing there, that PC runs in Windows itself:
   that is no reason to leave them out in WSL 2.
3. Sign in to the agents on each PC yourself. Never copy login files, keys or `.env` files.

Rules and memory don't sync between PCs: a change on one has to be made on the others. A private
git repo for your `packages` folder makes that easier.

Use Paseo on each PC by itself. SETUP.md phase 9, which lets one app run agents on another machine,
is written for Linux servers. It doesn't cover Windows itself, and for WSL 2 you would first have
to make its SSH server reachable from your other PCs; this kit has no steps for that.
