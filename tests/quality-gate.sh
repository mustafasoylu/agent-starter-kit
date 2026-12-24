#!/usr/bin/env bash
# Checks quality-gate.sh (Stop check + PostToolUse mark) against throwaway repos under a
# temp HOME: trusted roots (~/Code, ~/.paseo/worktrees), git-status discovery, group
# folders, worktrees resolving to the main repo's gate key, never passing silently, one
# block then "still failing", docs-only changes, no repo program run by hook-side git,
# repo-rules gates found in installed skill folders, the security gate running first.
# No network; the repo-rules gates are tiny scripts that leave a sentinel file when they run,
# and the security gate is a passing stub (QUALITY_GATE_SECURITY_GATE) unless a test sets one.
# shellcheck disable=SC2016
set -u
cd "$(dirname "$0")/.." || exit 1
gate=$(pwd -P)/packages/guards/.apm/hooks/scripts/quality-gate.sh
made=$(mktemp -d "${TMPDIR:-/tmp}/base-quality-gate.XXXXXX") && [ -n "$made" ] || exit 1
T=$(cd "$made" && pwd -P) || exit 1
trap 'rm -rf "${T:?}"' EXIT
fails=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

: >"$T/gitconfig"
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE QUALITY_GATE_TRUSTED QUALITY_GATE_REMAINING
export HOME="$T/home" TMPDIR="$T/tmp"
export QUALITY_GATE_TRUSTED="$HOME/Code:$HOME/.paseo/worktrees"
export QUALITY_GATE_STATE="$T/state" REPO_RULES="$T/rules"
# A passing stub security gate unless a test sets one: the real one would run gitleaks.
printf 'exit 0\n' >"$T/sec-ok.sh"
export QUALITY_GATE_SECURITY_GATE="$T/sec-ok.sh"
SENT="$T/sentinel"
mkdir -p "$HOME/Code" "$HOME/.paseo/worktrees" "$TMPDIR" "$SENT" "$REPO_RULES"
G() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }

mkrepo() { # dir: a repo with one commit
  mkdir -p "$1" && G init -q -b feature/t "$1" && echo a >"$1/a.txt" && G -C "$1" add -A && G -C "$1" commit -qm base
}
rule() { # key, body: a repo-rules gate; leaves $SENT/<key>.<basename of the run folder>
  mkdir -p "$REPO_RULES/$1"
  printf 'touch "%s/%s.$(basename "$PWD")"\n%s\n' "$SENT" "$1" "$2" >"$REPO_RULES/$1/quality-gate"
}
out="" rc=0
stop() { # cwd [extra json]: run the Stop check
  local x=${2:-}; [ -n "$x" ] || x='{}'
  out=$(jq -cn --arg d "$1" --arg s "${SID:-s1}" --argjson x "$x" '{session_id: $s, cwd: $d, hook_event_name: "Stop"} + $x' |
    bash "$gate" check 2>"$T/stderr"); rc=$?
}
sentinels() { ls "$SENT" 2>/dev/null | tr '\n' ' '; }
has() { # name, text, fixed string
  if grep -qF -- "$3" <<<"$2"; then pass "$1"; else fail "$1 (no '$3' in: $2)"; fi
}
lacks() {
  if grep -qF -- "$3" <<<"$2"; then fail "$1 (found '$3' in: $2)"; else pass "$1"; fi
}
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', wanted '$3')"; fi; }
reset() { rm -rf "$SENT" "$T/state"; mkdir -p "$SENT"; }

# 1. A changed repo under ~/Code with a failing check blocks (decision block, pruned output).
reset
mkrepo "$HOME/Code/proj"; rule Code-proj 'echo "boom: lint failed"; exit 1'
echo change >>"$HOME/Code/proj/a.txt"
stop "$HOME/Code/proj"
eq "failing check: exit 0 with a JSON block" "$rc" 0
eq "failing check: decision is block" "$(jq -r .decision <<<"$out")" block
has "failing check: reason carries the output" "$(jq -r .reason <<<"$out")" "boom: lint failed"
has "failing check: systemMessage names the repo" "$(jq -r .systemMessage <<<"$out")" "$HOME/Code/proj"
eq "failing check: the gate ran" "$(sentinels)" "Code-proj.proj "

