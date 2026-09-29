# Developer tooling for vifi/contracts-v2.
#
# Git commit hooks are managed by pre-commit (https://pre-commit.com) and run
# on the uv-managed Python toolchain — no npm / yarn / pnpm install required.

-include .env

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
RPC_URL = $(RPC_URL_$(CHAIN_ID))

# The keystore flags every signing call takes: the account's name, and the password. The ONE
# place the account's name appears, so `VIFI_SENDER`'s derivation and the signatures cannot
# disagree about which keystore is in use.
VIFI_ACCOUNT_FLAGS = --account vifi --password "$(PASSWORD)"

# The signer, under one name: the address that keystore resolves to. It is what `--sender` takes,
# what every guard compares against, and where `fund-float` and `mint-rwa-fiat` deliver. The
# address is read OFF THE ACCOUNT rather than configured, so it cannot drift from the key that
# signs; `VIFI_SENDER=0x...` overrides it outright. Kept recursive and password-guarded on
# purpose: it is expanded only when a recipe uses it, and never calls cast with an empty password,
# which would block on a prompt while make parses. `--sender` itself is not optional: `--account`
# only signs, and without `--sender` forge runs a script as its own default sender, which the
# scripts' guards refuse.
VIFI_SENDER ?= $(if $(PASSWORD),$(shell $(CAST) wallet address $(VIFI_ACCOUNT_FLAGS) 2>/dev/null),)

# The protocol addresses a network may not rent, resolved by `Deploy.resolve` against
# `Deploy.networkConfig`: pass one where the network maps none (Base Sepolia, the
# `deploy-mocks` output), leave it unset where the network maps one (Base mainnet). Either
# mismatch is refused before a transaction is sent. They default to the canonical zero ADDRESS,
# not a bare `0`: forge ABI-decodes the script arguments, and `0` is not a valid `address`
# literal ("odd number of digits").
#
# USDC is the escrow asset `deploy-vifi` binds; VAULT is the AYC venue `enroll-ayc` binds. What
# a currency pairs against (rwa, oracle) is not an argument: it is keyed by chain id in
# config/ngn.config.toml.
#
# RWA_FIAT is the rwaFiat leg: canon's name for the fiat the Issuer mints, against vFiat, the FT the
# core mints at genesis. It is only the token `mint-rwa-fiat` tops up; on testnet that is
# `00_SepoliaMocks`'s MockFiat, the `rwa` of config/ngn.config.toml's [currency.84532].
USDC ?= 0x0000000000000000000000000000000000000000
VAULT ?= 0x0000000000000000000000000000000000000000
RWA_FIAT ?= 0x0000000000000000000000000000000000000000

# The currency every step 0 / 0b / 4 recipe acts on: a NAME, not a path. `CURRENCY=cop` reads
# `config/cop.config.toml`, `CURRENCY=ngn` (the default) reads `config/ngn.config.toml`. The file
# carries everything the recipe needs, from the fiat metadata to the opening rate, so no other
# knob is required.
CURRENCY ?= ngn
CURRENCY_CONFIG = config/$(CURRENCY).config.toml
# Read produced addresses from broadcast/.../run-latest.json. ORACLE_GATE is the chain's one
# OracleGate (it deploys the chain's OracleZk) and is required for every currency.
ORACLE_GATE ?= 0x0000000000000000000000000000000000000000

# Step 2's inputs: the float strategy (`vifiUSDC`) from this chain's committed deploy record, and
# the deposit size as a raw 6-dp integer, 100,000 USDC by default, which is the NGN currency's
# whole provision.
STRATEGY ?= 0x0000000000000000000000000000000000000000
FLOAT_AMOUNT ?= 100000000000

# The vault's own asset, read off the strategy itself instead of a chain map: the approve in
# `fund-float` cannot name another token, and the recipe stays chain-agnostic. Empty when the
# strategy holds no code or answers nothing, which is what `check-strategy` refuses.
FLOAT_ASSET = $(shell $(CAST) call $(STRATEGY) "asset()(address)" --rpc-url $(RPC_URL) 2>/dev/null)

# Step 5's other knob: the currency id step 4 printed. The seed reads both of that currency's legs
# off the core's own record, so no leg address is an operator input there, and `RWA_FIAT_AMOUNT` is
# the raw amount `seed-ssamm-leg-simulate` prints for `mint-rwa-fiat`.
ID ?= 0x0000000000000000000000000000000000000000000000000000000000000000
RWA_FIAT_AMOUNT ?= 0

