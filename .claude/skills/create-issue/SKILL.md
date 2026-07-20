---
name: create-issue
description: Use when filing a GitHub issue in this repo - turning backlog or issues-list entries into tickets, ticketing review findings or planned work, or when asked to "create an issue" or "file an issue".
---

# Creating issues

An issue body is exactly four sections, in this order: **Motivation**, **Tasks**, **Out of scope**, **Testing methodology**. Keep the whole body extremely minimal; cite the spec (`tech-spec/vificore-tech-spec.md`) and core-maths sections instead of restating them.

**Title:** Conventional Commit grammar, same allowed types and scopes as commits (AGENTS.md, "Commits & pull requests"). Example: `feat(vfe): expansion primitive`.

## The four sections

- **Motivation** - the issue's place in the larger scope of the protocol: what it is part of, what it unblocks, which spec section owns it. One to three sentences.
- **Tasks** - the definition of done for this issue, as checkboxes. Each task is observable: a thing that exists, passes, or reverts - not an activity.
- **Out of scope** - the boundary of what this issue attempts: concepts or implementation decisions that must not be attempted here, each with where it lives instead (another issue, an open ruling, a later phase).
- **Testing methodology** - the test-suite additions: which kinds of tests this type of change requires (unit / fuzz / invariant / fork), and what would meaningfully improve the robustness of the functionality in this issue. When no automated testing is warranted (rulings, docs), write exactly `No additional automated testing needed.` plus one line saying why.

## Template

```markdown
## Motivation

<1-3 sentences: place in the protocol, what it unblocks. Cite spec section.>

## Tasks

- [ ] <observable outcome>
- [ ] <observable outcome>

## Out of scope

- <excluded concept or decision> - <where it lives instead>

## Testing methodology

<test types required for this kind of change and the suite additions, or
"No additional automated testing needed." + one line why.>
```

## Filing

Write the body to a temp file, then:

```bash
gh issue create --title "<type(scope): subject>" --body-file <file>
```

Apply labels and milestone in the same command (`--label`, `--milestone`) when they exist and are known; do not invent them.

## Common mistakes

- Restating spec or maths in the body - cite the section instead.
- Tasks written as activities ("investigate", "look into") - state the outcome that proves done.
- Empty Out of scope - if truly nothing borders the issue, write `None.` rather than dropping the section.
- Skipping Testing methodology on a docs/ruling issue - the section stays, with the explicit no-testing line.
