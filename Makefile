# Developer tooling for vifi/contracts-v2.
#
# Git commit hooks are managed by pre-commit (https://pre-commit.com) and run
# on the uv-managed Python toolchain — no npm / yarn / pnpm install required.

-include .env

# Strip one pair of quotes from a .env value: secrets now travel in the environment, where the shell no
# longer strips them.
empty :=
space := $(empty) $(empty)
unquote = $(subst ~SP~,$(space),$(patsubst '%',%,$(patsubst "%",%,$(subst $(space),~SP~,$(1)))))

SHELL := bash

# Tool paths — override from the environment if a tool is not on PATH. The fallback covers the
# common case where forge is installed but only on an interactive shell's PATH, which a make
# recipe does not inherit (WSL puts it at ~/.foundry/bin).
FOUNDRY_BIN ?= $(HOME)/.foundry/bin
FORGE ?= $(if $(wildcard $(FOUNDRY_BIN)/forge),$(FOUNDRY_BIN)/forge,forge)
CAST ?= $(if $(wildcard $(FOUNDRY_BIN)/cast),$(FOUNDRY_BIN)/cast,cast)

# Chain binding — the single home for it. Deploy recipes take the target chain
# as `CHAIN_ID=<id>` (default Base Sepolia) and pin --chain-id, which forge
# checks against the RPC before running; scripts read block.chainid and keep no
# chain registry of their own. The RPC URL is resolved from RPC_URL_<id> below:
# add a chain by adding one line, not a new recipe.
BASE_SEPOLIA_CHAIN_ID ?= 84532
BASE_CHAIN_ID ?= 8453
ANVIL_CHAIN_ID ?= 31337

CHAIN_ID ?= $(BASE_SEPOLIA_CHAIN_ID)
# No RPC_URL_1 row on purpose: mainnet is a fork source for the sUSDS suite
# (read straight from RPC_MAINNET by the tests), never a deploy target.
RPC_URL_84532 ?= $(RPC_BASE_SEPOLIA)
RPC_URL_8453 ?= $(RPC_BASE)
RPC_URL_31337 ?= http://127.0.0.1:8545
RPC_URL = $(call unquote,$(RPC_URL_$(CHAIN_ID)))
# A second provider from another company; the deploy checks refuse a value the two disagree on.
CHECK_RPC_URL = $(call unquote,$(CHECK_RPC_URL_$(CHAIN_ID)))

# The keystore flags every signing call takes: the account's name, and the password. The ONE
# place the account's name appears, so `VIFI_SENDER`'s derivation and the signatures cannot
# disagree about which keystore is in use.
#
# The password never goes on a command line, where `ps` shows it: the SIGN_* wrappers write it to a
# private file ({PWFILE}) for one command. Only the short sender lookup passes it inline, because make
# before 4.4 does not hand exported variables to $(shell).
export PASSWORD LP_PASSWORD
shq = '$(subst ','\'',$(1))'
SIGN_VIFI = python3 tooling/with_password_file.py PASSWORD --
SIGN_LP = python3 tooling/with_password_file.py LP_PASSWORD --
VIFI_ACCOUNT ?= deployer
VIFI_ACCOUNT_FLAGS = --account $(VIFI_ACCOUNT) --password-file {PWFILE}
LP_ACCOUNT ?= lp
# Set this for the LP keystore, even when its password equals the deploy password.
LP_PASSWORD ?=
PASSWORD := $(call unquote,$(PASSWORD))
LP_PASSWORD := $(call unquote,$(LP_PASSWORD))
LP_ACCOUNT_FLAGS = --account $(LP_ACCOUNT) --password-file {PWFILE}
LP_SENDER = $(if $(LP_PASSWORD),$(shell LP_PASSWORD=$(call shq,$(LP_PASSWORD)) $(SIGN_LP) $(CAST) wallet address $(LP_ACCOUNT_FLAGS) 2>/dev/null),)
# No Issuer keystore exists here, for an EOA or a Safe Issuer. The Issuer recipes write data (calls to send, typed
# data to sign), and the Issuer sends or signs it in its own wallet.

# The signer, under one name: the address that keystore resolves to. It is what `--sender` takes,
# what each deploy guard compares against. The
# address is read OFF THE ACCOUNT rather than configured, so it cannot drift from the key that
# signs; `VIFI_SENDER=0x...` overrides it outright. Kept recursive and password-guarded on
# purpose: it is expanded only when a recipe uses it, and never calls cast with an empty password,
# which would block on a prompt while make parses. `--sender` itself is not optional: `--account`
# only signs, and without `--sender` forge runs a script as its own default sender, which the
# scripts' guards refuse.
VIFI_SENDER ?= $(if $(PASSWORD),$(shell PASSWORD=$(call shq,$(PASSWORD)) $(SIGN_VIFI) $(CAST) wallet address $(VIFI_ACCOUNT_FLAGS) 2>/dev/null),)

# The protocol addresses a network may not rent, resolved by `Deploy.resolve` against
# `Deploy.networkConfig`: pass one where the network maps none (Base Sepolia, the
# `prepare-sepolia-mocks` output), leave it unset where the network maps one (Base mainnet). Either
# mismatch is refused before a transaction is sent. They default to the canonical zero ADDRESS,
# not a bare `0`: forge ABI-decodes the script arguments, and `0` is not a valid `address`
# literal ("odd number of digits").
#
# USDC is the escrow asset, bound by `deploy-vifi`. VENUE is the AYC venue, bound later
# by `deploy-ayc-adapter`, once genesis has deployed the core it needs. What a currency
# pairs against (rwa, oracle) is not an argument: it is keyed by chain id in
# config/ngn.config.toml.
#
USDC ?= 0x0000000000000000000000000000000000000000
ADAPTER ?= 0x0000000000000000000000000000000000000000
# DEPRECATED: VAULT remains an input alias for VENUE, which no longer shares a name with vifiUSDC.
VAULT ?= 0x0000000000000000000000000000000000000000
VENUE ?= $(VAULT)

