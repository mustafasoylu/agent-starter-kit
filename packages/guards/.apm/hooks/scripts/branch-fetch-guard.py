#!/usr/bin/env python3
"""PreToolUse guard: no new branch or worktree from a stale fetch.

Blocks `git switch -c`, `git checkout -b`, `git branch <name>` and `git worktree add`
(and GitKraken's branch create and worktree add) when the repo has a remote and its newest
FETCH_HEAD, in any of its worktrees, is missing or older than MAX_AGE, unless the same
command fetches that repo first and only `&&` links the fetch to the branch command.
It reads FETCH_HEAD mtimes only and never fetches. Exit 2 = block (reason on stderr).
Anything it can't parse or check is allowed: the git rule is the rule, this is the reminder.
"""
import glob
import re
import json
import os
import shlex
import subprocess
import sys
import time

MAX_AGE = 15 * 60
PUNCT = ";&|()<>\n"
WRAPPERS = {"env", "command", "exec", "nice", "nohup", "time", "timeout", "gtimeout"}
GIT_OPTS_WITH_ARG = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path",
                     "--config-env", "--super-prefix"}
# `git branch` actions that don't create a branch (display flags like -v don't count).
BRANCH_VALUE_OPTS = {"--sort", "--format", "--contains", "--no-contains", "--merged",
                     "--no-merged", "--points-at", "--set-upstream-to", "-u"}
BRANCH_NOT_CREATE = {
    "-d", "-D", "--delete", "-m", "-M", "--move", "-c", "-C", "--copy", "-l", "--list",
    "-a", "--all", "-r", "--remotes", "--show-current", "--contains", "--no-contains",
    "--merged", "--no-merged", "--points-at", "--edit-description", "--set-upstream-to",
    "-u", "--unset-upstream",
}
GIT_ENV = dict(os.environ, GIT_OPTIONAL_LOCKS="0", GIT_NO_LAZY_FETCH="1", GIT_TERMINAL_PROMPT="0")


def segments(command):
    """Yield (words, separator before it: "&&", "||" or ";") per simple command.

    Redirections and comments are dropped.
    """
    lex = shlex.shlex(command.replace("\\\n", " "), posix=True, punctuation_chars=PUNCT)
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    lex.commenters = ""
    seg, sep, comment, skip_next = [], ";", False, False
    for tok in lex:
        if comment:
            if "\n" in tok and set(tok) <= set(PUNCT):
                comment = False
                if not seg and sep in ("&&", "||"):
                    continue  # `&&  # note` then the next line: still linked
            else:
                continue
        if skip_next:
            skip_next = False
            continue
        if tok and set(tok) <= set(PUNCT):
            if "<" in tok or ">" in tok:  # redirection: drop it, its target and an fd number
                if seg and seg[-1].isdigit():
                    seg.pop()
                skip_next = True
                continue
            if seg:
                yield seg, sep
                seg, sep = [], ";"
            core = tok.replace("\n", "")
            if core in ("&&", "||"):
                sep = core  # a newline after && or || continues the list
            elif not (core == "" and sep in ("&&", "||") and not seg):
                sep = ";"
            continue
        if tok.startswith("#"):  # a word starting with # opens a comment until the newline
            comment = True
            continue
        seg.append(tok)
    if seg:
        yield seg, sep


def resolve(path, base):
    return os.path.normpath(os.path.join(base, os.path.expanduser(path)))


def strip_lead(seg, env):
    i = 0
    while i < len(seg):
        w = seg[i]
        name = w.split("=", 1)[0]
        if "=" in w and not w.startswith("-") and name.isidentifier():
            env[name] = w.split("=", 1)[1]
            i += 1
        elif w in WRAPPERS:
            i += 1
            while i < len(seg) and (seg[i].startswith("-") or seg[i][:1].isdigit()):
                i += 1
        else:
            break
    return seg[i:]


def git_call(seg, cwd, env):
    """For `git ...`: (repo dir, subcommand, args); else None."""
    if not seg or os.path.basename(seg[0]) != "git":
        return None
    d, i = cwd, 1
    git_dir = env.get("GIT_DIR")
    work_tree = env.get("GIT_WORK_TREE")
    while i < len(seg) and seg[i].startswith("-"):
        opt, _, val = seg[i].partition("=")
        has_inline = bool(_)
        if opt in GIT_OPTS_WITH_ARG and not has_inline:
            val = seg[i + 1] if i + 1 < len(seg) else ""
            i += 2
        else:
            i += 1
        if opt == "-C":
            d = resolve(val, d)
        elif opt == "--git-dir":
            git_dir = val
        elif opt == "--work-tree":
            work_tree = val
    if i >= len(seg):
        return None
    repo = resolve(git_dir, d) if git_dir else resolve(work_tree, d) if work_tree else d
    return repo, seg[i], seg[i + 1:]


def options(args):
    """Options before `--`, with short bundles split: -qc -> -q, -c."""
    out = []
    for a in args:
        if a == "--":
            break
        if a.startswith("--"):
            out.append(a.split("=", 1)[0])
        elif a.startswith("-") and len(a) > 1:
            for ch in a[1:]:
                out.append("-" + ch)
                if ch in "cCbBut":  # takes a value: the rest of the word is that value
                    break
    return out


def long_opt(opt, name, shortest):
    """Git accepts unambiguous prefixes of long options: --cre for --create."""
    return len(opt) >= len(shortest) and name.startswith(opt)


