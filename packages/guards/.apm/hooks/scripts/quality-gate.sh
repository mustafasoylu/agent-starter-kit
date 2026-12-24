#!/usr/bin/env bash
# Automatic quality gate for coding agents (Claude Code, Codex): a PostToolUse "mark" and a
# Stop "check". Input is the hook JSON on stdin (session_id, cwd, stop_hook_active, tool_input);
# Claude Code and Codex send the same fields (Codex: developers.openai.com/codex/hooks).
# Anything else on stdin (no JSON, no cwd) makes the hook exit 0 with no output.
#   mark  (PostToolUse Edit|Write|NotebookEdit; Codex apply_patch matches Edit/Write): record
#         the repo (worktree root) of the edited file and its HEAD at that moment. Optional:
#         git status at Stop is the source of truth, so edits by other agents or scripts count.
#   check (Stop): find the repos with uncommitted non-doc changes and run each repo's OWN checks
#         from its root. Candidates: the session cwd's repo; when the cwd is not in a git repo
#         (a group folder of repos and "<repo>-worktrees" folders), every repo or worktree below
#         it, QUALITY_GATE_SCAN_DEPTH levels deep (default 4), skipping node_modules, .venv,
#         venv, build, dist, target, .next, vendor, __pycache__ and hidden folders; plus every
#         marked repo. A repo is changed when `git status` lists a non-doc path, or, for a
#         marked repo, when HEAD moved since the first mark (commits made this session: the
#         files in `git diff <HEAD at mark>..HEAD`). Commits by another agent in an unmarked
#         repo are not detected.
#         A failure blocks once ({"decision":"block"} with the pruned output, see
#         prune-output.sh). With stop_hook_active (already blocked once) it does not block
#         again but says "still failing: <repo>" in a systemMessage.
# Never passes silently: a changed repo that was not checked (outside the trusted roots, no
# check found, skipped for time, timed out, QUALITY-GATE-SKIPPED) is named with the reason in
# a systemMessage: "not checked: <repo> (<reason>)".
# Every gated repo first runs security-gate.sh, deployed next to this script (gitleaks on
# uncommitted work; osv-scanner when a lockfile changed; QUALITY_GATE_SECURITY_GATE
# overrides the path for tests). A missing one is reported ("security gate missing"), and
# the repo's checks still run. Then its checks, first match wins (never guessed):
#   1. a repo-rules gate: <skills>/<skill>/repo-rules/<key>/quality-gate, the first found in
#      ~/.claude/skills, then ~/.agents/skills (a skill of your own can
#      ship them; REPO_RULES=<folder> uses <folder>/<key>/quality-gate instead).
#      Only installed copies count: a skills root, skill, folder or gate reached through a
#      symlink (a skill linked to a development checkout) is skipped.
#      A per-repo script kept outside the repo, run with bash from the repo (or worktree)
#      root, with QUALITY_GATE_PRUNER set to prune-output.sh.
#   2. package.json scripts lint and typecheck (or `check` when neither exists),
#      via the lockfile's package manager, then vitest/jest tests related to changed files
#   3. Makefile target: check
#   4. ruff, when pyproject.toml has [tool.ruff]
# <key> = main repo path under $HOME with "/" -> "-" (e.g. Code-work-area-group-repo).
# Worktrees, also ones outside the main repo's folder (Paseo: ~/.paseo/worktrees), resolve to
# their main repo through `git rev-parse --git-common-dir`, so one gate covers all of them.
# A check that prints a line starting with QUALITY-GATE-SKIPPED passes, the note reaches the
# user, and the repo stays in the marker so the next Stop checks it again.
# Trust: only roots under QUALITY_GATE_TRUSTED (colon-separated, default the line in
# ~/.config/agent-kit/trusted-folders, else none) or with a repo-rules gate are gated; for any other root none of its
# scripts (package.json, Makefile) run, since the Stop hook runs outside the Bash sandbox.
# Deadline: the Stop hook is killed at its timeout, silently. All roots share QUALITY_GATE_DEADLINE
# s (default 270) from start; a root with under QUALITY_GATE_MIN_LEFT s (default 30) left is
# skipped, and each command runs in its own process group, killed when the time is up. Both
# count as "not finished": reported, kept in the marker, never a failure. The seconds left
# go to the checks as QUALITY_GATE_REMAINING. The marker is rewritten after every root.
# Roots not finished last time (timed out, skipped for time, or cut by a cancelled hook) run
# after the others, so one slow root can't starve the rest. A cancelled hook's check is
# stopped by its watchdog, which runs in its own process group and polls the hook's pid.
# Hook-side git runs no repo program: no core.fsmonitor, no clean/process filters from the
# repo's config (neutralised per command), no lazy fetch (GIT_NO_LAZY_FETCH), no optional locks.
# Timings: every command, and every step inside it that starts with a line "## <name>",
# gets one line in $state/timings.tsv (QUALITY_GATE_TIMINGS overrides the path):
#   when  session  root  command  step  seconds  result(ok|fail|timeout|skipped|no-time)
# step "total" is the whole command; a step's result is ok unless it was the command's
# last step. Output before the first "## " line is the step "(start)".
set -u
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) # before the check mode changes folder
pruner="$here/prune-output.sh"
secgate=${QUALITY_GATE_SECURITY_GATE:-$here/security-gate.sh}
mode=${1:-check}
input=$(cat)
printf '%s' "$input" | jq -e 'type == "object"' >/dev/null 2>&1 || exit 0 # not hook JSON: no opinion
sid=$(printf '%s' "$input" | jq -r '.session_id // "unknown"' | tr -c 'A-Za-z0-9_.\n-' '_') # '-' last: GNU tr reads '.-\n' as a reversed range
# QUALITY_GATE_STATE lets tests run the hook inside the Bash sandbox (e.g. under $TMPDIR).
state="${QUALITY_GATE_STATE:-$HOME/.claude/state/quality-gate}"
mkdir -p "$state"
marker="$state/dirty-$sid"
cwd=$(printf '%s' "$input" | jq -r '.cwd // empty')

