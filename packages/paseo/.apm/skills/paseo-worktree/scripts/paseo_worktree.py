#!/usr/bin/env python3
"""Create and clean up Paseo worktree workspaces for repos that sit inside a group project.

  new <branch> [--base <ref>] [--repo <path>]   worktree workspace under the repo's group
  clean [--dry-run] [--yes]                     archive worktrees whose branch is merged

Run with `python3 -I`. Needs git and the paseo CLI (PASEO_BIN overrides the binary).
"""
import argparse
import json
import os
import subprocess
import sys
import zlib

MERGE_TARGETS = ("main", "master", "development")


class Fail(Exception):
    pass


def run(cmd, check=True):
    p = subprocess.run(cmd, capture_output=True, text=True)
    if check and p.returncode != 0:
        msg = (p.stderr or p.stdout).strip().splitlines()
        raise Fail(f"{' '.join(cmd[:4])} failed: {msg[-1] if msg else 'exit ' + str(p.returncode)}")
    return p


def git(repo, *args, check=True):
    return run(["git", "-C", repo, *args], check=check)


def git_ok(repo, *args):
    return git(repo, *args, check=False).returncode == 0


def git_out(repo, *args):
    p = git(repo, *args, check=False)
    return p.stdout.strip() if p.returncode == 0 else None


def paseo(*args):
    # The CLI writes Electron noise to stderr; stdout carries the JSON.
    out = run([os.environ.get("PASEO_BIN", "paseo"), *args, "--json"]).stdout
    try:
        return json.loads(out)
    except json.JSONDecodeError:
        raise Fail(f"paseo {' '.join(args[:2])} returned no JSON: {out.strip()[:200]}")


def main_checkout(path):
    """The main checkout of the repo that contains path, also from a linked worktree."""
    common = git_out(path, "rev-parse", "--path-format=absolute", "--git-common-dir")
    if common is None:
        raise Fail(f"{path} is not inside a git repo")
    if os.path.basename(common) != ".git":
        raise Fail(f"{path}: bare repos are not supported")
    return os.path.realpath(os.path.dirname(common))


def fetch(repo):
    if not git_out(repo, "remote"):
        return  # no remotes: nothing to refresh
    p = git(repo, "fetch", "--all", "--prune", check=False)
    if p.returncode != 0:
        err = (p.stderr or "").strip().splitlines()
        raise Fail(f"git fetch failed in {repo}: {err[-1] if err else 'no output'}. "
                   "Not working from a stale state; fix the fetch first.")


def has_origin(repo):
    return git_ok(repo, "remote", "get-url", "origin")


def default_branch(repo):
    """origin's default branch name, asked from origin itself (origin/HEAD can be stale)."""
    p = git(repo, "ls-remote", "--symref", "origin", "HEAD", check=False)
    for line in p.stdout.splitlines():
        if line.startswith("ref: refs/heads/"):
            return line.split("\t")[0][len("ref: refs/heads/"):]
    raise Fail(f"can't ask origin for its default branch in {repo}; pass --base")


def resolve_base(repo, base):
    if base is None:
        if not has_origin(repo):
            raise Fail(f"{repo} has no origin remote; pass --base refs/heads/<branch>")
        base = "refs/remotes/origin/" + default_branch(repo)
    elif base.startswith("origin/"):
        base = "refs/remotes/" + base
    elif not base.startswith("refs/"):
        base = ("refs/remotes/origin/" if has_origin(repo) else "refs/heads/") + base
    sha = git_out(repo, "rev-parse", "--verify", "--quiet", base + "^{commit}")
    if sha is None:
        raise Fail(f"base {base} does not exist in {repo}")
    remotes = (git_out(repo, "remote") or "").split()
    if remotes:
        # A base must be a remote branch that the fetch just refreshed.
        remote = next((r for r in remotes if base.startswith(f"refs/remotes/{r}/")), None)
        if remote is None:
            raise Fail(f"{repo} has a remote: branch from a remote branch "
                       "(e.g. origin/<branch>), not a local branch or tag that may be stale")
        live = remote_heads(repo, remote).get(base[len(f"refs/remotes/{remote}/"):])
        if live != sha:
            raise Fail(f"{base} doesn't match {remote} right now; the fetch didn't refresh it")
    return base


def remote_heads(repo, remote="origin"):
    """{branch: sha} as the remote reports it right now; raises when it can't be reached."""
    p = git(repo, "ls-remote", "--heads", remote, check=False)
    if p.returncode != 0:
        raise Fail(f"can't reach {remote} from {repo}")
    heads = {}
    for line in p.stdout.splitlines():
        sha, _, ref = line.partition("\t")
        if ref.startswith("refs/heads/"):
            heads[ref[len("refs/heads/"):]] = sha
    return heads