# The currency every mock, approve-issuer and proposal recipe acts on: a NAME, not a path. `CURRENCY=cop` reads
# `config/cop.config.toml`, `CURRENCY=ngn` (the default) reads `config/ngn.config.toml`. The file
# carries everything the recipe needs, from the fiat metadata to the opening rate, so no other
# knob is required.
CURRENCY ?= ngn
CURRENCY_CONFIG = config/$(CURRENCY).config.toml
SSAMM_HOOK ?= 0x0000000000000000000000000000000000000000
VARQ_HOOK ?= 0x0000000000000000000000000000000000000000
# The CREATE2 salts deploy-currency-hooks printed alongside SSAMM_HOOK / VARQ_HOOK.
# propose-currency-admission recomputes each address from its salt and refuses a mismatch.
SSAMM_SALT ?= 0
VARQ_SALT ?= 0
# An upgrade's inputs. TARGETS=MetaVifi,ssAMMHook,... names the contracts to deploy. START_SALT is their first
# CREATE2 salt, and the proposal takes the one that the deploy took. OPERATION is the id to cancel.
TARGETS ?=
START_SALT ?= 0
OPERATION ?=
GOVERNANCE ?= 0x0000000000000000000000000000000000000000
SOURCE_COMMIT ?= $(shell git rev-parse HEAD)
# Read produced addresses from broadcast/.../run-latest.json. ORACLE_GATE is the chain's one
# OracleGate proxy, the ERC1967Proxy over the OracleGate logic (the OracleGate entry is that
# logic). Only the rebind and retune recipes take it: the admission and the permit read the
# gate from the keeper's factory.
ORACLE_GATE ?= 0x0000000000000000000000000000000000000000
# The unix time the Issuer's seed permit expires (sign-issuer-permit). No default: it must
# outlast the Curator's delay, which only the operator knows the schedule of.
PERMIT_DEADLINE ?=

# Step 3's inputs: the LP share vault (`vifiUSDC`) from this chain's committed deploy record, and
# the deposit size as a raw 6-dp integer. FLOAT_AMOUNT has no default: the provisions alone are not
# enough, because the vault's entry fee comes out of the deposit and the core keeps a buffer
# (`deployableFloat`). See script/README.md, Step 4, for the measured figures.
# DEPRECATED: STRATEGY remains an input alias. Use LP_VAULT for the share vault.
STRATEGY ?= 0x0000000000000000000000000000000000000000
LP_VAULT ?= $(STRATEGY)
FLOAT_AMOUNT ?=

# The vault's own asset, read off the LP vault itself instead of a chain map: the approve in
# `fund-float` cannot name another token, and the recipe stays chain-agnostic. Empty when the
# LP vault holds no code or answers nothing, which is what `check-lp-vault` refuses.
FLOAT_ASSET = $(shell $(CAST) call $(LP_VAULT) "asset()(address)" --rpc-url $(RPC_URL) 2>/dev/null)

# Minimum line coverage of src/, enforced by `coverage` locally and in CI.
COVERAGE_MIN ?= 95

.PHONY: install hooks hooks-run hooks-uninstall
.PHONY: build fmt fmt-check lint-events lint-errors lint-comments test test-pr test-ci test-nightly coverage snapshot clean
.PHONY: poc-test check-rpc-base
.PHONY: prepare-sepolia-mocks prepare-sepolia-mocks-simulate deploy-mocks deploy-mocks-simulate
.PHONY: prepare-sepolia-fiat prepare-sepolia-fiat-simulate deploy-currency-mocks deploy-currency-mocks-simulate
.PHONY: deploy-vifi deploy-vifi-simulate deploy-vifi-resume
.PHONY: deploy-lens deploy-lens-simulate
.PHONY: fund-float fund-float-simulate
.PHONY: deploy-currency-hooks deploy-currency-hooks-simulate propose-currency-admission
.PHONY: propose-rebind-proof-request bind-proof-request propose-retune-oracle-guard
.PHONY: approve-issuer approve-issuer-simulate sign-issuer-permit check-permit-deadline
.PHONY: deploy-ayc-adapter deploy-ayc-adapter-simulate propose-list-adapter propose-delist-adapter
.PHONY: deploy-susds-adapter deploy-susds-adapter-simulate
.PHONY: propose-step-adapter-cap propose-set-theta-min propose-set-alpha-bps propose-set-role-delays
.PHONY: check-release check-password check-sender check-rpc check-core check-keeper check-lp-vault check-strategy
.PHONY: check-inputs check-oracle-gate check-governance check-adapter check-float-amount verify-genesis
.PHONY: check-build check-upgrade safe-tx-hash
.PHONY: deploy-upgrade deploy-upgrade-simulate propose-upgrade propose-cancel-upgrade check-targets
.PHONY: check-lp-password check-lp-sender

# Every recipe that runs `forge script` builds first, and `compile` says why. The list is the
# scripts' targets, not a pattern, so a new script target joins it explicitly.
FORGE_SCRIPT_TARGETS = prepare-sepolia-mocks prepare-sepolia-mocks-simulate \
	prepare-sepolia-fiat prepare-sepolia-fiat-simulate \
	deploy-vifi deploy-vifi-simulate deploy-vifi-resume deploy-lens deploy-lens-simulate \
	deploy-currency-hooks deploy-currency-hooks-simulate \
	propose-currency-admission propose-rebind-proof-request propose-retune-oracle-guard \
	fund-float fund-float-simulate approve-issuer approve-issuer-simulate sign-issuer-permit \
	deploy-ayc-adapter deploy-ayc-adapter-simulate propose-list-adapter propose-delist-adapter \
	deploy-susds-adapter deploy-susds-adapter-simulate \
	propose-step-adapter-cap propose-set-theta-min propose-set-alpha-bps propose-set-role-delays \
	deploy-upgrade deploy-upgrade-simulate propose-upgrade propose-cancel-upgrade
$(FORGE_SCRIPT_TARGETS): check-inputs compile

# Flags shared by every `forge script` invocation. Keystore account auth, never
# a raw private key.
FORGE_SCRIPT_TX_FLAGS = --disable-block-gas-limit --slow --delay 100
FORGE_SCRIPT_FLAGS ?= $(VIFI_ACCOUNT_FLAGS) --sender $(VIFI_SENDER) $(FORGE_SCRIPT_TX_FLAGS)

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

