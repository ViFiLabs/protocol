# Developer tooling for vifi/contracts-v2.
#
# Git commit hooks are managed by pre-commit (https://pre-commit.com) and run
# on the uv-managed Python toolchain — no npm / yarn / pnpm install required.

-include .env

SHELL := bash

# Tool paths — override from the environment if a tool is not on PATH.
FORGE ?= forge

# Chain binding — the single home for it. Deploy recipes take the target chain
# as `CHAIN_ID=<id>` (default Base Sepolia) and pin --chain-id, which forge
# checks against the RPC before running; scripts read block.chainid and keep no
# chain registry of their own. The RPC URL is resolved from RPC_URL_<id> below:
# add a chain by adding one line, not a new recipe.
BASE_SEPOLIA_CHAIN_ID ?= 84532
BASE_CHAIN_ID ?= 8453
ANVIL_CHAIN_ID ?= 31337

CHAIN_ID ?= $(BASE_SEPOLIA_CHAIN_ID)
RPC_URL_84532 ?= $(RPC_BASE_SEPOLIA)
RPC_URL_8453 ?= $(RPC_BASE)
RPC_URL_31337 ?= http://127.0.0.1:8545
RPC_URL = $(RPC_URL_$(CHAIN_ID))

# Script knobs.
VIFI_KEYSTORE_ACCOUNT_NAME ?= vifi

# Minimum line coverage of src/, enforced by `coverage` locally and in CI.
COVERAGE_MIN ?= 95

.PHONY: install hooks hooks-run hooks-uninstall
.PHONY: build fmt fmt-check lint-events test test-pr test-ci coverage snapshot clean
.PHONY: deploy-vifi deploy-vifi-simulate deploy-vifi-router deploy-vifi-router-simulate deploy-vifi-lens deploy-vifi-lens-simulate check-rpc check-core
.PHONY: deploy-vifi-system deploy-vifi-system-simulate
.PHONY: export-abi export-deployment

# Flags shared by every `forge script` invocation. Keystore account auth,
# never a raw private key. --sender is deliberately not here - it is resolved
# per deploy recipe via resolve_deployer below, so plain build/test targets
# never touch the keystore.
FORGE_SCRIPT_FLAGS ?= --account $(VIFI_KEYSTORE_ACCOUNT_NAME) --password $(PASSWORD) \
	--disable-block-gas-limit --slow --delay 100

# Resolves the address behind VIFI_KEYSTORE_ACCOUNT_NAME into $$deployer,
# right before broadcasting. `--account`/`--password` alone pick the signer
# for broadcast transactions, but every deploy script here calls
# `vm.startBroadcast(msg.sender)` (explicit sender, never the implicit form) -
# forge cannot infer msg.sender for the script's own execution context from
# `--account` alone, and silently falls back to its placeholder DEFAULT_SENDER
# if `--sender` is omitted, which then fails broadcast with "You seem to be
# using Foundry's default sender." This is a shell snippet, not a Make
# variable holding an address: it is expanded only inside a deploy recipe's
# own `$$(cast ...)` call, so it never runs for build/fmt/test, and `test -n`
# turns a `cast` failure (wrong PASSWORD, missing keystore) into a hard error
# instead of a silently empty --sender.
resolve_deployer = deployer=$$(cast wallet address --account $(VIFI_KEYSTORE_ACCOUNT_NAME) --password $(PASSWORD)) && test -n "$$deployer" || { echo "error: could not resolve signer for keystore '$(VIFI_KEYSTORE_ACCOUNT_NAME)' - check PASSWORD and that the keystore exists"; exit 1; };

# One-command bootstrap for a fresh clone. Run once after `git clone`.
#
# Today this only wires the git hooks, but it is the intended home for all
# fresh-clone setup. When dependency bootstrapping lands (e.g. cloning forge
# libs like ../contracts does), add it as a prerequisite here —
#   install: deps hooks
# so the hook wiring is never accidentally dropped.
install: hooks
	@echo ""
	@echo "Setup complete — commit hooks active (conventional commits + forge fmt + event surface)."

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

# Keep every first-party protocol event declaration on IViFiCore's central surface.
lint-events:
	@python3 tooling/check_event_surface.py

# ABIs for downstream integration (frontend, other services). `out/` holds
# these too, but mixed with bytecode/metadata and gitignored - this pulls just
# the ABI for each deployable into its own file. Re-run after any interface
# change; nothing here is chain-specific.
ABI_DIR := abi
ABI_CONTRACTS := ViFiCore ViFiRouter ViFiLens

export-abi: build
	@mkdir -p $(ABI_DIR)
	@set -euo pipefail; \
	for contract in $(ABI_CONTRACTS); do \
		$(FORGE) inspect $$contract abi --json > $(ABI_DIR)/$$contract.json; \
		echo "abi:        $(ABI_DIR)/$$contract.json"; \
	done

# Collapses this chain's three broadcast records into one address manifest for
# downstream integration. broadcast/ stays the audit trail; this is the clean
# read.
#   make export-deployment CHAIN_ID=8453
export-deployment:
	@python3 tooling/export_deployment_manifest.py $(CHAIN_ID)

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