def group_for(repo):
    """The project for repo: its own git project if it has one, otherwise the non-git group
    project whose folder most closely contains it. An enclosing git project never counts."""
    best = None
    for p in paseo("project", "ls"):
        root = os.path.realpath(p["path"])
        if repo == root and p.get("kind") == "git":
            return p
        if p.get("kind") == "git":
            continue
        if repo == root or repo.startswith(root.rstrip("/") + "/"):
            if best is None or len(root) > len(best[1]):
                best = (p, root)
    if best is None:
        raise Fail(f"no Paseo group project contains {repo}; register its group with "
                   "`paseo project create <group folder>`")
    return best[0]


def cmd_new(a):
    repo = main_checkout(os.path.abspath(a.repo))
    if not git_ok(repo, "check-ref-format", "--branch", a.branch):
        raise Fail(f"{a.branch!r} is not a valid branch name")
    if git_ok(repo, "show-ref", "--verify", "--quiet", "refs/heads/" + a.branch):
        raise Fail(f"branch {a.branch} already exists in {repo}")
    project = group_for(repo)
    fetch(repo)
    base = resolve_base(repo, a.base)
    ws = paseo("workspace", "create", "--isolation", "worktree", "--path", repo,
               "--project", project["projectId"], "--new-branch", a.branch,
               "--base", base, "--title", a.branch)
    print(f"Created {a.branch} from {base} under '{project['name']}'")
    print(f"  workspace {ws.get('workspaceId')}")
    print(f"  folder    {ws.get('cwd')}")
    return 0


def merge_state(repo, branch, tip, defaults):
    """('merged', why) when tip, and the branch's tip on origin, are in a target branch on
    origin, so the branch can go; ('gone', why) when its own remote branch was deleted, so
    its folder can go but the branch stays (local commits after the last push can't be told
    apart from merged ones); None otherwise. Only a branch that tracks its own name on
    origin counts as pushed."""
    if git_out(repo, "config", "--get", f"branch.{branch}.remote") != "origin" or \
            git_out(repo, "config", "--get", f"branch.{branch}.merge") != "refs/heads/" + branch:
        return None
    heads = remote_heads(repo)  # origin's tips right now, not cached refs
    pushed = heads.get(branch)
    if pushed is None:
        return ("gone", "its remote branch was deleted (merged pull request?)")

    def have(sha):
        return git_ok(repo, "cat-file", "-e", sha + "^{commit}")

    for t in defaults + [t for t in MERGE_TARGETS if t not in defaults]:
        target = heads.get(t)
        if t == branch or target is None or not have(target) or not have(pushed):
            continue  # an unknown commit proves nothing: keep the branch
        if git_ok(repo, "merge-base", "--is-ancestor", tip, target) and \
                git_ok(repo, "merge-base", "--is-ancestor", pushed, target):
            return ("merged", f"merged into origin/{t}")
    return None


def assess(w, defaults_for):
    """(kind, why, repo, branch, tip) for a cleanable workspace, or a skip reason string,
    or None when there is nothing to say (not a worktree, or not merged)."""
    if w.get("isolation") != "worktree":
        return None
    cwd = w.get("cwd") or ""
    if not os.path.isdir(cwd):
        return "folder is missing"
    branch = git_out(cwd, "branch", "--show-current")
    if not branch:
        return "detached HEAD"
    repo = main_checkout(cwd)
    defaults = defaults_for(repo)
    # Read the tip once: the merge check and the guarded delete use this exact commit.
    tip = git(repo, "rev-parse", "--verify", "refs/heads/" + branch + "^{commit}").stdout.strip()
    state = merge_state(repo, branch, tip, defaults)
    if state is None:
        return None
    if w.get("status") != "done":
        return f"{state[1]}, but the workspace is '{w.get('status')}', not done"
    if git(cwd, "status", "--porcelain", "--untracked-files=all").stdout.strip():
        return f"{state[1]}, but it has uncommitted or untracked files"
    # Removing the folder would also drop any commits made only inside a submodule.
    # Take submodule paths from the index (gitlinks, mode 160000), not .gitmodules, and
    # look for their checkouts directly: active or not, sparse or not.
    entries = git(cwd, "ls-files", "--stage", "-z").stdout.split("\0")
    paths = [e.split("\t", 1)[1] for e in entries if e.startswith("160000 ")]
    if any(os.path.exists(os.path.join(cwd, p, ".git")) for p in paths):
        return f"{state[1]}, but it has initialized submodules; remove it by hand"
    # Ignored files (a local database, .env) don't stop the clean-up but go with the folder:
    # name them. As part of the reason they are covered by the token and the last check.
    out = git(cwd, "status", "--porcelain", "--ignored").stdout
    ignored = [s[3:] for s in out.splitlines() if s.startswith("!! ")]
    # The list shortens folders to `tmp/`; the count and checksum cover each file in them.
    each = git(cwd, "ls-files", "-z", "--others", "--ignored", "--exclude-standard").stdout
    why = state[1]
    if ignored:
        why += (f"; git-ignored, deleted too: {', '.join(ignored)} "
                f"({each.count(chr(0))} files, list {zlib.crc32(each.encode()):08x})")
    return (state[0], why, repo, branch, tip)


