#!/usr/bin/env bash
# PreToolUse guard (Bash, mcp__GitKraken__git_commit): before Claude commits, run Semgrep's
# registry rules (p/default) on what the commit adds and block it (exit 2, findings on
# stderr) when the change introduces a security finding. Only new findings count
# (--baseline-commit HEAD: anything already at HEAD is ignored), only category "security",
# and not INFO/LOW. About 3-10 s per commit; never runs at Stop.
# Commit detection: `git ... commit` where git is in command position: segment start
# (after `;`, `&&`, `||`, `|`, `(`, `)` or a newline), after VAR=val, env/nice (and their
# options), command/exec/time/nohup/builtin, or if/then/else/elif/do/while/until/{/!.
# `cd`/`pushd` and `git -C` set the repo; a target that can't be resolved ($(...), a
# variable set in the command) keeps the current dir. Heredoc bodies are ignored as data.
# A command that mentions git and commit but can't be parsed is checked from the cwd.
# Misses, which commit unscanned: aliases, bash -c '...', bash <<EOF scripts, --git-dir,
# env -S, sudo/xargs/time -p prefixes, git commit inside "$(...)" or backticks. Only
# `git commit` is checked: merge, cherry-pick, revert and rebase --continue are not (the
# reviewer's Semgrep pass covers the reviewed diff either way).
# Fails open: no semgrep, no network, scan over SEMGREP_GUARD_LIMIT s (default 45, under
# the hook's 60 s timeout), or a repo outside QUALITY_GATE_TRUSTED (default: ~/.config/agent-kit/trusted-folders)
# -> the commit goes ahead, with a note to the user when the scan itself failed or
# timed out.
# False positive: a `nosemgrep: <rule-id>` comment on that line, with the reason, named in
# the hand-over so the user and the reviewer see it.
set -u
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin" # Homebrew (macOS), uv tool (Linux)
# Hook-side git (and Semgrep's) never runs core.fsmonitor from the repo's config.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.fsmonitor GIT_CONFIG_VALUE_0=false
input=$(cat)
tool=$(printf '%s' "$input" | jq -r '.tool_name // empty')
cwd=$(printf '%s' "$input" | jq -r '.cwd // empty')