# The `MetaVifi.Currency` prefix the step 5 recipes read through: FT, RT, rateSource, the vpAMM key,
# `ftIsCurrency0`, the ssAMM key, rwaFiat, issuer, then provision, premium, buffer, gamma,
# alphaBps and genesisOr (lines 9 to 14, the genesis inputs `seedCurrencyStableLeg` reconstructs
# `W_F` from). A prefix is all they need, and the struct is append-only, so the shorter signature
# stays valid as fields are added.
CURRENCY_PREFIX = (address,address,address,(address,address,uint24,int24,address),bool,(address,address,uint24,int24,address),address,address,uint256,uint256,uint256,uint256,uint256,uint256)

# `type(uint256).max`, for the two seed approvals: the amounts are the factory's to compute, so a
# bound chosen here could only be too small.
MAX_UINT256 = 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff

# Minimum line coverage of src/, enforced by `coverage` locally and in CI.
COVERAGE_MIN ?= 95

.PHONY: install hooks hooks-run hooks-uninstall
.PHONY: build fmt fmt-check lint-events test test-pr test-ci coverage snapshot clean
.PHONY: poc-test check-rpc-base
.PHONY: deploy-mocks deploy-mocks-simulate
.PHONY: deploy-currency-mocks deploy-currency-mocks-simulate
.PHONY: deploy-vifi deploy-vifi-simulate deploy-router deploy-router-simulate
.PHONY: deploy-lens deploy-lens-simulate
.PHONY: fund-float fund-float-simulate
.PHONY: enroll-ayc enroll-ayc-simulate create-currency create-currency-simulate
.PHONY: mint-rwa-fiat seed-ssamm-leg seed-ssamm-leg-simulate
.PHONY: check-password check-sender check-rpc check-core check-factory check-factory-on-core check-keeper check-strategy check-currency check-rwa-fiat

# Every recipe that runs `forge script` builds first, and `compile` says why. The list is the
# scripts' targets, not a pattern, so a new script target joins it explicitly.
FORGE_SCRIPT_TARGETS = deploy-mocks deploy-mocks-simulate \
	deploy-currency-mocks deploy-currency-mocks-simulate \
	deploy-vifi deploy-vifi-simulate \
	deploy-router deploy-router-simulate deploy-lens deploy-lens-simulate \
	enroll-ayc enroll-ayc-simulate \
	create-currency create-currency-simulate \
	deploy-oracle deploy-oracle-simulate register-oracle register-oracle-simulate bind-proof-request bind-proof-request-simulate
$(FORGE_SCRIPT_TARGETS): compile

# Flags shared by every `forge script` invocation. Keystore account auth, never
# a raw private key.
FORGE_SCRIPT_FLAGS ?= $(VIFI_ACCOUNT_FLAGS) --sender $(VIFI_SENDER) \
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
compile:
	@$(FORGE) build

# Apply / check formatting. `fmt-check` is what the pre-commit hook and CI run.
fmt:
	@$(FORGE) fmt

fmt-check:
	@$(FORGE) fmt --check

# Keep every first-party protocol event declaration on IViFiCore's central surface.
lint-events:
	@python3 tooling/check_event_surface.py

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

# Refuse to run against a chain with no configured RPC.
check-rpc:
	@test -n "$(RPC_URL)" || { echo "error: no RPC for chain id $(CHAIN_ID) — set RPC_URL_$(CHAIN_ID) (or the matching RPC_<CHAIN> var in .env)"; exit 1; }

# Refuse an unset password before forge sees it. `--password $(PASSWORD)` with PASSWORD empty
# makes forge take the next flag as the password, so the failure is a keystore error that does
# not name the cause. The account is the keystore this deploy must be signed with.
check-password:
	@test -n "$(PASSWORD)" || { echo "error: PASSWORD is unset - export the keystore password for the signing account in this shell"; exit 1; }

# Refuse a sender that could not be read off the account. An empty --sender makes forge run the
# script as its default sender, which the script's guard refuses with a less direct message.
check-sender:
	@test -n "$(VIFI_SENDER)" || { echo "error: could not read the sender address off the keystore - check VIFI_ACCOUNT_FLAGS and PASSWORD"; exit 1; }

# Step 0, BASE SEPOLIA ONLY. Deploy mock USDC, the fiat leg, and an AYC vault.
# The fiat metadata comes from the CURRENCY file. The script prints USDC=, VAULT=,
# and the rwa address for [currency.$(CHAIN_ID)].
#   make deploy-mocks            CHAIN_ID=84532 CURRENCY=ngn
deploy-mocks-simulate: check-password check-sender check-rpc
	@$(FORGE) script script/00_SepoliaMocks.s.sol:DeploySepoliaMocks \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(string)" $(CURRENCY_CONFIG) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)


