---
description: What the guard hooks check, and how to react when one stops you.
---

# Guards

- Creating a branch is blocked when the last fetch is older than 15 minutes. Run
  `git fetch --all --prune` first.
- Force pushes and `--no-verify` are blocked. Changes to a protected branch ask the user.
- `git commit` is blocked on a new Semgrep finding, where Semgrep is installed.
- When you stop, the quality gate runs the checks of changed repos under the user's code
  folder: a secret scan, a scan of changed lockfiles, then the repo's own lint, types and
  related tests.
- Fix what a hook reports; never route around it. An ignore entry or `nosemgrep` needs a
  stated reason in the hand-over. If a hook itself is wrong, tell the user.
