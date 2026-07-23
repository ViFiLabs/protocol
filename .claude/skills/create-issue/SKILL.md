---
name: create-issue
description: Use when filing a GitHub issue in this repo - turning backlog or issues-list entries into tickets, ticketing review findings or planned work, or when asked to "create an issue" or "file an issue".
---

# Creating issues

An issue body is exactly four sections, in this order: **Motivation**, **Tasks**, **Out of scope**, **Testing methodology**. Keep the whole body extremely minimal; every aspect grounded in the spec or the maths is cited as a live backlink (below) instead of restated.

**Title:** Conventional Commit grammar, enforced for issues exactly as for commits and PR titles. The scope list in `.pre-commit-config.yaml` is the source of truth (kept in sync with the CI PR-title check in `.github/workflows/checks.yml`); before filing, read the current list from that file and validate the drafted title against it - never a scope from memory. Example: `feat(vpamm): expansion primitive`.

## Live backlinks

When grounding an aspect of the issue in the technical specification or the core maths, cite it as a live link into the upstream docs repo - never a naked section number.

The docs repo is the `origin` remote of the local specs checkout (sibling of this repo: `git -C ../specs remote get-url origin`), currently `https://github.com/ViFiLabs/protocol_design_docs`. Technical specs live in `tech-spec/` from that repo root; the maths in `research/mathdocs/`. Link to the default branch:

- Tech spec: `https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md`
- Core maths: `https://github.com/ViFiLabs/protocol_design_docs/blob/main/research/mathdocs/core-maths.md`

Link text names the section; append the GitHub heading anchor when the heading is known (verify it against the file), otherwise link the file and put the section number in the text:

```markdown
Grounded in [vificore-tech-spec 3.1](https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md);
maths in [core-maths 5.1](https://github.com/ViFiLabs/protocol_design_docs/blob/main/research/mathdocs/core-maths.md).
```

## The four sections

- **Motivation** - the issue's place in the larger scope of the protocol: what it is part of, what it unblocks, which spec section owns it (as a live backlink). One to three sentences.
- **Tasks** - the definition of done for this issue, as checkboxes. Each task is observable: a thing that exists, passes, or reverts - not an activity.
- **Out of scope** - the boundary of what this issue attempts: concepts or implementation decisions that must not be attempted here, each with where it lives instead (another issue, an open ruling, a later phase).
- **Testing methodology** - the test-suite additions: which kinds of tests this type of change requires (unit / fuzz / invariant / fork), and what would meaningfully improve the robustness of the functionality in this issue. When no automated testing is warranted (rulings, docs), write exactly `No additional automated testing needed.` plus one line saying why.

## Template

```markdown
## Motivation

<1-3 sentences: place in the protocol, what it unblocks. Backlink the owning
spec and maths sections.>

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

## Relationships

After filing, wire the issue into the dependency graph with GitHub's native relationships (GraphQL only; `gh issue edit` has no flag). Node ids come from `gh api repos/{owner}/{repo}/issues/<n> --jq .node_id`.

- **blocked-by** - add an edge for every already-filed issue this one depends on (per the execution plan or the body's own dependencies): `addBlockedBy(input: {issueId: <this>, blockingIssueId: <blocker>})`. Edges toward not-yet-filed issues are added from the later issue's side when it lands.
- **parent / sub-issue** - `addSubIssue(input: {issueId: <parent>, subIssueId: <child>})` when a ticket is an umbrella (an epic tracking issue) or splits into separately scheduled halves.

## Common mistakes

- Restating spec or maths in the body - backlink the section instead.
- A scope taken from memory or from a stale doc - the list narrows over time; read `.pre-commit-config.yaml` at filing time.
- Naked section references ("spec 3.1") with no live link - every grounding citation links into the docs repo.
- Tasks written as activities ("investigate", "look into") - state the outcome that proves done.
- Empty Out of scope - if truly nothing borders the issue, write `None.` rather than dropping the section.
- Skipping Testing methodology on a docs/ruling issue - the section stays, with the explicit no-testing line.
- Filing without wiring blocked-by edges toward already-filed dependencies - the graph is part of the ticket.
