"""PreToolUse nudge for Bash, mcp__GitKraken__git_push and mcp__GitKraken__git_commit.

Not a security boundary: branch protection on the server and git-guard (global git hooks,
run on the real branch) enforce. This catches honest mistakes in the forms an agent writes
in ordinary work, and fails open: if it can't parse a command or crashes, the command runs.

Denies (exit 3; the launcher turns it into 2) what git hooks can't see: --no-verify and
`commit -n`; hook config changes via -c, --config-env or `git config`; GIT_CONFIG_*
variables; GIT_GUARD_ALLOW_PROTECTED other than as the prefix of
one git command; force pushes (not --force-with-lease); remote branch deletes.
Asks: a push naming a protected branch, or a bare push from one; a commit, merge, rebase,
pull, cherry-pick, revert or am on one. git-guard blocks those anyway.

Accepted gaps: git inside `sh -c`, `eval`, scripts or aliases; --git-dir and push --repo;
a value after `--` in git config; `>|` redirects; `rebase <upstream> <protected branch>`
from another branch. After a branch switch on the same line it doesn't ask. Option values that look like --no-verify or -n are denied.

Stay under 300 lines of code (blank lines, comments and this docstring don't count). Fix a finding only if an ordinary command is wrongly denied or
prompted, or the ordinary form of a denied command gets through; else add it to the gaps.
"""

import json
import os
import re
import shlex
import subprocess
import sys

DENY_EXIT = 3  # the launcher maps this to 2; any other failure there means "allow"
PROTECTED = re.compile(r"^(main|master|development|release/.+)$")
OVERRIDE = "GIT_GUARD_ALLOW_PROTECTED"
HOOK_KEY = re.compile(r"^(core\.hookspath|hook\..+\.(command|enabled|event))$", re.I)
CONFIG_ENV = re.compile(r"^GIT_CONFIG_(GLOBAL|SYSTEM|NOSYSTEM|PARAMETERS|COUNT|KEY_\d+|VALUE_\d+)$")
ASSIGN = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)\+?=")
OPERATORS = set(";&|()\n")
WRAPPERS = {"env", "command", "builtin", "exec", "nohup", "nice", "time", "sudo", "caffeinate",
            "timeout", "gtimeout"}
DECLARERS = {"export", "declare", "typeset", "local", "readonly"}
GIT_VALUE_OPTS = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path", "--config-env"}
COMMITTING = {"commit", "merge", "rebase", "pull", "cherry-pick", "revert", "am"}
NO_VERIFY = re.compile(r"^--no-veri(f|fy)?$")
PUSH_VALUE_OPTS = {"-o", "--push-option", "--receive-pack", "--exec"}
CONFIG_VALUE_OPTS = {"-f", "--file", "--blob", "--type", "--default", "--comment"}
CONFIG_ACTIONS = {"get", "list", "set", "unset", "rename-section", "remove-section", "edit"}
CONFIG_READ_FLAGS = {"--get", "--get-all", "--get-regexp", "--get-urlmatch", "--list", "-l"}
CONFIG_WRITE_FLAGS = {"--unset", "--unset-all", "--add", "--replace-all", "--rename-section",
                      "--remove-section", "--edit", "-e"}
SECTION_OPS = {"remove-section", "rename-section", "--remove-section", "--rename-section"}
HEREDOC = re.compile(r"(?<!<)<<(-?)(?!<)[ \t]*(?:'([^']*)'|\"([^\"]*)\"|\\?([^\s;&|<>()'\"]+))")


class Deny(Exception):
    pass


def strip_heredocs(text):
    """Drop heredoc bodies: their text is data, not commands. A misread opener only drops
    lines, which errs towards letting the command run."""
    out, waiting = [], []
    for line in text.split("\n"):
        if waiting:
            dash, word = waiting[0]
            if (line.lstrip("\t") if dash else line) == word:
                waiting.pop(0)
            continue
        out.append(line)
        # A quoted delimiter may be empty (<<''): the body then ends at the first empty line.
        waiting = [(m.group(1) == "-", next(g for g in m.groups()[1:] if g is not None))
                   for m in HEREDOC.finditer(line)]
    return "\n".join(out)


