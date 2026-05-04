## Summary
<!-- 1-2 sentences: what changed and why. Lead with context/motivation, not the mechanics. -->



**Changes:**
<!-- Bold area prefix per change, e.g. **Orchestrator**: ..., **Docs**: ... -->
-

<!-- Closes #N -->

## Design decisions
<!-- Why this approach? Trade-offs, alternatives rejected, invariants preserved. Delete if straightforward. -->

## Notes
<!-- Anything reviewers should know: scope boundaries, breaking changes, things intentionally deferred. Delete if none. -->

## Follow-ups
<!-- Issues filed or work deferred. Delete if none. -->

## Test plan
<!-- [x] = verified before submitting, [ ] = reviewer/post-merge check -->
<!-- Include specific test names, package-scoped runs, and Manual: steps -->

- [ ] `mise exec -- mix format --check-formatted`
- [ ] `mise exec -- mix test`
- [ ] `mise exec -- mix compile --warnings-as-errors`
- [ ] `mise exec -- mix credo --strict`
- [ ] `mise exec -- mix specs.check`
- [ ] `git diff --check`