# Hook-side git runs no program of the repo's config: no fsmonitor, no clean/smudge/process
# filter (each configured filter is overridden: clean -> /bin/cat, process -> unset), no
# lazy fetch, no optional locks, no submodule recursion.
gd() { # <dir> <git args...>
  local d=$1 n a=()
  shift
  while IFS= read -r n; do
    [ -n "$n" ] && a+=(-c "filter.$n.clean=/bin/cat" -c "filter.$n.smudge=/bin/cat" -c "filter.$n.process=" -c "filter.$n.required=false")
  done < <(GIT_NO_LAZY_FETCH=1 git -C "$d" -c core.fsmonitor=false config --name-only --get-regexp '^filter\..*\.(clean|smudge|process)$' 2>/dev/null |
    sed -E 's/^filter\.(.*)\.(clean|smudge|process)$/\1/' | sort -u)
  GIT_NO_LAZY_FETCH=1 GIT_OPTIONAL_LOCKS=0 git --no-optional-locks -C "$d" -c core.fsmonitor=false \
    -c submodule.recurse=false ${a[@]+"${a[@]}"} "$@"
}
g() { gd . "$@"; }
# Worktree root of the repo holding a file or dir (a path not created yet walks up).
repo_root() {
  local d=$1
  while [ ! -d "$d" ] && [ "$d" != / ]; do d=$(dirname "$d"); done
  gd "$d" rev-parse --show-toplevel 2>/dev/null
}
is_doc() { # <repo-relative or absolute path>
  case "$1" in *.md|*.mdx|docs/*|*/docs/*) return 0 ;; esac
  return 1
}

if [ "$mode" = mark ]; then
  f=$(printf '%s' "$input" | jq -r '.tool_input.file_path // .tool_input.notebook_path // empty')
  [ -z "$f" ] && f=${cwd:-.}
  case "$f" in /*) ;; *) f="${cwd:-.}/$f" ;; esac
  # Docs-only edits run no application checks; the commit hook still scans them.
  is_doc "$f" && exit 0
  root=$(repo_root "$f") && [ -n "$root" ] || exit 0
  if ! grep -qxF -- "$root" "$marker" 2>/dev/null; then
    printf '%s\n' "$root" >> "$marker"
    # HEAD before this session's edits, to see commits made later (check mode).
    printf '%s\t%s\n' "$root" "$(gd "$root" rev-parse -q --verify HEAD 2>/dev/null || echo -)" >> "$state/base-$sid"
  fi
  exit 0
fi

start=$SECONDS
deadline=${QUALITY_GATE_DEADLINE:-270} min_left=${QUALITY_GATE_MIN_LEFT:-30}
case $deadline in ''|*[!0-9]*) deadline=270 ;; esac
case $min_left in ''|*[!0-9]*) min_left=30 ;; esac
home=$(cd "$HOME" && pwd -P)
# find_gate <key>: the repo-rules gate for the key, if any. REPO_RULES (tests, or a folder
# of your own) replaces the search in the installed skills.
find_gate() {
  local f
  if [ -n "${REPO_RULES:-}" ]; then
    f="$REPO_RULES/$1/quality-gate"
    [ -f "$f" ] && printf '%s\n' "$f"
    return 0
  fi
  local root s
  for root in "$HOME/.claude/skills" "$HOME/.agents/skills"; do
    [ -d "$root" ] && [ ! -L "$root" ] || continue
    for f in "$root"/*/repo-rules/"$1"/quality-gate; do
      [ -f "$f" ] || continue
      s=${f%/repo-rules/*}
      [ -L "$s" ] || [ -L "$s/repo-rules" ] || [ -L "$s/repo-rules/$1" ] || [ -L "$f" ] && continue
      printf '%s\n' "$f"; return 0
    done
  done
  return 0
}
export QUALITY_GATE_PRUNER="$pruner"
printf -v sec_cmd 'bash %q' "$secgate"
trusted=()
IFS=: read -r -a prefixes <<< "${QUALITY_GATE_TRUSTED:-$(cat "$HOME/.config/agent-kit/trusted-folders" 2>/dev/null)}"
for p in ${prefixes[@]+"${prefixes[@]}"}; do
  [ -n "$p" ] && [ -d "$p" ] && trusted+=("$(cd "$p" && pwd -P)")
done
under() { # <path> <folder>...: whole path parts only (/a/b covers /a/b/c, not /a/bc)
  local x=$1 p; shift
  for p in "$@"; do case "$x/" in "${p%/}"/*) return 0 ;; esac; done
  return 1
}
is_trusted() { # under a trusted prefix
  under "$1" ${trusted[@]+"${trusted[@]}"}
}
# changed_files <root>: non-doc paths with uncommitted changes (git status, untracked files
# included), then, when the root was marked, the non-doc paths committed since the mark.
changed_files() {
  local root=$1 rec path base cur
  {
    gd "$root" status --porcelain=v1 -z --untracked-files=normal --ignore-submodules=all 2>/dev/null |
      while IFS= read -r -d '' rec; do
        case "${rec:0:1}" in R|C) IFS= read -r -d '' _old ;; esac # rename: the next field is the old path
        printf '%s\n' "${rec:3}"
      done
    base=$(awk -F'\t' -v r="$root" '$1 == r { print $2; exit }' "$state/base-$sid" 2>/dev/null)
    cur=$(gd "$root" rev-parse -q --verify HEAD 2>/dev/null)
    if [ -n "$base" ] && [ "$base" != - ] && [ -n "$cur" ] && [ "$base" != "$cur" ]; then
      gd "$root" diff --name-only "$base" "$cur" 2>/dev/null
    fi
  } | while IFS= read -r path; do [ -n "$path" ] && ! is_doc "$path" && printf '%s\n' "$path"; done
}
skip_dir() {
  case "$1" in node_modules|.*|venv|build|dist|target|vendor|__pycache__) return 0 ;; esac
  return 1
}
# scan <dir> <depth>: print every repo or worktree root below dir (a folder with .git); never
# descends into a repo.
scan() {
  local d=$1 depth=$2 c
  if [ -e "$d/.git" ]; then printf '%s\n' "$d"; return; fi
  [ "$depth" -gt 0 ] || return 0
  for c in "$d"/*/; do
    c=${c%/}
    [ -d "$c" ] && [ ! -L "$c" ] || continue
    skip_dir "$(basename "$c")" || scan "$c" $((depth - 1))
  done
}
depth=${QUALITY_GATE_SCAN_DEPTH:-4}
case $depth in ''|*[!0-9]*) depth=4 ;; esac
cands=$(grep -v '^$' "$marker" 2>/dev/null)
if [ -n "$cwd" ] && [ -d "$cwd" ]; then
  top=$(repo_root "$cwd")
  if [ -n "$top" ]; then
    cands=$(printf '%s\n%s\n' "$cands" "$top")
  else
    cwdp=$(cd "$cwd" && pwd -P)
    # Never sweep the whole home folder or the disk looking for repos.
    case "$cwdp" in "$home"|/) ;; *) cands=$(printf '%s\n%s\n' "$cands" "$(scan "$cwdp" "$depth")") ;; esac
  fi
