// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {ERC4626Adapter} from "src/ERC4626Adapter.sol";

/// @notice **SKELETON — `run()` reverts `NotImplemented`.** Deploys the AYC adapter and binds
/// it to the core as **the** approved yielding-collateral venue, step 2 of 3 after
/// `DeployVifi`.
///
/// # ONE VENUE, BOUND ONCE, PERMANENTLY — THIS SCRIPT CANNOT ENROL SEVERAL
///
/// `MetaVifi.setAdapter` (`src/MetaVifi.sol:600`) is `onlyDeployer`, takes a single address,
/// and reverts `AdapterAlreadySet` on any second call. There is no unset, no re-point, no
/// list. So "enrol one or more venues" is not a thing this script can do and no revision of
/// it will be: one adapter, bound once, for the life of the deployment. The core's reason is
/// in its own docblock — the venue custodies real dollars the core must be able to pay back
/// out, and re-pointing would strand them at the old one.
///
/// The accounting, notably, WAS built for several. `MetaVifi.aycMarked` is a
/// `mapping(address venue => ...)`, keyed by venue address rather than a single slot, so
/// per-venue marks already have somewhere to live. Only the BINDING is singular. Widening
/// this script therefore needs a change in `src/`, not here: `setAdapter` would have to
/// become an add/remove pair over a venue set, with an allocation policy across them — a
/// design decision, not a deploy-script concern.
///
/// # What this will do, in order
///
/// 1. Guard the operator-supplied `core`: `require(core.code.length > 0, "core")`.
///    `BaseAYCAdapter`'s constructor only zero-checks `core_` (`BaseAYCAdapter.sol:50`,
///    `ZeroCore`).
/// 2. Guard the venue: `require(Addresses.MORPHO_PRIME_USDC.code.length > 0, "vault")`. It
///    is a rented Base-mainnet constant and the chain is a free input; on Base Sepolia there
///    is no MetaMorpho vault layer at all (`docs/sepolia-recon.md` §4).
/// 3. `new ERC4626Adapter(core, maxGainBps, Addresses.MORPHO_PRIME_USDC)`. The vault is a
///    constructor argument by design — one adapter type serves Moonwell, Euler or a second
///    Morpho vault with no new contract — and the constructor already refuses a vault whose
///    `asset()` is not USDC (`AssetMismatch`), so that is not re-checked here.
/// 4. `MetaVifi(core).setAdapter(address(adapter))`, inside the same broadcast, for the same
///    one-shot/`onlyDeployer` reason `01_Router` gives for `setRouter`.
/// 5. Print the adapter and write the `output/` run report.
///
/// # The caveat this deploy inherits, stated rather than hidden
///
/// The default venue is Morpho Vaults V2, whose `maxWithdraw`/`maxRedeem` return **0 while
/// `withdraw` succeeds** — measured at `Addresses.FORK_BLOCK`. So
/// `ERC4626Adapter.withdrawableNow` reports zero on a solvent position and the venue's
/// liquidity bound is unobservable. Nothing in the deploy can fix that; it is recorded here
/// because this script is what chooses the venue.
///
/// # Config keys
///
/// - `config.toml` `[owner].address` — the sender this must be signed by.
/// - `config.toml` `[ayc].max_gain_bps` — **does not exist yet.** `maxGainBps` is the
///   adapter's ceiling on reported gain per mark, a ViFi decision an operator retunes per
///   deployment, so it is a config value by section 8 and belongs in `config.toml` when this
///   body is written. It is deliberately not added ahead of the code that reads it: a key
///   nothing parses is a key that drifts.
///
/// # What an operator will type
///
///   make enroll-ayc CORE=0x... CHAIN_ID=8453
///
/// Libraries: `ERC4626Adapter` links against nothing, and this script does not embed
/// `MetaVifi`'s creation code, so forge deploys no libraries for it.
contract EnrollAYC is Script {
    /// @dev Thrown by the skeleton entry point. Not in `src/utils/Errors.sol`: scripts are
    /// not protocol surface, and this error exists only until the body is written.
    error NotImplemented();

    struct Deployment {
        ERC4626Adapter adapter;
        address core;
        address vault;
        uint256 chainId;
    }

    function run(address core) public pure returns (Deployment memory) {
        console.log("02_EnrollAYC: not implemented (core %s)", core);
        revert NotImplemented();
    }
}
