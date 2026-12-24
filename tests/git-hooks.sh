#!/usr/bin/env bash
# Checks git-push-guard.py (the PreToolUse nudge: denies, asks, fails open) and
# repo-state.sh (SessionStart repo line) and branch-fetch-guard.py.
# Runs in a throwaway folder under $TMPDIR with its own HOME; no network.
# shellcheck disable=SC2016
set -u
cd "$(dirname "$0")/.." || exit 1
made=$(mktemp -d "${TMPDIR:-/tmp}/base-git-hooks.XXXXXX") && [ -n "$made" ] || exit 1
T=$(cd "$made" && pwd -P) || exit 1
trap 'rm -rf "${T:?}"' EXIT
hooks=$(pwd -P)/packages/guards/.apm/hooks/scripts
export HOME="$T/h"
export QUALITY_GATE_TRUSTED="$HOME/Code:$HOME/.paseo/worktrees"
mkdir -p "$HOME"
fails=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
expect() { # name, wanted exit code, actual exit code
  if [ "$3" -eq "$2" ]; then pass "$1"; else fail "$1 (exit $3, wanted $2)"; fi
}

# ---------------------------------------------------------------- git-push-guard.py
guard() { # wanted: 0 (silent), 2 (deny) or ask (permission prompt); command; [cwd]
  local in rc out got
  in=$(jq -cn --arg c "$2" --arg d "${3:-$T}" '{tool_name: "Bash", cwd: $d, tool_input: {command: $c}}')
  out=$(bash "$hooks/git-push-guard.sh" <<<"$in" 2>/dev/null)
  rc=$?
  got=$rc
  if [ "$rc" -eq 0 ] && [ -n "$out" ]; then
    got=$(jq -r '.hookSpecificOutput.permissionDecision // "output"' <<<"$out" 2>/dev/null || echo bad-json)
  fi
  if [ "$got" = "$1" ]; then pass "push guard: \`$2\` -> $1"; else fail "push guard: \`$2\` -> $got, wanted $1"; fi
}
gk() { # wanted exit, tool name, tool_input json
  local rc
  jq -cn --arg t "$2" --arg d "$T" --argjson i "$3" '{tool_name: $t, cwd: $d, tool_input: $i}' |
    bash "$hooks/git-push-guard.sh" >/dev/null 2>&1
  rc=$?
  expect "push guard: $2 $3" "$1" "$rc"
}
# Denied: skipping or switching off the git hooks.
guard 2 'git commit --no-verify -m wip'
guard 2 'git commit -nm wip'
guard 2 'git commit -a -n -m wip'
guard 2 'git push --no-verify origin feature/x'
guard 2 'git merge --no-verify feature/x'
guard 2 'git -c hook.base-guard-pre-push.enabled=false push origin feature/x'
guard 2 'git -c core.hooksPath=/dev/null commit -m x'
guard 2 'git --config-env=core.hooksPath=HP commit -m x'
guard 2 'git config core.hooksPath /tmp/none'
guard 2 'git config --global hook.agent-kit-guard-pre-push.enabled false'
guard 2 'GIT_CONFIG_GLOBAL=/dev/null git commit -m x'
guard 2 'export GIT_CONFIG_PARAMETERS=x'
guard 2 'export GIT_GUARD_ALLOW_PROTECTED=main'
guard 2 'GIT_GUARD_ALLOW_PROTECTED=main; git push origin main'
guard 2 'GIT_GUARD_ALLOW_PROTECTED=main bash deploy.sh'
# Denied: force pushes and remote deletes.
guard 2 'git push --force origin feature/x'
guard 2 'git push -f origin feature/x'
guard 2 'git push origin +feature/x'
guard 2 'git push origin :feature/x'
guard 2 'git push --delete origin feature/x'
# Allowed: the old hook's false alarms, and ordinary work.
guard 0 'git config --get core.hooksPath'
guard 0 "git config --global --get-regexp '^hook'"
guard 0 "cat <<'EOF' > notes.txt
git push --force origin main
git commit --no-verify
EOF"
guard 0 "python3 - <<'PY'
print('git push origin main')
PY"
guard 0 'git config user.name t && git push origin feature/x'
guard 0 'git commit -m "explain why --no-verify is denied"'
guard 0 'git push -u origin feature/x'
guard 0 'git push --force-with-lease origin feature/x'
guard 0 'git log -n 3'
guard 0 'echo "unbalanced; git push --force'
guard 0 'ls -la'
# Asked: a push that names a protected branch, with or without the override.
guard ask 'git push origin main'
guard ask 'git push origin HEAD:development'
guard ask 'git push origin feature/x:refs/heads/release/2.0'
guard ask 'GIT_GUARD_ALLOW_PROTECTED=main git push origin main'
# Asked: committing work while on a protected branch.
GG() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
GG init -q -b main "$T/dm" && GG -C "$T/dm" commit -q --allow-empty -m one
GG init -q -b feature/y "$T/feat" && GG -C "$T/feat" commit -q --allow-empty -m one
GG init -q -b main "$T/fresh"  # new scratch repo, no commits yet
guard ask 'git commit -m fix' "$T/dm"
guard ask 'git merge feature/x' "$T/dm"
guard ask 'git pull' "$T/dm"
guard ask 'git push' "$T/dm"
guard ask 'git push origin' "$T/dm"
guard ask 'cd dm && git commit -m fix'
guard ask "git -C '$T/dm' commit -m fix"
guard ask 'git commit -m first' "$T/fresh"
guard 0 'git merge --abort' "$T/dm"
guard 0 'git commit -m fix' "$T/feat"
guard 0 'git push' "$T/feat"
guard 0 'git status' "$T/fresh"
guard 0 'git commit -m fix' "$T/not-a-repo"
# GitKraken tools.
gk 2 mcp__GitKraken__git_commit '{"directory":"/tmp","message":"x","noVerify":true}'
gk 0 mcp__GitKraken__git_commit '{"directory":"/tmp","message":"x"}'
gk 2 mcp__GitKraken__git_push '{"directory":"/tmp","force":true}'
out=$(jq -cn --arg d "$T/dm" '{tool_name: "mcp__GitKraken__git_commit", cwd: $d, tool_input: {directory: $d, message: "x"}}' |
  bash "$hooks/git-push-guard.sh" 2>/dev/null)
