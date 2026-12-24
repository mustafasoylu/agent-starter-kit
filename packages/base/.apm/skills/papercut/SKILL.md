---
name: papercut
description: File a papercut when the environment (tool, hook, skill, script, doc, permission, sandbox) is broken or misleading and cost a retry; not for repo mistakes. Also triages the inbox when asked.
---

# Papercut

A papercut is a short report that something around you is broken or misleading. It goes
to an inbox the owner triages; it is never loaded into sessions. Your own mistakes in a
repo are not papercuts: save them as a lesson for that repo in agentmemory, or, where
agentmemory isn't set up, tell the user in your hand-over.

## When to file one
File it as soon as one of these happens, then carry on with your task:
- the same failure came back twice and the cause is outside your code (a tool, hook, skill or doc);
- a tool contradicts its own help or docs (a listed flag is rejected, a documented path is missing);
- something failed silently (exit 0 on an error, an empty result that should match, a wrong value without an error);
- you needed a workaround to get past the environment (sandbox, permissions, signing, a hook).

Don't file one for: an expected permission prompt, a test you broke, or a question for the owner.

## How to file one
1. Get the time: run `date '+%Y-%m-%dT%H:%M:%S%z'` (never estimate it).
2. Pick a short slug for the problem, e.g. `sandbox-blocks-gpg`.
3. Check the inbox first: `python3 -I <this skill's folder>/scripts/papercuts.py list`. If the
   same problem is already there, add one line under its `## Seen again` instead of a new file.
4. Write a new file with your file-writing tool (in Claude Code the Write tool; a shell
   redirect is blocked by the sandbox there)
   at `<inbox>/<YYYYMMDD-HHMM>-<slug>.md`, using the template below. `<inbox>` is the folder
   the `list` command names in its last line: `$PAPERCUT_DIR`, or `~/.claude/state/papercuts`
   when that is unset. Keep secrets, tokens and personal or customer data out of the report: the inbox may be
   synced or pushed. Leave committing to the owner.
5. Report it: add one line to your final report, `Filed papercut <slug>`.

```markdown
---
at: 2026-11-24T10:15:00+0100
area: sandbox            # tool | hook | skill | script | doc | permission | sandbox | other
subject: git commit       # the tool, hook, skill or file involved
repo: ~/Code/...          # or "none"
severity: workaround      # blocked | workaround | cost (wasted time/tokens only)
---
## Tried
The exact command or step.
## Expected
What should have happened, and why (doc, help text, earlier behaviour).
## Saw
The exact error or wrong result (one or two lines).
## Workaround
What got you past it, or "none".
## Fix
What would remove the problem at the source.
## Seen again
```

## Triage (when the owner asks)
1. Run `python3 -I <this skill's folder>/scripts/papercuts.py list` and read each file.
2. For each papercut pick one outcome, best first:
   - fix it at the source (the tool, hook, skill or doc), and verify the fix;
   - add a mechanical check (a repo `quality-gate`, or a hook);
   - save a lesson for the repo in agentmemory when the workaround is the only remedy;
   - drop it if it was a one-off.
3. Delete the papercut file once its outcome is done, and list the outcomes for the owner.

## Failures and fixes
| Failure | Fix |
|---|---|
| Write to the inbox is refused | Tell the owner in your report, with the papercut text inline; don't retry another way. |
| `papercuts.py` reports a file it can't parse | Fix that file's front matter (the `---` block) by hand. |
| The problem is your own mistake in a repo | Not a papercut: save a lesson for that repo in agentmemory. |