deploy-mocks: check-password check-sender check-rpc
	@$(FORGE) script script/00_SepoliaMocks.s.sol:DeploySepoliaMocks \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(string)" $(CURRENCY_CONFIG) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# Deploy the ViFi genesis set to $(CHAIN_ID), default Base Sepolia: the three
# delegatecalled libraries, MetaVifi, the mined vpAMM door, the ViFiFactory bound to
# it, VifiKeeper bound to KEEPER_ROLE, and the MetaVifiFloatStrategy (vifiUSDC) bound to it. The -simulate twin differs only
# by omitting --broadcast; run it first. The core's escrow asset is $(USDC):
# required where the network maps no USDC (Base Sepolia), refused where it does.
#
# NO --libraries FLAG, ON PURPOSE, ON EVERY RUN. MetaVifi's bytecode carries
# eleven link-time placeholders (AirlockLib, WaterfallLib, TerminationLib) and
# TerminationLib carries one of its own for AirlockLib. `forge script` resolves
# that graph in dependency order and prepends the three library deployments to
# the broadcast by itself, via CREATE2 -- so their addresses are a pure function
# of their bytecode and a REDEPLOY reuses them with no flag either (measured: 8
# transactions on the first run, 5 on the second). See the header of
# script/DeployVifi.s.sol for why the alternatives (a foundry.toml `libraries`
# key, this flag, four `forge create`s) are worse; passing --libraries with a
# wrong address is caught by Deploy.checkLibraryLinks, not silently linked.
#
# The deploy must be signed by config.toml's [owner].address: MetaVifi and
# ViFiFactory both record msg.sender as their permanent `deployer`, and the
# script refuses ("sender") before broadcasting anything if --account resolves
# to anyone else. The same key also becomes the float strategy's Yearn
# management / keeper / performance-fee recipient, since BaseStrategy's
# constructor initializes all three to its deployer.
#   make deploy-vifi USDC=0x...         # Base Sepolia, over the mock USDC from deploy-mocks
#   make deploy-vifi CHAIN_ID=8453      # Base mainnet, over Circle's USDC
#
# For a local anvil: start it forked from Base with `--chain-id 8453` and point RPC_BASE at it.
# A default 31337 anvil is refused `UnsupportedChain`: the rented-address views resolve on
# `block.chainid`, and 31337 says nothing about which chain was forked.
deploy-vifi-simulate: check-password check-sender check-rpc
	@$(FORGE) script script/DeployVifi.s.sol:DeployVifi \
		--sig "run(address)" $(USDC) \
		$(FORGE_SCRIPT_FLAGS) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-vifi: check-password check-sender check-rpc
	@$(FORGE) script script/DeployVifi.s.sol:DeployVifi \
		--sig "run(address)" $(USDC) \
		$(FORGE_SCRIPT_FLAGS) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# Step 2: fund the float, the whole door into A_U. Two `cast send`s, because the ERC-4626 deposit
# moves the asset with `transferFrom`: an approve for the strategy, then `deposit(assets, receiver)`.
# The asset is read off the strategy (`asset()`), so the approve cannot target another token, and
# the shares go to the signing account, which must hold the USDC. `FLOAT_AMOUNT` is raw 6 dp.
# STRATEGY is the `vifiUSDC` `deploy-vifi` printed, from this chain's committed broadcast record.
#   make fund-float CHAIN_ID=84532 STRATEGY=0x...
#   make fund-float CHAIN_ID=8453  STRATEGY=0x...
fund-float: check-password check-sender check-rpc check-strategy
	@set -euo pipefail; \
	echo "asset:    $(FLOAT_ASSET)"; \
	echo "strategy: $(STRATEGY)"; \
	echo "amount:   $(FLOAT_AMOUNT) [6 dp]"; \
	$(CAST) send $(FLOAT_ASSET) "approve(address,uint256)" $(STRATEGY) $(FLOAT_AMOUNT) \
		$(VIFI_ACCOUNT_FLAGS) --rpc-url $(RPC_URL); \
	$(CAST) send $(STRATEGY) "deposit(uint256,address)" $(FLOAT_AMOUNT) $(VIFI_SENDER) \
		$(VIFI_ACCOUNT_FLAGS) --rpc-url $(RPC_URL)

