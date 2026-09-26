// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {ChainlinkRateSource} from "src/oracle/ChainlinkRateSource.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Constructs one VFE through the bound `VifiKeeper`, step 3 of 3 after
/// `DeployVifi`: the rate source, the two CREATE2-mined per-currency hooks (the ssAMM at its
/// configured `tau`, the VARQ pool, D107), and the registration that seeds the genesis
/// Guarantor leg and draws the provision out of the float.
/// @dev Thin, untested shell: the config resolution, the hook mines and every construction
/// live in `script/helpers/Deploy.sol`. This contract adds broadcast, logging and the run
/// report.
///
/// # What this does, in order
///
/// 1. Resolves the currency file for `block.chainid` and echoes every value, so a
///    hand-edited file is validated (key names, quoting, feasibility) before anything deploys.
///    The shared keys are the currency, including the currency-global `oracle_open` and
///    `premium`; the `[currency.<chainId>]` table is what it pairs against on this chain
///    (`rwa`, `oracle`), and a chain with no table is refused.
/// 2. Guards the free inputs before the broadcast: `msg.sender` against `[owner].address`
///    (`VifiKeeper.createCurrency` is canon's admission and is gated on the CURATOR role in
///    `VifiGovernance`, so the signing key must hold that role rather than merely have
///    deployed the factory), the operator-supplied `keeper`, and the chain table's `rwa` and
///    `oracle`, which no compiler checksums and no constructor downstream calls.
/// 3. Mines both hooks' CREATE2 salts (below), before the broadcast because the search is
///    a `view` loop and nothing about it needs to be a transaction.
/// 4. `new ChainlinkRateSource(oracle, maxAge)` — this is where `p.rateSource` comes from, and
///    why it is an argument to the resolver rather than a TOML key. `maxAge` is canon's
///    `tau_stale` out of `[oracle]`, 72h by default (D79).
/// 5. `new ssAMMHook{salt: ...}(POOL_MANAGER, A^ss, tau)` and `new VARQHook{salt:
///    ...}(POOL_MANAGER, core, usdc)`, each at its mined salt. `tau` is `[currency.ssamm]
///    commitment_lock` (D117); `Deploy.resolveCommitmentLock` refuses anything under canon's
///    one-day floor before either mine runs.
/// 6. Checks the Issuer's rwaFiat allowance of `keeper` against the genesis seed's rwa amount
///    (below), then `keeper.createCurrency(p)`, and prints the returned `id = keccak256(code)`.
///
/// # THE HOOK: WHY IT IS MINED, AND THE DEPLOYER-IDENTITY TRAP
///
/// A v4 hook's permissions ARE the bottom 14 bits of its address, so `ssAMMHook` only
/// exists at a CREATE2 salt found by search — and since `BaseCustomAccounting` binds ONE
/// `PoolKey` one-shot, every currency needs its own. The search must hash the exact
/// constructor arguments it deploys with, which is why both halves live in `Deploy`
/// (`minessAMMHook` / `ssammHook`) rather than being spelled out here and in the fixture
/// separately: `A^ss` is part of the initcode, so a salt found for one amplification is
/// worthless for another.
///
/// **`Deploy.minessAMMHook` is handed `Addresses.CREATE2_PROXY`, not `msg.sender` and not
/// this script.** CREATE2 hashes the deployer's address, and inside a broadcast forge routes
/// `new X{salt: ...}` through the canonical deterministic-deployment proxy — unlike
/// `test/ForkFixture._deployHookFor`, which mines against the test contract because under
/// `forge test` the create really is sent by it. The proxy path is driven against the real
/// proxy on a fork in `test/ssAMMHook.t.sol`
/// (`test_constructor_deploysThroughTheCanonicalCreate2Proxy`).
///
/// NOTHING HERE ASSERTS THAT THE HOOK LANDED ON THE MINED ADDRESS, and that is deliberate
/// rather than an omission: `BaseHook`'s constructor calls `_validateHookAddress(this)` and
/// reverts `HookAddressNotValid` when the address it landed on does not encode
/// `getHookPermissions` (`test_constructor_revertsAtAnUnminedAddress` pins it). A wrong
/// deployer identity therefore fails at the `new`, in simulation, before a transaction is
/// sent — a `require` after it would be a branch no run can reach.
///
/// # THE FLOAT MUST ALREADY HOLD THE PROVISION — THIS SCRIPT DOES NOT FUND IT
///
/// `MetaVifi.registerCurrency` draws the WHOLE provision out of `A_U` as one claim —
/// `g.xR + g.cU = Delta^gen_U`, the mint's `X_R` plus the `zeta` buffer that becomes the
/// currency's `H_U` — and refuses `DrawExceedsMax(committed, maxDraw())` if the float is
/// short. The only way dollars enter `A_U` is `putFloat`, which is `onlyFloatStrategy`, so
/// the float is funded by an LP depositing USDC into the `MetaVifiFloatStrategy` that
/// `DeployVifi` deploys and binds — an ERC-4626 `deposit` through Yearn's TokenizedStrategy
/// singleton, whose `_deployFunds` is `putFloat`.
///
/// That deposit is an LP's transaction and belongs in `script/interactions/`, not here: this
/// script is signed by the deployer, who has no reason to hold the provision. Run it against
/// a float that has not been funded and the failure is `DrawExceedsMax` in simulation, before
/// anything is broadcast.
///
/// # What this script deliberately does NOT do
///
/// Fund the Issuer's genesis Guarantor leg. Since D116 `VifiKeeper.createCurrency` pulls the
/// rwaFiat that pairs `W_F` from the Issuer inside the registering lock, so the Issuer must hold
/// it and have approved the keeper beforehand. That is the Issuer's transaction, not the
/// deployer's. THIS SCRIPT DOES CHECK THE APPROVAL, though, before broadcasting the mine and the
/// registration: `Deploy.previewSeedRwaAmount` mirrors `ViFiFactory.seedAmounts`'s formula against
/// the just-deployed rate source's live `O_R` (the currency does not exist yet, so
/// `seedAmounts` itself has no `id` to read), and a short allowance fails here, by name, rather
/// than deep inside `SafeERC20` after the hooks have already been mined and deployed.
///
/// # Where the addresses this does not print end up
///
/// `createCurrency` deploys the FT and the RT and opens both pools inside the one call, so
/// this script never holds their addresses: `MetaVifi.currencies` is `internal`, the factory
/// returns only the id, and neither emits. The FT and RT are recorded in
/// `broadcast/03_CreateCurrency.s.sol/<chainId>/run-latest.json` under the registration
/// transaction's `additionalContracts` — which is the committed audit record anyway, and the
/// place AGENTS section 7 says to read a deployed address from. The vpAMM position itself is
/// NOT a separate creation to find there: the core mints it directly at salt `0`, full range,
/// inside the same lock (D109), so there is no NFT to mint or track. `MetaVifi.currency(id)`
/// answers both — the FT/RT addresses and `vpammKey`, the position's `PoolKey` — on-chain.
///
/// # One script, N currencies
///
/// The currency is an ARGUMENT, not a compiled constant: `run(address,string)` takes the path of
/// any `config/<name>.config.toml`, and they all share one schema (`Deploy.resolveCurrency`).
/// Adding a currency is one TOML plus its `[currency.<chainId>]` table, never a new script. The
/// chain is not an argument either: it is a key inside the file, and a chain with no table is
/// refused before anything deploys.
///
/// # What an operator types
///
///   make create-currency-simulate KEEPER=0x... CHAIN_ID=8453               # CURRENCY defaults to ngn
///   make create-currency          KEEPER=0x... CHAIN_ID=84532
///   make create-currency CURRENCY=cop KEEPER=0x... CHAIN_ID=84532
///
/// `KEEPER` is the only address argument: `VifiKeeper.factory` and `.metaVifi` are its own
/// public immutables, so the factory and the core are read off the keeper rather than passed
/// separately.
///
/// # Libraries
///
/// This script embeds no `MetaVifi` creation code, and `ViFiFactory`, `FT`, `RT`,
/// `ssAMMHook`, `VARQHook` and `ChainlinkRateSource` all link against nothing. Forge deploys no
/// libraries for it. It does CREATE2 through `Addresses.CREATE2_PROXY` for both hooks, which is
/// unrelated to library linking.
contract CreateCurrency is Script {
    /// @dev `run`'s resolved inputs and mined salts, held in memory: as separate locals they are
    /// more slots than the optimizer-off, `viaIR`-off build `forge coverage` compiles with can reach.
    struct CurrencyRunLocals {
        address owner;
        uint256 oracleMaxAge;
        string currencyToml;
        address oracle;
        ViFiFactory.CurrencyParams preview;
        uint256 tau;
        address minedHook;
        uint256 salt;
        address pm;
        address minedVARQ;
        uint256 varqSalt;
        uint256 rwaAmount;
    }

    struct Deployment {
        bytes32 id;
        address rateSource;
        address ssammHook;
        address varqHook;
        uint256 chainId;
    }

    string internal constant CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";

    /// @notice Registers whichever VFE `currencyConfigPath` describes, through the bound keeper.
    /// @dev The currency is an ARGUMENT, not a compiled constant: every `config/<name>.config.toml`
    /// shares one schema, so one script registers NGN, COP or any sibling. The Makefile passes
    /// `config/<CURRENCY>.config.toml` here, where `CURRENCY` defaults to `ngn`.
    function run(address keeper_, string memory currencyConfigPath) public returns (Deployment memory deployment) {
        CurrencyRunLocals memory r;
        string memory config = vm.readFile(CONFIG_PATH);
        r.owner = Deploy.resolveOwner(config);
        r.oracleMaxAge = Deploy.resolveOracleMaxAge(config);
        // A missing or mistyped path is a named refusal here rather than a bare cheatcode revert.
        require(vm.exists(currencyConfigPath), "currency config");
        r.currencyToml = vm.readFile(currencyConfigPath);
        r.oracle = Deploy.resolveCurrencyOracle(r.currencyToml, block.chainid);

        // Read once for the echo and for `A^ss`, which the mine needs before either address
        // exists. The two zeros are discarded with this struct: the registration below uses a
        // second resolution carrying the real ones, so nothing can register a currency whose
        // rate source or hook silently stayed zero.
        r.preview = Deploy.resolveCurrency(r.currencyToml, block.chainid, address(0), address(0), address(0));

        require(msg.sender == r.owner, "script broadcaster is not owner");
        require(keeper_.code.length > 0, "keeper");
        // `VifiKeeper.factory` and `.metaVifi` are its own public immutables, so both are read
        // off the keeper rather than taken as separate arguments (D104, D112).
        VifiKeeper keeper = VifiKeeper(keeper_);
        ViFiFactory factory = keeper.factory();
        MetaVifi core = keeper.metaVifi();
        require(address(factory).code.length > 0, "factory");
        // TOML addresses carry no compiler checksum, and neither is called before the broadcast:
        // the rate source stores its oracle without reading it, and the rwaFiat leg is first
        // touched inside `createCurrency`.
        require(r.preview.rwaFiat.code.length > 0, "rwa");
        require(r.oracle.code.length > 0, "oracle");

        _logCurrency(r.preview, r.owner, address(factory), r.oracle, currencyConfigPath);

        r.tau = Deploy.resolveCommitmentLock(r.currencyToml);
        (r.minedHook, r.salt) = Deploy.minessAMMHook(Addresses.CREATE2_PROXY, r.preview.ssammA, r.tau, 0);
        console.log("--- mined ssAMM hook ---");
        console.log("deployer (CREATE2): %s", Addresses.CREATE2_PROXY);
        console.log("salt:               %s", r.salt);
        console.log("address:            %s", r.minedHook);

        // The VARQ hook (D107) names the core and USDC in its constructor, so it is mined against
        // the keeper's own core.
        r.pm = address(core.poolManager());
        (r.minedVARQ, r.varqSalt) =
            Deploy.mineVARQHook(Addresses.CREATE2_PROXY, r.pm, address(core), address(core.usdc()), 0);
        console.log("--- mined VARQ hook ---");
        console.log("salt:               %s", r.varqSalt);
        console.log("address:            %s", r.minedVARQ);

        vm.startBroadcast(r.owner);
        ChainlinkRateSource rateSource = Deploy.rateSource(r.oracle, r.oracleMaxAge);
        ssAMMHook hook = Deploy.ssammHook(r.preview.ssammA, r.tau, bytes32(r.salt));
        VARQHook varqHook = Deploy.varqHook(r.pm, address(core), address(core.usdc()), bytes32(r.varqSalt));
        ViFiFactory.CurrencyParams memory p = Deploy.resolveCurrency(
            r.currencyToml, block.chainid, address(rateSource), address(hook), address(varqHook)
        );

        // The Issuer's genesis leg (D116): `keeper.createCurrency` pulls this rwaFiat amount from
        // `p.issuer` inside the lock that registers the currency, so the approval must already be
        // in place. `previewSeedRwaAmount` mirrors `ViFiFactory.seedAmounts`'s formula against the
        // rate source just deployed above — the currency has no `id` yet for `seedAmounts` itself
        // to read. Checked here, by name, rather than left to fail deep inside `SafeERC20` after
        // both hooks have already been mined and deployed.
        r.rwaAmount = Deploy.previewSeedRwaAmount(p, rateSource.rate());
        require(IERC20(p.rwaFiat).allowance(p.issuer, address(keeper)) >= r.rwaAmount, "issuer approval");

        bytes32 id = keeper.createCurrency(p);
        vm.stopBroadcast();

        console.log("ChainlinkRateSource: %s", address(rateSource));
        console.log("  O_R now (WAD):     %s", rateSource.rate());
        console.log("ssAMMHook:           %s", address(hook));
        console.log("VARQHook:            %s", address(varqHook));
        console.log("currency id:         %s", vm.toString(id));
        console.log("  FT / RT: see broadcast/.../run-latest.json additionalContracts");

        _writeRunReport(id, address(rateSource), address(hook), address(varqHook), p.rwaFiat, r.oracle, p.code);

        deployment = Deployment({
            id: id,
            rateSource: address(rateSource),
            ssammHook: address(hook),
            varqHook: address(varqHook),
            chainId: block.chainid
        });
    }

    /// @dev Every value the registration will carry, printed before a transaction is sent.
    /// This is what makes `create-currency-simulate` a config validator: a mistyped key, a
    /// WAD that was not quoted, or a premium canon refuses all show up here.
    function _logCurrency(
        ViFiFactory.CurrencyParams memory p,
        address owner,
        address factory,
        address oracle,
        string memory currencyConfigPath
    ) internal view {
        console.log("chain:           %s", block.chainid);
        console.log("owner / sender:  %s", owner);
        console.log("factory:         %s", factory);
        console.log("--- resolved from %s ---", currencyConfigPath);
        console.log("code:            %s", p.code);
        console.log("  FT (name/sym): FT-%s / %sV", p.code, p.code);
        console.log("  RT (name/sym): RT-%s / r%sV", p.code, p.code);
        console.log("issuer:          %s", p.issuer);
        console.log("rwa:             %s", p.rwaFiat);
        console.log("oracle:          %s", oracle);
        console.log("provision (6dp): %s", p.provision);
        console.log("premium I_R:     %s", p.premium);
        console.log("buffer zeta:     %s", p.buffer);
        console.log("gamma:           %s", p.gamma);
        console.log("alpha (bps):     %s", p.alphaBps);
        console.log("A^ss:            %s", p.ssammA);
        console.log("f^ss:            %s", p.ssammFee);
        console.log("vpAMM fee:       %s", p.vpammFee);
        console.log("vpAMM spacing:   %s", vm.toString(int256(p.vpammTickSpacing)));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Run report                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Disposable log of the last run for this chain, written unconditionally: `output/`
    /// is gitignored, so a dry-run or failed-send address recorded here misleads nobody.
    /// Deployed addresses are read from the committed `broadcast/` artifact, never from here.
    function _writeRunReport(
        bytes32 id,
        address rateSource,
        address ssammHook,
        address varqHook,
        address rwa,
        address oracle,
        string memory code
    ) internal {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, code, ".chain_", vm.toString(block.chainid), ".json");
        vm.serializeBytes32("report", "currency_id", id);
        vm.serializeAddress("report", "rate_source", rateSource);
        vm.serializeAddress("report", "rwa", rwa);
        vm.serializeAddress("report", "oracle", oracle);
        vm.serializeAddress("report", "ssamm_hook", ssammHook);
        vm.writeJson(vm.serializeAddress("report", "varq_hook", varqHook), path);
        console.log("report:           %s", path);
    }
}
