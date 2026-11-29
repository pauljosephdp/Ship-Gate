# Plan: guard-bash heredoc gaps (from intent.md 2026-11-29)

## Files that change
- `.claude/hooks/guard-bash.sh`: the awk in `strip_messages` becomes a quote-aware scanner.
- `scripts/self-test.sh`: 23 new `hook_case` lines (20 block, 3 allow), committed failing first in two rounds.
- `README.md`: the guard-bash row. `docs/intent/2026-11-29-guard-heredoc-gaps/`.

## Order of work
1. Failing cases (commit 1). 2. Scanner (commit 2). 3. README, intent, checks, review.

## Risks
- A false block of a heredoc an agent writes. Covered by the allow cases: `-m "$(cat <<'EOF' … EOF )"`, `-F - <<-EOF`,
  two heredocs on one line, plus the existing `git commit -F - <<'EOF'` case.
- awk differences: no gawk-only features; self-test passes with mawk 1.3.4 and gawk.
- Misreads that hide a command only when a later line matches the misread word exactly (an unterminated heredoc is
  checked as commands): a heredoc inside backticks; a `#` right after a backslash-newline; a backslash-newline inside a
  heredoc word (`<<E\` + `OF`); a `case` pattern's `)` inside `$( )`. The base hook missed all of these too. `<<\X`
  (backslash first) is not taken as a heredoc, as in the base hook, so its body is checked.
- False blocks: `${x:-{}` leaves the brace count open, so later heredoc bodies in that command are checked as commands.
- `let x=1<<2` reads as a heredoc, as bash does.

## Proof
- `bash scripts/self-test.sh` → 0 failed (7, then 12 more, of the new cases fail before each scanner change).
- ShellCheck, `check-readme.sh origin/main`, `bash evals/run.sh` (`.claude/` changed) at or above the threshold.