# The -simulate twin sends nothing: it reads the asset, the sender's balance, the current allowance
# and the vault's cap, prints the shares the deposit would mint, and refuses a deposit the wallet or
# the vault cannot take. `cast` decorates a uint with a human-readable tail (`100000000000 [1e11]`),
# so every read takes its first field, and the comparisons run in awk, where a `maxDeposit` of
# 2**256-1 stays a double instead of overflowing a bash integer.
fund-float-simulate: check-password check-sender check-rpc check-strategy
	@set -euo pipefail; \
	balance=$$($(CAST) call $(FLOAT_ASSET) "balanceOf(address)(uint256)" $(VIFI_SENDER) --rpc-url $(RPC_URL) | cut -d' ' -f1); \
	allowance=$$($(CAST) call $(FLOAT_ASSET) "allowance(address,address)(uint256)" $(VIFI_SENDER) $(STRATEGY) --rpc-url $(RPC_URL) | cut -d' ' -f1); \
	limit=$$($(CAST) call $(STRATEGY) "maxDeposit(address)(uint256)" $(VIFI_SENDER) --rpc-url $(RPC_URL) | cut -d' ' -f1); \
	shares=$$($(CAST) call $(STRATEGY) "previewDeposit(uint256)(uint256)" $(FLOAT_AMOUNT) --rpc-url $(RPC_URL) | cut -d' ' -f1); \
	echo "chain:     $(CHAIN_ID)"; \
	echo "asset:     $(FLOAT_ASSET)"; \
	echo "strategy:  $(STRATEGY)"; \
	echo "sender:    $(VIFI_SENDER)"; \
	echo "amount:    $(FLOAT_AMOUNT) [6 dp], mints $$shares shares"; \
	echo "balance:   $$balance, allowance: $$allowance, maxDeposit: $$limit"; \
	awk -v b="$$balance" -v m="$(FLOAT_AMOUNT)" 'BEGIN { if (b+0 < m+0) { print "error: sender holds " b ", less than the deposit " m > "/dev/stderr"; exit 1 } }'; \
	awk -v l="$$limit" -v m="$(FLOAT_AMOUNT)" 'BEGIN { if (l+0 < m+0) { print "error: maxDeposit is " l ", less than the deposit " m > "/dev/stderr"; exit 1 } }'

# The three steps that chain off an existing core, in order. Each takes the
# upstream address as a run() argument -- v4-periphery's product-deploy shape --
# read from the chain or from this chain's committed
# broadcast/DeployVifi.s.sol/$(CHAIN_ID)/run-latest.json. Never from output/.
#
# 01, 02 AND 03 ARE LIVE. 01 binds the router, the only address that may mint
# or exit (`expansion`/`contraction` are `onlyRouter`), so it is what the user
# routes need and what `createCurrency` does not: the user flows are blocked
# until it runs, and a currency created before it works once it does, since the
# core approves the router per call.
#
# 03 NEEDS A FUNDED FLOAT AND DOES NOT FUND IT. registerCurrency draws the whole
# provision out of A_U, and the only way in is putFloat, which is
# onlyFloatStrategy -- i.e. an LP depositing USDC into the MetaVifiFloatStrategy
# DeployVifi printed as `vifiUSDC`, which is exactly what `fund-float` above does.
# Run 03 against an unfunded float and it reverts DrawExceedsMax in simulation,
# before anything is sent.
check-core:
	@test -n "$(CORE)" || { echo "error: CORE unset - pass CORE=<MetaVifi address> (this chain's record: broadcast/DeployVifi.s.sol/$(CHAIN_ID)/run-latest.json)"; exit 1; }

check-factory:
	@test -n "$(FACTORY)" || { echo "error: FACTORY unset - pass FACTORY=<ViFiFactory address> (this chain's record: broadcast/DeployVifi.s.sol/$(CHAIN_ID)/run-latest.json)"; exit 1; }
	@test -n "$$($(CAST) code $(FACTORY) --rpc-url $(RPC_URL) 2>/dev/null | sed 's/^0x//')" || { echo "error: no code at FACTORY=$(FACTORY) on chain $(CHAIN_ID) - an EOA would answer every seed call as a no-op and keep the MAX approvals"; exit 1; }

check-oracle-gate:
	@test "$(ORACLE_GATE)" != "0x0000000000000000000000000000000000000000" || { echo "error: ORACLE_GATE unset - run deploy-oracle once per chain and pass ORACLE_GATE=<OracleGate address>"; exit 1; }

# The keeper is what `create-currency` calls: genesis mints the core's vpAMM position inside the
# keeper's PoolManager lock (D104, D109), so the Curator no longer calls the factory
# directly (`createCurrency` is `KEEPER_ROLE`-gated since D112). `VifiKeeper.factory` is its own
# public immutable, so that recipe takes KEEPER rather than FACTORY.
check-keeper:
	@test -n "$(KEEPER)" || { echo "error: KEEPER unset - pass KEEPER=<VifiKeeper address> (this chain's record: broadcast/DeployVifi.s.sol/$(CHAIN_ID)/run-latest.json)"; exit 1; }
	@test -n "$$($(CAST) code $(KEEPER) --rpc-url $(RPC_URL) 2>/dev/null | sed 's/^0x//')" || { echo "error: no code at KEEPER=$(KEEPER) on chain $(CHAIN_ID) - an EOA would answer every registration call as a no-op"; exit 1; }