# Line coverage of src/, gated at COVERAGE_MIN. `src/mocks` is testnet-only
# stand-in code and is excluded alongside script/ and test/.
#
# FORGE_SNAPSHOT_EMIT=false because coverage builds are instrumented: letting
# them write would overwrite the committed gas/size snapshots with numbers that
# then fail the snapshot gate.
coverage:
	@FORGE_SNAPSHOT_EMIT=false $(FORGE) coverage --no-match-test "[bB]ytecodeSize" --no-match-coverage "^(script|test)/|^src/mocks/" --report summary --report lcov
	@awk -F: -v min=$(COVERAGE_MIN) '/^LF:/{lf+=$$2} /^LH:/{lh+=$$2} \
		END {pct = lf ? 100*lh/lf : 0; printf "\nline coverage %.1f%% (%d/%d), minimum %s%%\n", pct, lh, lf, min; \
		if (lf == 0 || pct < min) exit 1}' lcov.info

# Re-record the committed gas / bytecode-size snapshots. Run after an
# intentional change, then commit the diff as a review artifact.
#
# Pins the profile deliberately: a debug-profile run records different gas and
# bytecode sizes (no viaIR, small optimizer budget) and would fail CI.
snapshot:
	@FOUNDRY_PROFILE=pr $(FORGE) test --isolate

clean:
	@$(FORGE) clean

# Refuse to run against a chain with no configured RPC.
check-rpc:
	@test -n "$(RPC_URL)" || { echo "error: no RPC for chain id $(CHAIN_ID) — set RPC_URL_$(CHAIN_ID) (or the matching RPC_<CHAIN> var in .env)"; exit 1; }

# Deploy ViFiCore to $(CHAIN_ID), default Base Sepolia. The -simulate twin
# differs only by omitting --broadcast; run it first. Governance is read from
# config.toml, and resolveGovernance rejects an unset address before broadcast.
#   make deploy-vifi                    # Base Sepolia
#   make deploy-vifi CHAIN_ID=8453      # Base mainnet
#   make deploy-vifi CHAIN_ID=31337     # local anvil
deploy-vifi-simulate: check-rpc
	@$(resolve_deployer) \
	$(FORGE) script script/DeployViFiCore.s.sol:DeployViFiCore \
		$(FORGE_SCRIPT_FLAGS) --sender $$deployer \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-vifi: check-rpc
	@$(resolve_deployer) \
	$(FORGE) script script/DeployViFiCore.s.sol:DeployViFiCore \
		$(FORGE_SCRIPT_FLAGS) --sender $$deployer \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# Deploy ViFiRouter against an existing core. The core chains in as a
# run(address) argument, v4-periphery's product-deploy shape: pass
# CORE=<address>, read from the chain or this chain's committed
# broadcast/DeployViFiCore.s.sol/<id>/run-latest.json. Canonical USDC comes
# from Addresses.sol; the router constructor rejects a core bound to a
# different USDC during forge's pre-broadcast simulation.
#   make deploy-vifi-router CORE=0x... CHAIN_ID=84532
check-core:
	@test -n "$(CORE)" || { echo "error: CORE unset — pass CORE=<ViFiCore address> (this chain's record: broadcast/DeployViFiCore.s.sol/$(CHAIN_ID)/run-latest.json)"; exit 1; }

deploy-vifi-router-simulate: check-rpc check-core
	@$(resolve_deployer) \
	$(FORGE) script script/DeployViFiRouter.s.sol:DeployViFiRouter \
		$(FORGE_SCRIPT_FLAGS) --sender $$deployer \
		--sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-vifi-router: check-rpc check-core
	@$(resolve_deployer) \
	$(FORGE) script script/DeployViFiRouter.s.sol:DeployViFiRouter \
		$(FORGE_SCRIPT_FLAGS) --sender $$deployer \
		--sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# Deploy ViFiLens against an existing core, product-deploy shape (CORE=...).
#   make deploy-vifi-lens CORE=0x... CHAIN_ID=84532
deploy-vifi-lens-simulate: check-rpc check-core
	@$(resolve_deployer) \
	$(FORGE) script script/DeployViFiLens.s.sol:DeployViFiLens \
		$(FORGE_SCRIPT_FLAGS) --sender $$deployer \
		--sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-vifi-lens: check-rpc check-core
	@$(resolve_deployer) \
	$(FORGE) script script/DeployViFiLens.s.sol:DeployViFiLens \
		$(FORGE_SCRIPT_FLAGS) --sender $$deployer \
		--sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# Deploy the whole system - Core, Router, Lens - in one run. Fresh-system path;
# the individual targets above still exist for deploying or redeploying one
# piece against an already-live system.
#   make deploy-vifi-system                    # Base Sepolia
#   make deploy-vifi-system CHAIN_ID=8453       # Base mainnet
deploy-vifi-system-simulate: check-rpc
	@$(resolve_deployer) \
	$(FORGE) script script/DeployViFiSystem.s.sol:DeployViFiSystem \
		$(FORGE_SCRIPT_FLAGS) --sender $$deployer \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-vifi-system: check-rpc
	@$(resolve_deployer) \
	$(FORGE) script script/DeployViFiSystem.s.sol:DeployViFiSystem \
		$(FORGE_SCRIPT_FLAGS) --sender $$deployer \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast
