#!/usr/bin/env bash
# Checks git-guard (the git hooks every client runs) wired as config-based hooks in a
# throwaway global git config, against throwaway repos and a local bare remote: protected
# branches and the one-command override, branch names, AI attribution lines, force pushes,
# and that a repo profile no longer allows direct work on main. No network.
set -u
cd "$(dirname "$0")/.." || exit 1
guard=$(pwd -P)/packages/guards/.apm/hooks/scripts/git-guard
made=$(mktemp -d "${TMPDIR:-/tmp}/base-git-guard.XXXXXX") && [ -n "$made" ] || exit 1
T=$(cd "$made" && pwd -P) || exit 1
trap 'rm -rf "${T:?}"' EXIT
fails=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
ok() { # name, command...: passes when the command succeeds
  local n=$1; shift
  if "$@" >"$T/out" 2>&1; then pass "$n"; else fail "$n ($(tail -n 3 "$T/out" | tr '\n' ' '))"; fi
}
blocked() { # name, wanted text, command...: passes when the command fails with git-guard's text
  local n=$1 w=$2; shift 2
  if "$@" >"$T/out" 2>&1; then fail "$n (it went through)"
  elif grep -qF -- "$w" "$T/out"; then pass "$n"
  else fail "$n (no '$w' in: $(tail -n 3 "$T/out" | tr '\n' ' '))"; fi
}

unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_GUARD_ALLOW_PROTECTED
export HOME="$T/home" GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME"
: >"$GIT_CONFIG_GLOBAL"
for ev in pre-commit pre-merge-commit prepare-commit-msg commit-msg applypatch-msg pre-applypatch pre-rebase pre-push; do
  git config --global "hook.test-guard-$ev.command" "'$guard' $ev"
  git config --global "hook.test-guard-$ev.event" "$ev"
done
git config --global user.name t
git config --global user.email t@example.invalid
git config --global commit.gpgsign false
git config --global init.defaultBranch main

R="$HOME/Code/repo"
git init -q --bare "$T/remote.git"
git init -q "$R"
cd "$R" || exit 1
git remote add origin "$T/remote.git"
commit() { echo "$RANDOM" >>f.txt && git add f.txt && git commit -q "$@"; }

# Protected branches: blocked, unless the one command names the branch.
blocked "commit on main: blocked" "protected branch main" commit -m first
ok "commit on main with the override naming it" env GIT_GUARD_ALLOW_PROTECTED=main bash -c 'echo 1 >>f.txt && git add f.txt && git commit -qm first'
blocked "override naming another branch: still blocked" "protected branch main" env GIT_GUARD_ALLOW_PROTECTED=master bash -c 'echo 2 >>f.txt && git add f.txt && git commit -qm second'
blocked "--no-verify commit on main: still blocked" "protected branch main" commit --no-verify -m third
git reset -q --hard
blocked "push to main: blocked" "protected branch main" git push -q origin main
ok "push to main with the override" env GIT_GUARD_ALLOW_PROTECTED=main git push -q origin main

# A repo profile that once allowed direct work on main no longer counts.
key=${R#"$HOME"/}; key=${key//\//-}
mkdir -p "$HOME/.claude/repo-rules/$key" "$HOME/.claude/bin"
printf 'repo: ~/%s\ndirect-to-main: main\n' "${R#"$HOME"/}" >"$HOME/.claude/repo-rules/$key/profile.md"
# Run from where the old install put it: that is where it looked for the profile.
cp "$guard" "$HOME/.claude/bin/git-guard"
git config --global hook.test-guard-pre-commit.command "'$HOME/.claude/bin/git-guard' pre-commit"
git config --global hook.test-guard-prepare-commit-msg.command "'$HOME/.claude/bin/git-guard' prepare-commit-msg"
blocked "direct-to-main profile: ignored, commit on main blocked" "protected branch main" commit -m profile
git reset -q --hard
git config --global hook.test-guard-pre-commit.command "'$guard' pre-commit"
git config --global hook.test-guard-prepare-commit-msg.command "'$guard' prepare-commit-msg"

# Branch names, checked before a branch's first own commit and on its first push.
git switch -q -c wip-stuff
blocked "first commit on a badly named branch: blocked" "does not follow <type>/<kebab-description>" commit -m bad
git reset -q --hard
git switch -q main && git branch -q -D wip-stuff
git switch -q -c feature/good-name
ok "first commit on feature/good-name" commit -m good
ok "first push of feature/good-name" git push -q origin feature/good-name
blocked "first push under a bad name: blocked" "does not follow" git push -q origin feature/good-name:Bad_Name

# AI attribution lines in the message, and in what a push sends.
blocked "Co-Authored-By Claude trailer: blocked" "AI attribution" commit -m "feat: x" -m "Co-Authored-By: Claude <noreply@anthropic.com>"
git reset -q --hard
blocked "Generated with Claude Code line: blocked" "AI attribution" commit -m "feat: y" -m "Generated with Claude Code"
git reset -q --hard
ok "a person named in a trailer passes" commit -m "fix: z" -m "Co-Authored-By: Claude Monet <claude@example.invalid>"
git switch -q -c feature/attributed
echo a >>f.txt && git add f.txt
git -c core.hooksPath=/dev/null -c "hook.test-guard-commit-msg.enabled=false" -c "hook.test-guard-prepare-commit-msg.enabled=false" \
  commit -qm "feat: a" -m "Co-Authored-By: Claude <noreply@anthropic.com>" >/dev/null 2>&1
blocked "push of a commit with an attribution line: blocked" "AI attribution" git push -q origin feature/attributed
git switch -q feature/good-name

# Force pushes: never, not even with the override.
git push -q origin feature/good-name
git reset -q --hard HEAD~1
commit -m diverge
blocked "non-fast-forward push: blocked" "force-push" git push -q --force origin feature/good-name
blocked "non-fast-forward push with the override: blocked" "force-push" env GIT_GUARD_ALLOW_PROTECTED=feature/good-name git push -q --force origin feature/good-name

# Deleting a protected branch needs the override; tags never move.
blocked "deleting main on the remote: blocked" "protected branch main" git push -q origin :main
git tag v1 HEAD~1 && git push -q origin v1
git tag -f v1 HEAD >/dev/null
blocked "moving a pushed tag: blocked" "moves the existing remote tag" git push -q --force origin v1

# An event it does not know never stops git.
if "$guard" post-checkout >/dev/null 2>&1; then pass "unknown event: exit 0"; else fail "unknown event: exit 0"; fi

echo
if [ "$fails" -eq 0 ]; then echo "all passed"; else echo "$fails failed"; fi
[ "$fails" -eq 0 ]