# The prerequisite every `forge script` target carries. `forge script` resolves its target
# BEFORE its own incremental build has finished writing artifacts, so the FIRST run after a
# source change dies with "Could not find target contract" and the very next run succeeds
# (measured, forge 1.5.1). Building separately first makes the script's own build a no-op, so
# the lookup always sees a finished one. Without this, an operator who edits a contract and
# immediately runs a target gets that error and nothing is sent.
# --quiet drops the lint notes and warnings so a script's own output is not buried under them;
# errors still print. `build` (CI, size gate) stays verbose.
compile:
	@$(FORGE) build --quiet

# Apply / check formatting. `fmt-check` is what the pre-commit hook and CI run.
fmt:
	@$(FORGE) fmt

fmt-check:
	@$(FORGE) fmt --check

# Keep every first-party protocol event declaration on IViFiCore's central surface.
lint-events:
	@python3 tooling/check_event_surface.py

# Keep every first-party custom error declared in src/utils/Errors.sol.
lint-errors:
	@python3 tooling/check_errors_surface.py

# Keep spec provenance out of the inline `//` comments in `src/`.
lint-comments:
	@python3 tooling/check_inline_comments.py

# Test rungs, escalating fuzz/invariant depth.
#   test         -> local default profile
#   test-pr      -> light gate, mirrors pr.yml
#   test-ci      -> merge gate, mirrors merge.yml
#   test-nightly -> deep fuzzing, mirrors nightly.yml. Seeded from the clock
#                   unless FOUNDRY_FUZZ_SEED is set; pass a failing night's
#                   seed to reproduce it. The other rungs use the fixed seed.
# --isolate runs each top-level call as its own transaction, which is what makes
# the gas accounting behind the snapshots accurate.
test:
	@$(FORGE) test --isolate

test-pr:
	@FOUNDRY_PROFILE=pr $(FORGE) test --isolate

test-ci:
	@FOUNDRY_PROFILE=ci $(FORGE) test --isolate

test-nightly:
	@FOUNDRY_PROFILE=nightly FOUNDRY_FUZZ_SEED=$${FOUNDRY_FUZZ_SEED:-$$(date +%s)} $(FORGE) test --isolate

# The POC suite. 49 of its 55 tests are fork
# tests against pinned Base mainnet — ForkFixture calls createSelectFork itself and
# fails loudly on an unset RPC_BASE rather than skipping, so a green run means the
# fork was real for every test that inherits it. The guard turns that failure into
# one legible line. The other six live in test/Tokens.t.sol, which is `is Test` and
# selects no fork of its own: --fork-url below runs them against Base at HEAD,
# unpinned. RPC_BASE must be archive-capable — a public node serves
# Addresses.FORK_BLOCK only until it falls out of that endpoint's state-retention
# window.
#
# No --isolate here: the POC commits no gas snapshots, so the per-transaction gas
# accounting --isolate buys costs runtime and gates nothing.
check-rpc-base:
	@test -n "$(RPC_BASE)" || { echo "error: RPC_BASE unset - 49 of the 55 POC tests fork Base mainnet at a pinned block, so RPC_BASE must be an archive endpoint (set it in .env or the environment)"; exit 1; }

poc-test: check-rpc-base
	@$(FORGE) test --fork-url $(RPC_BASE)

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

# Refuse an input that is not the shape it claims before a recipe expands it. See tooling/check_inputs.py.
export CHAIN_ID CURRENCY FLOAT_AMOUNT SSAMM_SALT VARQ_SALT RELEASE_COMMIT SOURCE_COMMIT LP_ACCOUNT
export RPC_URL
export CHECK_RPC_URL LOG_QUERY_SIZE BUILD_DIGEST BATCH SAFE_NONCE UPGRADE TARGETS START_SALT OPERATION
export USDC ADAPTER VENUE VAULT SSAMM_HOOK VARQ_HOOK GOVERNANCE STRATEGY LP_VAULT ORACLE_GATE CORE KEEPER
check-inputs:
	@python3 tooling/check_inputs.py

# Refuse a broadcast that is not the tagged source with the pinned toolchain. Base mainnet needs
# RELEASE_COMMIT from the release PR. See tooling/check_release.py.
RELEASE_COMMIT ?=
check-release: check-inputs check-build
	@python3 tooling/check_release.py --chain-id "$(CHAIN_ID)" --forge "$(FORGE)" --expect-commit "$(RELEASE_COMMIT)"

# Refuse a build that differs from the merge gate's build of the same commit. Base mainnet needs
# BUILD_DIGEST, the "build digest" line in the merge gate log. See tooling/build_digest.py.
BUILD_DIGEST ?=
check-build: check-inputs compile
	@python3 tooling/build_digest.py --chain-id "$(CHAIN_ID)" --expect "$(BUILD_DIGEST)"

# Refuse a chain with no RPC. Most recipes list this first, so it also runs the input check.
check-rpc: check-inputs
	@test -n "$(RPC_URL)" || { echo "error: no RPC for chain id $(CHAIN_ID) — set RPC_URL_$(CHAIN_ID) (or the matching RPC_<CHAIN> var in .env)"; exit 1; }

# Refuse an unset password before forge sees it. An empty PASSWORD writes an empty password file,
# so the failure is a keystore error that does
# not name the cause. The account is the keystore this deploy must be signed with.
check-password:
	@test -n "$$PASSWORD" || { echo "error: PASSWORD is unset - export the keystore password for the signing account in this shell"; exit 1; }

# Refuse a sender that could not be read off the account. An empty --sender makes forge run the
# script as its default sender, which the script's guard refuses with a less direct message.
check-sender:
	@test -n "$(VIFI_SENDER)" || { echo "error: could not read the sender address off the keystore - check VIFI_ACCOUNT and PASSWORD"; exit 1; }

check-lp-password:
	@test -n "$$LP_PASSWORD" || { echo "error: LP_PASSWORD is unset"; exit 1; }

check-float-amount:
	@test -n "$(FLOAT_AMOUNT)" || { echo "error: FLOAT_AMOUNT unset - raw 6 dp USDC, above the sum of the provisions by the entry fee and the float buffer (script/README.md, Step 4)"; exit 1; }

