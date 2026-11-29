# Intent: guard-bash finds heredocs as bash does

Author: Claude
Source: known gaps listed in `docs/intent/2026-11-29-bug-hunt-fixes/plan.md` (reviewer findings on pauljosephdp/Ship-Gate#56)
Status: accepted
Accepted-by: Paul, 29 Nov 2026 ("fix the heredoc gaps in a follow-up PR")

## Problem

`strip_messages` in `.claude/hooks/guard-bash.sh` dropped heredoc bodies with a per-line regex that ignored quoting.
Each of these hid a push to main from the hook (exit 0):

- `cat <<EOF > f; git push origin main`: the rest of the line that starts a heredoc was dropped, but bash runs it.
- `x=$((a<<b)); git push origin main`: an arithmetic shift read as a heredoc.
- `git commit -m "x <<EOF" && git push origin main`, and `<<X` inside a multi-line quoted message: text read as a heredoc.

A second heredoc on one line (`cat <<A <<B`) was not tracked, so its body was checked as commands.

## Outcome

`strip_messages` scans the command once, tracking quotes, `$( )` and `(( ))` across lines, queues every heredoc word,
keeps the rest of the line, and skips each body to its terminator. Every misparse leaves more text checked, never less.

## Who is affected

Agent sessions in this repo only. Sites are not affected (the hook is not in `templates/caller/`), so no version.

## Open questions

None.