if [ "$(jq -r '.hookSpecificOutput.permissionDecision' <<<"$out" 2>/dev/null)" = ask ]; then
  pass "push guard: GitKraken commit on main asks"
else fail "push guard: GitKraken commit on main asks"; fi
# Fails open: input it can't read lets the command run.
echo 'not json' | bash "$hooks/git-push-guard.sh" >/dev/null 2>&1
expect "push guard: bad input fails open" 0 $?
mkdir -p "$T/lone" && cp "$hooks/git-push-guard.sh" "$T/lone/"
jq -cn '{tool_name: "Bash", tool_input: {command: "git push --force origin x"}}' | bash "$T/lone/git-push-guard.sh" >/dev/null 2>&1
expect "push guard: a missing script fails open" 0 $?
# Review round 1: config actions, heredoc delimiters, comments and newlines, short option
# bundles, push options, --git-dir, child-shell cd, heads/ refs, export +=, -- operands.
guard 2 'git config set core.hooksPath list'
guard 0 'git config core.hooksPath'
guard 2 'git config --unset core.hooksPath'
guard 0 'git config get hook.agent-kit-guard-pre-push.command'
guard 0 "cat <<'END-OF-TEXT' > notes.txt
git push origin main
END-OF-TEXT"
guard ask '# a comment
git push origin main'
guard ask 'git push \
  origin main'
guard 2 'git commit -u -n -m x'
guard 2 "git commit -nm'fix: typo'"
guard 0 "git commit -m'fix: -n typo'"
guard ask 'git push -o ci.skip origin' "$T/dm"
guard 0 'git push --force-with-lease --force-if-includes origin feature/x'
guard ask 'git push origin HEAD:heads/main'
guard 2 'export GIT_GUARD_ALLOW_PROTECTED+=main'
guard 0 'git log -- --no-verify'
GG -C "$T/dm" tag main
guard ask 'git commit -m fix' "$T/dm"
GG -C "$T/dm" tag -d main >/dev/null
# Review round 2: quoted separators, heredoc terminators, option values, hook sections,
# attached -o values, redirects, branch switches, parse-before-judge, matching pushes.
guard 0 "echo ';' git push --force origin topic"
guard 0 "echo 'a | git commit --no-verify'"
guard 0 "cat <<'EOF'
  EOF