def cmd_clean(a):
    fetched, defaults = set(), {}

    def defaults_for(repo):
        if repo not in fetched:
            fetch(repo)
            fetched.add(repo)
        if repo not in defaults:
            defaults[repo] = [default_branch(repo)] if has_origin(repo) else []
        return defaults[repo]

    def token(w, r):  # what one approval covers: workspace, action, commit, branch and reason
        return f"{w['workspaceId']}@{r[0]}@{r[4]}@{r[3]}@{zlib.crc32(r[1].encode()):08x}"

    if a.yes and a.only is None:
        raise Fail("--yes needs --only: run --dry-run and pass the tokens it prints")
    only = None
    if a.only is not None:  # tokens from an earlier --dry-run
        only = {t.split("@", 1)[0]: t for t in a.only}
    found = []
    for w in paseo("workspace", "ls", "--background"):
        name = w.get("name") or w["workspaceId"]
        if only is not None and w["workspaceId"] not in only:
            continue
        try:
            r = assess(w, defaults_for)
        except Fail as e:
            r = str(e)
        if r and not isinstance(r, str) and only is not None and token(w, r) != only[w["workspaceId"]]:
            r = "its branch, commit or action changed since the list you approved"
        if isinstance(r, str):
            print(f"skip  {name}: {r}")
        elif r:
            found.append((w, r))
    if not found:
        print("Nothing to clean.")
        return 0
    for w, (kind, why, repo, branch, tip) in found:
        then = "delete branch" if kind == "merged" else "keep branch"
        print(f"clean {branch} ({os.path.basename(repo)}): {why}; remove folder, {then}\n      {w['cwd']}")
    if a.dry_run:
        print(f"\nTo clean exactly these: clean --yes --only {' '.join(token(w, r) for w, r in found)}")
        return 0
    if not a.yes:
        if not sys.stdin.isatty():
            raise Fail("not a terminal: run --dry-run, then clean --yes --only <the ids it prints>")
        if input(f"Clean these {len(found)}? [y/N] ").strip().lower() != "y":
            print("Nothing changed.")
            return 0

    failed, refetched = 0, set()
    for w, approved in found:
        kind, why, repo, branch, tip = approved
        try:
            # Check again right before acting, against a fresh fetch: the workspace, the
            # branch or the target on origin may have changed while the list was open.
            if repo not in refetched:
                fetch(repo)
                refetched.add(repo)
            live = next((x for x in paseo("workspace", "ls", "--background")
                         if x["workspaceId"] == w["workspaceId"]), None)
            now = assess(live, lambda r: defaults[r]) if live else "workspace is gone"
            if now != approved:
                raise Fail(f"changed since the list ({now if isinstance(now, str) else 'new state'}); left alone")
            paseo("workspace", "archive", w["workspaceId"])
            if os.path.exists(w["cwd"]):
                raise Fail(f"Paseo archived the workspace but kept {w['cwd']}")
            git(repo, "worktree", "prune")
            if kind == "gone":
                print(f"done  {branch}: folder removed; branch kept. Once you've checked it was "
                      f"merged: git -C {repo} branch -D {branch}")
                continue
            # Delete only the exact tip that was approved.
            git(repo, "update-ref", "-d", "refs/heads/" + branch, tip)
            git(repo, "config", "--remove-section", f"branch.{branch}", check=False)
            print(f"done  {branch}: folder removed, branch deleted (was {tip[:9]})")
        except Fail as e:
            failed += 1
            print(f"fail  {branch}: {e}")
    return 1 if failed else 0


def main(argv=None):
    ap = argparse.ArgumentParser(prog="pwt", description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    n = sub.add_parser("new", help="create a worktree workspace for the repo you're in")
    n.add_argument("branch")
    n.add_argument("--base", help="base branch or ref (default: origin's default branch)")
    n.add_argument("--repo", default=".", help="repo path (default: current directory)")
    c = sub.add_parser("clean", help="archive worktree workspaces whose branch is merged")
    c.add_argument("--dry-run", action="store_true", help="list only")
    c.add_argument("--yes", action="store_true", help="don't ask")
    c.add_argument("--only", nargs="+", metavar="TOKEN",
                   help="clean only these, exactly as --dry-run prints them")
    a = ap.parse_args(argv)
    try:
        return cmd_new(a) if a.cmd == "new" else cmd_clean(a)
    except Fail as e:
        print(f"error: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