def remote_only_branch(repo, args):
    """`git switch topic` creates topic when only a remote has it (Git's guessing)."""
    words = [a for a in args if not a.startswith("-")]
    if len(words) != 1 or "--" in args or not os.path.isdir(repo):
        return False
    name = words[0]
    if git_out(repo, "rev-parse", "--verify", "--quiet", f"refs/heads/{name}") is not None:
        return False
    return bool(git_out(repo, "for-each-ref", "--count=1", "--format=%(refname)",
                        f"refs/remotes/*/{name}"))


def creates_branch(sub, args, repo):
    opts = options(args)
    if "-h" in opts or any(long_opt(o, "--help", "--h") for o in opts):
        return False
    if sub in ("switch", "checkout"):
        new = ("-c", "-C") if sub == "switch" else ("-b", "-B")
        if any(o in new + ("-t",) or long_opt(o, "--create", "--cr")
               or long_opt(o, "--force-create", "--force-c") or long_opt(o, "--orphan", "--or")
               or long_opt(o, "--track", "--tr") for o in opts):
            return True
        if "-d" in opts or any(long_opt(o, "--detach", "--de") for o in opts):
            return False
        return remote_only_branch(repo, args)
    if sub == "worktree":
        return bool(args) and args[0] == "add"
    if sub == "branch":
        if any(a.split("=", 1)[0] in BRANCH_NOT_CREATE for a in args) or \
                any(o in BRANCH_NOT_CREATE for o in opts):
            return False
        def abbrev(a, names):
            return a.startswith("--") and len(a) >= 4 and any(
                n.startswith("--") and n.startswith(a) for n in names)
        if any(abbrev(a, BRANCH_NOT_CREATE) for a in args):
            return False
        positional, skip = [], False
        for a in args:
            if skip:
                skip = False
            elif a in BRANCH_VALUE_OPTS or abbrev(a, BRANCH_VALUE_OPTS):
                skip = True
            elif not a.startswith("-"):
                positional.append(a)
        return bool(positional)
    return False


def fetches(sub, args):
    opts = options(args)
    if "-h" in opts or any(long_opt(o, "--dry-run", "--dr") or long_opt(o, "--help", "--h")
                           or long_opt(o, "--negotiate-only", "--neg") for o in opts):
        return False
    return sub in ("fetch", "pull") or (sub == "remote" and args[:1] == ["update"])


def git_out(repo, *args):
    r = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True,
                       timeout=3, env=GIT_ENV)
    return r.stdout.strip() if r.returncode == 0 else None


def repo_id(repo):
    common = git_out(repo, "rev-parse", "--git-common-dir") if os.path.isdir(repo) else None
    return os.path.realpath(resolve(common, repo) if common else repo)


def fetch_age(repo):
    """Seconds since the newest fetch in any worktree, inf if never; None if not checkable."""
    if not os.path.isdir(repo) or not git_out(repo, "remote"):
        return None
    common = repo_id(repo)
    paths = [os.path.join(common, "FETCH_HEAD")]
    paths += glob.glob(os.path.join(glob.escape(common), "worktrees", "*", "FETCH_HEAD"))
    own = git_out(repo, "rev-parse", "--git-path", "FETCH_HEAD")
    if own:
        paths.append(resolve(own, repo))
    times = [os.path.getmtime(p) for p in paths if os.path.exists(p)]
    return time.time() - max(times) if times else float("inf")


def verdict(repo):
    age = fetch_age(repo)
    if age is None or age <= MAX_AGE:
        return None
    when = "never fetched" if age == float("inf") else f"last fetched {int(age // 60)} min ago"
    return (f"branch-fetch-guard: {repo} was {when}. Run `git fetch --all --prune` first, "
            "then branch from the remote base (for example `git switch -c <name> "
            "origin/<base>`), not from a local branch. If the fetch fails, tell the user.")


def check_bash(command, cwd):
    if "git" not in command:
        return None
    try:
        segs = list(segments(command))
    except ValueError:  # e.g. an apostrophe in a comment line: drop comment lines, retry
        segs = list(segments(re.sub(r"(?m)(^|\s)#.*$", "", command)))
    fetched, or_seen = set(), False
    for seg, sep in segs:
        if sep == ";":
            fetched, or_seen = set(), False
        elif sep == "||":
            fetched, or_seen = set(), True
        env = {}
        seg = strip_lead(seg, env)
        if not seg:
            continue
        if seg[0] == "cd":
            dirs = [a for a in seg[1:] if a != "--" and not (a.startswith("-") and len(a) > 1)]
            if dirs:
                cwd = resolve(dirs[0], cwd)
            continue
        call = git_call(seg, cwd, env)
        if call is None:
            continue
        repo, sub, args = call
        if fetches(sub, args):
            if not or_seen:  # after ||, the fetch may be skipped
                fetched.add(repo_id(repo))
        elif creates_branch(sub, args, repo) and repo_id(repo) not in fetched:
            reason = verdict(repo)
            if reason:
                return reason
    return None


def main():
    try:
        data = json.load(sys.stdin)
        tool = data.get("tool_name")
        ti = data.get("tool_input") or {}
        cwd = data.get("cwd") or os.getcwd()
        reason = None
        if tool == "Bash":
            command = ti.get("command", "")
            reason = check_bash(command if isinstance(command, str) else " ".join(command), cwd)
        elif (tool, ti.get("action")) in (("mcp__GitKraken__git_branch", "create"),
                                          ("mcp__GitKraken__git_worktree", "add")):
            reason = verdict(resolve(ti.get("directory") or cwd, cwd))
    except Exception:  # noqa: BLE001 - a reminder guard fails open
        return 0
    if reason:
        print(reason, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