check-lp-sender:
	@test -n "$(LP_SENDER)" || { echo "error: could not read LP_ACCOUNT"; exit 1; }

# Step 0, BASE SEPOLIA ONLY. Deploy mock USDC and an AYC venue, once per chain. They do not
# depend on a currency, so this takes no CURRENCY. The script prints USDC= for deploy-vifi.
# It mints the float, the Issuers' stakes and the PoolManager's USDC to the deploy key
# (1,643,500 USDC); the runbook moves them on by transfer. Each currency's fiat leg is
# prepare-sepolia-fiat, below.
#   make prepare-sepolia-mocks CHAIN_ID=84532
prepare-sepolia-mocks-simulate: check-password check-sender check-rpc
	@$(SIGN_VIFI) $(FORGE) script script/prepare/PrepareSepoliaMocks.s.sol:PrepareSepoliaMocks \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run()" \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)


prepare-sepolia-mocks: check-release check-password check-sender check-rpc
	@$(SIGN_VIFI) $(FORGE) script script/prepare/PrepareSepoliaMocks.s.sol:PrepareSepoliaMocks \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run()" \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# Deploy the ViFi genesis set to $(CHAIN_ID), default Base Sepolia, in one broadcast: the eight
# delegatecalled libraries, VifiGovernance, MetaVifi, the three hook logics and their HookBeacons, the
# vpAMM proxy, the chain's OracleGate (Curator doors mapped), the ViFiFactory, VifiKeeper
# (setKeeper) and the VifiUSDC share vault (setVault).
# Its last calls sweep every role to [governance.$(CHAIN_ID)]. No AYC venue is listed here
# -- that is the Curator's own delayed call, afterward: deploy-ayc-adapter then
# propose-list-adapter. The -simulate twin differs only by omitting --broadcast; run it first.
# USDC is required where the network maps none (Base Sepolia), refused where it does.
#
# NO --libraries FLAG, ON PURPOSE, ON EVERY RUN. MetaVifi's bytecode carries
# link-time placeholders for all eight delegatecalled libraries, TerminationLib
# carries its own for AirlockLib, WaterfallLib and AycLib, WaterfallLib
# carries its own for AycLib, and MintLib carries its own for OtcLib, VARQLib and
# AirlockLib. `forge script` resolves that graph in dependency order and
# prepends the library deployments to the broadcast by itself, via CREATE2 -- so
# their addresses are a pure function of their bytecode and a REDEPLOY reuses them
# with no flag either (measured: 8 transactions on the first run, 5 on the second).
# See the header of script/deploy/DeployVifi.s.sol for why the alternatives (a
# foundry.toml `libraries` key, this flag, four `forge create`s) are worse; passing
# --libraries with a wrong address is caught by Deploy.checkLibraryLinks, not
# silently linked.
#
# ANY KEYSTORE ACCOUNT MAY SIGN. It is seated in every role for the wiring and swept out at the end,
# so it holds nothing afterwards. Genesis refuses an Admin, Owner or Guardian in
# [governance.$(CHAIN_ID)] that holds no code, or is a key with an EIP-7702 delegation.
#   make deploy-vifi USDC=0x...   # Base Sepolia, over the prepare-sepolia-mocks MockUSDC
#
# For a local anvil: start it forked from Base with `--chain-id 8453` and point RPC_BASE at it.
# A default 31337 anvil is refused `UnsupportedChain`: the rented-address views resolve on
# `block.chainid`, and 31337 says nothing about which chain was forked.
deploy-vifi-simulate: check-password check-sender check-rpc
	@$(SIGN_VIFI) $(FORGE) script script/deploy/DeployVifi.s.sol:DeployVifi \
		--sig "run(address)" $(USDC) \
		$(FORGE_SCRIPT_FLAGS) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-vifi: check-release check-password check-sender check-rpc
	@$(SIGN_VIFI) $(FORGE) script script/deploy/DeployVifi.s.sol:DeployVifi \
		--sig "run(address)" $(USDC) \
		$(FORGE_SCRIPT_FLAGS) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# Finish a genesis that stopped part way, with the same tag and USDC. Never rerun deploy-vifi for it.
# See script/README.md, "If genesis stops part way".
deploy-vifi-resume: check-release check-password check-sender check-rpc
	@$(SIGN_VIFI) $(FORGE) script script/deploy/DeployVifi.s.sol:DeployVifi \
		--sig "run(address)" $(USDC) \
		$(FORGE_SCRIPT_FLAGS) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast --resume

# Step 3: fund the float, the whole door into A_U. The LP approves the float asset and deposits
# into the LP vault in one forge script. Each genesis draws only its vault leg, 90% of the
# provision's USDC; the Issuer pays the other 10% and all of the rwaFiat (issue #336). `LP_VAULT` is
# the `vifiUSDC` `deploy-vifi` printed, from this chain's committed broadcast record. `FLOAT_AMOUNT`
# is raw 6 dp.
#   make fund-float CHAIN_ID=84532 LP_VAULT=0x...
#   make fund-float CHAIN_ID=8453  LP_VAULT=0x...
fund-float-simulate: check-lp-password check-lp-sender check-float-amount check-rpc check-lp-vault
	@$(SIGN_LP) $(FORGE) script script/interactions/FundFloat.s.sol:FundFloat \
		$(LP_ACCOUNT_FLAGS) --sender $(LP_SENDER) $(FORGE_SCRIPT_TX_FLAGS) \
		--sig "run(address,uint256)" $(LP_VAULT) $(FLOAT_AMOUNT) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

fund-float: check-release check-lp-password check-lp-sender check-float-amount check-rpc check-lp-vault
	@$(SIGN_LP) $(FORGE) script script/interactions/FundFloat.s.sol:FundFloat \
		$(LP_ACCOUNT_FLAGS) --sender $(LP_SENDER) $(FORGE_SCRIPT_TX_FLAGS) \
		--sig "run(address,uint256)" $(LP_VAULT) $(FLOAT_AMOUNT) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) --broadcast