# 2. A second stop while still failing does not block, and says so.
stop "$HOME/Code/proj" '{"stop_hook_active": true}'
eq "still failing: exit 0" "$rc" 0
eq "still failing: no decision" "$(jq -r '.decision // "none"' <<<"$out")" none
has "still failing: systemMessage" "$(jq -r .systemMessage <<<"$out")" "still failing: $HOME/Code/proj"

# 3. A clean repo, or only docs changes, runs nothing and says nothing.
reset
G -C "$HOME/Code/proj" checkout -q -- a.txt
stop "$HOME/Code/proj"
eq "clean repo: silent" "$out" ""
eq "clean repo: no gate ran" "$(sentinels)" ""
echo '# notes' >"$HOME/Code/proj/README.md"; mkdir -p "$HOME/Code/proj/docs"; echo x >"$HOME/Code/proj/docs/guide.txt"
stop "$HOME/Code/proj"
eq "docs-only change: silent" "$out" ""
eq "docs-only change: no gate ran" "$(sentinels)" ""
rm -rf "$HOME/Code/proj/README.md" "$HOME/Code/proj/docs"

# 4. A changed repo outside the trusted roots: not checked, and none of its scripts run.
reset
mkrepo "$T/elsewhere/ext"
printf 'check:\n\ttouch "%s/make-ran"\n' "$SENT" >"$T/elsewhere/ext/Makefile"
G -C "$T/elsewhere/ext" add -A && G -C "$T/elsewhere/ext" commit -qm mk && echo c >>"$T/elsewhere/ext/a.txt"
stop "$T/elsewhere/ext"
eq "outside trusted roots: exit 0" "$rc" 0
has "outside trusted roots: not checked, with reason" "$(jq -r .systemMessage <<<"$out")" "not checked: $T/elsewhere/ext (outside trusted roots)"
eq "outside trusted roots: its Makefile did not run" "$(sentinels)" ""
# Without the variable, trust comes from the file, and without the file nothing is trusted.
(unset QUALITY_GATE_TRUSTED; stop "$T/elsewhere/ext"; [ -z "$(sentinels)" ]) \
  && pass "no trusted-folders file: nothing runs" || fail "no trusted-folders file: something ran"
if command -v make >/dev/null; then
  mkdir -p "$HOME/.config/agent-kit"; echo "$T/elsewhere" >"$HOME/.config/agent-kit/trusted-folders"
  (unset QUALITY_GATE_TRUSTED; stop "$T/elsewhere/ext"; [ "$(sentinels)" = "make-ran " ]) \
    && pass "trusted-folders file: the Makefile check ran" || fail "trusted-folders file: not used"
  rm "$HOME/.config/agent-kit/trusted-folders"
fi
# The override moves the trust.
QUALITY_GATE_TRUSTED="$T/elsewhere" stop "$T/elsewhere/ext"
if command -v make >/dev/null; then
  eq "QUALITY_GATE_TRUSTED override: the Makefile check ran" "$(sentinels)" "make-ran "
else
  echo "SKIP QUALITY_GATE_TRUSTED override: make is not installed, so the Makefile check can't run"
fi

# 5. A changed repo with no check found is named, not passed.
reset
mkrepo "$HOME/Code/nocheck"; echo c >>"$HOME/Code/nocheck/a.txt"
stop "$HOME/Code/nocheck"
has "no check found: not checked" "$(jq -r .systemMessage <<<"$out")" "not checked: $HOME/Code/nocheck (no check found)"

