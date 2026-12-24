#!/usr/bin/env bash
# Checks packages/paseo/.apm/skills/paseo-worktree/scripts/paseo_worktree.py against real git repos (bare
# origins under $TMPDIR) and a fake paseo CLI that keeps its state in a JSON file.
set -u
cd "$(dirname "$0")/.." || exit 1
tool=$(pwd -P)/packages/paseo/.apm/skills/paseo-worktree/scripts/paseo_worktree.py
made=$(mktemp -d "${TMPDIR:-/tmp}/paseo-worktree.XXXXXX") && [ -n "$made" ] || exit 1
T=$(cd "$made" && pwd -P) || exit 1
trap 'rm -rf "${T:?}"' EXIT
fails=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name test; git config --global user.email test@example.invalid
git config --global init.defaultBranch main; git config --global commit.gpgsign false

# Fake paseo: project ls, workspace create/ls/archive. Worktrees go under $T/wt.
cat >"$T/paseo" <<'PY'
#!/usr/bin/env python3
import json, os, subprocess, sys
st = os.environ["FAKE_PASEO_STATE"]
s = json.load(open(st))
a = [x for x in sys.argv[1:] if x != "--json"]
open(st + ".log", "a").write(" ".join(a) + "\n")
def opt(k): return a[a.index(k) + 1]
if a[:2] == ["project", "ls"]:
    out = s["projects"]
elif a[:2] == ["workspace", "ls"]:
    out = [dict(w) for w in s["workspaces"] if not w.get("archived")]
    # FAKE_STARTS=<name>: that workspace starts running right after the first listing.
    for w in s["workspaces"]:
        if w["name"] == os.environ.get("FAKE_STARTS"): w["status"] = "running"
elif a[:2] == ["workspace", "create"]:
    br, path = opt("--new-branch"), opt("--path")
    cwd = os.path.join(os.environ["FAKE_WT"], br.replace("/", "-"))
    subprocess.run(["git", "-C", path, "worktree", "add", "-q", "-b", br, cwd, opt("--base")], check=True)
    proj = next(p for p in s["projects"] if p["projectId"] == opt("--project"))
    out = {"workspaceId": "wks_" + br.replace("/", "-"), "project": proj["name"], "name": br,
           "isolation": "worktree", "status": "done", "cwd": cwd, "background": False}
    s["workspaces"].append(dict(out))
elif a[:2] == ["workspace", "archive"]:
    w = next(w for w in s["workspaces"] if w["workspaceId"] == a[2])
    subprocess.run(["git", "-C", w["cwd"], "worktree", "remove", w["cwd"]], check=False)
    w["archived"] = True
    out = {"workspaceId": a[2], "status": "archived"}
else:
    sys.exit("fake paseo: unknown " + " ".join(a))
json.dump(s, open(st, "w"))
print(json.dumps(out))
PY
chmod +x "$T/paseo"
export PASEO_BIN="$T/paseo" FAKE_PASEO_STATE="$T/state.json" FAKE_WT="$T/wt"
pwt() { python3 -I "$tool" "$@"; }
mkdir -p "$T/wt"

# Code/group/sub/repo with origin; groups registered at Code/group and Code/group/sub.
git init -q --bare "$T/origin.git"
mkdir -p "$T/Code/group/sub"
git clone -q "$T/origin.git" "$T/Code/group/sub/repo" 2>/dev/null
R="$T/Code/group/sub/repo"
git -C "$R" commit -q --allow-empty -m init && git -C "$R" push -q origin main
git -C "$T/origin.git" symbolic-ref HEAD refs/heads/main
git -C "$R" remote set-head origin -a >/dev/null
git -C "$R" push -q origin main:development
# Somebody else pushes after our clone: `new` must fetch it.
git clone -q "$T/origin.git" "$T/other" 2>/dev/null
git -C "$T/other" commit -q --allow-empty -m newer && git -C "$T/other" push -q origin main
newer=$(git -C "$T/other" rev-parse main)
cat >"$T/state.json" <<EOF
{"projects": [
  {"projectId": "prj_group", "name": "group", "kind": "non_git", "path": "$T/Code/group"},
  {"projectId": "prj_sub", "name": "group · sub", "kind": "non_git", "path": "$T/Code/group/sub"},
  {"projectId": "prj_other", "name": "elsewhere", "kind": "non_git", "path": "$T/Code/elsewhere"},
  {"projectId": "prj_own", "name": "own repo", "kind": "git", "path": "$T/Code/group/own"},
  {"projectId": "prj_outer", "name": "outer git", "kind": "git", "path": "$T/Code/group/outer"}],
 "workspaces": []}