def split_commands(text):
    """Split at unquoted ; & | ( ) and newlines, dropping comments; quotes stay in place."""
    parts, cur, quote, i = [], [], None, 0
    while i < len(text):
        c = text[i]
        if quote:
            cur.append(c)
            if c == "\\" and quote == '"' and i + 1 < len(text):
                cur.append(text[i + 1])
                i += 1
            elif c == quote:
                quote = None
        elif c == "\\" and i + 1 < len(text):
            if text[i + 1] != "\n":  # backslash-newline continues the line
                cur.append(c + text[i + 1])
            i += 1
        elif c in "'\"":
            quote = c
            cur.append(c)
        elif c == "#" and (not cur or cur[-1] in " \t"):
            while i + 1 < len(text) and text[i + 1] != "\n":
                i += 1
        elif c == "&" and ((cur and cur[-1] in "<>") or text[i + 1:i + 2] == ">"):
            cur.append(c)  # part of a redirect (2>&1, &>file), not a separator
        elif c in OPERATORS:
            parts.append("".join(cur))
            cur = []
        else:
            cur.append(c)
        i += 1
    if quote:
        raise ValueError("unterminated quote")
    parts.append("".join(cur))
    return [p for p in parts if p.strip()]


def segments(text):
    """Simple commands as word lists, all split before any is judged, so input it can't
    parse is let through."""
    words = [shlex.split(p) for p in split_commands(text)]
    return [drop_redirects(w) for w in words if w]


def drop_redirects(words):
    out, skip = [], False
    for w in words:
        if skip:
            skip = False
        elif re.match(r"^\d*(>>?|<<?|&>>?|>&|<&)$", w):
            skip = True  # the target is the next word
        elif not re.match(r"^\d*(>>?|<|&>>?|>&|<&)\S", w):
            out.append(w)
    return out


def branch_of(repo):
    r = subprocess.run(["git", "-C", repo, "symbolic-ref", "-q", "HEAD"],
                       capture_output=True, text=True, timeout=3)
    ref = r.stdout.strip()
    return ref[len("refs/heads/"):] if ref.startswith("refs/heads/") else None


def dest_of(spec):
    dst = spec.lstrip("+").split(":")[-1]
    for prefix in ("refs/heads/", "heads/"):
        if dst.startswith(prefix):
            return dst[len(prefix):]
    return dst


def check_no_verify(sub, rest):
    for a in rest:
        if a == "--":
            return
        if NO_VERIFY.match(a):
            raise Deny("--no-verify skips the git hooks")
        # commit -n, alone or bundled before an option that takes a value (-nm, not -mn)
        if sub == "commit" and re.match(r"^-[^-]", a) and "n" in re.split(r"[mFcCtuS]", a[1:])[0]:
            raise Deny("git commit -n skips the git hooks")


class Scan:
    def __init__(self, cwd):
        self.cwd, self.asks, self.switched = cwd, [], False

    def text(self, text):
        for seg in segments(strip_heredocs(text)):
            self.segment(seg)

    def segment(self, seg):
        assigns, i = [], 0
        # Leading assignments, and wrappers with their own options and assignments.
        while i < len(seg):
            m = ASSIGN.match(seg[i])
            if m:
                assigns.append(m.group(1))
            elif not (seg[i] in WRAPPERS or (i and seg[i - 1] in WRAPPERS | {"-u"}
                                              and (seg[i].startswith("-") or seg[i][:1].isdigit()))):
                break
            i += 1
        seg = seg[i:]
        for name in assigns:
            if CONFIG_ENV.match(name):
                raise Deny(f"{name} changes which git config, and so which hooks, apply")
        if not seg:
            if OVERRIDE in assigns:
                raise Deny(f"{OVERRIDE} may only prefix one git command")
            return
        cmd, args = os.path.basename(seg[0]), seg[1:]
        if cmd != "git" and OVERRIDE in assigns:
            raise Deny(f"{OVERRIDE} may only prefix a git command")
        if cmd in DECLARERS:
            for a in args:
                m = ASSIGN.match(a)
                name = m.group(1) if m else a
                if name == OVERRIDE or CONFIG_ENV.match(name):
                    raise Deny(f"{cmd} {name} would outlive one command")
        elif cmd == "cd" and args:
            self.cwd = os.path.join(self.cwd, os.path.expandvars(os.path.expanduser(args[-1])))
        elif cmd == "git":
            self.git(args)

    def git(self, args):
        repo, i = self.cwd, 0
        while i < len(args) and args[i].startswith("-"):
            opt, val = args[i], None
            if opt in GIT_VALUE_OPTS and i + 1 < len(args):
                val, i = args[i + 1], i + 1
            elif "=" in opt:
                opt, val = opt.split("=", 1)
            if opt == "-C" and val:
                repo = os.path.join(repo, os.path.expandvars(os.path.expanduser(val)))
            if opt in ("-c", "--config-env") and val:
                key = val.split("=", 1)[0]
                if HOOK_KEY.match(key):
                    raise Deny(f"git {opt} {key} changes the git hooks")
            i += 1
        if i >= len(args):
            return
        sub, rest = args[i], args[i + 1:]
        if sub == "config":
            self.config(rest)
            return
        check_no_verify(sub, rest)
        if sub == "switch" or (sub == "checkout" and "--" not in rest):  # `checkout -- f`: a file
            self.switched = True  # later commands may run on another branch: can't tell
        elif sub == "push":
            self.push(rest, repo)
        elif self.switched:
            return
        elif sub in COMMITTING and not {"--abort", "--quit"} & set(rest):
            branch = branch_of(repo)
            if branch and PROTECTED.match(branch):
                self.asks.append(f"git {sub} while on {branch}")

    def config(self, rest):
        flags, words, skip = set(), [], False
        for a in rest:
            if skip:
                skip = False
            elif a in CONFIG_VALUE_OPTS:
                skip = True
            elif a.startswith("-"):
                flags.add(a.split("=", 1)[0])
            else:
                words.append(a)
        action = words[0] if words and words[0] in CONFIG_ACTIONS else None
        if flags & CONFIG_READ_FLAGS or action in ("get", "list"):
            return
        keys = words[1:] if action else words
        key = keys[0].lower() if keys else ""
        if HOOK_KEY.match(key) and (action or flags & CONFIG_WRITE_FLAGS or len(keys) > 1):
            raise Deny(f"git config {key} changes the git hooks")
        if (flags | {action}) & SECTION_OPS and (key in ("hook", "core") or key.startswith("hook.")):
            raise Deny(f"git config section {key} holds the git hook settings")

    def push(self, rest, repo):
        positional, skip = [], False
        for a in rest:
            if skip:
                skip = False
            elif a in PUSH_VALUE_OPTS:
                skip = True
            elif a == "--force":
                raise Deny("force push; use --force-with-lease on your own branch if you must")
            elif a in ("--delete", "--mirror", "--prune"):
                raise Deny(f"git push {a} deletes remote branches")
            elif re.match(r"^-[^-]", a):
                bundle = a[1:].split("o", 1)[0]  # after -o, the rest of the word is its value
                if "f" in bundle:
                    raise Deny("force push; use --force-with-lease on your own branch if you must")
                if "d" in bundle:
                    raise Deny(f"git push {a} deletes remote branches")
            elif not a.startswith("-"):
                positional.append(a)
        for spec in positional[1:]:
            if spec.startswith("+"):
                raise Deny(f"force push of {spec}")
            if spec.startswith(":") and len(spec) > 1:
                raise Deny(f"git push {spec} deletes a remote branch")
            dst = dest_of(spec)
            if dst in ("HEAD", "@") and not self.switched:
                dst = branch_of(repo) or ""
            if PROTECTED.match(dst):
                self.asks.append(f"push to protected branch {dst}")
        if len(positional) < 2 and not self.switched:
            branch = branch_of(repo)
            if branch and PROTECTED.match(branch):
                self.asks.append(f"push from protected branch {branch}")