# The steps that chain off an existing core, in order. Each takes the
# upstream address as a run() argument -- v4-periphery's product-deploy shape --
# read from the chain or from this chain's committed
# broadcast/DeployVifi.s.sol/$(CHAIN_ID)/run-latest.json. Never from output/.
#
# There is no router step: swaps go through each currency's VARQ pool (D107), which
# the Curator's admission batch opens, and any v4 router can walk it.
#
# ADMISSION NEEDS A FUNDED FLOAT AND DOES NOT FUND IT. registerCurrency draws 90% of the
# provision's USDC out of A_U (the Issuer pays the rest), and the only way in is putFloat, which is
# onlyVault -- i.e. an LP depositing USDC into the VifiUSDC
# DeployVifi printed as `vifiUSDC`, which is exactly what `fund-float` above does.
# propose-currency-admission refuses an unfunded float before writing the batch.
#
# Each address a recipe takes must be in this chain's genesis record, with the build's code. The rented USDC,
# PoolManager, Permit2 and Reclaim verifier must also be the constants pinned in script/helpers/Addresses.sol.
# verify-genesis also replays every governance event from genesis on; a public endpoint takes
# LOG_QUERY_SIZE=200 at most. The default is set at the use site, because the export above
# already defines the variable. See tooling/verify_deployment.py.
VERIFY = python3 tooling/verify_deployment.py --chain "$(CHAIN_ID)" --cast "$(CAST)" --rpc "$(RPC_URL)" \
	$(if $(CHECK_RPC_URL),--rpc "$(CHECK_RPC_URL)") --log-query-size "$(or $(LOG_QUERY_SIZE),10000)"

verify-genesis: check-inputs check-build check-rpc
	@$(VERIFY) --replay-events

# Run from the new release tag, before an upgrade is queued and again before it runs: the planned logic takes the
# place of the live one, and the whole check runs. UPGRADE=<Name>:<0xLogic>[:<0xData>],... in the order of the calls.
UPGRADE ?=
check-upgrade: check-inputs check-build check-rpc
	@test -n "$(CORE)" || { echo "error: CORE unset - pass CORE=<core proxy address>"; exit 1; }
	@test -n "$(UPGRADE)" || { echo "error: UPGRADE unset - pass UPGRADE=<Name>:<0xLogic>[:<0xData>],..."; exit 1; }
	@$(VERIFY) --replay-events --core "$(CORE)" --upgrade "$(UPGRADE)" --forge "$(FORGE)"

check-core: check-inputs
	@test -n "$(CORE)" || { echo "error: CORE unset - pass CORE=<core proxy address, the ERC1967Proxy over MetaVifi> (this chain's record: broadcast/DeployVifi.s.sol/$(CHAIN_ID)/run-latest.json)"; exit 1; }
	@$(VERIFY) --core "$(CORE)"

check-oracle-gate: check-inputs
	@test "$(ORACLE_GATE)" != "0x0000000000000000000000000000000000000000" || { echo "error: ORACLE_GATE unset - pass ORACLE_GATE=<OracleGate proxy address> (deployed by deploy-vifi; this chain's record: broadcast/DeployVifi.s.sol/$(CHAIN_ID)/run-latest.json)"; exit 1; }
	@$(VERIFY) --oracle-gate "$(ORACLE_GATE)"

check-governance: check-inputs
	@test "$(GOVERNANCE)" != "0x0000000000000000000000000000000000000000" || { echo "error: GOVERNANCE unset - pass GOVERNANCE=<VifiGovernance address> (this chain's record: broadcast/DeployVifi.s.sol/$(CHAIN_ID)/run-latest.json)"; exit 1; }
	@$(VERIFY) --governance "$(GOVERNANCE)"

# An AYC adapter is deployed per venue and is not in the genesis record, so its code is the proof. An sUSDS adapter's
# PSM3 and sUSDS are immutables, so they are also read back against the constants pinned in script/helpers/Addresses.sol.
check-adapter: check-inputs
	@test "$(ADAPTER)" != "0x0000000000000000000000000000000000000000" || { echo "error: ADAPTER unset - pass ADAPTER=<adapter address> (deploy-ayc-adapter or deploy-susds-adapter printed it)"; exit 1; }
	@$(VERIFY) --adapter "$(ADAPTER)"

# The keeper is what the Curator's admission batch calls (`createCurrency`) and what the Issuer's
# seed permit names as its spender: genesis seeds the vpAMM reserves through the hook inside the keeper's PoolManager lock (D104,
# D109), and the factory admits only the keeper `MetaVifi.setKeeper` bound (D112). `VifiKeeper.factory`
# and `.metaVifi` are its own public immutables, so those recipes take KEEPER alone.
check-keeper: check-inputs
	@test -n "$(KEEPER)" || { echo "error: KEEPER unset - pass KEEPER=<VifiKeeper address> (this chain's record: broadcast/DeployVifi.s.sol/$(CHAIN_ID)/run-latest.json)"; exit 1; }
	@$(VERIFY) --keeper "$(KEEPER)"

check-lp-vault: check-inputs
	@$(VERIFY) --lp-vault "$(LP_VAULT)"

# DEPRECATED: use check-lp-vault.
check-strategy: check-lp-vault

# Step 2, straight after genesis: the read lens, bound to the live core. It needs no currency to
# exist, since every getter reads the core live. No core-side binding and no
# owner gate: the lens is unprivileged, stateless and replaceable, so any key
# may deploy it and a redeploy supersedes it. The one free input is CORE,
# which the script refuses (codeless) before the broadcast.
#   make deploy-lens-simulate CORE=0x... CHAIN_ID=84532
#   make deploy-lens          CORE=0x... CHAIN_ID=84532
deploy-lens-simulate: check-password check-sender check-rpc check-core
	@$(SIGN_VIFI) $(FORGE) script script/deploy/DeployLens.s.sol:DeployLens \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-lens: check-release check-password check-sender check-rpc check-core
	@$(SIGN_VIFI) $(FORGE) script script/deploy/DeployLens.s.sol:DeployLens \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# Run once per venue. VENUE overrides the network default (Morpho on Base mainnet) only when