EOF

# --- new
out=$(cd "$R" && pwt new feature/a 2>&1)
grep -q -- "--project prj_sub" "$T/state.json.log" && pass "new: picks the closest group" || fail "new: closest group -> $(cat "$T/state.json.log")"
[ "$(git -C "$T/wt/feature-a" rev-parse HEAD)" = "$newer" ] && pass "new: fetched, branched from origin/main" || fail "new: base -> $out"
mkdir -p "$R/deep/dir"
(cd "$R/deep/dir" && pwt new feature/b >/dev/null 2>&1) && grep -q -- "--path $R " "$T/state.json.log" \
  && pass "new: from a subfolder uses the repo root" || fail "new: subfolder"
(cd "$T/wt/feature-a" && pwt new feature/c >/dev/null 2>&1) && [ "$(grep -c -- "--path $R " "$T/state.json.log")" = 3 ] \
  && pass "new: from a linked worktree uses the main checkout" || fail "new: linked worktree"
(cd "$R" && pwt new feature/d --base development >/dev/null 2>&1) && grep -q -- "--base refs/remotes/origin/development" "$T/state.json.log" \
  && pass "new: bare --base means origin/<base>" || fail "new: --base"
(cd "$R" && pwt new feature/a >/dev/null 2>&1) && fail "new: existing branch accepted" || pass "new: refuses an existing branch"
(cd "$R" && pwt new feature/x --base nope >/dev/null 2>&1) && fail "new: missing base accepted" || pass "new: refuses a missing base"
(cd "$R" && pwt new feature/y --base refs/heads/main >/dev/null 2>&1) && fail "new: local base accepted in a repo with a remote" || pass "new: refuses a local base when there is a remote"
git -C "$R" tag v-local origin/main
(cd "$R" && pwt new feature/y --base refs/tags/v-local >/dev/null 2>&1) && fail "new: tag base accepted" || pass "new: refuses a tag as base when there is a remote"
# A narrowed fetch refspec leaves origin/development stale while the fetch succeeds.
git -C "$R" config remote.origin.fetch +refs/heads/main:refs/remotes/origin/main
git -C "$T/other" push -q origin HEAD:development 2>/dev/null
out=$(cd "$R" && pwt new feature/y --base development 2>&1) && fail "new: stale base accepted" || \
  { echo "$out" | grep -q "the fetch didn't refresh it" && pass "new: refuses a base the fetch didn't refresh" || fail "new: stale base -> $out"; }
git -C "$R" config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
git init -q "$T/lonely"; git -C "$T/lonely" commit -q --allow-empty -m init
out=$(cd "$T/lonely" && pwt new feature/x 2>&1) && fail "new: no group accepted" || \
  { echo "$out" | grep -q "no Paseo group project contains" && pass "new: no group, clear error" || fail "new: no group -> $out"; }

git init -q "$T/Code/group/own"; git -C "$T/Code/group/own" commit -q --allow-empty -m init
(cd "$T/Code/group/own" && pwt new feature/own --base refs/heads/main >/dev/null 2>&1) && grep -q -- "--path $T/Code/group/own --project prj_own" "$T/state.json.log" \
  && pass "new: a repo's own git project wins" || fail "new: own project"
git init -q "$T/Code/group/outer"; git -C "$T/Code/group/outer" commit -q --allow-empty -m init
git init -q "$T/Code/group/outer/inner"; git -C "$T/Code/group/outer/inner" commit -q --allow-empty -m init
(cd "$T/Code/group/outer/inner" && pwt new feature/inner --base main >/dev/null 2>&1) && grep -q -- "--path $T/Code/group/outer/inner --project prj_group" "$T/state.json.log" \
  && pass "new: an enclosing git project never wins over the group" || fail "new: enclosing git project"

