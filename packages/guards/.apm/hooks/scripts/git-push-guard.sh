#!/usr/bin/env bash
# PreToolUse nudge (Bash, GitKraken push/commit); logic in git-push-guard.py.
# The script exits 3 to deny; that becomes 2 here. Any other failure (crash, missing file,
# timeout) lets the command run, and the git-side guard decides.
python3 -I "$(dirname "${BASH_SOURCE[0]}")/git-push-guard.py"
[ $? -eq 3 ] && exit 2
exit 0