git push --force origin main
EOF"
guard 0 "cat <<-EOF
	git push --force origin main
	EOF"
guard 2 'git push origin topic --no-verify'
guard 2 'git config --remove-section hook.agent-kit-guard-pre-push'
guard 2 'git config rename-section hook.agent-kit-guard-pre-push x'
guard 0 'git config --remove-section alias'
guard 0 'git push -odeploy origin topic'
guard ask 'git push origin >push.log' "$T/dm"
guard ask 'git push origin 2>&1' "$T/dm"
guard 0 'git switch -c feature/z && git commit -m fix' "$T/dm"
guard 0 'git switch -c feature/z && git push -u origin feature/z' "$T/dm"
guard 0 'git rebase origin/main' "$T/feat"
guard 0 'git rebase main' "$T/feat"
guard ask 'git push -u origin HEAD' "$T/dm"
guard 0 'git push -u origin HEAD' "$T/feat"
guard ask 'git checkout -- a.txt && git commit -m fix' "$T/dm"
HOME="$T" guard ask 'git -C "$HOME/dm" commit -m fix' "$T/feat"
guard 0 "git push --force origin x; echo 'unterminated"
guard 0 'git push origin :' "$T/feat"
mkdir -p "$T/slow" && printf '#!/bin/sh\nsleep 10\n' >"$T/slow/git" && chmod +x "$T/slow/git"
out=$(jq -cn --arg d "$T/dm" '{tool_name: "Bash", cwd: $d, tool_input: {command: "git commit -m x"}}' |
  PATH="$T/slow:$PATH" bash "$hooks/git-push-guard.sh" 2>/dev/null); rc=$?
if [ "$rc" = 0 ] && [ -z "$out" ]; then pass "push guard: a git that hangs fails open"
else fail "push guard: slow git -> $rc $out"; fi
# Review round 3: fd redirects mid-command, config values after --, empty heredoc delimiter,
# legacy reads whose pattern names an action.
guard 2 'git push origin 2>&1 --delete topic'
guard 2 'git push origin >&2 --force topic'
guard 2 'git push origin &>push.log --delete topic'
guard 0 'git push origin topic 2>&1 | tee push.log' "$T/feat"
guard 0 'git config -- core.hooksPath'
guard 0 "cat <<''
git push --force origin main

echo ok"
guard 2 "cat <<''
x

git push --force origin main"
guard 0 'git config --get-regexp rename-section core'
guard 0 'git config --get-regexp remove-section hook'
guard 2 'git config --unset core.hooksPath'

# ---------------------------------------------------------------- repo-state.sh
: >"$T/gitconfig" # fixture git: no global or system config (the live git-guard blocks commits on main)
G() { GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1 git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c init.defaultBranch=main -c core.hooksPath=/dev/null "$@"; }
state() { # dir: the hook's additionalContext
  jq -cn --arg d "$1" '{cwd: $d, hook_event_name: "SessionStart"}' |
    bash "${hooks/guards/base}/repo-state.sh" 2>/dev/null | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null
}
has() { # name, text, pattern (extended regex)
  if grep -qE "$3" <<<"$2"; then pass "$1"; else fail "$1"; printf '     | %s\n' "$2"; fi
}
G init -q --bare "$T/remote.git"
G clone -q "$T/remote.git" "$T/repo" 2>/dev/null
(cd "$T/repo" && G commit -q --allow-empty -m one && G push -q origin main 2>/dev/null &&
  G checkout -q -b feature/x && G commit -q --allow-empty -m two && G push -q -u origin feature/x 2>/dev/null &&
  G commit -q --allow-empty -m three && echo dirty >tracked && G add tracked && echo new >untracked) >/dev/null 2>&1