# `check-factory` proves the address holds code; this proves it is the one `CORE` recorded. Split
# because only the seed recipes know the core, and a coded-but-wrong factory would take MAX
# allowances from the Issuer and then seed its own books, or nobody's.
check-factory-on-core: check-rpc
	@test "$$($(CAST) call $(CORE) 'factory()(address)' --rpc-url $(RPC_URL) 2>/dev/null | tr 'A-F' 'a-f')" = "$$(echo '$(FACTORY)' | tr 'A-F' 'a-f')" || { echo "error: FACTORY=$(FACTORY) is not the factory bound to CORE=$(CORE)"; exit 1; }

check-strategy:
	@test "$(STRATEGY)" != "0x0000000000000000000000000000000000000000" || { echo "error: STRATEGY unset - pass STRATEGY=<MetaVifiFloatStrategy address> (this chain's record: broadcast/DeployVifi.s.sol/$(CHAIN_ID)/run-latest.json)"; exit 1; }
	@test -n "$(FLOAT_ASSET)" || { echo "error: no asset() at STRATEGY=$(STRATEGY) on chain $(CHAIN_ID) - wrong address, or no code there"; exit 1; }

check-currency:
	@test "$(ID)" != "0x0000000000000000000000000000000000000000000000000000000000000000" || { echo "error: ID unset - pass ID=<currency id> (step 4 printed it, and it is keccak256(bytes(symbol)))"; exit 1; }

check-rwa-fiat:
	@test "$(RWA_FIAT)" != "0x0000000000000000000000000000000000000000" || { echo "error: RWA_FIAT unset - pass RWA_FIAT=<the currency's rwaFiat leg, the mock on testnet>"; exit 1; }
	@test "$(RWA_FIAT_AMOUNT)" != "0" || { echo "error: RWA_FIAT_AMOUNT unset - pass the raw amount seed-ssamm-leg-simulate printed"; exit 1; }

# ViFiRouter, plus the one-shot MetaVifi.setRouter in the same broadcast. The
# router is the only door that mints or exits, so `usdcToFiat`/`fiatToUsdc` and
# every user-level flow are blocked until this runs; `createCurrency` does not
# depend on it.
#   make deploy-router CORE=0x... CHAIN_ID=8453
deploy-router-simulate: check-password check-sender check-rpc check-core
	@$(FORGE) script script/01_Router.s.sol:DeployRouter \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-router: check-password check-sender check-rpc check-core
	@$(FORGE) script script/01_Router.s.sol:DeployRouter \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# Step 7: the read lens, bound to the live core. No core-side binding and no
# owner gate: the lens is unprivileged, stateless and replaceable, so any key
# may deploy it and a redeploy supersedes it. The one free input is CORE,
# which the script refuses (codeless) before the broadcast.
#   make deploy-lens-simulate CORE=0x... CHAIN_ID=84532
#   make deploy-lens          CORE=0x... CHAIN_ID=84532
deploy-lens-simulate: check-password check-sender check-rpc check-core
	@$(FORGE) script script/04_Lens.s.sol:DeployLens \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-lens: check-password check-sender check-rpc check-core
	@$(FORGE) script script/04_Lens.s.sol:DeployLens \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# The AYC adapter, plus the one-shot MetaVifi.setAdapter. ONE venue, bound once:
# setAdapter reverts AdapterAlreadySet on any second call, so this target runs
# exactly once per deployment, forever.
# It also reads [ayc].max_gain_bps from config.toml: the adapter's plausibility
# ceiling on venue gain over its cost basis, refused at both ends (0 and > 100%)
# before the broadcast.
# VAULT follows the same rule as USDC: 8453 maps Addresses.MORPHO_PRIME_USDC and refuses VAULT,
# while 84532 maps none and requires VAULT=<MockERC4626 from deploy-mocks>.
#   make enroll-ayc CORE=0x... CHAIN_ID=8453
#   make enroll-ayc CORE=0x... CHAIN_ID=84532 VAULT=0x...
enroll-ayc-simulate: check-password check-sender check-rpc check-core
	@$(FORGE) script script/02_EnrollAYC.s.sol:EnrollAYC \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address,address)" $(CORE) $(VAULT) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

enroll-ayc: check-password check-sender check-rpc check-core
	@$(FORGE) script script/02_EnrollAYC.s.sol:EnrollAYC \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address,address)" $(CORE) $(VAULT) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# Step 0b, BASE SEPOLIA ONLY: deploy a fiat leg for a second currency.