# [ayc.venues.<chainId>] in config.toml lists it. Any key deploys, like deploy-currency-hooks.
deploy-ayc-adapter-simulate: check-password check-sender check-rpc check-core
	@$(SIGN_VIFI) $(FORGE) script script/deploy/DeployAycAdapter.s.sol:DeployAycAdapter \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address,address)" $(CORE) $(VENUE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-ayc-adapter: check-release check-password check-sender check-rpc check-core
	@$(SIGN_VIFI) $(FORGE) script script/deploy/DeployAycAdapter.s.sol:DeployAycAdapter \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address,address)" $(CORE) $(VENUE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# The sUSDS venue, the second AYC venue after Morpho Prime: a SusdsAdapter over Sky's PSM3, Base mainnet
# only (CHAIN_ID=8453). It takes no VENUE: the deploy helper passes Base's USDC, sUSDS and PSM3. The premium bound
# is [ayc].susds_max_premium_bps in config.toml. Any key deploys, like deploy-ayc-adapter. List it with
# propose-list-adapter once Morpho Prime is listed.
deploy-susds-adapter-simulate: check-password check-sender check-rpc check-core
	@$(SIGN_VIFI) $(FORGE) script script/deploy/DeploySusdsAdapter.s.sol:DeploySusdsAdapter \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-susds-adapter: check-release check-password check-sender check-rpc check-core
	@$(SIGN_VIFI) $(FORGE) script script/deploy/DeploySusdsAdapter.s.sol:DeploySusdsAdapter \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# Checks the deployed ADAPTER (an ERC4626Adapter or a SusdsAdapter) and writes the Curator's listing batch: one
# immediate batch, or a schedule and an execute batch for a delayed Curator. Admission reads exposure_cap (USDC6)
# and max_gain_bps from [ayc] in config.toml, and max_age, freeze_window and max_gain_rate_bps from the venue's own
# [ayc.listing.<chainId>.<venue>] row when it has one, else from [ayc]. The proposal sends no transaction.
propose-list-adapter: check-rpc check-core check-adapter
	@$(FORGE) script script/propose/ProposeListAdapter.s.sol:ProposeListAdapter \
		--sig "run(address,address)" $(CORE) $(ADAPTER) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

# Checks that the listed ADAPTER is fully unwound and writes the Curator's delisting batch, in the
# same shapes as propose-list-adapter. The simulation fails for a venue that still holds value.
propose-delist-adapter: check-rpc check-core check-adapter
	@$(FORGE) script script/propose/ProposeDelistAdapter.s.sol:ProposeDelistAdapter \
		--sig "run(address,address)" $(CORE) $(ADAPTER) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

# Simulates the Curator moving the listed ADAPTER's exposure cap to CAP (USDC6), raising its read and
# withdrawal gas caps to READ_GAS and WRITE_GAS (gas), or both, and writes the Safe batch, in the same shapes
# as propose-list-adapter. An unset CAP leaves the exposure cap, an unset gas cap leaves that cap. A raise
# outside the ramp, a lower gas cap, a gas cap above the compiled maximum, a venue set that would not fit one
# transaction, or a call that changes nothing fails the simulation.
KEEP_EXPOSURE_CAP = 115792089237316195423570985008687907853269984665640564039457584007913129639935
propose-step-adapter-cap: check-rpc check-core check-adapter
	@test -n "$(CAP)$(READ_GAS)$(WRITE_GAS)" || { echo "error: set CAP, READ_GAS or WRITE_GAS"; exit 1; }
	@$(FORGE) script script/propose/ProposeStepAdapterCap.s.sol:ProposeStepAdapterCap \
		--sig "run(address,address,uint256,uint256,uint256)" $(CORE) $(ADAPTER) \
		$(if $(CAP),$(CAP),$(KEEP_EXPOSURE_CAP)) $(if $(READ_GAS),$(READ_GAS),0) $(if $(WRITE_GAS),$(WRITE_GAS),0) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

# Simulates the Curator moving a live currency's theta floor to THETA_MIN (WAD, a fraction of the currency's
# genesis invariant, inside the band in config.toml's [termination]) and writes the Safe batch, in the same
# shapes as propose-list-adapter. CURRENCY_NAME is the name the currency was admitted under, upper case. An
# unknown or terminated currency, or a floor outside the band, fails the simulation. The proposal is a
# simulation and sends no transaction, so it has no broadcast twin.
CURRENCY_NAME ?= $(shell echo $(CURRENCY) | tr a-z A-Z)
propose-set-theta-min: check-rpc check-core
	@test -n "$(THETA_MIN)" || { echo "error: set THETA_MIN (WAD, e.g. 100000000000000000 for 10%)"; exit 1; }
	@$(FORGE) script script/propose/ProposeSetThetaMin.s.sol:ProposeSetThetaMin \
		--sig "run(address,string,uint256)" $(CORE) $(CURRENCY_NAME) $(THETA_MIN) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

# Writes the Safe batches that set the role delays genesis leaves at zero: the Owner's grantRole for the Curator
# (CURATOR_DELAY, seconds; a raise applies at once, a cut after the difference) and the Admin's setGrantDelay for
# each role (ROLE_GRANT_DELAY, seconds; it applies five days after the Admin batch runs). Neither is read from config:
# pass both, and run it once the role sweep is done and before any Curator proposal. A role already at its target
# is left out, and a rerun with nothing to change stops. Each batch is simulated as its Safe and read back. The
# proposal is a simulation and sends no transaction, so it has no broadcast twin.
propose-set-role-delays: check-rpc check-core
	@test -n "$(CURATOR_DELAY)" || { echo "error: set CURATOR_DELAY (seconds, e.g. 86400 for 1 day)"; exit 1; }
	@test -n "$(ROLE_GRANT_DELAY)" || { echo "error: set ROLE_GRANT_DELAY (seconds, e.g. 86400 for 1 day)"; exit 1; }
	@$(FORGE) script script/propose/ProposeSetRoleDelays.s.sol:ProposeSetRoleDelays \
		--sig "run(address,uint32,uint32)" $(CORE) $(CURATOR_DELAY) $(ROLE_GRANT_DELAY) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

