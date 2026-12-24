---
description: Branches, commits and pushes in every repo.
---

# Git

The user's own rules (`my-setup`) win where they differ.

- Never force-push. Never route around a prompt or a blocked command.
- Stage only the task's files. Don't commit to someone else's branch.
- `main`/`master`, `development` and `release/*` are protected: commits, pushes and merges
  there, tags, and opening pull or merge requests need the user's explicit yes.
- Follow the repo's commit message style, else one short line that says what changed.
- Sign commits when the user's git config asks for it. If the sandbox hides the signing key,
  run that `git commit` outside the sandbox through the normal permission prompt; never turn
  signing off.
- In a repo with a remote, start new branches from a fresh fetch: `git fetch --all --prune`,
  then `git switch -c <name> origin/<base>`, never from a local copy of the base. If the fetch
  fails, say so and let the user decide.
- Name branches so a reader knows what they are for, e.g. `feature/<short-description>` or
  `bugfix/<short-description>`. Existing branches keep their names.