fi
roots=""
while IFS= read -r r; do
  [ -n "$r" ] || continue
  rr=$(repo_root "$r") && [ "$rr" = "$r" ] || continue
  [ -n "$(changed_files "$r" | head -n 1)" ] && roots+="$r"$'\n'
done < <(printf '%s\n' "$cands" | sort -u)
roots=$(printf '%s' "$roots" | grep -v '^$')
[ -z "$roots" ] && { rm -f "$marker" "$state/base-$sid" "$state/unfinished-$sid"; exit 0; }
# Roots not finished last time go last.
unf="$state/unfinished-$sid"
prev_unf=$(grep -v '^$' "$unf" 2>/dev/null)
roots=$(grep -vxF -f <(printf '%s\n' "$prev_unf") <<<"$roots"; grep -xF -f <(printf '%s\n' "$prev_unf") <<<"$roots")
running=""

has() { jq -e --arg s "$1" '.scripts[$s] // empty' package.json >/dev/null 2>&1; }
dep() { jq -e --arg d "$1" '((.dependencies // {}) + (.devDependencies // {}))[$d]' package.json >/dev/null 2>&1; }
# run_cmd <cmd> <seconds>: run in its own process group (set -m), output to $log. A perl
# watchdog (macOS has no GNU timeout), in its own process group too so a cancelled hook's
# group kill can't take it along, polls the hook's pid: when time is up (sets tmo=1 via a
# flag file) or the hook is gone, it TERMs the check's group and KILLs it 5 s later. Its
# output goes to /dev/null so it never holds the hook's pipes.
# Where setpgid is restricted (Bash sandbox) the forked child can fail it and bash says so on
# the stderr it had before the job's own redirections: the braces keep that off the hook's.
# The check's output passes through step_timer (perl, so bash 3.2 needs no EPOCHREALTIME):
# it copies every line to $log and writes "step<TAB>seconds" to $log.steps whenever a
# "## <name>" line starts a new step, at the end, or when the group is TERMed.
# A check is done when it exits, not when the pipe closes (a background child it leaves
# would hold the pipe open): the wrapper prints "<nonce> <exit code>" after the check, and
# step_timer exits with that code as soon as it reads that line. The blank line before
# the marker (printed in case the output lacks a final newline) is dropped.
step_timer='use Time::HiRes qw(time); $| = 1;
  open(S, ">>", shift) or die; select((select(S), $| = 1)[0]);
  my $mk = shift;
  my ($n, $t, $held) = ("(start)", time, "");
  sub step { my $d = time - $t; printf S "%s\t%.1f\n", $n, $d unless $n eq "(start)" && $d < 0.1 }
  $SIG{$_} = sub { step(); exit 143 } for qw(TERM INT HUP);
  while (defined(my $l = <STDIN>)) {
    if ($l =~ /^\Q$mk\E (\d+)$/) { step(); exit $1 }
    print $held; $held = "";
    if ($l eq "\n") { $held = $l; next }
    print $l;
    if ($l =~ /^## (.+?)\s*$/) { step(); ($n, $t) = ($1, time); $n =~ s/ \(.*\)$//; $n =~ s/\t/ /g }
  }
  print $held; step(); exit 1;'
timings=${QUALITY_GATE_TIMINGS:-$state/timings.tsv}
now() { perl -MTime::HiRes=time -e 'printf "%.2f", time'; }
# record <cmd> <start> <result>: the command's steps and its total, one line each.
record() {
  local when c=${1:0:80} total last=""
  case $1 in
    "$sec_cmd") c="security gate" ;;
    "${gate_cmd:-}") c="repo-rules gate" ;;
  esac
  when=$(date +%FT%T)
  total=$(awk -v a="$2" -v b="$(now)" 'BEGIN { printf "%.1f", b - a }')
  [ -s "$log.steps" ] && last=$(tail -n 1 "$log.steps")
  {
    [ -s "$log.steps" ] && sed '$d' "$log.steps" | while IFS="$(printf '\t')" read -r s d; do
      printf '%s\t%s\t%s\t%s\t%s\t%s\tok\n' "$when" "$sid" "$root" "$c" "$s" "$d"
    done
    [ -n "$last" ] && printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$when" "$sid" "$root" "$c" "$last" "$3"
    printf '%s\t%s\t%s\t%s\ttotal\t%s\t%s\n' "$when" "$sid" "$root" "$c" "$total" "$3"
  } >> "$timings" 2>/dev/null
  rm -f "$log.steps"
}
run_cmd() {
  local flag="$log.timeout" pid w rc
  rm -f "$flag" "$log.steps"; tmo=0
  set -m
  # ( eval ) so an `exit` in the check can't skip the end marker.
  { bash -c '{ ( eval "$1" ); printf "\n%s %s\n" "$4" "$?"; } 2>&1 | perl -e "$2" "$3" "$4"; exit "${PIPESTATUS[1]}"' \
    qg "$1" "$step_timer" "$log.steps" "QG-END-$$-$RANDOM$RANDOM" </dev/null >>"$log" 2>&1 &
  } 2>>"$log"
  pid=$!
  { perl -e '($s, $p, $f, $h) = @ARGV; $end = time + $s;
    while (time < $end && kill(0, $h)) { select(undef, undef, undef, 0.2) }
    if (kill(0, $h)) { open(F, ">", $f); close F }
    kill "TERM", -$p; sleep 5; kill "KILL", -$p' "$2" "$pid" "$flag" "$$" </dev/null >/dev/null 2>&1 &
  } 2>/dev/null
  w=$!
  set +m
  wait "$pid" 2>/dev/null; rc=$?
  if [ -e "$flag" ]; then rm -f "$flag"; tmo=1; return 1; fi # watchdog goes on to KILL stragglers
  kill "$w" 2>/dev/null; wait "$w" 2>/dev/null
  return $rc
}
done_roots=() failed_roots=() failed_cmds=() failed_logs=() skipped_roots=() notes=()
unfinished_roots=() tnotes=() nchecked=()
# Drop the handled roots; keep failed/skipped/unfinished ones, not-yet-gated ones and any
# recorded meanwhile. Called after every root, so a kill mid-run keeps the progress.
save_marker() {
  local rest
  rest=$({ grep -v '^$' "$marker" 2>/dev/null
    printf '%s\n' ${failed_roots[@]+"${failed_roots[@]}"} ${skipped_roots[@]+"${skipped_roots[@]}"} \
      ${unfinished_roots[@]+"${unfinished_roots[@]}"}; } |
    grep -v '^$' | grep -vxF -f <(printf '%s\n' ${done_roots[@]+"${done_roots[@]}"}) | sort -u)
  if [ -z "$rest" ]; then rm -f "$marker" "$unf"; return; fi
  printf '%s\n' "$rest" > "$marker.$$" && mv "$marker.$$" "$marker"
  # Not finished: left so last time and not handled now, unfinished now, or running now
  # (a cancelled hook leaves it there). Only roots still in the marker.
  rest=$({ printf '%s\n' "$prev_unf" ${unfinished_roots[@]+"${unfinished_roots[@]}"} "$running"; } |
    grep -v '^$' | grep -vxF -f <(printf '%s\n' ${done_roots[@]+"${done_roots[@]}"} \
      ${failed_roots[@]+"${failed_roots[@]}"} ${skipped_roots[@]+"${skipped_roots[@]}"}) |
    grep -xF -f "$marker" | sort -u)
  if [ -z "$rest" ]; then rm -f "$unf"; else printf '%s\n' "$rest" > "$unf.$$" && mv "$unf.$$" "$unf"; fi
}
while IFS= read -r root; do
  [ -n "$root" ] || continue
  # Root gone (worktree removed) or no longer a repo: nothing to gate.
  cd "$root" 2>/dev/null && [ "$(g rev-parse --show-toplevel 2>/dev/null)" = "$root" ] ||
    { done_roots+=("$root"); save_marker; continue; }

  common=$(g rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
  main=$root
  [ "$(basename "$common")" = .git ] && main=$(dirname "$common")
  key=${main#"$home"/}; key=${key//\//-}
  gate=$(find_gate "$key")
  # Untrusted root (outside the prefixes, no repo-rules gate): drop it, run nothing of it.
  if [ -z "$gate" ] && ! is_trusted "$root"; then
    nchecked+=("not checked: $root (outside trusted roots)"); done_roots+=("$root"); save_marker; continue
  fi

  cmds=() gate_cmd=""
  # Secrets and new vulnerable dependencies, in every gated repo, before its own checks.
  # Paths go in as %q words: the command is eval'ed, and a path may hold quotes or spaces.
  if [ -f "$secgate" ]; then cmds+=("$sec_cmd"); else nchecked+=("security gate missing: $secgate (not run in $root)"); fi
  nsec=${#cmds[@]}
  if [ -n "$gate" ]; then
    printf -v gate_cmd 'bash %q' "$gate"
    cmds+=("$gate_cmd")
  elif [ -f package.json ]; then
    pm=npm
    [ -f pnpm-lock.yaml ] && pm=pnpm
    [ -f yarn.lock ] && pm=yarn
    { [ -f bun.lockb ] || [ -f bun.lock ]; } && pm=bun
    has lint && cmds+=("$pm run lint")
    has typecheck && cmds+=("$pm run typecheck")
    [ ${#cmds[@]} -eq "$nsec" ] && has check && cmds+=("$pm run check")
    # Tests related to changed JS/TS files (vitest or jest), so "done" means tests ran too.
    changed=$({ g diff --name-only HEAD 2>/dev/null; g ls-files --others --exclude-standard; } |
      grep -E '\.(ts|tsx|js|jsx|mts|cts|vue|svelte)$' | sort -u | while IFS= read -r f; do [ -f "$f" ] && printf '%q ' "$f"; done)
    # Runner called from node_modules/.bin: `npm exec` swallows flags without `--` and
    # `bun exec` doesn't run package bins. No bin (e.g. Yarn PnP) -> step skipped.
    if [ -n "$changed" ]; then
      if dep vitest && [ -x node_modules/.bin/vitest ]; then
        cmds+=("CI=1 node_modules/.bin/vitest related --run --passWithNoTests $changed")
      elif dep jest && [ -x node_modules/.bin/jest ]; then
        cmds+=("CI=1 node_modules/.bin/jest --ci --findRelatedTests --passWithNoTests $changed")
      fi
    fi
  elif [ -f Makefile ] && grep -qE '^check:' Makefile; then
    cmds+=("make check")
  elif [ -f pyproject.toml ] && grep -q '^\[tool\.ruff' pyproject.toml && command -v ruff >/dev/null; then
    cmds+=("ruff check .")
  fi
  # Only the shared security gate in cmds is not a check of the repo's own.
  own=$((${#cmds[@]} - nsec))
  if [ "$own" -le 0 ]; then
    nchecked+=("not checked: $root (no check found)"); done_roots+=("$root"); save_marker; continue
  fi

  left=$((deadline - (SECONDS - start)))
  if [ "$left" -lt "$min_left" ]; then
    printf '%s\t%s\t%s\t-\ttotal\t0\tno-time\n' "$(date +%FT%T)" "$sid" "$root" >> "$timings" 2>/dev/null
    unfinished_roots+=("$root"); tnotes+=("$root: skipped, ${left}s left")
    nchecked+=("not checked: $root (skipped for time, ${left}s left; checked again at the next stop)"); save_marker; continue
  fi
  # Long roots would make the name exceed 255 bytes: hash them.
  name="last-$sid${root//\//-}.log"
  [ ${#name} -gt 200 ] && name="last-$sid-$(printf '%s' "$root" | cksum | cut -d' ' -f1).log"
  log="$state/$name"
  : > "$log"
  running=$root; save_marker
  failed="" timed_out=""
  for c in "${cmds[@]}"; do
    left=$((deadline - (SECONDS - start)))
    [ "$left" -ge 1 ] || { timed_out=$c; break; }
    echo "\$ $c" >> "$log"
    export QUALITY_GATE_REMAINING=$left
    t0=$(now) off=$(wc -c < "$log")
    if run_cmd "$c" "$left"; then
      res=ok; tail -c +$((off + 1)) "$log" | grep -q '^QUALITY-GATE-SKIPPED' && res=skipped
      record "$c" "$t0" "$res"; continue
    fi
    if [ "$tmo" = 1 ]; then timed_out=$c; record "$c" "$t0" timeout; else failed=$c; record "$c" "$t0" fail; fi
    break
  done
  if [ -n "$failed" ]; then
    failed_roots+=("$root"); failed_cmds+=("$failed"); failed_logs+=("$log")
  elif [ -n "$timed_out" ]; then
    unfinished_roots+=("$root"); tnotes+=("$root: \`$timed_out\` stopped at the time limit (log: $log)")
    nchecked+=("not checked: $root (timed out: \`$timed_out\`; log: $log)")
  else
    skip=$(grep -m1 '^QUALITY-GATE-SKIPPED' "$log")
    if [ -n "$skip" ]; then
      skip=${skip#QUALITY-GATE-SKIPPED}; skip=${skip#:}; skip=${skip# }
      notes+=("$root: $skip"); skipped_roots+=("$root")
      nchecked+=("not checked: $root (skipped: ${skip:-no reason given})")
    else
      done_roots+=("$root")
    fi
    rm -f "$log"
  fi
  running=""; save_marker
done <<< "$roots"

active=$(printf '%s' "$input" | jq -r '.stop_hook_active // false')
# Already blocked once this turn: don't block again (a weak model could loop), but say so.
[ "$active" = true ] && done_roots+=(${failed_roots[@]+"${failed_roots[@]}"})
save_marker
# Base HEADs only for roots still in the marker.
if [ -f "$state/base-$sid" ]; then
  if [ -f "$marker" ]; then
    awk -F'\t' 'NR == FNR { keep[$0] = 1; next } ($1 in keep)' "$marker" "$state/base-$sid" > "$state/base-$sid.$$" &&
      mv "$state/base-$sid.$$" "$state/base-$sid"
  else rm -f "$state/base-$sid"; fi
fi

note=""
[ ${#nchecked[@]} -gt 0 ] && note="Quality gate: $(printf '%s; ' "${nchecked[@]}")"
if [ ${#failed_roots[@]} -eq 0 ]; then
  [ -n "$note" ] && jq -n --arg m "$note" '{systemMessage: $m}'
  exit 0
fi

if [ "$active" = true ]; then
  msg="Quality gate: "
  for i in "${!failed_roots[@]}"; do msg+="still failing: ${failed_roots[$i]} (\`${failed_cmds[$i]}\`, log: ${failed_logs[$i]}); "; done
  jq -n --arg m "$msg${note#Quality gate: }" '{systemMessage: $m}'
  exit 0
fi
reason=$(
  for i in "${!failed_roots[@]}"; do
    echo "Quality gate failed in ${failed_roots[$i]}: \`${failed_cmds[$i]}\`. Fix the errors below (do not weaken or skip checks), then finish."
    # Start, failures and tail; the whole log stays in the file it names.
    bash "$pruner" "${failed_logs[$i]}" 2>/dev/null ||
      { tail -n 60 "${failed_logs[$i]}"; echo "Full log: ${failed_logs[$i]}"; }
  done
)
msg="Quality gate failed in $(printf '%s ' "${failed_roots[@]}")"
[ -n "$note" ] && msg+="; ${note#Quality gate: }"
jq -n --arg r "$reason" --arg m "$msg" '{decision: "block", reason: $r, systemMessage: $m}'
exit 0