# Simulates the Curator setting a live currency's fee split to ALPHA_BPS (the vault's share of the fee, in bps,
# 0 to 10000; the Guarantors get the rest) and writes the Safe batch, in the same shapes as propose-list-adapter.
# CURRENCY_NAME is the name the currency was admitted under, upper case. An unknown or terminated currency, or a
# value above 10000, fails the simulation. The proposal is a simulation and sends no transaction, so it has no
# broadcast twin.
propose-set-alpha-bps: check-rpc check-core
	@test -n "$(ALPHA_BPS)" || { echo "error: set ALPHA_BPS (bps, e.g. 7000 for a 70% vault share)"; exit 1; }
	@$(FORGE) script script/propose/ProposeSetAlphaBps.s.sol:ProposeSetAlphaBps \
		--sig "run(address,string,uint256)" $(CORE) $(CURRENCY_NAME) $(ALPHA_BPS) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

# Step 0b, BASE SEPOLIA ONLY: deploy a currency's fiat leg, once per currency (the first too).
# The fiat metadata comes from the CURRENCY file, and so does the mint: the Issuer's seed,
# sized at the largest premium genesis accepts, goes to the deploy key. Copy the printed rwa
# address into [currency.<chainId>] before currency creation.
#   make prepare-sepolia-fiat-simulate CHAIN_ID=84532 CURRENCY=cop
#   make prepare-sepolia-fiat          CHAIN_ID=84532 CURRENCY=cop
prepare-sepolia-fiat-simulate: check-password check-sender check-rpc
	@$(SIGN_VIFI) $(FORGE) script script/prepare/PrepareSepoliaFiat.s.sol:PrepareSepoliaFiat \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(string)" $(CURRENCY_CONFIG) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

prepare-sepolia-fiat: check-release check-password check-sender check-rpc
	@$(SIGN_VIFI) $(FORGE) script script/prepare/PrepareSepoliaFiat.s.sol:PrepareSepoliaFiat \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(string)" $(CURRENCY_CONFIG) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# The Issuer approves Permit2 for exactly the genesis USDC stake (10% of the provision, issue #336) and
# the rwaFiat seed of $(CURRENCY_CONFIG), at its genesis_rate. It sends and signs nothing: no Issuer keystore is
# loaded, whether the file's `issuer` is an account or a Safe. It writes the two calls for the Issuer to send from
# its own wallet, to output/issuer/<chainId>/<currency>-approve-permit2.json, or for a Safe Issuer a Safe batch,
# output/safe/<chainId>/<currency>-approve-permit2.issuer.json. It mints
# nothing on any chain: a short balance of either token is refused, so on Base Sepolia the deploy key
# transfers the stake and the seed to the Issuer first (script/README.md, step 0). `USDC=` names the
# mock where no USDC is mapped. The approvals alone move nothing: the keeper pulls both only against the Issuer's signed permit
# (sign-issuer-permit, #235). It needs no hooks, so it can run any time before admission.
#   make approve-issuer CURRENCY=ttd CHAIN_ID=84532 USDC=0x...
approve-issuer: check-rpc
	@$(FORGE) script script/interactions/ApproveIssuer.s.sol:ApproveIssuer \
		--sig "run(string,address)" $(CURRENCY_CONFIG) $(USDC) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

# DEPRECATED: approve-issuer sends nothing now, so it is its own simulation - use approve-issuer instead.
approve-issuer-simulate: approve-issuer

# The Issuer's consent to fund exactly this currency's genesis (issue #235, issue #336): one Permit2 batch
# signature for the USDC stake and the rwaFiat seed, over the full CurrencyParams, hooks included,
# and the file's genesis_rate, so it runs after deploy-currency-hooks. Sends no transaction, so it has no -simulate twin.
# It signs nothing either, for an account or a Safe Issuer: it writes the permit with an empty signature and the typed
# data to sign. The Issuer signs the typed data in its own wallet (a Safe signs it as a Safe message), and the
# operator pastes the signature into the permit's `signature` field. PERMIT_DEADLINE (unix seconds) must outlast the
# Curator's delay, which propose-currency-admission checks. Writes output/permits/<chainId>/<currency>.json and
# output/permits/<chainId>/<currency>.typed-data.json.
# SSAMM_SALT and VARQ_SALT are the salts deploy-currency-hooks printed: the script recomputes each
# hook's CREATE2 address from them and refuses to write when it differs from SSAMM_HOOK / VARQ_HOOK.
#   make sign-issuer-permit KEEPER=0x... CURRENCY=ttd SSAMM_HOOK=0x... VARQ_HOOK=0x... SSAMM_SALT=... VARQ_SALT=... PERMIT_DEADLINE=1900000000 CHAIN_ID=84532
sign-issuer-permit: check-rpc check-keeper check-permit-deadline
	@$(FORGE) script script/interactions/SignIssuerPermit.s.sol:SignIssuerPermit \
		--sig "run(address,string,address,address,uint256,uint256,uint256)" \
		$(KEEPER) $(CURRENCY_CONFIG) $(SSAMM_HOOK) $(VARQ_HOOK) $(SSAMM_SALT) $(VARQ_SALT) $(PERMIT_DEADLINE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

check-permit-deadline:
	@test -n "$(PERMIT_DEADLINE)" || { echo "error: PERMIT_DEADLINE unset - pass the unix time the Issuer's seed permit expires, later than the Curator's delay"; exit 1; }

# Deploy the two mined hooks once. The proposal takes these addresses on every later run.
# Each hook is a proxy of its beacon: a rerun finds both again while they are unbound.
deploy-currency-hooks-simulate: check-password check-sender check-rpc check-keeper
	@$(SIGN_VIFI) $(FORGE) script script/deploy/DeployCurrencyHooks.s.sol:DeployCurrencyHooks \
		$(FORGE_SCRIPT_FLAGS) --sig "run(address,string)" $(KEEPER) $(CURRENCY_CONFIG) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-currency-hooks: check-release check-password check-sender check-rpc check-keeper
	@$(SIGN_VIFI) $(FORGE) script script/deploy/DeployCurrencyHooks.s.sol:DeployCurrencyHooks \
		$(FORGE_SCRIPT_FLAGS) --sig "run(address,string)" $(KEEPER) $(CURRENCY_CONFIG) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) --broadcast
	@mkdir -p broadcast/DeployCurrencyHooks.s.sol/$(CHAIN_ID)
	@cp broadcast/DeployCurrencyHooks.s.sol/$(CHAIN_ID)/run-latest.json \
		broadcast/DeployCurrencyHooks.s.sol/$(CHAIN_ID)/$(CURRENCY).json
	@echo "archived: broadcast/DeployCurrencyHooks.s.sol/$(CHAIN_ID)/$(CURRENCY).json"
	@echo "every currency reuses this script, so run-latest.json is overwritten by the next"
	@echo "one - commit the per-currency archive above, not only run-latest.json (vifi#247)."

