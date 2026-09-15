// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {Addresses} from "src/Addresses.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Constructs one VFE (NGN) through the bound `ViFiFactory`, step 3 of 3 after
/// `DeployVifi`: the rate source, the CREATE2-mined ssAMM hook, and the registration that
/// draws the genesis provision out of the float.
/// @dev Thin, untested shell: the config resolution, the hook mine and every construction
/// live in `script/helpers/Deploy.sol`. This contract adds broadcast, logging and the run
/// report.
///
/// # What this does, in order
///
/// 1. Resolves the per-chain currency file — `config/ngn.config.toml` on 8453,
///    `config/ngn.sepolia.config.toml` on 84532, chosen by `_currencyConfigPath` — via
///    `Deploy.resolveNgnCurrency` and echoes every
///    value, so a hand-edited currency file is validated — key names, quoting, feasibility of
///    the numbers — before anything is deployed. `create-currency-simulate` is that check.
/// 2. Guards the free inputs before the broadcast: `msg.sender` against `[owner].address`
///    (`createCurrency` is `NotDeployer`-gated on whichever key signed `new ViFiFactory`),
///    the operator-supplied `factory`, and the two per-currency addresses. Those two are
///    resolved by `_resolvePerCurrency`: Base mainnet uses `Addresses.CNGN` and
///    `Addresses.NGN_USD_FEED` and refuses supplied addresses, while Base Sepolia requires the
///    `MockFiat` and `MockAggregator` that `00_SepoliaMocks` deployed, because the real token
///    cannot be minted there and Chainlink publishes no NGN pair (`docs/sepolia-recon.md`
///    §1-2). The feed is the sharp one: a constant copied across chains "would compile,
///    deploy, and then revert on first read", so an address with no code is refused here
///    rather than inside `createCurrency`, one frame from the money.
/// 3. Mines the ssAMM hook's CREATE2 salt (below), before the broadcast because the search is
///    a `view` loop and nothing about it needs to be a transaction.
/// 4. `new ChainlinkRateSource(feed)` — this is where `p.rateSource` comes from, and why it
///    is an argument to the resolver rather than a TOML key.
/// 5. `new SSAMMHook{salt: ...}(POOL_MANAGER, A^ss)` at the mined salt.
/// 6. `factory.createCurrency(p)`, and prints the returned `id = keccak256(symbol)`.
///
/// # THE HOOK: WHY IT IS MINED, AND THE DEPLOYER-IDENTITY TRAP
///
/// A v4 hook's permissions ARE the bottom 14 bits of its address, so `SSAMMHook` only
/// exists at a CREATE2 salt found by search — and since `BaseCustomAccounting` binds ONE
/// `PoolKey` one-shot, every currency needs its own. The search must hash the exact
/// constructor arguments it deploys with, which is why both halves live in `Deploy`
/// (`mineSsammHook` / `ssammHook`) rather than being spelled out here and in the fixture
/// separately: `A^ss` is part of the initcode, so a salt found for one amplification is
/// worthless for another.
///
/// **`Deploy.mineSsammHook` is handed `Addresses.CREATE2_PROXY`, not `msg.sender` and not
/// this script.** CREATE2 hashes the deployer's address, and inside a broadcast forge routes
/// `new X{salt: ...}` through the canonical deterministic-deployment proxy — unlike
/// `test/ForkFixture._deployHookFor`, which mines against the test contract because under
/// `forge test` the create really is sent by it. The proxy path is driven against the real
/// proxy on a fork in `test/SsammHook.t.sol`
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
/// `ViFiFactory.seedCurrencyStableLeg` — the Issuer's genesis Guarantor leg. It is `onlyIssuer`, it
/// pulls the Issuer's own `W_F` and an equal amount of rwaFiat, and the Issuer is not the
/// deployer. It is the Issuer's transaction and belongs in `script/interactions/`, not in a
/// deploy script that would have to hold their tokens.
///
/// # Where the addresses this does not print end up
///
/// `createCurrency` deploys the FT and the RT and opens both pools inside the one call, so
/// this script never holds their addresses: `MetaVifi.currencies` is `internal`, the factory
/// returns only the id, and neither emits. They are recorded, with the position's `tokenId`,
/// in `broadcast/03_CreateCurrency.s.sol/<chainId>/run-latest.json` under the registration
/// transaction's `additionalContracts` — which is the committed audit record anyway, and the
/// place AGENTS section 7 says to read a deployed address from. `MetaVifi.currency(id)`
/// answers the same question on-chain.
///
/// # Why the currency scripts are NUMBERED rather than parameterized by path
///
/// Two of `CurrencyParams`' fields are third-party addresses — the fiat leg and the oracle
/// behind the rate source. Section 8 requires those to resolve in Solidity, where solc
/// checksums them and a typo is a build error; a `rwa_fiat = "0x..."` key in the TOML, or a
/// `symbol -> address` lookup table, is exactly the silent-miss shape it rules out. So the
/// per-currency file carries only what ViFi tunes, and the two addresses are resolved per
/// chain by `_resolvePerCurrency` — the mainnet constants, or the testnet mocks. A second
/// currency is a sibling `04_CreateXxx.s.sol` whose config path and resolution differ, not a
/// flag on this one.
///
/// # What an operator types
///
///   make create-currency-simulate FACTORY=0x... CHAIN_ID=8453
///   make create-currency          FACTORY=0x... CHAIN_ID=8453
///
/// On Base Sepolia the two mocks are passed (the mainnet run refuses them instead of ignoring):
///
///   make create-currency FACTORY=0x... CHAIN_ID=84532 FIAT=0x... FEED=0x...
///
/// # Libraries
///
/// This script embeds no `MetaVifi` creation code, and `ViFiFactory`, `FT`, `RT`,
/// `SSAMMHook` and `ChainlinkRateSource` all link against nothing. Forge deploys no
/// libraries for it. It does CREATE2 through `Addresses.CREATE2_PROXY` for the hook, which is
/// unrelated to library linking.
contract CreateCurrency is Script {
    struct Deployment {
        bytes32 id;
        address rateSource;
        address ssammHook;
        uint256 chainId;
    }

    string internal constant CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";

    function run(address factory, address rwaFiat_, address feed_) public returns (Deployment memory deployment) {
        address owner = Deploy.resolveOwner(vm.readFile(CONFIG_PATH));
        string memory currencyToml = vm.readFile(_currencyConfigPath());
        (address rwaFiat, address feed) = _resolvePerCurrency(rwaFiat_, feed_);

        require(msg.sender == owner, "sender");
        require(factory.code.length > 0, "factory");
        require(rwaFiat.code.length > 0, "rwa_fiat");
        require(feed.code.length > 0, "feed");

        // Read once for the echo and for `A^ss`, which the mine needs before either address
        // exists. The two zeros are discarded with this struct: the registration below uses a
        // second resolution carrying the real ones, so nothing can register a currency whose
        // rate source or hook silently stayed zero.
        ViFiFactory.CurrencyParams memory preview =
            Deploy.resolveNgnCurrency(currencyToml, rwaFiat, address(0), address(0));
        _logCurrency(preview, owner, factory, feed);

        (address minedHook, uint256 salt) = Deploy.mineSsammHook(Addresses.CREATE2_PROXY, preview.ssammA, 0);
        console.log("--- mined ssAMM hook ---");
        console.log("deployer (CREATE2): %s", Addresses.CREATE2_PROXY);
        console.log("salt:               %s", salt);
        console.log("address:            %s", minedHook);

        vm.startBroadcast(owner);
        ChainlinkRateSource rateSource = Deploy.rateSource(feed);
        SSAMMHook hook = Deploy.ssammHook(preview.ssammA, bytes32(salt));
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveNgnCurrency(currencyToml, rwaFiat, address(rateSource), address(hook));
        bytes32 id = ViFiFactory(factory).createCurrency(p);
        vm.stopBroadcast();

        console.log("ChainlinkRateSource: %s", address(rateSource));
        console.log("  O_R now (WAD):     %s", rateSource.rate());
        console.log("SSAMMHook:           %s", address(hook));
        console.log("currency id:         %s", vm.toString(id));
        console.log("  FT / RT / tokenId: see broadcast/.../run-latest.json additionalContracts");

        _writeRunReport(id, address(rateSource), address(hook), rwaFiat, feed);

        deployment =
            Deployment({id: id, rateSource: address(rateSource), ssammHook: address(hook), chainId: block.chainid});
    }

    /// @dev THE TWO PER-CURRENCY ADDRESSES ARE RESOLVED PER CHAIN. Both are third parties'
    /// facts on Base mainnet — the real cNGN and the Chainlink NGN/USD feed — and neither is
    /// usable on Base Sepolia, where the token exists but cannot be minted and Chainlink
    /// publishes no NGN pair (`docs/sepolia-recon.md` §1-2). There the caller passes the
    /// `MockFiat` and `MockAggregator` that `00_SepoliaMocks` deployed. A MAINNET RUN REFUSES
    /// SUPPLIED ADDRESSES rather than ignoring them, so an argument can never be silently wrong
    /// about which chain it belongs to.
    /// @dev AN UNCOVERED CHAIN IS REFUSED BY NAME, not folded into the testnet arm: otherwise
    /// any chain at all could register a currency against operator-supplied tokens, which is
    /// the same refusal `Addresses`' views make and the reason this is not an `else`.
    function _resolvePerCurrency(address rwaFiat_, address feed_) internal view returns (address, address) {
        if (block.chainid == Addresses.BASE) {
            require(rwaFiat_ == address(0) && feed_ == address(0), "mock args are testnet-only");
            return (Addresses.CNGN, Addresses.NGN_USD_FEED);
        }
        if (block.chainid == Addresses.BASE_SEPOLIA) {
            require(rwaFiat_ != address(0), "rwa_fiat");
            require(feed_ != address(0), "feed");
            return (rwaFiat_, feed_);
        }
        revert Addresses.UnsupportedChain(block.chainid);
    }

    /// @dev The per-currency file is resolved per chain, like the addresses are. The mainnet
    /// file provisions at 100,000 USDC — the figure the fork fixtures register at — while the
    /// testnet runs a faucet-sized one, because the float must hold the provision and Sepolia
    /// USDC comes from Circle. Everything else in the two files is the same statement of the
    /// currency, and both are hand-edited and read-only to scripts.
    function _currencyConfigPath() internal view returns (string memory) {
        if (block.chainid == Addresses.BASE_SEPOLIA) return "config/ngn.sepolia.config.toml";
        return "config/ngn.config.toml";
    }

    /// @dev Every value the registration will carry, printed before a transaction is sent.
    /// This is what makes `create-currency-simulate` a config validator: a mistyped key, a
    /// WAD that was not quoted, or a premium canon refuses all show up here.
    function _logCurrency(ViFiFactory.CurrencyParams memory p, address owner, address factory, address feed)
        internal
        view
    {
        console.log("chain:           %s", block.chainid);
        console.log("owner / sender:  %s", owner);
        console.log("factory:         %s", factory);
        console.log("--- resolved from %s ---", _currencyConfigPath());
        console.log("name:            %s", p.name);
        console.log("symbol:          %s", p.symbol);
        console.log("issuer:          %s", p.issuer);
        console.log("rwaFiat:         %s", p.rwaFiat);
        console.log("feed:            %s", feed);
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
    function _writeRunReport(bytes32 id, address rateSource, address ssammHook, address rwaFiat, address feed)
        internal
    {
        vm.createDir(OUTPUT_DIR, true);
        string memory path = string.concat(OUTPUT_DIR, "ngn.chain_", vm.toString(block.chainid), ".json");
        vm.serializeBytes32("report", "currency_id", id);
        vm.serializeAddress("report", "rate_source", rateSource);
        vm.serializeAddress("report", "rwa_fiat", rwaFiat);
        vm.writeJson(vm.serializeAddress("report", "ssamm_hook", ssammHook), path);
        console.log("report:           %s", path);
        console.log("feed:             %s", feed);
    }
}