# --- clean. Reset the workspaces and build one per case.
python3 -I - "$T/state.json" <<'PY'
import json, sys; s = json.load(open(sys.argv[1])); s["workspaces"] = [{**w, "archived": True} for w in s["workspaces"]]; json.dump(s, open(sys.argv[1], "w"))
PY
for w in feature-own feature-inner; do git -C "$T/wt/$w" worktree remove --force "$T/wt/$w"; done
for w in feature-a feature-b feature-c feature-d; do git -C "$R" worktree remove --force "$T/wt/$w"; done
git -C "$R" branch -q -D feature/a feature/b feature/c feature/d
mk() { (cd "$R" && pwt new "$1" >/dev/null 2>&1) || fail "setup $1"; }
work() { git -C "$T/wt/${1//\//-}" commit -q --allow-empty -m "$1"; }
pushb() { git -C "$T/wt/${1//\//-}" push -q -u origin "$1" 2>/dev/null; }
mk merged;   work merged;   pushb merged;   git -C "$R" push -q origin merged:main
mk gone;     work gone;     pushb gone;     git -C "$R" push -q origin --delete gone 2>/dev/null
mk open;     work open;     pushb open
mk local;    work local
mk dirty;    work dirty;    pushb dirty;    git -C "$R" push -q origin dirty:main; touch "$T/wt/dirty/new.txt"
mk later;    work later;    pushb later;   work later; git -C "$R" push -q origin --delete later 2>/dev/null
mk tagged;   work tagged;   pushb tagged;  git -C "$R" tag tagged origin/main
mk tracks;   git -C "$T/wt/tracks" branch -q --set-upstream-to=origin/main
mk busy;     work busy;     pushb busy;     git -C "$R" push -q origin busy:main
mk ahead;    work ahead;    pushb ahead;    git -C "$R" push -q origin ahead:main
work ahead; git -C "$T/wt/ahead" push -q origin ahead 2>/dev/null; git -C "$T/wt/ahead" reset -q --hard HEAD~1
mk starts;   work starts;   pushb starts;   git -C "$R" push -q origin starts:main
git init -q "$T/subsrc"; git -C "$T/subsrc" commit -q --allow-empty -m init
mk subs; git -C "$T/wt/subs" -c protocol.file.allow=always submodule add -q "$T/subsrc" "lib tools/sub" 2>/dev/null
git -C "$T/wt/subs" commit -q -m subs; pushb subs; git -C "$R" push -q origin subs:main
git -C "$T/wt/subs" config "submodule.lib tools/sub.active" false  # inactive, but still checked out
python3 -I - "$T/state.json" <<'PY'
import json, sys; s = json.load(open(sys.argv[1]))
for w in s["workspaces"]:
    if w["name"] == "busy": w["status"] = "running"
json.dump(s, open(sys.argv[1], "w"))
PY

later_tip=$(git -C "$R" rev-parse refs/heads/later)
out=$(pwt clean --dry-run 2>&1)
[ -d "$T/wt/merged" ] && echo "$out" | grep -q "clean merged" && echo "$out" | grep -q "clean gone" \
  && pass "clean --dry-run: lists, changes nothing" || fail "clean --dry-run -> $out"
out=$(pwt clean </dev/null 2>&1) && fail "clean: ran without a terminal or --yes" || \
  { [ -d "$T/wt/merged" ] && pass "clean: no terminal and no --yes, refuses" || fail "clean: no tty -> $out"; }