out=$(state "$T/repo")
has "repo state names the branch" "$out" 'feature/x'
has "repo state counts ahead and behind" "$out" 'ahead 1, behind 0'
has "repo state counts uncommitted changes" "$out" '1 staged.*1 untracked|1 untracked.*1 staged'
has "repo state is one line" "$(printf '%s' "$out" | wc -l | tr -d ' ')" '^0$'
# Fixture files are backdated before `git add`: a file whose mtime is not older than the
# index's counts as changed (racily clean), and Linux file times are coarse enough for a
# freshly written file to share the index's mtime.
G init -q "$T/chg" && (cd "$T/chg" && echo a >f && echo b >g && touch -t 202001010000 f g && G add f g && G commit -q -m one) >/dev/null 2>&1
has "repo state counts a clean work tree as clean" "$(state "$T/chg")" ' 0 changed'
echo more >>"$T/chg/f"; rm "$T/chg/g"
has "repo state counts an edited and a deleted file" "$(state "$T/chg")" ' 2 changed'
G init -q "$T/mode" && (cd "$T/mode" && echo a >f && touch -t 202001010000 f && G add f && G commit -q -m one) >/dev/null 2>&1
chmod +x "$T/mode/f"
has "repo state counts an executable-bit change" "$(state "$T/mode")" ' 1 changed'
G -C "$T/mode" config core.fileMode false
has "repo state ignores the executable bit with core.fileMode false" "$(state "$T/mode")" ' 0 changed'
G init -q "$T/racy" && (cd "$T/racy" && echo a >f && touch -t 202001010000 f && G add f && G commit -q -m one &&
  touch -t 202001010000 .git/index) >/dev/null 2>&1
has "repo state counts a racily clean file as changed" "$(state "$T/racy")" ' 1 changed'
(cd "$T/repo" && G push -q origin --delete feature/x && G fetch -q --prune) >/dev/null 2>&1
has "repo state flags a deleted upstream" "$(state "$T/repo")" 'upstream origin/feature/x is gone'
# Hooks run outside the sandbox: the repo's clean filter must not run, even for a racily
# clean entry (index mtime == file mtime, so git would hash the file through the filter).
(cd "$T/repo" && G config filter.spy.clean "touch '$T/filter-ran'; cat" &&
  echo '* filter=spy' >.gitattributes && echo a >racy && G add racy .gitattributes &&
  touch -r racy .git/index && rm -f "$T/filter-ran") >/dev/null 2>&1