# The fiat metadata comes from the CURRENCY file. Copy the printed rwa address
# into [currency.<chainId>] before currency creation.
#   make deploy-currency-mocks-simulate CHAIN_ID=84532 CURRENCY=cop
#   make deploy-currency-mocks          CHAIN_ID=84532 CURRENCY=cop
deploy-currency-mocks-simulate: check-password check-sender check-rpc
	@$(FORGE) script script/00_SepoliaFiat.s.sol:DeploySepoliaFiat \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(string)" $(CURRENCY_CONFIG) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-currency-mocks: check-password check-sender check-rpc
	@$(FORGE) script script/00_SepoliaFiat.s.sol:DeploySepoliaFiat \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(string)" $(CURRENCY_CONFIG) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# One VFE through the bound keeper, from $(CURRENCY_CONFIG): a registered OracleGate,
# then a CREATE2-MINED ssAMMHook (a v4 hook's permissions are its address bits, and
# the mine runs inside the script against the CREATE2 proxy, which is who really sends the
# create in a broadcast), then createCurrency. The currency is the CURRENCY argument, so a
# second currency is a sibling config/<name>.config.toml read by `CURRENCY=<name>`, never a new
# script.
#
# The -simulate twin doubles as the currency-config validator: it echoes every
# resolved TOML value and runs GenesisMath's feasibility refusals without
# sending anything.
#
# The currency's rwaFiat leg and premium are in the [currency.$(CHAIN_ID)] table.
# A chain with no table is refused before anything deploys.
#   make create-currency KEEPER=0x... ORACLE_GATE=0x... CHAIN_ID=8453
#   make create-currency KEEPER=0x... ORACLE_GATE=0x... CHAIN_ID=84532
#   make create-currency CURRENCY=cop KEEPER=0x... ORACLE_GATE=0x... CHAIN_ID=84532
create-currency-simulate: check-password check-sender check-rpc check-keeper check-oracle-gate
	@$(FORGE) script script/03_CreateCurrency.s.sol:CreateCurrency \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address,string,address)" $(KEEPER) $(CURRENCY_CONFIG) $(ORACLE_GATE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

create-currency: check-password check-sender check-rpc check-keeper check-oracle-gate
	@$(FORGE) script script/03_CreateCurrency.s.sol:CreateCurrency \
		$(FORGE_SCRIPT_FLAGS) \
		--sig "run(address,string,address)" $(KEEPER) $(CURRENCY_CONFIG) $(ORACLE_GATE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) \
		--broadcast

# Step 5, TESTNET ONLY: top the Issuer's rwaFiat up from the mock's open mint. The G-book seed
# pulls the Issuer's `W_F` of vFiat, the core's own FT, plus the value-matched amount of rwaFiat,
# and step 0's starter does not cover that at a mainnet-sized provision, so `seed-ssamm-leg-simulate`
# prints the exact `RWA_FIAT_AMOUNT` this takes.
#   make mint-rwa-fiat CHAIN_ID=84532 RWA_FIAT=0x... RWA_FIAT_AMOUNT=13893299460146
mint-rwa-fiat: check-password check-sender check-rpc check-rwa-fiat
	@$(CAST) send $(RWA_FIAT) "mint(address,uint256)" $(VIFI_SENDER) $(RWA_FIAT_AMOUNT) \
		$(VIFI_ACCOUNT_FLAGS) --rpc-url $(RPC_URL)