# 6. Group folder (cwd not a repo): only the changed child repo is checked.
reset
mkdir -p "$HOME/Code/group"
mkrepo "$HOME/Code/group/a"; mkrepo "$HOME/Code/group/b"
mkdir -p "$HOME/Code/group/a/node_modules/dep"; mkrepo "$HOME/Code/group/a/node_modules/dep/pkg"
rule Code-group-a 'exit 0'; rule Code-group-b 'exit 0'
echo c >>"$HOME/Code/group/a/a.txt"; echo c >>"$HOME/Code/group/a/node_modules/dep/pkg/a.txt"
stop "$HOME/Code/group"
eq "group folder: only the changed repo ran" "$(sentinels)" "Code-group-a.a "
eq "group folder: all passed, silent" "$out" ""
reset
echo c >>"$HOME/Code/group/b/a.txt"; rule Code-group-b 'echo b-broke; exit 1'
stop "$HOME/Code/group"
has "group folder: the failing child blocks" "$(jq -r .reason <<<"$out")" "b-broke"
eq "group folder: both changed repos ran" "$(sentinels)" "Code-group-a.a Code-group-b.b "

# 7. A Paseo-style worktree outside the main repo's folder resolves to the main repo's gate.
reset
mkrepo "$HOME/Code/wtmain"; rule Code-wtmain 'echo wt-broke; exit 1'
G -C "$HOME/Code/wtmain" worktree add -q -b feature/wt "$HOME/.paseo/worktrees/abc123/wtmain-wt" >/dev/null 2>&1
echo c >>"$HOME/.paseo/worktrees/abc123/wtmain-wt/a.txt"
stop "$HOME/.paseo/worktrees/abc123/wtmain-wt"
eq "paseo worktree: blocks via the main repo's gate" "$(jq -r .decision <<<"$out")" block
has "paseo worktree: gate ran in the worktree" "$(sentinels)" "Code-wtmain.wtmain-wt"
# ... and a group folder of paseo worktrees is found too.
reset
stop "$HOME/.paseo/worktrees/abc123"
has "paseo group folder: worktree found" "$(sentinels)" "Code-wtmain.wtmain-wt"

# 8. Edits by anyone count: no mark needed. A commit made after a mark still gets checked.
reset
mkrepo "$HOME/Code/marked"; rule Code-marked 'echo mk-broke; exit 1'
echo c >>"$HOME/Code/marked/a.txt"
jq -cn --arg f "$HOME/Code/marked/a.txt" --arg d "$HOME/Code/marked" '{session_id: "m1", cwd: $d, tool_input: {file_path: $f}}' | bash "$gate" mark
G -C "$HOME/Code/marked" commit -qam work
SID=m1 stop "$HOME/Code"
eq "commit after a mark: still checked (cwd is a group folder)" "$(jq -r .decision <<<"$out")" block
unset SID

# 8b. The session id names the state files, made safe the same way on GNU and BSD tr.
reset
mkrepo "$HOME/Code/sidname"
sid_err=$(jq -cn --arg f "$HOME/Code/sidname/a.txt" --arg d "$HOME/Code/sidname" '{session_id: "a b/c.d-e", cwd: $d, tool_input: {file_path: $f}}' | bash "$gate" mark 2>&1 >/dev/null)
eq "session id with odd characters: no errors" "$sid_err" ""
eq "session id with odd characters: own marker" "$(cd "$T/state" 2>/dev/null && ls dirty-* 2>/dev/null)" "dirty-a_b_c.d-e"

# 9. No repo program runs in hook-side git: a clean filter on a racy index entry stays unrun.
reset
mkrepo "$HOME/Code/filt"; rule Code-filt 'exit 0'
(cd "$HOME/Code/filt" && G config filter.spy.clean "touch '$T/filter-ran'; cat" &&
  echo '* filter=spy' >.gitattributes && echo a >racy && G add racy .gitattributes &&
  touch -r racy .git/index && rm -f "$T/filter-ran" && echo c >>a.txt)
