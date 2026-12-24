# Windows

There are two ways. Neither has been tested by the kit's author, who uses macOS; the installing
agent checks each step.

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
