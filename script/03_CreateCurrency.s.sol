// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Constructs one VFE through the bound `VifiKeeper`, step 3 of 3 after
/// `DeployVifi`: the registered gate, the two CREATE2-mined per-currency hooks (the ssAMM at its
/// configured `tau`, the VARQ pool, D107), and the registration that seeds the genesis Guarantor
/// leg and draws the provision out of the float.
/// @dev Thin, untested shell: the config resolution, the hook mines and every construction
/// live in `script/helpers/Deploy.sol`. This contract adds broadcast, logging and the run
/// report.
///
/// # What this does, in order
///
/// 1. Resolves the currency file for `block.chainid` and echoes every value, so a
///    hand-edited file is validated (key names, quoting, feasibility) before anything deploys.
///    The shared keys name the currency and its genesis values; the
///    `[currency.<chainId>]` table selects its fiat leg and premium.
/// 2. Guards the free inputs before the broadcast: `msg.sender` against `[owner].address`
///    (`VifiKeeper.createCurrency` is canon's admission and is gated on the CURATOR role in
///    `VifiGovernance`, so the signing key must hold that role rather than merely have
///    deployed the factory), the operator-supplied `keeper` and the factory it names, and the
///    chain table's `rwa` and required gate, which no compiler checksums.
/// 3. Mines both hooks' CREATE2 salts (below), before the broadcast because the search is
///    a `view` loop and nothing about it needs to be a transaction.
/// 4. Check that the required `OracleGate` is registered for this currency and fresh.
/// 5. `ssAMMHook(POOL_MANAGER, A^ss, tau)` and `VARQHook(POOL_MANAGER, core, usdc)` through the
///    CREATE2 proxy, each at its mined salt. `tau` is `[currency.ssamm] commitment_lock` (D117);
///    `Deploy.resolveCommitmentLock` refuses anything under canon's one-day floor before either
///    mine runs.
/// 6. Checks the Issuer's rwaFiat allowance of `keeper` against the genesis seed's rwa amount
///    (below), then `keeper.createCurrency(p)`, and prints the returned `id = keccak256(currencyName)`.
///    The keeper opens the PoolManager lock the genesis mint and seed run in (D104, D109, D116).
///
/// # THE HOOK: WHY IT IS MINED, AND THE DEPLOYER-IDENTITY TRAP
///
/// A v4 hook's permissions ARE the bottom 14 bits of its address, so `ssAMMHook` only
/// exists at a CREATE2 salt found by search — and since `BaseCustomAccounting` binds ONE
/// `PoolKey` one-shot, every currency needs its own. The search must hash the exact
/// constructor arguments it deploys with, which is why both halves live in `Deploy`
/// (`minessAMMHook` / `ssammHookViaProxy`) rather than being spelled out here and in the fixture
/// separately: `A^ss` is part of the initcode, so a salt found for one amplification is
/// worthless for another.
///
/// **`Deploy.minessAMMHook` is handed `Addresses.CREATE2_PROXY`, not `msg.sender` and not
/// this script.** CREATE2 hashes the deployer's address, and `Deploy.ssammHookViaProxy` calls
/// the canonical deterministic-deployment proxy directly. It does not rely on forge to route
/// `new X{salt: ...}`: forge 1.8.1 sends that as a plain CREATE from the signer. Unlike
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
/// `DeployVifi` deploys and binds — an ERC-4626 `deposit` through `vifiUSDC`'s TokenizedStrategy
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
/// deployer's. THIS SCRIPT DOES CHECK THE APPROVAL, though, before broadcasting the registration:
/// `Deploy.previewSeedRwaAmount` mirrors `ViFiFactory.seedAmounts`'s formula against the
/// gate's live `O_R` for the currency (the currency does not exist yet, so `seedAmounts`
/// itself has no `id` to read), and a short allowance fails here, by name, rather than deep
/// inside `SafeERC20` after the hooks have already been mined and deployed.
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
/// The currency is an ARGUMENT, not a compiled constant: `run(address,string,address)` takes the path of
/// any `config/<name>.config.toml`, and they all share one schema (`Deploy.resolveCurrency`).
/// Adding a currency is one TOML plus its `[currency.<chainId>]` table, never a new script. The
/// chain is not an argument either: it is a key inside the file, and a chain with no table is
/// refused before anything deploys.
///
/// # What an operator types
///
///   make create-currency-simulate KEEPER=0x... ORACLE_GATE=0x... CHAIN_ID=8453
///   make create-currency          KEEPER=0x... ORACLE_GATE=0x... CHAIN_ID=84532
///   make create-currency CURRENCY=cop KEEPER=0x... ORACLE_GATE=0x... CHAIN_ID=84532
///
/// `KEEPER` names the factory and the core too: `VifiKeeper.factory` and `.metaVifi` are its own
/// public immutables, so both are read off the keeper rather than passed separately.
///
/// # Libraries
///
/// This script embeds no `MetaVifi` creation code, and `ViFiFactory`, `FT`, `RT`,
/// `ssAMMHook`, `VARQHook` and `OracleGate` all link against nothing. Forge deploys no
/// libraries for it. It does CREATE2 through `Addresses.CREATE2_PROXY` for both hooks, which is
/// unrelated to library linking.
contract CreateCurrency is ScriptUtils {
    struct Deployment {
        bytes32 id;
        address rateSource;
        address ssammHook;
        address varqHook;
        uint256 chainId;
    }

    struct CurrencyRunContext {
        address keeper;
        address factory;
        address owner;
        address gate;
        string currencyToml;
        address oracleZk;
        uint256 ssammA;
        uint256 tau;
        uint256 salt;
        address core;
        address pm;
        uint256 varqSalt;
    }

    struct RegisteredCurrency {
        bytes32 id;
        IRateSource rateSource;
        ssAMMHook hook;
        VARQHook varqHook;
        ViFiFactory.CurrencyParams params;
    }

    /// @notice Register a currency through the bound keeper, with its required, pre-registered
    /// OracleGate.
    function run(address keeper, string memory currencyConfigPath, address gate)
        public
        returns (Deployment memory deployment)
    {
        CurrencyRunContext memory context;
        _requireCode(keeper, "keeper");
        context.keeper = keeper;
        // `VifiKeeper.factory` and `.metaVifi` are its own public immutables, so both are read off
        // the keeper rather than taken as separate arguments (D104, D112).
        context.factory = address(VifiKeeper(keeper).factory());
        context.core = address(VifiKeeper(keeper).metaVifi());
        context.gate = gate;
        context.owner = Deploy.resolveOwner(_config());
        context.currencyToml = _currencyConfig(currencyConfigPath);
        _requireCode(gate, "oracle gate");
        context.oracleZk = IOracleGate(gate).zk();

        // Read once for the echo and for `A^ss`, which the mine needs before either address
        // exists. The two zeros are discarded with this struct: the registration below uses a
        // second resolution carrying the real ones, so nothing can register a currency whose
        // rate source or hook silently stayed zero.
        ViFiFactory.CurrencyParams memory preview =
            Deploy.resolveCurrency(context.currencyToml, block.chainid, address(0), address(0), address(0));

        _requireSigner(context.owner, "owner");
        _requireCode(context.factory, "factory");
        // TOML addresses carry no compiler checksum. The rwaFiat leg is first touched
        // inside `createCurrency`.
        _requireCode(preview.rwaFiat, "rwa");
        _requireCode(context.oracleZk, "oracle zk");

        _logCurrency(preview, context.owner, context.factory, gate, context.oracleZk, currencyConfigPath);

        context.ssammA = preview.ssammA;
        context.tau = Deploy.resolveCommitmentLock(context.currencyToml);
        address minedHook;
        (minedHook, context.salt) = Deploy.minessAMMHook(Addresses.CREATE2_PROXY, context.ssammA, context.tau, 0);
        console.log("--- mined ssAMM hook ---");
        console.log("deployer (CREATE2): %s", Addresses.CREATE2_PROXY);
        console.log("tau (seconds):      %s", context.tau);
        console.log("salt:               %s", context.salt);
        console.log("address:            %s", minedHook);

        // The VARQ hook (D107) names the core and USDC in its constructor, so it is mined against
        // the keeper's own core.
        context.pm = address(MetaVifi(context.core).poolManager());
        address minedVARQ;
        (minedVARQ, context.varqSalt) = Deploy.mineVARQHook(
            Addresses.CREATE2_PROXY, context.pm, context.core, address(MetaVifi(context.core).usdc()), 0
        );
        console.log("--- mined VARQ hook ---");
        console.log("salt:               %s", context.varqSalt);
        console.log("address:            %s", minedVARQ);

        RegisteredCurrency memory registered = _register(context);

        console.log("Rate source:        %s", address(registered.rateSource));
        console.log("  O_R now (WAD):     %s", registered.rateSource.rate(registered.id));
        console.log("ssAMMHook:           %s", address(registered.hook));
        console.log("VARQHook:            %s", address(registered.varqHook));
        console.log("currency id:         %s", vm.toString(registered.id));
        console.log("  FT / RT: see broadcast/.../run-latest.json additionalContracts");

        _writeRunReport(
            registered.id,
            address(registered.rateSource),
            address(registered.hook),
            address(registered.varqHook),
            registered.params.rwaFiat,
            context.gate,
            context.oracleZk,
            registered.params.currencyName
        );

        deployment = Deployment({
            id: registered.id,
            rateSource: address(registered.rateSource),
            ssammHook: address(registered.hook),
            varqHook: address(registered.varqHook),
            chainId: block.chainid
        });
    }

    /// @dev One frame for the broadcast keeps coverage's optimizer-off build within stack depth.
    function _register(CurrencyRunContext memory context) private returns (RegisteredCurrency memory registered) {
        vm.startBroadcast(context.owner);
        registered.rateSource = Deploy.currencyRateSource(context.currencyToml, context.gate);
        registered.hook = Deploy.ssammHookViaProxy(context.ssammA, context.tau, bytes32(context.salt));
        registered.varqHook = Deploy.varqHookViaProxy(
            context.pm, context.core, address(MetaVifi(context.core).usdc()), bytes32(context.varqSalt)
        );
        registered.params = Deploy.resolveCurrency(
            context.currencyToml,
            block.chainid,
            address(registered.rateSource),
            address(registered.hook),
            address(registered.varqHook)
        );

        // The Issuer's genesis leg (D116): `keeper.createCurrency` pulls this rwaFiat amount from
        // `p.issuer` inside the lock that registers the currency, so the approval must already be
        // in place. `previewSeedRwaAmount` mirrors `ViFiFactory.seedAmounts`'s formula against the
        // gate's current rate for the currency, since the currency has no `id` yet for
        // `seedAmounts` itself to read. Checked here, by name, rather than left to fail deep inside
        // `SafeERC20` after both hooks have already been deployed.
        uint256 rwaAmount = Deploy.previewSeedRwaAmount(
            registered.params, registered.rateSource.rate(keccak256(bytes(registered.params.currencyName)))
        );
        console.log("genesis seed rwa:    %s", rwaAmount);
        require(
            IERC20(registered.params.rwaFiat).allowance(registered.params.issuer, context.keeper) >= rwaAmount,
            "issuer approval"
        );

        registered.id = VifiKeeper(context.keeper).createCurrency(registered.params);
        vm.stopBroadcast();
    }

    /// @dev Every value the registration will carry, printed before a transaction is sent.
    /// This is what makes `create-currency-simulate` a config validator: a mistyped key, a
    /// WAD that was not quoted, or a premium canon refuses all show up here.
    function _logCurrency(
        ViFiFactory.CurrencyParams memory p,
        address owner,
        address factory,
        address gate,
        address oracleZk,
        string memory currencyConfigPath
    ) internal view {
        console.log("chain:           %s", block.chainid);
        console.log("owner / sender:  %s", owner);
        console.log("factory:         %s", factory);
        console.log("--- resolved from %s ---", currencyConfigPath);
        console.log("currency name:   %s", p.currencyName);
        console.log("  FT (name/sym): FT-%s / %sV", p.currencyName, p.currencyName);
        console.log("  RT (name/sym): RT-%s / r%sV", p.currencyName, p.currencyName);
        console.log("issuer:          %s", p.issuer);
        console.log("rwa:             %s", p.rwaFiat);
        console.log("oracle gate:     %s", gate);
        console.log("OracleZk:        %s", oracleZk);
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
        address gate,
        address oracleZk,
        string memory currencyName
    ) internal {
        string memory path = _reportPath(currencyName);
        vm.serializeBytes32("report", "currency_id", id);
        vm.serializeAddress("report", "rate_source", rateSource);
        vm.serializeAddress("report", "rwa", rwa);
        vm.serializeAddress("report", "oracle_gate", gate);
        vm.serializeAddress("report", "oracle_zk", oracleZk);
        vm.serializeAddress("report", "ssamm_hook", ssammHook);
        vm.writeJson(vm.serializeAddress("report", "varq_hook", varqHook), path);
        console.log("report:           %s", path);
    }
}
