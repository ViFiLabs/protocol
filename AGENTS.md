# AGENTS.md - ViFi

> Working guide for this repository, for humans and AI agents alike. This file covers commit, pull-request, and release / deployment hygiene; other conventions (code style, testing, tooling) are documented separately as the project grows.

---

## Commits & pull requests

> How changes land. Commit messages are gated locally by pre-commit; pull requests follow the same grammar, so the change *type* lives in metadata rather than in a description checkbox.

- **Commit messages** - Conventional Commits, enforced by the `commit-msg` hook (`.pre-commit-config.yaml`, wired by `make install`). That file is the source of truth for the allowed **types** (the conventional defaults: `feat`, `fix`, `build`, `chore`, `ci`, `docs`, `perf`, `refactor`, `revert`, `style`, `test`) and the allowed **scopes** (`vault`, `singleton`, `vfe`, `amm`, `curve`, `pfp`, `ayc`, `oracle`, `swap`, `unwind`, `termination`, `governance`). Scope is optional; when present it MUST be one of those. Breaking changes take a `!` before the colon (`feat(vfe)!: ...`) or a `BREAKING CHANGE:` footer.
- **PR titles** - the title MUST itself be a valid Conventional Commit: the same `type(scope): subject` grammar and the same allowed types/scopes as a commit message. The change type therefore lives in the title, which is why the PR body has no "type of change" section; it also keeps the title safe to reuse verbatim as the squash-merge commit subject on the default branch. Keep each PR to a single primary type - a change that spans several unrelated types is onerous to review, so split it.
- **PR description** - fill in `.github/pull_request_template.md`: **Changes** (a `Resolves #<n>` line when the PR closes an issue, then one bullet per commit - short commit hash + a single-line summary of the commit message), **Invariants / protocol maths** (prose only - where any newly implemented invariant lives and how each component upholds it), and **Tests** (instructions to run the relevant tests, or the modules whose results should differ from the base commit). If a formula or invariant documented elsewhere changes, update that doc in the same PR - code and its canonical description never drift.

---

## Releases & deployments

> How versions get cut and what is safe to ship. Releases are automated from Conventional Commits; deployments are pinned to released versions.

- **Releases are tagged by release-please.** On every push to `main`, release-please (`.github/workflows/release-please.yml`) opens a release PR that rolls the Conventional Commits since the last release into a version bump + `CHANGELOG.md`. Merging that PR tags the commit `vX.Y.Z` and publishes the GitHub release. The current version lives in `.release-please-manifest.json`; release settings in `release-please-config.json`.
- **Deploy only from a version-tagged commit.** A deployment MUST target a commit that carries a release tag (`vX.Y.Z`) - the commit produced by merging a release-please release PR into `main`. Never deploy an untagged `main` commit, a feature branch, or an arbitrary hash: the tag is the audited, changelog-backed record of exactly what shipped. Check out the tag (`git checkout vX.Y.Z`) and deploy from there.