def gitkraken(tool, ti, scan):
    repo = next((ti[k] for k in ("directory", "repository", "path", "repo")
                 if isinstance(ti.get(k), str)), scan.cwd)
    keys = {re.sub(r"[^a-z]", "", k.lower()): v for k, v in ti.items()}
    branch = branch_of(repo)
    if tool.endswith("git_commit"):
        if keys.get("noverify") in (True, "true") or keys.get("verify") in (False, "false"):
            raise Deny("GitKraken commit with no-verify skips the git hooks")
        if branch and PROTECTED.match(branch):
            scan.asks.append(f"commit while on {branch}")
    elif tool.endswith("git_push"):
        if any("force" in k and v for k, v in keys.items()):
            raise Deny("force push via GitKraken")
        named = [v for k, v in keys.items() if k in ("branch", "ref", "refspec", "remotebranch", "target")]
        for b in named + [branch]:
            if isinstance(b, str) and PROTECTED.match(dest_of(b)):
                scan.asks.append(f"GitKraken push involving {dest_of(b)}")


def main():
    data = json.load(sys.stdin)
    tool, ti = data.get("tool_name", ""), data.get("tool_input") or {}
    scan = Scan(data.get("cwd") or os.getcwd())
    try:
        if tool == "Bash":
            command = ti.get("command", "")
            if "git" not in command.lower():
                return 0
            try:
                scan.text(command)
            except ValueError:  # unbalanced quotes: can't tell, so allow
                return 0
        elif tool.startswith("mcp__GitKraken__git_"):
            gitkraken(tool, ti, scan)
    except Deny as e:
        print(f"git-push-guard: {e}. Ask the user if this is really needed.", file=sys.stderr)
        return DENY_EXIT
    if scan.asks:
        why = "; ".join(dict.fromkeys(scan.asks))
        print(json.dumps({"hookSpecificOutput": {
            "hookEventName": "PreToolUse", "permissionDecision": "ask",
            "permissionDecisionReason": f"git-push-guard: {why}. git-guard blocks it unless the "
                                        f"command starts with {OVERRIDE}=<branch>."}}))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:  # fail open: the git-side guard still runs
        sys.exit(0)