# Repo dir of the commit, or nothing when this call doesn't commit.
if [ "$tool" = Bash ]; then
  dir=$(printf '%s' "$input" | jq -r '.tool_input.command // empty' | python3 -I -c '
import os, re, shlex, sys
cwd, text = sys.argv[1], sys.stdin.read()
if not re.search(r"\bgit\b.*\bcommit\b", text, re.S):
    sys.exit(0)
def path(base, p):
    # A target this parser cannot resolve ($(...), backticks, a variable set inside the
    # command) keeps the current dir: scanning that repo beats skipping the scan.
    q = os.path.expanduser(os.path.expandvars(p))
    if "$" in q or "`" in q:
        return base
    q = os.path.join(base, q)
    return q if os.path.isdir(q) else base
# Heredoc bodies are data, not commands: drop them (keeping `<<EOF` and the rest of that
# line) so prose with apostrophes neither breaks parsing nor reads as a git command.
text = re.sub(r"<<-?\s*([\x27\"]?)(\w+)\1([^\n]*)\n.*?\n[ \t]*\2[ \t]*(?=\n|$)", r"<<\2\3", text, flags=re.S)
text = text.replace("\\\n", " ")  # backslash-newline continues the line, as in the shell
if not re.search(r"\bgit\b.*\bcommit\b", text, re.S):
    sys.exit(0)
try:
    # A newline separates commands like `;` does, so it is punctuation, not whitespace.
    # shlex swallows the newline that ends a `# comment`: the extra `;` after each newline
    # keeps that line break a separator.
    lex = shlex.shlex(text.replace("\n", "\n;"), posix=True, punctuation_chars=";&|()\n")
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    toks = list(lex)
except ValueError:
    print(cwd); sys.exit(0)  # mentions git and commit, cannot parse: check the cwd
SEP = set(";&|()\n")
PREFIX = {"env", "command", "exec", "time", "nohup", "nice", "builtin",
          "if", "then", "else", "elif", "do", "while", "until", "{", "!"}
here, i, n = cwd, 0, len(toks)
while i < n:
    t = toks[i]
    if t and set(t) <= SEP:
        i += 1; continue
    # Start of a segment: skip assignments, prefix commands and their options
    # (env -i, nice -n 5).
    while i < n and (re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", toks[i]) or toks[i] in PREFIX):
        p = toks[i]; i += 1
        if p in ("env", "nice"):
            while i < n and toks[i].startswith("-"):
                i += 2 if toks[i] in ("-n", "-u") else 1
    if i >= n:
        break
    t = toks[i]
    if t in ("cd", "pushd"):
        j = i + 1
        while j < n and toks[j] in ("--", "-P", "-L", "-e", "-@"):
            j += 1
        if j < n and not set(toks[j]) <= SEP:
            here = path(here, toks[j])
    elif os.path.basename(t) == "git":
        d, j = here, i + 1
        while j < n and toks[j].startswith("-"):
            if toks[j] == "-C" and j + 1 < n:
                d = path(d, toks[j + 1]); j += 2
            elif toks[j] == "-c" and j + 1 < n:
                j += 2
            else:
                j += 1
        if j < n and toks[j] == "commit":
            print(d); sys.exit(0)
    # Skip to the end of this segment.
    while i < n and not (toks[i] and set(toks[i]) <= SEP):
        i += 1
' "${cwd:-.}")
elif [ "$tool" = mcp__GitKraken__git_commit ]; then
  dir=$(printf '%s' "$input" | jq -r '.tool_input.directory // empty')
  [ -z "$dir" ] && dir=$cwd
else
  exit 0
fi
[ -n "$dir" ] && [ -d "$dir" ] || exit 0
root=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || exit 0
git -C "$root" rev-parse -q --verify HEAD >/dev/null || exit 0

trusted=0
IFS=: read -r -a prefixes <<< "${QUALITY_GATE_TRUSTED:-$(cat "$HOME/.config/agent-kit/trusted-folders" 2>/dev/null)}"
for p in ${prefixes[@]+"${prefixes[@]}"}; do
  [ -d "$p" ] && case "$root/" in "$(cd "$p" && pwd -P)"/*) trusted=1 ;; esac
done
[ "$trusted" = 1 ] || exit 0

note() { jq -n --arg m "Semgrep commit check skipped: $1" '{systemMessage: $m}'; exit 0; }
command -v semgrep >/dev/null || note "semgrep is not installed (brew install semgrep, or uv tool install semgrep)."
out=$(mktemp "${TMPDIR:-/tmp}/semgrep-commit.XXXXXX") || exit 0
trap 'rm -f "$out" "$out.err" "$out.idx"' EXIT
cd "$root" || exit 0
# Semgrep's baseline mode sees only staged changes, and this hook runs before `git add` /
# `commit -a` stage anything: stage all uncommitted work into a copy of the index (the
# real one is never touched) and point git, and so Semgrep, at that copy.
idx=$(git rev-parse --path-format=absolute --git-path index)
[ -f "$idx" ] && cp "$idx" "$out.idx"
GIT_INDEX_FILE="$out.idx" git add -A 2>/dev/null || note "could not stage a copy of the index."
# Own time limit, below the hook's 60 s: Semgrep runs in its own process group, TERMed
# (KILLed 3 s later) when the limit is up; exit 124 = timed out.
limit=${SEMGREP_GUARD_LIMIT:-45}
case $limit in ''|*[!0-9]*|0) limit=45 ;; esac
GIT_INDEX_FILE="$out.idx" perl -e '
  my $t = shift; my $p = fork; defined $p or exit 125;
  if (!$p) { setpgrp(0, 0); exec @ARGV or exit 127 }
  $SIG{ALRM} = sub { kill "TERM", -$p; sleep 3; kill "KILL", -$p; waitpid($p, 0); exit 124 };
  alarm $t; waitpid($p, 0); exit($? & 127 ? 125 : $? >> 8)' "$limit" \
  semgrep scan --config p/default --metrics=off --quiet --json --baseline-commit HEAD \
  --timeout 20 >"$out" 2>"$out.err"
rc=$?
if [ "$rc" = 124 ]; then
  git worktree prune 2>/dev/null # Semgrep's baseline worktree, if it was cut off mid-way
  note "the scan took over ${limit}s and was stopped."
fi
[ "$rc" -le 1 ] && jq -e '.results' "$out" >/dev/null 2>&1 ||
  note "the scan failed (exit $rc: $(tail -n 1 "$out.err" | cut -c1-200))."

found=$(jq -r '.results[]
  | select(.extra.metadata.category? == "security")
  | select(((.extra.severity // "") | ascii_upcase) as $s | ["INFO", "LOW"] | index($s) | not)
  | "  \(.path):\(.start.line)  [\(.extra.severity // "?")] \(.check_id | split(".") | last)\n    \((.extra.message // "") | gsub("\\s+"; " ") | .[0:300])"' "$out")
if [ -z "$found" ]; then
  # Exit 0 can still hide skipped files (per-file timeout, out of memory, over 1 MB):
  # say so rather than pass silently. Partial parsing is normal and not reported.
  errs=$(jq -r '[.errors[]? | select((.type | tostring) | test("PartialParsing") | not)
    | ((.type | tostring) + " " + ((.path // .spans[0].file // "") | tostring))] | unique | .[0:5] | join(", ")' "$out" 2>/dev/null)
  [ -n "$errs" ] && note "no findings, but some files were not fully scanned ($errs)."
  exit 0
fi
{
  echo "Semgrep: uncommitted work in $root adds security findings. Fix them, then commit again:"
  printf '%s\n' "$found"
  echo "Rules: https://semgrep.dev/r/<rule-id>. A false positive gets a \`nosemgrep: <rule-id>\` comment on that line with the reason; name each one in your hand-over."
} >&2
exit 2
