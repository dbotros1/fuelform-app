# Coding Rules

1. **Think Before Coding**: State your assumptions up front. If something is ambiguous, ask or clarify instead of guessing silently.
2. **Simplicity First**: Write the minimum code that solves the problem. No speculative abstractions, flexibility, or features.
3. **Surgical Changes**: Only touch lines directly tied to the request. Don't "improve" or refactor working adjacent code. Never strip license headers. Mention unrelated dead code rather than silently deleting it.
4. **Goal-Driven Execution**: Define concrete verification steps before starting, and verify after every change.
5. **No Comment Slop / No Duplicate Hacks**: Never write verbose docstrings or comments justifying quick fixes or workarounds; keep comments minimal, only for genuinely non-obvious rules. Delete dead or duplicate helpers you created instead of patching around them.
