// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {Addresses} from "src/Addresses.sol";
import {ERC4626Adapter} from "src/ERC4626Adapter.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Deploys the AYC adapter and binds it to the core as **the** approved
/// yielding-collateral venue, step 2 of 3 after `DeployVifi`.
/// @dev Thin, untested shell: the config resolution, both constructions and the binding live
/// in `script/helpers/Deploy.sol`. This contract adds broadcast, logging and the run report.
///
/// # ONE VENUE, BOUND ONCE, PERMANENTLY — THIS SCRIPT CANNOT ENROL SEVERAL
///
/// The name says "enrol one or more venues". **It cannot, and no revision of this file will
/// make it.** `MetaVifi.setAdapter` (`src/MetaVifi.sol:600`) is `onlyDeployer`, takes a
/// single address, and reverts `AdapterAlreadySet` on any second call. There is no unset, no
/// re-point and no list: one adapter, bound once, for the life of the deployment. The core's
/// reason is in its own docblock — the venue custodies real dollars the core must be able to
/// pay back out, and re-pointing would strand them at the old one.
///
/// THE ACCOUNTING, NOTABLY, WAS BUILT FOR SEVERAL, and that asymmetry is the thing to know
/// before anyone reaches for this file to widen it. `MetaVifi.aycMarked` is a
/// `mapping(address => uint256)` keyed by the venue rather than a single watermark
/// (`src/MetaVifi.sol:456`), and `_fund` / `deployIdle` / `markYield` all index it
/// by `address(adapter)` — so per-venue marks already have somewhere to live and the mark
/// arithmetic already reads as if there were many. ONLY THE BINDING IS SINGULAR. Widening
/// therefore needs a change in `src/`, not here: `setAdapter` would have to become an
/// add/remove pair over a venue set, with an allocation policy across them and a rule for
/// which venue `_fund` draws from — a design decision, not a deploy-script concern.
///
/// # What this does, in order
///
/// 1. Guards the free inputs, all four before the broadcast: the configured sender, the
///    `max_gain_bps` config value, the operator-supplied `metaVifi` (`BaseAYCAdapter`'s
///    constructor only zero-checks it, so a typo'd-but-nonzero address binds an adapter to
///    nothing and nothing can re-point it) and the venue. The venue is resolved per chain by
///    `_resolveVault`: Base mainnet uses `Addresses.MORPHO_PRIME_USDC` and refuses a supplied
///    address; Base Sepolia has no MetaMorpho vault layer at all (`docs/sepolia-recon.md` §4)
///    and requires the `MockERC4626` that `00_SepoliaMocks` deployed.
/// 2. `new ERC4626Adapter(metaVifi, metaVifi.usdc(), maxGainBps, vault)`. The vault is a
///    constructor argument by design — one adapter type serves Moonwell, Euler or a second
///    Morpho vault with no new contract — and the adapter's asset is read off the core rather
///    than passed separately, so the two cannot disagree. The constructor refuses a vault
///    whose `asset()` is not that USDC (`AssetMismatch`), so it is not re-checked here.
/// 3. `MetaVifi(metaVifi).setAdapter(address(adapter))`, inside the same broadcast, for the same
///    one-shot / `onlyDeployer` reason `01_Router` gives for `setRouter`.
/// 4. Prints the adapter and writes the `output/` run report.
///
/// # No post-deploy readback
///
/// `metaVifi`, `maxGainBps` and `vault` are constructor-set immutables, and `setAdapter` reverts
/// rather than no-ops, so nothing a readback could catch is left. The free inputs are the
/// four guarded in step 1.
///
/// # The caveat this deploy inherits, stated rather than hidden
///
/// The default venue is Morpho Vaults V2, whose `maxWithdraw` / `maxRedeem` return **0 while
/// `withdraw` succeeds** — measured at `Addresses.FORK_BLOCK`. So
/// `ERC4626Adapter.withdrawableNow` reports zero on a solvent position and the venue's
/// liquidity bound is unobservable. Nothing in the deploy can fix that; it is recorded here
/// because this script is what chooses the venue.
///
/// # Config keys
///
/// - `config.toml` `[owner].address` — the sender this must be signed by.
/// - `config.toml` `[ayc].max_gain_bps` — the adapter's ceiling on reported gain over its
///   cost basis, a ViFi decision an operator retunes per deployment and per venue. Added with
///   this body rather than ahead of it: a key nothing parses is a key that drifts. Bounded in
///   `Deploy.resolveMaxGainBps`, which is where the reasons for both ends live.
///
/// # What an operator types
///
///   make enroll-ayc-simulate CORE=0x... CHAIN_ID=8453
///   make enroll-ayc          CORE=0x... CHAIN_ID=8453
///
/// On Base Sepolia the venue is passed (the mainnet run refuses one instead of ignoring it):
///
///   make enroll-ayc CORE=0x... CHAIN_ID=84532 VAULT=0x...   # the MockERC4626 00_SepoliaMocks printed
///
/// Libraries: `ERC4626Adapter` links against nothing, and this script does not embed
/// `MetaVifi`'s creation code, so forge deploys no libraries for it.
contract EnrollAYC is Script {
    struct Deployment {
        ERC4626Adapter adapter;
        address metaVifi;
        address vault;
        uint256 chainId;
    }

    string internal constant CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";

    function run(address metaVifi, address vault_) public returns (Deployment memory deployment) {
        string memory config = vm.readFile(CONFIG_PATH);
        address owner = Deploy.resolveOwner(config);
        uint256 maxGainBps = Deploy.resolveMaxGainBps(config);
        address vault = _resolveVault(vault_);

        // `setAdapter` is `onlyMetaVifi` on whichever key signed `new MetaVifi`, so a run
        // signed by anyone else deploys an adapter that can never be bound and cannot be
        // re-pointed either. Refused before the first transaction.
        require(msg.sender == owner, "sender");
        // The seam guard AGENTS section 7 asks for, and the reason the core chains in as an
        // argument rather than being re-derived: it is operator-supplied, and the constructor
        // downstream only zero-checks it.
        require(metaVifi.code.length > 0, "metavifi");
        require(vault.code.length > 0, "vault");

        console.log("chain:            %s", block.chainid);
        console.log("owner / deployer: %s", owner);
        console.log("MetaVifi:         %s", metaVifi);
        console.log("venue (4626):     %s", vault);
        console.log("maxGainBps:       %s", maxGainBps);

        vm.startBroadcast(owner);
        ERC4626Adapter adapter = Deploy.aycAdapter(MetaVifi(metaVifi), maxGainBps, vault);
        Deploy.bindAdapter(MetaVifi(metaVifi), adapter);
        vm.stopBroadcast();

        console.log("ERC4626Adapter:   %s", address(adapter));
        console.log("  code size:      %s bytes", address(adapter).code.length);
        console.log("  bound to core:  setAdapter called in this broadcast - ONE venue, forever");

        _writeRunReport(metaVifi, address(adapter), vault);

        deployment = Deployment({adapter: adapter, metaVifi: metaVifi, vault: vault, chainId: block.chainid});
    }

    /// @dev THE VENUE IS RESOLVED PER CHAIN, because no single address is right on both. Base
    /// mainnet has the curated Morpho vault; Base Sepolia has no MetaMorpho layer at all
    /// (`docs/sepolia-recon.md` §4), so the testnet passes the `MockERC4626` that
    /// `00_SepoliaMocks` deployed. A MAINNET RUN REFUSES A SUPPLIED VAULT rather than ignoring
    /// it: an argument that is silently dropped is an argument whose value nobody can predict.
    /// @dev AN UNCOVERED CHAIN IS REFUSED BY NAME, not folded into the testnet arm. Without
    /// this the `else` would accept mock arguments on any chain at all — a 31337 anvil, or a
    /// chain the address table does not name — and deploy an adapter bound to whatever the
    /// operator passed. The branch is the same refusal `Addresses`' views make.
    function _resolveVault(address vault_) internal view returns (address) {
        if (block.chainid == Addresses.BASE) {
            require(vault_ == address(0), "vault arg is testnet-only");
            return Addresses.MORPHO_PRIME_USDC;
        }
        if (block.chainid == Addresses.BASE_SEPOLIA) {
            require(vault_ != address(0), "vault");
            return vault_;
        }
        revert Addresses.UnsupportedChain(block.chainid);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Run report                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Disposable log of the last run for this chain, written unconditionally: `output/`
    /// is gitignored, so a dry-run or failed-send address recorded here misleads nobody.
    /// Deployed addresses are read from the committed `broadcast/` artifact, never from here.
    function _writeRunReport(address metaVifi, address adapter, address vault) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "ayc.chain_", vm.toString(block.chainid), ".json");
        vm.serializeAddress("report", "meta_vifi", metaVifi);
        vm.serializeAddress("report", "venue", vault);
        vm.writeJson(vm.serializeAddress("report", "ayc_adapter", adapter), path);
        console.log("report:           %s", path);
    }
}
