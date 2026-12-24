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

# shellcheck disable=SC2086
manifest $packages >"$HOME/.apm/apm.yml"
apm_ install -g || fails=$((fails + 1))
apm_ compile -g || fails=$((fails + 1))
cl=$HOME/.claude
for f in working-agreements git my-setup memory; do ok "rule installed: $f" test -s "$cl/rules/$f.md"; done
for f in reviewer scout; do ok "helper agent installed: $f" test -s "$cl/agents/$f.md"; done
for f in completion-check papercut; do ok "skill installed: $f" test -s "$cl/skills/$f/SKILL.md"; done
ok "Codex got the rules" grep -q "Working agreements" "$HOME/.codex/AGENTS.md"
if [ "$mode" = full ]; then
  for f in guards/scripts/quality-gate.sh guards/scripts/git-push-guard.py base/scripts/repo-state.sh memory/scripts/memory-health.sh; do
    ok "hook installed: $f" test -s "$cl/hooks/$f"
    ok "hook wired: $f" grep -q "hooks/${f%.py}" "$cl/settings.json"
  done
else
  no "no kit hooks on Windows" grep -q "\.sh" "$cl/settings.json"
fi
ok "own hook kept" grep -q "echo own" "$cl/settings.json"
ok "own rule kept" grep -qx "# mine" "$cl/rules/own.md"

cp "$cl/settings.json" "$T/first.json"
apm_ install -g || fails=$((fails + 1))
ok "second install changes nothing" cmp "$T/first.json" "$cl/settings.json"

manifest | sed 's/^  apm:$/  apm: []/' >"$HOME/.apm/apm.yml"
apm_ install -g || fails=$((fails + 1))
no "uninstall: kit rules gone" test -e "$cl/rules/working-agreements.md"
no "uninstall: kit hooks gone" grep -q "\.sh" "$cl/settings.json"
ok "uninstall: own hook kept" grep -q "echo own" "$cl/settings.json"
ok "uninstall: own rule and skill kept" test -s "$cl/rules/own.md" -a -s "$cl/skills/own/SKILL.md"

echo; [ "$fails" = 0 ] && echo "all passed" || echo "$fails failed"
exit $((fails > 0))