stop "$HOME/Code/filt"
if [ -e "$T/filter-ran" ]; then fail "hook-side git runs no clean filter"; else pass "hook-side git runs no clean filter"; fi
eq "filter repo: its change was still seen" "$(sentinels)" "Code-filt.filt "
G -C "$HOME/Code/filt" diff-files >/dev/null 2>&1 # plain git does run the filter on the racy entry
if [ -e "$T/filter-ran" ]; then pass "filter spy fires under plain git"; else fail "filter spy fires under plain git"; fi

# 10. Timeout and skipped-for-time are reported as not checked, never a failure.
reset
mkrepo "$HOME/Code/slow"; rule Code-slow 'sleep 30'
echo c >>"$HOME/Code/slow/a.txt"
QUALITY_GATE_DEADLINE=2 QUALITY_GATE_MIN_LEFT=1 stop "$HOME/Code/slow"
has "timed out: not checked" "$(jq -r .systemMessage <<<"$out")" "not checked: $HOME/Code/slow (timed out"
eq "timed out: not a block" "$(jq -r '.decision // "none"' <<<"$out")" none
QUALITY_GATE_DEADLINE=10 QUALITY_GATE_MIN_LEFT=30 stop "$HOME/Code/slow"
has "no time left: not checked" "$(jq -r .systemMessage <<<"$out")" "not checked: $HOME/Code/slow (skipped for time"

# 11. A check printing QUALITY-GATE-SKIPPED is named.
reset
mkrepo "$HOME/Code/skipper"; rule Code-skipper 'echo "QUALITY-GATE-SKIPPED: lock busy"'
echo c >>"$HOME/Code/skipper/a.txt"
stop "$HOME/Code/skipper"
has "QUALITY-GATE-SKIPPED: not checked with the note" "$(jq -r .systemMessage <<<"$out")" "not checked: $HOME/Code/skipper (skipped: lock busy)"

# 12. Input it does not recognise: exit 0, no output.
out=$(printf 'not json at all' | bash "$gate" check 2>&1); rc=$?
eq "non-JSON input: exit 0" "$rc" 0
eq "non-JSON input: no output" "$out" ""
out=$(printf '[]' | bash "$gate" check 2>&1); rc=$?
eq "JSON that is not an object: exit 0, silent" "$rc$out" 0

