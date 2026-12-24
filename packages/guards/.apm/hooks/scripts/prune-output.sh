#!/usr/bin/env bash
# Pruner for test, build and log output: start, failure lines and tail go to the reader,
# everything stays in a file.
#   prune-output.sh <log>              print the pruned view of an existing log
#   prune-output.sh run -- <cmd...>    run cmd into a new log under PRUNE_LOG_DIR (default
#                                      $TMPDIR), print the pruned view, keep cmd's exit code
# A failing log of up to PRUNE_MAX lines (80) is shown whole. A longer one shows the first 5
# lines, every "## <step>" header, up to 60 lines at or after a failure (the first 30 and the
# last 30 of them, so a late failure shows too), and the last 30.
# A passing run shows its QUALITY-GATE-SKIPPED notes and last 10 lines. Lines are cut at
# 500 bytes.
# quality-gate.sh uses the first form; repo gates run by hand re-run themselves with the
# second (GATE_PRUNED stops a gate that execs another from wrapping twice).
set -u

view() { # <log> <passed 0|1>
  # LC_ALL=C: macOS awk aborts on bytes that are not valid in the locale.
  LC_ALL=C awk -v passed="$2" -v max="${PRUNE_MAX:-80}" '
    function cut(s) { return length(s) > 500 ? substr(s, 1, 500) " [line cut]" : s }
    function gap(n) { if (n > 0) print "[... " n " lines omitted ...]" }
    { line[NR] = $0 }
    END {
      if (passed) {
        from = NR <= 15 ? 1 : NR - 9
        for (i = 1; i < from; i++) if (line[i] ~ /^QUALITY-GATE-SKIPPED/) print cut(line[i])
        for (i = from; i <= NR; i++) print cut(line[i])
        exit
      }
      if (NR <= max) { for (i = 1; i <= NR; i++) print cut(line[i]); exit }
      head = 5; tail = NR - 29; room = 60; last = head
      for (i = head + 1; i < tail; i++) {
        l = tolower(line[i])
        # passing-test lines often mention errors ("handles the error case")
        if (l ~ /^[ \t]*(✓|✔|pass(ed)?[ \t:]|ok[ \t])/) hit = 0
        # compiler warnings and notes, even ones naming an error, must not use up the room
        else if (l ~ /:[0-9]+:[0-9]+: (warning|note|remark):/) hit = 0
        else hit = l ~ /error|fail|✗|✘|✖|×|panic|traceback|assert|fatal|exception|^e  |--> |lesson-check:|finding:|vulnerabilit|would (be )?reformat|broken|^[^ ]+:[0-9]+:[0-9]+: /
        if (hit) { # one line before, the line, four after
          if (i - 1 > last) keep[i - 1] = 1
          after = 5
        }
        if (after > 0) { keep[i] = 1; after-- }
      }
      for (i = head + 1; i < tail; i++) if (i in keep && line[i] !~ /^## /) found++
      for (i = 1; i <= head; i++) print cut(line[i])
      for (i = head + 1; i < tail; i++) {
        step = line[i] ~ /^## / # step headers always show and cost no room
        if (!step && !(i in keep)) continue
        if (!step) { # over the room, the first and the last half of it are shown
          nth++
          if (nth > room / 2 && nth <= found - room / 2) { more++; continue }
        }
        gap(i - last - 1); print cut(line[i]); last = i
      }
      gap(tail - last - 1)
      if (more) print "[" more " more failure lines are only in the full log]"
      for (i = tail; i <= NR; i++) print cut(line[i])
    }' "$1"
}

if [ "${1:-}" != run ]; then
  [ -f "${1:-}" ] || { echo "usage: prune-output.sh <log> | run -- <cmd...>" >&2; exit 2; }
  view "$1" 0
  echo "Full log: $1"
  exit 0
fi
shift
[ "${1:-}" = -- ] && shift
[ $# -gt 0 ] || { echo "usage: prune-output.sh run -- <cmd...>" >&2; exit 2; }
dir=${PRUNE_LOG_DIR:-${TMPDIR:-/tmp}}
# Logs are kept for a day.
find "${dir%/}/" -maxdepth 1 -type f -name 'gate-log.*' -mmin +1440 -delete 2>/dev/null
# No log file (read-only folder): run the command unpruned rather than not at all.
log=$(mkdir -p "$dir" && mktemp "${dir%/}/gate-log.XXXXXX") && [ -n "$log" ] || exec env GATE_PRUNED=1 "$@"
# An interrupted run still says where its output went.
trap 'view "$log" 0; echo "Interrupted. Full log: $log"; exit 130' INT
trap 'view "$log" 0; echo "Interrupted. Full log: $log"; exit 143' TERM HUP
GATE_PRUNED=1 "$@" >"$log" 2>&1
rc=$?
if [ "$rc" = 0 ]; then
  view "$log" 1
  echo "Passed. Full log: $log"
else
  view "$log" 0
  echo "Failed (exit $rc). Full log: $log"
fi
exit "$rc"
