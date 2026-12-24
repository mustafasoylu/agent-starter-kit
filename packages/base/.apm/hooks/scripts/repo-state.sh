#!/usr/bin/env bash
# SessionStart: one line on the session's git repo (repo state check):
# branch, ahead/behind its upstream as of the last fetch, staged, changed and untracked
# counts, and a deleted upstream. Never fetches; silent outside a repo; gives up silently
# after about two seconds and never fails the session.
# Hooks run outside the sandbox and sandboxed sessions can write the repo, so it only runs
# git commands that run no repo program: no fsmonitor, no submodule recursion, no lazy
# fetch of a partial clone's missing objects (GIT_NO_LAZY_FETCH), and nothing that hashes
# work-tree files (diff-files and status do for racily clean entries, through the repo's
# clean filters). Changed files are counted from stat data instead: the index's stat
# (git ls-files --debug) against lstat, a racily clean entry counting as changed.
if [ "${1:-}" != --within-deadline ]; then
  input=$(cat)
  # macOS has no GNU timeout: perl runs the check in its own process group and kills it.
  printf '%s' "$input" | perl -MTime::HiRes=alarm -e '
    my $pid = fork() // exit 0;
    if (!$pid) { setpgrp(0, 0); exec @ARGV; exit 0 }
    $SIG{ALRM} = sub { kill "KILL", -$pid, $pid; exit 0 };
    alarm 2;
    waitpid $pid, 0;
  ' bash "$0" --within-deadline 2>/dev/null
  exit 0
fi
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
cwd=$(jq -r '.cwd // empty' 2>/dev/null)
[ -n "$cwd" ] && [ -d "$cwd" ] || exit 0
g() { GIT_CONFIG_NOSYSTEM=1 GIT_OPTIONAL_LOCKS=0 GIT_NO_LAZY_FETCH=1 git --no-optional-locks \
  -c core.fsmonitor=false -c core.untrackedCache=false -c submodule.recurse=false \
  -C "$cwd" "$@" 2>/dev/null; }
top=$(g rev-parse --show-toplevel) || exit 0
[ -n "$top" ] || exit 0
count() { grep -c . || true; }

branch=$(g symbolic-ref --quiet --short HEAD)
if [ -z "$branch" ]; then
  where="detached HEAD at $(g rev-parse --short HEAD)"
else
  where="branch $branch"
fi
up=""
if [ -n "$branch" ]; then
  remote=$(g config --get "branch.$branch.remote")
  merge=$(g config --get "branch.$branch.merge")
  if [ -n "$remote" ] && [ -n "$merge" ]; then
    upname="$remote/${merge#refs/heads/}"
    if counts=$(g rev-list --left-right --count 'HEAD...@{upstream}'); then
      read -r ahead behind <<<"$counts"
      up="upstream $upname: ahead $ahead, behind $behind"
      fetched=$(g rev-parse --path-format=absolute --git-path FETCH_HEAD) # per worktree
      if [ -n "$fetched" ] && [ -f "$fetched" ]; then
        age=$(( ($(date +%s) - $(python3 -I -c 'import os, sys; print(int(os.path.getmtime(sys.argv[1])))' "$fetched")) / 3600 ))
        up+=" (last fetch ${age}h ago)"
      fi
    else
      up="upstream $upname is gone (merged or deleted? the branch may be stale)"
    fi
  else
    up="no upstream"
  fi
fi
staged=$(g diff-index --cached --name-only HEAD -- | count)
# shellcheck disable=SC2016
stat_changed='
import os, re, sys
top, index, filemode = sys.argv[1], sys.argv[2], sys.argv[3] == "true"
try:
    ist = os.stat(index)
except OSError:
    print(0); sys.exit()
imt = (ist.st_mtime_ns // 10**9, ist.st_mtime_ns % 10**9)
rec = re.compile(rb"([0-7]+) [0-9a-f]+ ([0-3])\t([^\0]*)\0  ctime: [0-9]+:[0-9]+\n  mtime: ([0-9]+):([0-9]+)\n"
                 rb"  dev: [0-9]+\tino: [0-9]+\n  uid: [0-9]+\tgid: [0-9]+\n  size: ([0-9]+)\tflags: ([0-9a-f]+)\n")
n, seen = 0, set()
for m in rec.finditer(sys.stdin.buffer.read()):
    mode, stage, path, sec, ns, size, flags = m.groups()
    if mode == b"160000" or int(flags, 16) & (1 << 30) or path in seen:  # submodule, skip-worktree
        continue
    seen.add(path)
    if stage != b"0":
        n += 1; continue
    try:
        st = os.lstat(os.path.join(os.fsencode(top), path))
    except OSError:
        n += 1; continue
    mt = (st.st_mtime_ns // 10**9, st.st_mtime_ns % 10**9)
    want = (int(sec), int(ns))
    same = st.st_size == int(size) and (mt == want or (want[1] == 0 and mt[0] == want[0]))
    if mode == b"120000":
        same = same and os.path.islink(os.path.join(os.fsencode(top), path))
    elif filemode:  # core.fileMode: an executable-bit change is a change
        same = same and (mode == b"100755") == bool(st.st_mode & 0o100)
    if not same or mt >= imt:
        n += 1
print(n)
'
index=$(g rev-parse --path-format=absolute --git-path index)
filemode=$(g config --type=bool --get core.fileMode || echo true)
changed=$(g ls-files --stage --debug -z | python3 -I -c "$stat_changed" "$top" "$index" "$filemode" 2>/dev/null)
[ -n "$changed" ] || changed="?"
untracked=$(g ls-files --others --exclude-standard --directory --no-empty-directory | count)
line="Repo state ($top, not fetched): $where${up:+; $up}; $staged staged, $changed changed (stat), $untracked untracked. Fetch before deciding on a behind, stale or dirty state."
jq -cn --arg m "$line" '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $m}}'
exit 0
