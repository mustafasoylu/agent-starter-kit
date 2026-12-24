#!/usr/bin/env bash
# PreToolUse guard (Bash): no new branch or worktree from a stale fetch. Logic lives in
# branch-fetch-guard.py; it only reads FETCH_HEAD's age. Exit 2 = block.
exec python3 -I "$(dirname "${BASH_SOURCE[0]}")/branch-fetch-guard.py"
