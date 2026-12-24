#!/usr/bin/env bash
# Security Stop gate for every gated repo: quality-gate.sh runs it before the repo's own
# checks, from the repo or worktree root, on uncommitted work only (like the other gates).
#   1. gitleaks: secrets in staged and unstaged changes (added lines only) and in untracked
#      files. Secrets are redacted in the output. Uses the repo's .gitleaks.toml as
#      committed at HEAD and its .gitleaksignore (a false positive goes in .gitleaksignore).
#   2. osv-scanner, only when a lockfile changed: fails on vulnerabilities the change ADDS
#      (package + advisory not in the lockfile at HEAD). Ones already at HEAD are counted,
#      never block. To accept one, add [[IgnoredVulns]] to an osv-scanner.toml next to the
#      lockfile. osv-scanner reports "0 vulnerabilities" with exit 0 when it can't reach
#      api.osv.dev (seen in the Bash sandbox: TLS fails), so its stderr is checked: then
#      the step prints QUALITY-GATE-SKIPPED and quality-gate.sh re-checks at the next stop.
# A missing tool is reported and skipped, never a failure.
set -u
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
# Like quality-gate.sh: the repo's config never makes this script's git run fsmonitor.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.fsmonitor GIT_CONFIG_VALUE_0=false
rc=0 skipped=""
root=$PWD
tmp=$(mktemp -d "${TMPDIR:-/tmp}/security-gate.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT

echo "## gitleaks"
if command -v gitleaks >/dev/null; then
  # The gitleaks config comes from HEAD, so uncommitted edits to it can't turn the scan off
  # (a new allowlist takes effect once committed, where the user sees it).
  # Always an explicit -c: without one gitleaks loads a .gitleaks.toml from the folder it
  # scans, i.e. the working tree's (or the untracked copy's).
  git show HEAD:.gitleaks.toml > "$tmp/gitleaks.toml" 2>/dev/null ||
    printf '[extend]\nuseDefault = true\n' > "$tmp/gitleaks.toml"
  cfg=(-c "$tmp/gitleaks.toml")
  gl() { gitleaks "$@" ${cfg[@]+"${cfg[@]}"} -i "$root" --no-banner --redact -v --no-color --exit-code 1 --log-level warn; }
  # Both work without a HEAD (staged files in a repo with no commits yet).
  gl git --staged . || rc=1
  gl git --pre-commit . || rc=1
  git ls-files -z --others --exclude-standard > "$tmp/untracked"
  if [ -s "$tmp/untracked" ]; then
    mkdir "$tmp/u"
    rsync -a --from0 --files-from="$tmp/untracked" ./ "$tmp/u/"
    # Scanned from inside the copy with relative paths, so paths and fingerprints match the
    # repo and .gitleaksignore entries apply.
    (cd "$tmp/u" && gl dir . --max-target-megabytes 5) || rc=1
  fi
  [ "$rc" -eq 0 ] || echo "gitleaks found a secret in uncommitted work: remove it (and rotate it if it was real). A false positive goes in .gitleaksignore as its Fingerprint."
else
  echo "gitleaks is not installed (brew install gitleaks): secret scan skipped."
fi

lockre='(^|/)(pnpm-lock\.yaml|package-lock\.json|yarn\.lock|bun\.lock|uv\.lock|poetry\.lock|Pipfile\.lock|requirements[^/]*\.txt|Package\.resolved|Cargo\.lock|go\.mod|Gemfile\.lock|composer\.lock)$'
locks=$({ git diff --name-only HEAD 2>/dev/null; git diff --cached --name-only 2>/dev/null
  git ls-files --others --exclude-standard; } | grep -E "$lockre" | sort -u)
[ -z "$locks" ] && exit "$rc"

echo "## osv-scanner"
if ! command -v osv-scanner >/dev/null; then
  echo "osv-scanner is not installed (brew install osv-scanner): dependency scan skipped."
  exit "$rc"
fi
# scan <lockfile> <out>: "package<TAB>version<TAB>id<TAB>summary" lines; non-zero if OSV
# could not be asked.
scan() {
  osv-scanner scan source -L "$1" --format json >"$tmp/json" 2>"$tmp/err"
  case $? in 0|1|128) ;; *) return 1 ;; esac
  grep -qE '^Error|request failed|max retries' "$tmp/err" && return 1
  jq -r '.results[]?.packages[]? | .package as $p | .vulnerabilities[]? |
    [$p.name, $p.version, .id, ((.summary // "") | gsub("[\t\n]"; " "))] | @tsv' "$tmp/json" > "$2"
}
n=0
while IFS= read -r l; do
  [ -f "$l" ] || continue
  n=$((n + 1))
  if ! scan "$l" "$tmp/now"; then
    skipped+="$l "; continue
  fi
  : > "$tmp/base"
  if git cat-file -e "HEAD:$l" 2>/dev/null; then
    mkdir -p "$tmp/b$n"; git show "HEAD:$l" > "$tmp/b$n/$(basename "$l")"
    scan "$tmp/b$n/$(basename "$l")" "$tmp/base" || { skipped+="$l "; continue; }
  fi
  # New = package + advisory not at HEAD (a version bump that keeps an advisory isn't new).
  awk -F'\t' 'FILENAME == ARGV[1] { old[$1 FS $3]; next } !(($1 FS $3) in old)' "$tmp/base" "$tmp/now" > "$tmp/new"
  had=$(cut -f1,3 "$tmp/base" | sort -u | wc -l | tr -d ' ')
  if [ -s "$tmp/new" ]; then
    rc=1
    echo "$l: this change adds known vulnerabilities:"
    awk -F'\t' '{ printf "  %s@%s  %s  %s\n", $1, $2, $3, $4 }' "$tmp/new"
    echo "  Use a version without them (see https://osv.dev/vulnerability/<id>). If none exists, tell the user; only they accept a risk (osv-scanner.toml [[IgnoredVulns]])."
  else
    echo "$l: no new known vulnerabilities ($had already at HEAD, not blocking)."
  fi
done <<< "$locks"
[ -n "$skipped" ] && echo "QUALITY-GATE-SKIPPED: osv-scanner could not reach api.osv.dev for ${skipped% }; the dependency scan runs again at the next stop."
exit "$rc"