# Step 5: the Issuer seeds the G-book, `ViFiFactory.seedCurrencyStableLeg(id)`. Three cast sends
# from the currency's issuer: MAX approvals for the vFiat (the core's FT, held by the Issuer as
# `W_F`) and for the rwaFiat (the fiat the Issuer mints), then the seed, with a `cast call`
# rehearsal of the seed in between so its exact refusal surfaces before that send. Both legs are
# read off the core's own `currency(id)` record, so the approved tokens are the id's own and the
# amounts are the factory's (`W_F` of vFiat plus its value match in rwaFiat), never a guess.
#   make seed-ssamm-leg CHAIN_ID=84532 CORE=0x... FACTORY=0x... ID=0x...
seed-ssamm-leg: check-password check-sender check-rpc check-core check-factory check-factory-on-core check-currency
	@set -euo pipefail; \
	record=$$($(CAST) call $(CORE) "currency(bytes32)$(CURRENCY_PREFIX)" $(ID) --rpc-url $(RPC_URL)); \
	vFiat=$$(echo "$$record" | sed -n '1p'); \
	rwaFiat=$$(echo "$$record" | sed -n '7p'); \
	issuer=$$(echo "$$record" | sed -n '8p'); \
	hook=$$(echo "$$record" | sed -n '6p' | cut -d, -f5 | tr -d ' )'); \
	shares=$$($(CAST) call $$hook "totalShares()(uint256)" --rpc-url $(RPC_URL) | cut -d' ' -f1); \
	test "$$(echo "$$issuer" | tr 'A-F' 'a-f')" = "$$(echo "$(VIFI_SENDER)" | tr 'A-F' 'a-f')" || { echo "error: the signing account is not the currency's issuer: $(VIFI_SENDER) vs $$issuer"; exit 1; }; \
	test "$$shares" = "0" || { echo "error: the G-book already holds $$shares shares - this id is seeded"; exit 1; }; \
	echo "vFiat (FT): $$vFiat"; \
	echo "rwaFiat:    $$rwaFiat"; \
	echo "issuer:     $$issuer (the signer)"; \
	$(CAST) send $$vFiat "approve(address,uint256)" $(FACTORY) $(MAX_UINT256) \
		$(VIFI_ACCOUNT_FLAGS) --rpc-url $(RPC_URL); \
	$(CAST) send $$rwaFiat "approve(address,uint256)" $(FACTORY) $(MAX_UINT256) \
		$(VIFI_ACCOUNT_FLAGS) --rpc-url $(RPC_URL); \
	echo "rehearsing the seed over the live approvals..."; \
	$(CAST) call $(FACTORY) "seedCurrencyStableLeg(bytes32)" $(ID) --from $(VIFI_SENDER) --rpc-url $(RPC_URL); \
	$(CAST) send $(FACTORY) "seedCurrencyStableLeg(bytes32)" $(ID) \
		$(VIFI_ACCOUNT_FLAGS) --rpc-url $(RPC_URL)

# The -simulate twin sends nothing: it resolves both legs, refuses a signer that is not the issuer
# or an id whose G-book is already seeded, and prints the G-book size, the `W_F` the seed pulls and
# the rwaFiat that pays for it. Both amounts are RECONSTRUCTED FROM THE REGISTRY the way
# `seedCurrencyStableLeg` itself reconstructs them: that function's own `W_F` out of the stored
# provision, `O_R` and premium, divided by the rwaFiat leg's scale (`10 ** (18 - decimals)`, which
# is what the ssAMM froze at `initializePool`, and the divisor whichever side of the key the leg
# sits on). Reading the Issuer's FT balance instead would report the wrong amount the moment any FT
# moves after genesis, and python3 takes the big-integer steps bash cannot. The balances are then
# checked for sufficiency, not used as the source.
seed-ssamm-leg-simulate: check-password check-sender check-rpc check-core check-factory check-factory-on-core check-currency
	@set -euo pipefail; \
	record=$$($(CAST) call $(CORE) "currency(bytes32)$(CURRENCY_PREFIX)" $(ID) --rpc-url $(RPC_URL)); \
	vFiat=$$(echo "$$record" | sed -n '1p'); \
	rwaFiat=$$(echo "$$record" | sed -n '7p'); \
	issuer=$$(echo "$$record" | sed -n '8p'); \
	provision=$$(echo "$$record" | sed -n '9p' | cut -d' ' -f1); \
	premium=$$(echo "$$record" | sed -n '10p' | cut -d' ' -f1); \
	genesisOr=$$(echo "$$record" | sed -n '14p' | cut -d' ' -f1); \
	hook=$$(echo "$$record" | sed -n '6p' | cut -d, -f5 | tr -d ' )'); \
	rwaFiatDp=$$($(CAST) call $$rwaFiat "decimals()(uint8)" --rpc-url $(RPC_URL) | cut -d' ' -f1); \
	wF=$$(python3 -c "a = 10**17 * $$provision * 10**12 // 10**18; print(a * ($$genesisOr + $$premium) // 10**18)"); \
	rwaFiatNeed=$$(python3 -c "print($$wF // 10**(18 - $$rwaFiatDp))"); \
	test "$$(echo "$$issuer" | tr 'A-F' 'a-f')" = "$$(echo "$(VIFI_SENDER)" | tr 'A-F' 'a-f')" || { echo "error: the signing account is not the currency's issuer: $(VIFI_SENDER) vs $$issuer"; exit 1; }; \
	vFiatBal=$$($(CAST) call $$vFiat "balanceOf(address)(uint256)" $(VIFI_SENDER) --rpc-url $(RPC_URL) | cut -d' ' -f1); \
	rwaFiatBal=$$($(CAST) call $$rwaFiat "balanceOf(address)(uint256)" $(VIFI_SENDER) --rpc-url $(RPC_URL) | cut -d' ' -f1); \
	shares=$$($(CAST) call $$hook "totalShares()(uint256)" --rpc-url $(RPC_URL) | cut -d' ' -f1); \
	echo "chain:          $(CHAIN_ID)"; \
	echo "core:           $(CORE)"; \
	echo "factory:        $(FACTORY)"; \
	echo "currency:       $(ID)"; \
	echo "vFiat (FT):     $$vFiat"; \
	echo "rwaFiat:        $$rwaFiat ($$rwaFiatDp dp, scale 10**$$((18 - rwaFiatDp)))"; \
	echo "hook:           $$hook"; \
	echo "issuer:         $$issuer (the signer)"; \
	echo "W_F (genesis):  $$wF [vFiat units]"; \
	echo "vFiat held:     $$vFiatBal"; \
	echo "rwaFiat needed: $$rwaFiatNeed, held: $$rwaFiatBal"; \
	echo "G-book now:     $$shares shares"; \
	test "$$shares" = "0" || { echo "error: the G-book already holds $$shares shares - this id is seeded"; exit 1; }; \
	awk -v b="$$vFiatBal" -v m="$$wF" 'BEGIN { if (b+0 < m+0) { print "error: the issuer holds " b " vFiat, less than the " m " W_F the seed pulls - W_F moved since genesis, or the seed already ran" > "/dev/stderr"; exit 1 } }'; \
	awk -v b="$$rwaFiatBal" -v m="$$rwaFiatNeed" 'BEGIN { if (b+0 < m+0) { print "error: the issuer holds " b " rwaFiat, less than the " m " the seed pulls - top it up first (testnet: make mint-rwa-fiat)" > "/dev/stderr"; exit 1 } }'; \
	echo "ready: the seed would pull $$wF vFiat and $$rwaFiatNeed rwaFiat"

