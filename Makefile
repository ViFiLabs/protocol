# Developer tooling for vifi/contracts-v2.
#
# Git commit hooks are managed by pre-commit (https://pre-commit.com) and run
# on the uv-managed Python toolchain — no npm / yarn / pnpm install required.

.PHONY: install hooks hooks-run hooks-uninstall

# One-command bootstrap for a fresh clone. Run once after `git clone`.
#
# Today this only wires the git hooks, but it is the intended home for all
# fresh-clone setup. When dependency bootstrapping lands (e.g. cloning forge
# libs like ../contracts does), add it as a prerequisite here —
#   install: deps hooks
# so the hook wiring is never accidentally dropped.
install: hooks
	@echo ""
	@echo "Setup complete — commit hooks active (conventional commits + forge fmt)."

# Install the pre-commit tool (uv, persistent) and wire the local git hooks
# (.git/hooks/commit-msg + .git/hooks/pre-commit).
hooks:
	@command -v uv >/dev/null 2>&1 || { echo "error: 'uv' not found — install uv first: https://docs.astral.sh/uv/"; exit 1; }
	uv tool install --upgrade pre-commit
	pre-commit install

# Run every configured hook against all tracked files (CI / after config edits).
hooks-run:
	pre-commit run --all-files

# Remove the wired git hooks (the pre-commit tool itself stays installed).
hooks-uninstall:
	pre-commit uninstall --hook-type pre-commit --hook-type commit-msg
