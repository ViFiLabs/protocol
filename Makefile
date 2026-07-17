# Developer tooling for vifi/contracts-v2.
#
# Git commit hooks are managed by pre-commit (https://pre-commit.com) and run
# on the uv-managed Python toolchain — no npm / yarn / pnpm install required.

-include .env

SHELL := bash

# Tool paths — override from the environment if a tool is not on PATH.
FORGE ?= forge

# Chain ids.
BASE_SEPOLIA_CHAIN_ID ?= 84532
BASE_CHAIN_ID ?= 8453

# Script knobs. VFE_SCRIPT_MODE is threaded onto individual deploy recipes.
VFE_PROPOSER_ACCOUNT ?= vifi

.PHONY: install hooks hooks-run hooks-uninstall
.PHONY: build fmt fmt-check test test-pr test-ci coverage snapshot clean
.PHONY: deploy-vifi-core-base-sepolia deploy-vifi-core-base-sepolia-simulate

# Flags shared by every `forge script` invocation. Keystore account auth, never
# a raw private key.
FORGE_SCRIPT_FLAGS ?= --account $(VFE_PROPOSER_ACCOUNT) --password $(PASSWORD) \
	--disable-block-gas-limit --slow --delay 100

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

# Build every contract and print runtime code sizes (the 24 KB deployability
# gate is enforced by the committed size snapshots, not by this target).
build:
	@$(FORGE) build --sizes

# Apply / check formatting. `fmt-check` is what the pre-commit hook and CI run.
fmt:
	@$(FORGE) fmt

fmt-check:
	@$(FORGE) fmt --check

# Test rungs, escalating fuzz/invariant depth on a fixed seed.
#   test     -> local default profile
#   test-pr  -> light gate, mirrors pr.yml
#   test-ci  -> heavy gate, mirrors merge.yml
# --isolate runs each top-level call as its own transaction, which is what makes
# the gas accounting behind the snapshots accurate.
test:
	@$(FORGE) test --isolate

test-pr:
	@FOUNDRY_PROFILE=pr $(FORGE) test --isolate

test-ci:
	@FOUNDRY_PROFILE=ci $(FORGE) test --isolate

# Coverage against the 90% gate CI enforces. Excludes test/ and script/.
coverage:
	@$(FORGE) coverage --no-match-coverage "(test|script)/" --report summary

# Re-record the committed gas / bytecode-size snapshots. Run after an
# intentional change, then commit the diff as a review artifact.
#
# Pins the profile deliberately: a debug-profile run records different gas and
# bytecode sizes (no viaIR, small optimizer budget) and would fail CI.
snapshot:
	@FOUNDRY_PROFILE=pr $(FORGE) test --isolate

clean:
	@$(FORGE) clean

# Deploy ViFiCore. The -simulate twin differs only by omitting --broadcast; run
# it first. Governance is read from script/config/config.toml, and the script's
# own post-deploy asserts fail the run if the live contract does not match it.
deploy-vifi-core-base-sepolia-simulate:
	@$(FORGE) script script/DeployViFiCore.s.sol:DeployViFiCore \
		$(FORGE_SCRIPT_FLAGS) \
		--rpc-url $(RPC_BASE_SEPOLIA) --chain-id $(BASE_SEPOLIA_CHAIN_ID)

deploy-vifi-core-base-sepolia:
	@$(FORGE) script script/DeployViFiCore.s.sol:DeployViFiCore \
		$(FORGE_SCRIPT_FLAGS) \
		--rpc-url $(RPC_BASE_SEPOLIA) --chain-id $(BASE_SEPOLIA_CHAIN_ID) \
		--broadcast
