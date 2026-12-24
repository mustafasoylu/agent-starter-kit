#!/usr/bin/env bash
# Installs the packages with APM into a throwaway home that already has rules, a skill and a
# hook of its own, twice, then takes them out again.
# Usage: tests/install.sh [windows]   (windows: the smaller set from WINDOWS.md, in Git Bash)
set -u
cd "$(dirname "$0")/.." || exit 1
kit=$(pwd -P)
mode=${1:-full}
T=$(mktemp -d "${TMPDIR:-/tmp}/kit-install.XXXXXX") || exit 1
trap 'rm -rf "${T:?}"' EXIT
fails=0
ok() { # name, then a command that must succeed
  local n=$1; shift
  if "$@" >/dev/null 2>&1; then echo "PASS $n"; else echo "FAIL $n"; fails=$((fails + 1)); fi
}
no() { local n=$1; shift; if "$@" >/dev/null 2>&1; then echo "FAIL $n"; fails=$((fails + 1)); else echo "PASS $n"; fi; }

# With CI set, APM refuses to change what is installed; on a normal computer it is not set.
unset CI
# These would send APM to the real settings instead of the throwaway home.
unset APM_HOME CLAUDE_CONFIG_DIR CODEX_HOME XDG_CONFIG_HOME
export HOME="$T/home"
H=$HOME
if [ "$mode" = windows ]; then # apm.exe finds the home folder through USERPROFILE
  H=$(cygpath -m "$HOME")
  USERPROFILE=$(cygpath -w "$HOME"); export USERPROFILE
fi
P="$HOME/.local/share/agent-kit/packages"
mkdir -p "$HOME/.apm" "$HOME/.claude/rules" "$HOME/.claude/skills/own" "$(dirname "$P")"
cp -R "$kit/packages" "$P"
echo '# mine' >"$HOME/.claude/rules/own.md"
printf -- '---\nname: own\ndescription: x\n---\nx\n' >"$HOME/.claude/skills/own/SKILL.md"
echo '{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo own"}]}]}}' >"$HOME/.claude/settings.json"
packages="base mine guards paseo ui memory"
if [ "$mode" = windows ]; then
  packages="base mine memory"
  rm -rf "${P:?}/base/.apm/hooks" "${P:?}/memory/.apm/hooks"
fi
manifest() { # the packages to list
  sed -n '/^name:/,/^  apm:/p' "$kit/templates/apm.yml" | sed 's/^targets:.*/targets: [claude, codex]/'
  for p in "$@"; do echo "    - $H/.local/share/agent-kit/packages/$p"; done
}
apm_() { (cd "$HOME" && apm "$@") >"$T/out" 2>&1 || { cat "$T/out"; return 1; }; }

files() { (cd "$HOME" && find .claude -type f | sort); }              # names
sums() { (cd "$HOME" && find .claude .codex -type f -exec cksum {} + | sort); } # and contents
own_settings() { grep -q '"model": *"opus"' "$cl/settings.json" && grep -q "echo own" "$cl/settings.json"; }

cl=$HOME/.claude
files >"$T/before"
# shellcheck disable=SC2086
manifest $packages >"$HOME/.apm/apm.yml"
apm_ install -g || fails=$((fails + 1))
apm_ compile -g || fails=$((fails + 1))
for f in working-agreements git my-setup memory; do ok "rule installed: $f" test -s "$cl/rules/$f.md"; done
for f in reviewer scout; do ok "helper agent installed: $f" test -s "$cl/agents/$f.md"; done
for f in completion-check papercut; do ok "skill installed: $f" test -s "$cl/skills/$f/SKILL.md"; done
for f in "Working agreements" Git "My setup" Memory; do ok "Codex got the rules: $f" grep -qx "# $f" "$HOME/.codex/AGENTS.md"; done
if [ "$mode" = full ]; then
  for f in paseo-worktree ui-audit; do ok "skill installed: $f" test -s "$cl/skills/$f/SKILL.md"; done
  ok "helper agent installed: ui-auditor" test -s "$cl/agents/ui-auditor.md"
  for f in guards/scripts/quality-gate.sh guards/scripts/git-push-guard.py base/scripts/repo-state.sh memory/scripts/memory-health.sh; do
    ok "hook installed: $f" test -s "$cl/hooks/$f"
    ok "hook wired: $f" grep -q "hooks/${f%.py}" "$cl/settings.json"
  done
else
  no "no kit hooks on Windows" grep -q "\.sh" "$cl/settings.json"
fi
ok "own settings and hook kept" own_settings
ok "own rule kept" grep -qx "# mine" "$cl/rules/own.md"

sums >"$T/first"
apm_ install -g || fails=$((fails + 1))
apm_ compile -g || fails=$((fails + 1))
sums >"$T/second"
ok "second install changes nothing" cmp "$T/first" "$T/second"

# As in UNINSTALL.md. Compiling afterwards must not bring the rules back.
manifest | sed 's/^  apm:$/  apm: []/' >"$HOME/.apm/apm.yml"
apm_ install -g || fails=$((fails + 1))
for p in $packages; do rm -rf "${HOME:?}/.apm/apm_modules/_local/$p"; done
apm_ compile -g || fails=$((fails + 1))
files >"$T/after"
ok "uninstall: only the user's own files are left" cmp "$T/before" "$T/after"
cmp -s "$T/before" "$T/after" || diff "$T/before" "$T/after"
no "uninstall: kit hooks gone" grep -q "\.sh" "$cl/settings.json"
ok "uninstall: own settings and hook kept" own_settings
ok "uninstall: own rule unchanged" grep -qx "# mine" "$cl/rules/own.md"

echo; [ "$fails" = 0 ] && echo "all passed" || echo "$fails failed"
exit $((fails > 0))
