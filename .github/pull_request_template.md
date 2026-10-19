<!-- The PR TITLE must be a Conventional Commit: `type(scope): subject`
     (e.g. `feat(vfe): add redemption threshold guard`). The change type lives in
     the title — that is why this template has no "type of change" section.
     Allowed types/scopes and the breaking-change `!` rule: see the
     "Commits & pull requests" section of AGENTS.md. -->

## Motivation

<!-- Why this change is needed, in one or two sentences of concise, plain technical
     language. State the problem, gap, or requirement this PR addresses — the need,
     not the implementation (what actually changed belongs under Changes below). No
     aphorisms or analogies; link the driving issue or spec if there is one. -->

## Changes

<!-- Fill the `Resolves #` line when this PR closes an issue (GitHub auto-closes it
     on merge); delete the line otherwise. Then one bullet per commit: the short
     commit hash + a single-line summary of that commit's message — not a
     line-by-line restatement of the diff (e.g. a1b2c3d — add redemption
     threshold guard). Order them the way a reviewer should read them. -->

Resolves #

- <short-hash> — <one-line commit-message summary>

## Invariants / protocol maths

<!-- Prose only — no bullets. Concise and technical; no aphorisms or analogies.
     Cover two things: (1) WHERE any newly implemented invariant lives — the
     contract/library and its assertion site (the FRE-PI protocol-invariant
     assertion, or the lock-close check for lock designs); (2) HOW this PR upholds each
     invariant from a component perspective — which component establishes it and
     which enforces it across the changed paths (e.g. E_U conservation, S_U >= S_R,
     P_R, R_th, NAV_LP, the α/β split). If nothing here is affected, write exactly:
     "No protocol invariants or domain-math quantities are affected." -->

## Audit readiness

<!-- Name each AUDIT_READINESS.md section this PR changes and the update made
     (e.g. "section 9, I7: now checked at runtime in WaterfallLib"). If no claim
     in it is affected, write exactly: "AUDIT_READINESS.md is unaffected." -->

## Tests

<!-- Bullets or prose. Either the instructions / commands to run the relevant tests
     (e.g. `forge test --match-contract ViFiCoreTest -vvv`), or the modules whose
     results should differ from the previous base commit — name each module and the
     before → after change in expected outcome. -->

-