# A proposal sends no transaction. It checks the two deployed hooks and the Issuer's seed permit
# (sign-issuer-permit's file for this currency and chain), and simulates the Safe calls.
# SSAMM_SALT and VARQ_SALT are the salts deploy-currency-hooks printed: the proposal recomputes
# each hook's CREATE2 address from its salt and refuses a mismatch, so a hook address alone
# (without the salt that produced it) is not enough to pass the check (vifi#245).
propose-currency-admission: check-rpc check-keeper
	@$(FORGE) script script/propose/ProposeCurrencyAdmission.s.sol:ProposeCurrencyAdmission \
		--sig "run(address,string,address,address,uint256,uint256,string)" \
		$(KEEPER) $(CURRENCY_CONFIG) $(SSAMM_HOOK) $(VARQ_HOOK) $(SSAMM_SALT) $(VARQ_SALT) $(SOURCE_COMMIT) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

propose-rebind-proof-request: check-rpc check-oracle-gate check-governance
	@$(FORGE) script script/propose/ProposeRebindProofRequest.s.sol:ProposeRebindProofRequest \
		--sig "run(address,address,string,string)" $(ORACLE_GATE) $(GOVERNANCE) $(CURRENCY_CONFIG) $(SOURCE_COMMIT) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

propose-retune-oracle-guard: check-rpc check-oracle-gate check-governance
	@$(FORGE) script script/propose/ProposeRetuneOracleGuard.s.sol:ProposeRetuneOracleGuard \
		--sig "run(address,address,string,string)" $(ORACLE_GATE) $(GOVERNANCE) $(CURRENCY_CONFIG) $(SOURCE_COMMIT) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

# An upgrade, in order: deploy-upgrade from the new release tag, check-upgrade, propose-upgrade, then the Owner and
# Guardian Safes run the two batches. None of these runs check-core: before the upgrade the live code is the old
# release's build, which that check refuses.
UPGRADE_RECORD = broadcast/DeployUpgrade.s.sol/$(CHAIN_ID)
DEPLOY_UPGRADE = $(SIGN_VIFI) $(FORGE) script script/deploy/DeployUpgrade.s.sol:DeployUpgrade $(FORGE_SCRIPT_FLAGS) \
	--sig "run(address,string,uint256)" $(CORE) "$(TARGETS)" $(START_SALT) --rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)
PROPOSE_UPGRADE = $(FORGE) script script/propose/ProposeUpgrade.s.sol:ProposeUpgrade \
	--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

check-targets: check-inputs
	@test -n "$(CORE)" || { echo "error: CORE unset - pass CORE=<core proxy address>"; exit 1; }
	@test -n "$(TARGETS)" || { echo "error: TARGETS unset - pass TARGETS=<Name>,..."; exit 1; }

deploy-upgrade-simulate: check-password check-sender check-rpc check-targets
	@$(DEPLOY_UPGRADE)

# The last run's record goes first, so a run that sends nothing cannot archive it again.
deploy-upgrade: check-release check-password check-sender check-rpc check-targets
	@rm -f $(UPGRADE_RECORD)/run-latest.json
	@$(DEPLOY_UPGRADE) --broadcast
	@test -f $(UPGRADE_RECORD)/run-latest.json || { echo "nothing was sent: every logic is deployed already, so there is no record to archive"; exit 1; }
	@name=$$(git describe --tags --always)-$$(date +%s).json; \
		cp $(UPGRADE_RECORD)/run-latest.json $(UPGRADE_RECORD)/$$name && echo "archived: $(UPGRADE_RECORD)/$$name"

propose-upgrade: check-upgrade
	@$(PROPOSE_UPGRADE) --sig "run(address,string,uint256)" $(CORE) "$(UPGRADE)" $(START_SALT)

# No check of the build or of the queue: a stale operation is what this removes.
propose-cancel-upgrade: check-rpc
	@test -n "$(CORE)" || { echo "error: CORE unset - pass CORE=<core proxy address>"; exit 1; }
	@test -n "$(OPERATION)" || { echo "error: OPERATION unset - pass OPERATION=<the queued operation id>"; exit 1; }
	@$(PROPOSE_UPGRADE) --sig "cancel(address,bytes32)" $(CORE) $(OPERATION)

# Print the hashes a Safe signer must see on the device before signing BATCH. See tooling/safe_tx_hash.py.
safe-tx-hash: check-inputs check-rpc
	@test -n "$(BATCH)" -a -n "$(SAFE_NONCE)" || { echo "error: pass BATCH=output/safe/<chain id>/<name>.json and SAFE_NONCE=<nonce>"; exit 1; }
	@python3 tooling/safe_tx_hash.py --batch "$(BATCH)" --nonce "$(SAFE_NONCE)" --cast "$(CAST)" --rpc "$(RPC_URL)"

# Old command names stay as aliases for one release. prepare-currency had no equivalent: it used
# to deploy the hooks and build the batch in one step, and propose-currency-admission needs the
# hooks' addresses as arguments, so there is nothing to alias it to. Run deploy-currency-hooks
# then propose-currency-admission instead.
deploy-mocks: prepare-sepolia-mocks
deploy-mocks-simulate: prepare-sepolia-mocks-simulate
deploy-currency-mocks: prepare-sepolia-fiat
deploy-currency-mocks-simulate: prepare-sepolia-fiat-simulate
bind-proof-request: propose-rebind-proof-request