.PHONY: deploy-oracle deploy-oracle-simulate register-oracle register-oracle-simulate bind-proof-request bind-proof-request-simulate

# Once per chain: the OracleGate, which deploys the chain's OracleZk. It binds to CORE's governance.
#   make deploy-oracle CORE=0x... CHAIN_ID=84532
deploy-oracle-simulate: check-password check-sender check-rpc check-core
	@$(FORGE) script script/DeployOracleGate.s.sol:DeployOracleGate \
		$(FORGE_SCRIPT_FLAGS) --sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

deploy-oracle: check-password check-sender check-rpc check-core
	@$(FORGE) script script/DeployOracleGate.s.sol:DeployOracleGate \
		$(FORGE_SCRIPT_FLAGS) --sig "run(address)" $(CORE) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) --broadcast

# Once per currency: the Curator admits $(CURRENCY_CONFIG) to ORACLE_GATE at its genesis rate
# and guard. No proof and no request JSON. An immediate Curator call, like create-currency.
#   make register-oracle ORACLE_GATE=0x... CURRENCY=ngn CHAIN_ID=84532
register-oracle-simulate: check-password check-sender check-rpc check-oracle-gate
	@$(FORGE) script script/interactions/RegisterOracle.s.sol:RegisterOracle \
		$(FORGE_SCRIPT_FLAGS) --sig "run(address,string)" \
		$(ORACLE_GATE) $(CURRENCY_CONFIG) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

register-oracle: check-password check-sender check-rpc check-oracle-gate
	@$(FORGE) script script/interactions/RegisterOracle.s.sol:RegisterOracle \
		$(FORGE_SCRIPT_FLAGS) --sig "run(address,string)" \
		$(ORACLE_GATE) $(CURRENCY_CONFIG) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) --broadcast

# The Curator binds or replaces $(CURRENCY_CONFIG)'s trusted_url_prefix and request_parameters.
# Later prints must carry a zk proof of that exact request. Run it again when a bank changes its API.
#   make bind-proof-request ORACLE_GATE=0x... CURRENCY=ngn CHAIN_ID=84532
bind-proof-request-simulate: check-password check-sender check-rpc check-oracle-gate
	@$(FORGE) script script/interactions/BindProofRequest.s.sol:BindProofRequest \
		$(FORGE_SCRIPT_FLAGS) --sig "run(address,string)" \
		$(ORACLE_GATE) $(CURRENCY_CONFIG) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID)

bind-proof-request: check-password check-sender check-rpc check-oracle-gate
	@$(FORGE) script script/interactions/BindProofRequest.s.sol:BindProofRequest \
		$(FORGE_SCRIPT_FLAGS) --sig "run(address,string)" \
		$(ORACLE_GATE) $(CURRENCY_CONFIG) \
		--rpc-url $(RPC_URL) --chain-id $(CHAIN_ID) --broadcast