# 13. Without REPO_RULES the gate is found in an installed skill: ~/.claude/skills first,
# then ~/.agents/skills (Codex-only installs).
reset
skillrule() { # skills folder, key, body
  mkdir -p "$1/repo-rules/$2"
  printf 'touch "%s/%s.$(basename "$PWD")"\n%s\n' "$SENT" "$2" "$3" >"$1/repo-rules/$2/quality-gate"
}
mkrepo "$HOME/Code/skilled"; echo c >>"$HOME/Code/skilled/a.txt"
skillrule "$HOME/.claude/skills/my-gates" Code-skilled 'echo from-claude-skill; exit 1'
skillrule "$HOME/.agents/skills/my-gates" Code-skilled 'echo from-agents-skill; exit 1'
REPO_RULES='' stop "$HOME/Code/skilled"
has "skill folder gate: found and run" "$(jq -r .reason <<<"$out")" "from-claude-skill"
lacks "skill folder gate: ~/.claude/skills wins" "$(jq -r .reason <<<"$out")" "from-agents-skill"
rm -rf "$HOME/.claude/skills/my-gates"
reset
REPO_RULES='' stop "$HOME/Code/skilled"
has "skill folder gate: ~/.agents/skills when Claude's is missing" "$(jq -r .reason <<<"$out")" "from-agents-skill"
rm -rf "$HOME/.agents/skills/my-gates"
reset
REPO_RULES='' stop "$HOME/Code/skilled"
has "skill folder gate: none installed, not checked" "$(jq -r .systemMessage <<<"$out")" "not checked: $HOME/Code/skilled (no check found)"
# A gate in a skill folder also gates a root outside the trusted prefixes (as REPO_RULES did).
reset
mkrepo "$T/elsewhere/gated"; echo c >>"$T/elsewhere/gated/a.txt"
key="$T/elsewhere/gated"; key=${key//\//-} # not under $HOME: the whole path
skillrule "$HOME/.claude/skills/my-gates" "$key" 'exit 0'
REPO_RULES='' stop "$T/elsewhere/gated"
eq "skill folder gate: outside home, key is the full path" "$(sentinels)" "$key.gated "
rm -rf "$HOME/.claude/skills/my-gates"

# 14. The security gate runs first, in every gated repo, and a failing one blocks.
reset
printf 'echo sec >>"%s/order"; %s\n' "$T" 'exit 0' >"$T/secgate.sh"
mkrepo "$HOME/Code/secured"; rule Code-secured "echo gate >>'$T/order'"
echo c >>"$HOME/Code/secured/a.txt"; rm -f "$T/order" "$T/state/timings.tsv"
QUALITY_GATE_SECURITY_GATE="$T/secgate.sh" stop "$HOME/Code/secured"
eq "security gate: runs before the repo's gate" "$(tr '\n' ' ' <"$T/order")" "sec gate "
eq "security gate: passing, silent" "$out" ""
has "security gate: timed as the security gate" "$(cut -f4 "$T/state/timings.tsv" | sort -u | tr '\n' ' ')" "security gate"
has "repo-rules gate: timed as the repo-rules gate" "$(cut -f4 "$T/state/timings.tsv" | sort -u | tr '\n' ' ')" "repo-rules gate"
printf 'echo "leak found"; exit 1\n' >"$T/secgate.sh"
reset; rm -f "$T/order"
QUALITY_GATE_SECURITY_GATE="$T/secgate.sh" stop "$HOME/Code/secured"
eq "security gate failing: blocks" "$(jq -r .decision <<<"$out")" block
has "security gate failing: reason carries its output" "$(jq -r .reason <<<"$out")" "leak found"
eq "security gate failing: the repo's gate did not run" "$(cat "$T/order" 2>/dev/null)" ""
# Only the security gate is no check of the repo's own.
reset
mkrepo "$HOME/Code/seconly"; echo c >>"$HOME/Code/seconly/a.txt"
printf 'exit 0\n' >"$T/secgate.sh"
QUALITY_GATE_SECURITY_GATE="$T/secgate.sh" stop "$HOME/Code/seconly"
has "security gate alone: still not checked" "$(jq -r .systemMessage <<<"$out")" "not checked: $HOME/Code/seconly (no check found)"

# 15. By default the security gate is the one deployed next to quality-gate.sh.
reset
mkdir -p "$T/deployed"
cp "$gate" "$(dirname "$gate")/prune-output.sh" "$T/deployed/"
printf 'touch "%s/sibling-security-gate"\n' "$SENT" >"$T/deployed/security-gate.sh"
out=$(jq -cn --arg d "$HOME/Code/secured" '{session_id: "d1", cwd: $d}' |
  env -u QUALITY_GATE_SECURITY_GATE bash "$T/deployed/quality-gate.sh" check 2>/dev/null)
has "default security gate: the sibling script ran" "$(sentinels)" "sibling-security-gate"
# ... also when the hook is called by a relative path and CDPATH leads elsewhere first.
reset
mkdir -p "$T/decoy/deployed"
printf 'touch "%s/decoy-security-gate"\n' "$SENT" >"$T/decoy/deployed/security-gate.sh"
out=$(cd "$T" && jq -cn --arg d "$HOME/Code/secured" '{session_id: "d2", cwd: $d}' |
  CDPATH="$T/decoy" env -u QUALITY_GATE_SECURITY_GATE bash deployed/quality-gate.sh check 2>/dev/null)
has "relative hook path with CDPATH: the real sibling ran" "$(sentinels)" "sibling-security-gate"
lacks "relative hook path with CDPATH: the decoy did not" "$(sentinels)" "decoy-security-gate"

# 16. A skill gate reached through a symlink (a skill linked to a dev checkout) never runs.
reset
mkrepo "$HOME/Code/linked"; echo c >>"$HOME/Code/linked/a.txt"
skillrule "$T/devcheckout/my-gates" Code-linked 'echo from-linked-skill; exit 1'
mkdir -p "$HOME/.claude/skills" && ln -s "$T/devcheckout/my-gates" "$HOME/.claude/skills/my-gates"
REPO_RULES='' stop "$HOME/Code/linked"
eq "linked skill folder: its gate did not run" "$(sentinels)" ""
has "linked skill folder: not checked" "$(jq -r .systemMessage <<<"$out")" "not checked: $HOME/Code/linked (no check found)"
rm "$HOME/.claude/skills/my-gates"
mkdir -p "$HOME/.claude/skills/my-gates/repo-rules/Code-linked"
ln -s "$T/devcheckout/my-gates/repo-rules/Code-linked/quality-gate" "$HOME/.claude/skills/my-gates/repo-rules/Code-linked/quality-gate"
reset
REPO_RULES='' stop "$HOME/Code/linked"
eq "linked gate file: did not run" "$(sentinels)" ""
rm -rf "$HOME/.claude/skills/my-gates"
# ... nor through a linked skills root.
mv "$HOME/.claude/skills" "$T/skills-away"
mkdir -p "$T/devroot" && cp -R "$T/devcheckout/my-gates" "$T/devroot/" && ln -s "$T/devroot" "$HOME/.claude/skills"
reset
REPO_RULES='' stop "$HOME/Code/linked"
eq "linked skills root: its gate did not run" "$(sentinels)" ""
rm "$HOME/.claude/skills" && mv "$T/skills-away" "$HOME/.claude/skills"

# 17. Gate paths with quotes or spaces still run (no shell source built from paths).
reset
mkrepo "$HOME/Code/quoted"; echo c >>"$HOME/Code/quoted/a.txt"
skillrule "$HOME/.claude/skills/it's gates" Code-quoted 'exit 0'
printf 'echo sec >>"%s/order"\n' "$T" >"$T/sec it's.sh"; rm -f "$T/order"
REPO_RULES='' QUALITY_GATE_SECURITY_GATE="$T/sec it's.sh" stop "$HOME/Code/quoted"
eq "quoted paths: the gate ran" "$(sentinels)" "Code-quoted.quoted "
eq "quoted paths: the security gate ran" "$(cat "$T/order" 2>/dev/null)" "sec"
eq "quoted paths: silent" "$out" ""
rm -rf "$HOME/.claude/skills/it's gates"

# 18. A missing security gate is reported, and the repo's own checks still run.
reset
QUALITY_GATE_SECURITY_GATE="$T/no-security-gate" stop "$HOME/Code/skipper"
has "missing security gate: reported" "$(jq -r .systemMessage <<<"$out")" "security gate missing: $T/no-security-gate"
has "missing security gate: the repo's gate still ran" "$(sentinels)" "Code-skipper.skipper"

# 19. package.json with only a check script runs it, security gate or not.
reset
mkrepo "$HOME/Code/npmcheck"
printf '{"scripts":{"check":"touch %s/npm-check-ran"}}\n' "$SENT" >"$HOME/Code/npmcheck/package.json"
if command -v npm >/dev/null; then
  stop "$HOME/Code/npmcheck"
  eq "package.json check only: ran next to the security gate" "$(sentinels)" "npm-check-ran "
else
  echo "SKIP package.json check only: npm is not installed"
fi

echo
if [ "$fails" -eq 0 ]; then echo "all passed"; else echo "$fails failed"; fi
[ "$fails" -eq 0 ]