only=$(pwt clean --dry-run 2>&1 | sed -n 's/^To clean exactly these: clean --yes --only //p' | tr ' ' '\n' | grep '^wks_merged@')
out=$(pwt clean --yes --only "$only" 2>&1)
[ ! -d "$T/wt/merged" ] && [ -d "$T/wt/gone" ] && pass "clean --only: cleans just the approved ones" || fail "clean --only -> $out"
# A git-ignored file that turns up after the list was approved stops the clean-up.
only=$(pwt clean --dry-run 2>&1 | sed -n 's/^To clean exactly these: clean --yes --only //p' | tr ' ' '\n' | grep '^wks_gone@')
echo '*.db' >>"$R/.git/info/exclude"; touch "$T/wt/gone/local.db"
out=$(pwt clean --yes --only "$only" 2>&1)
[ -n "$only" ] && [ -f "$T/wt/gone/local.db" ] && pass "clean --only: refuses when an ignored file appeared" || fail "clean --only ignored -> $out"
pwt clean --dry-run 2>&1 | grep -q "clean gone .*git-ignored, deleted too: local.db" && pass "clean --dry-run: names ignored files" || fail "clean --dry-run: ignored file not named"
# The same inside an ignored folder that was already on the list.
echo 'tmp/' >>"$R/.git/info/exclude"; mkdir "$T/wt/gone/tmp"; touch "$T/wt/gone/tmp/a"
only=$(pwt clean --dry-run 2>&1 | sed -n 's/^To clean exactly these: clean --yes --only //p' | tr ' ' '\n' | grep '^wks_gone@')
touch "$T/wt/gone/tmp/local.db"
out=$(pwt clean --yes --only "$only" 2>&1)
[ -n "$only" ] && [ -f "$T/wt/gone/tmp/local.db" ] && pass "clean --only: refuses when a file appeared in an ignored folder" || fail "clean --only ignored folder -> $out"
rm -rf "$T/wt/gone/local.db" "$T/wt/gone/tmp"
gone_tip=$(git -C "$R" rev-parse refs/heads/gone)
out=$(pwt clean --yes --only "wks_gone@gone@0000000000000000000000000000000000000000@gone" 2>&1)
[ -d "$T/wt/gone" ] && echo "$out" | grep -q "skip  gone: its branch, commit or action changed" && pass "clean --only: refuses a branch that moved" || fail "clean --only moved -> $out"
out=$(pwt clean --yes --only "wks_gone@merged@$gone_tip@gone" 2>&1)
[ -d "$T/wt/gone" ] && echo "$out" | grep -q "skip  gone: its branch, commit or action changed" && pass "clean --only: refuses a different action than approved" || fail "clean --only action -> $out"
out=$(pwt clean --yes 2>&1) && fail "clean: bare --yes ran" || \
  { [ -d "$T/wt/open" ] && [ -d "$T/wt/ahead" ] && echo "$out" | grep -q "needs --only" && pass "clean: --yes without --only refuses" || fail "clean: bare --yes -> $out"; }
dry=$(pwt clean --dry-run 2>&1); all=$(echo "$dry" | sed -n 's/^To clean exactly these: clean --yes --only //p')
out=$(FAKE_STARTS=starts pwt clean --yes --only $all 2>&1)
[ -d "$T/wt/ahead" ] && git -C "$R" show-ref -q refs/heads/ahead && pass "clean: keeps a branch whose pushed tip isn't merged" || fail "clean: ahead -> $out"
[ -d "$T/wt/starts" ] && git -C "$R" show-ref -q refs/heads/starts && echo "$out" | grep -q "fail  starts: changed since the list" \
  && pass "clean: rechecks each workspace right before archiving" || fail "clean: starts -> $out"
[ ! -d "$T/wt/merged" ] && ! git -C "$R" show-ref -q refs/heads/merged && pass "clean: merged branch removed" || fail "clean: merged -> $out"
[ ! -d "$T/wt/gone" ] && git -C "$R" show-ref -q refs/heads/gone && pass "clean: deleted remote branch: folder removed, branch kept" || fail "clean: gone -> $out"
[ ! -d "$T/wt/later" ] && [ "$(git -C "$R" rev-parse refs/heads/later)" = "$later_tip" ] && pass "clean: a commit after the last push survives" || fail "clean: later -> $out"
[ -d "$T/wt/tagged" ] && git -C "$R" show-ref -q refs/heads/tagged && pass "clean: a tag can't stand in for the branch" || fail "clean: tagged -> $out"
[ -d "$T/wt/tracks" ] && pass "clean: a branch tracking origin/main isn't taken as pushed" || fail "clean: tracks -> $out"
[ -d "$T/wt/open" ] && pass "clean: keeps pushed, unmerged work" || fail "clean: open removed"
[ -d "$T/wt/local" ] && pass "clean: keeps never-pushed work" || fail "clean: local removed"
[ -f "$T/wt/dirty/new.txt" ] && echo "$dry" | grep -q "skip  dirty: merged into origin/main, but it has uncommitted" && pass "clean: keeps a dirty merged worktree" || fail "clean: dirty -> $out"
[ -d "$T/wt/busy" ] && echo "$dry" | grep -q "skip  busy" && pass "clean: keeps a workspace that isn't done" || fail "clean: busy -> $out"
[ -d "$T/wt/subs" ] && git -C "$R" show-ref -q refs/heads/subs && echo "$dry" | grep -q "skip  subs: .*initialized submodules" \
  && pass "clean: keeps a worktree with a checked-out submodule, even one marked inactive" || fail "clean: subs -> $dry"
out=$(pwt clean --dry-run 2>&1); echo "$out" | grep -q "Nothing to clean" && pass "clean: second run has nothing to do" || fail "clean: rerun -> $out"

echo; [ "$fails" = 0 ] && echo "all passed" || echo "$fails failed"
exit $((fails > 0))
