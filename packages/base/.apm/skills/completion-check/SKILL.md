---
name: completion-check
description: The one final review of a finished task by a different model before you call it done. Use when the change is committed (or the exact files are fixed) and its checks pass - not after every step.
---

# Completion check

One independent review per task, at the end, by a model other than the one that wrote the
change. It replaces review after every step: a fresh reader on a different model catches
what the author's model is blind to, and doing it once keeps the cost down.

The user's rules (`my-setup`, else the base rules) name the reviewer (which client and
model) and the fallback. This skill names none.

## When

- The task's outcome is reached, its checks pass, and the change is committed on its
  branch (or, for an uncommitted review, the exact files are fixed).
- Skip it for changes with no behavioural effect (typos, formatting) and say so in the
  hand-over. Instructions, CI and hooks do have an effect.

## How

1. Collect the input: the goal and its "done when", the repo or worktree path, the base
   and head SHA, the checks you ran with their results, and anything you couldn't check.
   Add the deadline if there is one, so the reviewer knows whether to go deep or quick.
2. Start the reviewer the `my-setup` rule names, in a fresh session with no access to your
   conversation, and give it the input plus the `reviewer` agent's instructions (in Claude
   Code, the `reviewer` sub-agent with its model set explicitly to one other than yours; elsewhere, paste them into the
   reviewer's prompt). It reviews `git diff <base>..<head>`, not your summary.
3. Read the verdict. Fix every `Important` finding, rerun the checks the fix touches,
   commit, and ask the same reviewer to re-check the new SHA. `Nit` findings are your call;
   `Pre-existing` ones go in the hand-over.
4. Stop after three fix rounds. If `Important` findings remain, hand over as incomplete:
   the open findings, what you tried, and your current diagnosis. Don't start a new
   reviewer to get a clean slate.

## Hand-over

Include the reviewer and model, the verdict with its SHA, findings fixed and left open,
and the checks run and not run. If the reviewer wasn't reachable (its service is down, no
quota), say so and name the fallback you used, or leave the task marked "completion check
pending".
