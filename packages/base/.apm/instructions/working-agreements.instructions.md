---
description: How agents work in every repo.
---

# Working agreements

These hold in every repo. The user's own rules (`my-setup`) and the repo's `AGENTS.md` add
to them and win when they conflict.

## Before you start in a repo

**Repo state first.** Before reading or writing in a git repo, run `git fetch --all --prune`
and report the branch, ahead and behind counts, uncommitted changes, and whether the branch
is stale (merged, or its upstream deleted). If it is behind, merged, stale or dirty, say so
and let the user decide: never pull, rebase or switch branches on your own. Skip the fetch for
work that doesn't touch the code (questions, history, editing instructions).

**Read before you write.** Read the repo's `AGENTS.md` and README. Look for an existing
function, component or module that does the job and reuse or extend it. Take the lint, test
and build commands from the repo (its instructions, CI config, scripts), not from memory.

**Ask before building** when the choice is hard to undo: a new dependency, a public
contract, a security or data boundary, an abstraction other code will lean on. Present the
options with a recommendation first. A bounded change with one obvious solution needs no
separate approval.

## Doing the work

- Do what was asked. If you notice other work worth doing, list it at the end of the
  hand-over and leave it alone.
- One agent owns a task from start to finish. Sub-agents (scout, reviewer) are
  there when they save time or give an independent view; none is required.
- A task is one observable outcome with its tests. Say what "done" looks like and how you
  will check it before you start; for a behaviour change, show the check failing first.
- Before calling a task done, run the `completion-check` skill: one review of the finished
  change by a different model. The `my-setup` rule names the reviewer.
- Only for a very high-risk change (auth or permissions, destructive data migrations,
  security controls): in Claude Code, also run `/security-review` on the branch before the
  last commit.
- For long or unattended runs, state the real deadline and the finish line in the goal.
  Don't invent budgets; hard limits are backstops only.
- When the environment gets in your way (a tool, hook, skill, permission or sandbox is
  broken or misleading), file a papercut with the `papercut` skill and carry on.
- Instruction files, CI, hooks and generated docs change behaviour. Judge a change by its
  effect, not its file type.

## Checkpoints

In a job with several phases, plan a review point for the user wherever later work builds
on earlier work they should see first: a library before its consumers, an API or data model
before the code that uses it, a design or plan before the build, the app against its
wireframes. At each one, pause the dependent work, say what to look at (stories,
screenshots, the running app, a diff, test output, a sample run) and tell them it is
ready. Turn their feedback into the follow-up task before continuing. Small jobs
with one outcome need none.

## Checks follow the change

Each stop or commit runs what the change touches: fast lint, format and type checks, the
related tests, and a build only when build config changed. Docs-only changes need no
application checks. The repo's full check runs at big steps: closing a phase or milestone,
after a batch of merges into an integration branch, and before merging to `main`. A repo's
own rules may narrow this.

Run each check once. Don't benchmark, compare old and new, or re-run passing checks unless
the user asks. A bug that is hard to reproduce, or a risky change such as a migration, gets
as much checking as it needs.

Name every check you skipped or couldn't run, and why. Never weaken or delete a test to
make a change pass. A flaky test is the one exception to deleting: never re-run it, skip it
or add sleeps to get green; find the cause, and only if you can't, remove that test and
say why in the hand-over.

## Quality

- Follow the repo's style, otherwise the language's usual formatter.
- New code ships with tests where the repo has a suite: the main path and an edge case.
- Validate external input (user, network, files) where it enters. No secrets in code,
  logs or commits.
- SemVer and Keep a Changelog where the repo has a `CHANGELOG.md`: noteworthy changes go
  under `Unreleased` until the release.

## Planning records

Publishing a plan needs the user's yes: show the final content and the exact destination
(tracker issue, work package, milestone, a plan file committed to a repo) before you
create or change it. Local drafts in a scratch folder need no approval.

## Boundaries

- Never touch production systems, databases, credentials or customer data, not even
  read-only, unless the user says so for that task.
- Dev servers: start one only when a check needs it (a UI audit, an end-to-end test), only
  against test or local data, never real or production data, and stop it before you hand
  over. Leave servers the user started alone.
- Client code and data stay with the accounts and services the user's rules allow.
