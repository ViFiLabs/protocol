---
name: create-pr
description: Use when opening a pull request in this repo - pushing work up for review, stacking a branch on an open PR, or when asked to "create a PR" or "open a pull request".
---

# Creating pull requests

**Title:** a valid Conventional Commit - the same `type(scope): subject` grammar and the same allowed types/scopes as a commit message (source of truth: `.pre-commit-config.yaml`; see AGENTS.md "Commits & pull requests"). The change type lives in the title, which is why the body has no "type of change" section; the title also travels into the merge commit on the default branch, so mainline history stays greppable by the same grammar. Breaking changes take a `!` before the colon or a `BREAKING CHANGE:` footer. Keep each PR to a single primary type - a change that spans several unrelated types is onerous to review, so split it.

**Description:** fill `.github/pull_request_template.md`; its inline comments are the per-section contract. In brief:

- **Motivation** - one or two sentences of concise, plain technical language on why the change is needed: the problem or requirement it addresses, not the implementation.
- **Changes** - a `Resolves #<n>` line when the PR closes an issue (delete the line otherwise), then one bullet per commit: short commit hash + a single-line summary of that commit's message, ordered the way a reviewer should read them.
- **Invariants / protocol maths** - prose only: where any newly implemented invariant lives and how each component upholds it across the changed paths. If nothing is affected, write exactly: "No protocol invariants or domain-math quantities are affected."
- **Audit readiness** - name each `AUDIT_READINESS.md` section the PR changes and the update made. If no claim in it is affected, write exactly: "AUDIT_READINESS.md is unaffected."
- **Tests** - the commands to run the relevant tests, or the modules whose results should differ from the base commit.

**Doc drift:** if a formula or invariant documented elsewhere changes, update that doc in the same PR - code and its canonical description never drift.

## Filing

Write the body to a temp file, then:

```bash
gh pr create --base <base> --title "<type(scope): subject>" --body-file <file>
```

Base on the branch the work builds on: the open PR's head when stacking on unmerged work, otherwise the repo default branch. When further commits land on an open PR, append their bullets to **Changes** (`gh pr edit <n> --body-file <file>`).

## Common mistakes

- A title that is not a valid Conventional Commit, or uses a scope outside the allowed set.
- Changes bullets restating the diff line-by-line instead of one line per commit.
- Dropping the Invariants section instead of writing the exact no-effect sentence.
- Pushing new commits without appending their bullets to Changes.