has "repo state still reports with a filter configured" "$(state "$T/repo")" 'staged, [0-9]+ changed'
if [ -e "$T/filter-ran" ]; then fail "repo state runs no clean filter"; else pass "repo state runs no clean filter"; fi
G -C "$T/repo" diff-files >/dev/null 2>&1 # the racy entry makes plain git run the filter
if [ -e "$T/filter-ran" ]; then pass "racy fixture's filter spy fires"; else fail "racy fixture's filter spy fires"; fi
# ... and must not lazy-fetch a missing object of a partial clone (transport spy).
G init -q "$T/src" && (cd "$T/src" && echo x >f && G add f && G commit -q -m one) >/dev/null 2>&1
G clone -q --no-local "$T/src" "$T/partial" >/dev/null 2>&1
(cd "$T/partial" && G config remote.origin.promisor true && G config extensions.partialClone origin &&
  G config remote.origin.uploadpack "touch '$T/fetch-ran'; false" &&
  tree=$(G rev-parse 'HEAD^{tree}') && G repack -q -a -d && G cat-file tree "$tree" >/dev/null &&
  mkdir "$T/packs" && mv .git/objects/pack/* "$T/packs/" && for p in "$T"/packs/*.pack; do G unpack-objects -q <"$p"; done &&
  rm -f ".git/objects/${tree:0:2}/${tree:2}") >/dev/null 2>&1
rm -f "$T/fetch-ran"
if [ "$(GIT_NO_LAZY_FETCH=1 G -C "$T/partial" config extensions.partialClone)" = origin ] &&
  ! GIT_NO_LAZY_FETCH=1 G -C "$T/partial" cat-file -e 'HEAD^{tree}' 2>/dev/null; then
  pass "partial-clone fixture misses its promised HEAD tree"
else fail "partial-clone fixture misses its promised HEAD tree"; fi
has "repo state reports in a partial clone" "$(state "$T/partial")" '^Repo state'
if [ -e "$T/fetch-ran" ]; then fail "repo state never lazy-fetches"; else pass "repo state never lazy-fetches"; fi
# The spy works: a plain lookup of the missing tree does call the transport.
G -C "$T/partial" cat-file -e 'HEAD^{tree}' >/dev/null 2>&1
if [ -e "$T/fetch-ran" ]; then pass "partial-clone fixture's transport spy fires"; else fail "partial-clone fixture's transport spy fires"; fi
mkdir -p "$T/plain"
if [ -z "$(state "$T/plain")" ]; then pass "repo state is silent outside a repo"; else fail "repo state is silent outside a repo"; fi

# ---------------------------------------------------------------- branch-fetch-guard.py
fg() { # wanted exit (0 allow, 2 block), command, [cwd]
  local rc
  jq -cn --arg c "$2" --arg d "${3:-$T/fr}" '{tool_name: "Bash", cwd: $d, tool_input: {command: $c}}' |
    python3 -I "$hooks/branch-fetch-guard.py" >/dev/null 2>&1
  rc=$?
  expect "fetch guard: \`$2\` in ${3:-$T/fr}" "$1" "$rc"
}
fgt() { # wanted exit, tool name, tool_input json
  local rc
  jq -cn --arg t "$2" --arg d "$T" --argjson i "$3" '{tool_name: $t, cwd: $d, tool_input: $i}' |
    python3 -I "$hooks/branch-fetch-guard.py" >/dev/null 2>&1
  rc=$?
  expect "fetch guard: $2 $3" "$1" "$rc"
}
for r in fr fr2; do
  GG init -q -b main "$T/$r" && GG -C "$T/$r" commit -q --allow-empty -m one &&
    GG -C "$T/$r" remote add origin "$T/nowhere.git"
done >/dev/null 2>&1
GG init -q -b main "$T/local" && GG -C "$T/local" commit -q --allow-empty -m one >/dev/null 2>&1
# Never fetched: every way to create a branch or worktree is blocked.
fg 2 'git switch -c feature/x origin/main'
fg 2 'git switch -qc feature/x origin/main'
fg 2 'git switch --create=feature/x'
fg 2 'git checkout -b feature/x'
fg 2 'git checkout -qb feature/x'
fg 2 'git checkout -Bfeature/x'
fg 2 'git branch feature/x origin/main'
fg 2 'git branch -v feature/x'
fg 2 'git branch feature/x 2>/dev/null'
fg 2 'git worktree add ../wt -b feature/x origin/main'
fg 2 "cd $T/fr && git switch -c feature/x" "$T"
fg 2 "git -C $T/fr switch --create feature/x" "$T"
fg 2 "git --git-dir=$T/fr/.git branch feature/x" "$T"
fg 2 "git --work-tree $T/fr --git-dir $T/fr/.git branch feature/x" "$T"
fg 2 "GIT_DIR=$T/fr/.git git branch feature/x" "$T"
fg 2 'env GIT_TRACE=0 git switch -c feature/x'
fg 2 $'# make the branch\ngit switch -c feature/x'
fg 2 $'git status\ngit switch \\\n  -c feature/x'
fg 2 'git fetch origin; git worktree add ../wt -b feature/x origin/main'  # runs even if the fetch fails
fg 2 'git fetch --dry-run && git switch -c feature/x'
fg 2 "git -C $T/fr2 fetch && git switch -c feature/x"                   # fetched another repo
fg 2 'git fetch && git status; git switch -c feature/x'
fgt 2 mcp__GitKraken__git_branch "{\"directory\": \"$T/fr\", \"action\": \"create\", \"branch_name\": \"feature/x\"}"
fgt 2 mcp__GitKraken__git_worktree "{\"directory\": \"$T/fr\", \"action\": \"add\", \"path\": \"$T/gk\"}"
# Fetching first in the same command, linked by &&.
fg 0 'git fetch --all --prune && git switch -c feature/x origin/main'
fg 0 'git pull && git status && git checkout -b feature/x'
fg 0 "git -C $T/fr fetch && cd $T/fr && git switch -c feature/x" "$T"
# Commands that don't create a branch.
fg 0 'git switch main'
fg 0 'git checkout -- file.txt'
fg 0 'git checkout -- -backup'
fg 0 'git branch'
fg 0 'git branch -vv'
fg 0 'git branch > branches.txt'
fg 0 'git branch 2>&1 | head'
fg 0 'git branch -d feature/old'
fg 0 'git branch --show-current'
fg 0 'git branch -m old new'
fg 0 'git branch --contains HEAD'
fg 0 'git worktree list'
fg 0 '# git switch -c feature/x'
fgt 0 mcp__GitKraken__git_branch "{\"directory\": \"$T/fr\", \"action\": \"list\"}"
fgt 0 mcp__GitKraken__git_worktree "{\"directory\": \"$T/fr\", \"action\": \"list\"}"
fg 0 'git switch -c feature/x' "$T/local"   # no remote: nothing to fetch
fg 0 "echo 'unbalanced"                      # can't parse: allowed
# Review round 2.
fg 2 'git status || git fetch && git switch -c feature/x'
fg 0 $'git fetch &&\ngit switch -c feature/x'
fg 0 $'git fetch && # refresh first\ngit switch -c feature/x'
fg 0 'git branch --sort refname'
fg 0 "git branch --format '%(refname:short)'"
fg 2 "git --git-dir=$T/fr/.git --work-tree=$T/local branch feature/x" "$T"
fg 2 'git fetch --negotiate-only --negotiation-tip=HEAD && git switch -c feature/x'
fg 2 'git fetch --dry-r && git switch -c feature/x'
fg 2 'git switch --cre feature/x'
fg 2 "cd -- $T/fr && git switch -c feature/x" "$T"
fg 2 $'# don\'t use the stale base\ngit switch -c feature/x'
ln -s "$T/fr" "$T/fr-link"
fg 0 "git -C $T/fr-link fetch && git -C $T/fr switch -c feature/x" "$T"
fg 0 'git worktree add -h'
# Review round 3.
GG -C "$T/fr" update-ref refs/remotes/origin/topic HEAD
fg 2 'git checkout -bfeature/hotfix'
fg 2 'git switch --orphan scratch'
fg 2 'git checkout --orphan scratch'
fg 2 'git switch --track origin/topic'
fg 2 'git switch topic'
fg 2 'git checkout topic'
fg 0 'git switch main'
fg 0 'git switch --detach topic'
fg 0 'git checkout no-such-thing'
fg 0 'git branch --cont HEAD'
fg 2 "git switch -c feature/x # don't use main"
# Fresh fetch in the main worktree.
touch "$T/fr/.git/FETCH_HEAD"
fg 0 'git switch -c feature/x origin/main'
GG -C "$T/fr" worktree add -q "$T/fr-wt" -b feature/wt >/dev/null 2>&1
GG -C "$T/fr" worktree add -q "$T/fr-wt2" -b feature/wt2 >/dev/null 2>&1
fg 0 'git switch -c feature/y origin/main' "$T/fr-wt"
fgt 0 mcp__GitKraken__git_branch "{\"directory\": \"$T/fr\", \"action\": \"create\", \"branch_name\": \"feature/x\"}"
# Stale everywhere.
touch -t 202001010000 "$T/fr/.git/FETCH_HEAD"
fg 2 'git switch -c feature/x origin/main'
fg 2 'git switch -c feature/y origin/main' "$T/fr-wt"
# A fetch in one linked worktree counts in its siblings and the main worktree.
wt_fetch=$(GG -C "$T/fr-wt" rev-parse --path-format=absolute --git-path FETCH_HEAD)
touch "$wt_fetch"
fg 0 'git switch -c feature/z origin/main' "$T/fr-wt2"
fg 0 'git switch -c feature/z origin/main'

echo; if [ "$fails" -eq 0 ]; then echo "all passed"; else echo "$fails failed"; fi
[ "$fails" -eq 0 ]
