---
name: paseo-worktree
description: Create a Paseo workspace (worktree or local) for a repo that sits inside a group project, or clean up worktrees whose branch is merged. Use when asked for a new worktree or branch workspace in Paseo, before create_workspace or `paseo workspace create` for a repo in a group, or to clean up merged worktrees.
---

# Paseo worktrees

Paseo's sidebar holds group projects: a non-git project on a parent folder, such as one
client's or one product's folder. Repos inside a group have no project of their own. This
skill's script creates worktrees for those repos under their group, and cleans them up
after the branch is merged.

Worktrees stay in Paseo's own folder (`~/.paseo/worktrees`), never inside the repo, so
agents that search from a group folder don't see duplicate copies of every repo.

## Local workspace for a repo in a group

A workspace created without a project gets a new project for its exact folder, which adds
the repo to the sidebar next to its group. So when you call `create_workspace` (or
`paseo workspace create`) for a folder inside a group, always pass `projectId`: the repo's
own git project if it has one, otherwise the registered non-git project whose folder most
closely contains it (`paseo project ls`). Don't register a new project without asking
the user.

## New worktree

From inside the repo, or with `--repo <path>`:

```bash
python3 -I <this skill's folder>/scripts/paseo_worktree.py new <branch> [--base <branch or ref>]
```

- The branch name follows the repo's and the git rules (`feature/…`, `bugfix/…`, …).
- `--base` defaults to origin's default branch. A bare name like `development` means
  `origin/development`; in a repo without a remote,
  pass `refs/heads/<name>` for a local branch.
- It fetches first and stops if the fetch fails. Report that; don't branch from a stale base.
- It picks the repo's own git project if it has one. Otherwise it picks the group: the
  registered non-git project whose folder most closely contains the repo. If neither
  exists, it stops and names the command that registers one. Ask the user before
  registering a new project.

## Clean up merged worktrees

```bash
python3 -I <this skill's folder>/scripts/paseo_worktree.py clean --dry-run
```

It lists Paseo worktree workspaces whose branch was pushed (it tracks its own name on
origin) and then either:

- **merged** into origin's default branch, `main`, `master` or `development`: the folder
  and the local branch go;
- had its **remote branch deleted**, the usual sign of a merged pull request: the folder
  goes, the local branch stays, because commits made after the last push can't be told
  apart from merged ones. The output names the `git branch -D` to run once you've checked.

It skips worktrees with uncommitted or untracked files, worktrees with initialized
submodules (their own commits would go with the folder; remove those by hand), and
workspaces that aren't idle (`done`), and leaves unmerged and never-pushed work alone.

Show the user the list, with the git-ignored files it names (a local database or `.env` in
there is gone for good). On their yes, run the exact `clean --yes --only <tokens>` line the
dry run printed; `--yes` without `--only` is refused. Each token names the workspace, the action
(delete or keep the branch), the commit and the branch, so nothing they didn't see is
cleaned and anything that changed since the list is skipped. Archiving a workspace makes
Paseo delete its worktree folder. Each workspace is checked again, after a fresh fetch,
right before it is archived, and a branch is deleted only at the exact commit that was
listed; that commit is printed, so `git branch <name> <sha>` restores it. In a terminal,
without `--yes`, it lists and asks before changing anything.

Merge checks ask origin for its current tips (`git ls-remote`) rather than trusting
cached refs: a merged branch needs both its local tip and its tip on origin to be in the
target. In a repo with a remote, `new` accepts only a remote branch as base, and only when
its cached tip matches what the remote reports right now.
