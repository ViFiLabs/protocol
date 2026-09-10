// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {console} from "@forge-std/console.sol";
import {Addresses} from "src/Addresses.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice **SKELETON — resolves and prints the currency config, then reverts
/// `NotImplemented`.** Constructs one VFE (NGN) through the bound `ViFiFactory`, step 3 of 3
/// after `DeployVifi`.
///
/// The config half IS written, and is the whole point of running this today: it reads
/// `config/ngn.config.toml`, maps it onto `ViFiFactory.CurrencyParams`, echoes every
/// resolved value, and only then refuses to deploy. So an operator can validate a
/// hand-edited currency file — key names, quoting, feasibility of the numbers — before any
/// of the construction below exists.
///
/// # What this will do, in order
///
/// 1. Resolve `config/ngn.config.toml` via `Deploy.resolveNgnCurrency`. **Written.**
/// 2. Guard the operator-supplied `factory`: `require(factory.code.length > 0, "factory")`,
///    and `require(msg.sender == owner, "sender")` — `createCurrency` is `NotDeployer`-gated
///    on whichever key signed `new ViFiFactory` in `DeployVifi`.
/// 3. Guard the rented per-currency dependencies, both free inputs by chain:
///    `require(Addresses.CNGN.code.length > 0, "rwa_fiat")` and
///    `require(Addresses.NGN_USD_FEED.code.length > 0, "feed")`. The feed is the sharp one —
///    Chainlink runs no NGN/USD pair outside Base mainnet, and a constant copied to another
///    chain "would compile, deploy, and then revert on first read"
///    (`docs/sepolia-recon.md` §1).
/// 4. `new ChainlinkRateSource(Addresses.NGN_USD_FEED)` — this is where `p.rateSource` comes
///    from, which is why it is an argument to the resolver and not a TOML key.
/// 5. **Mine and deploy the `SSAMMHook`.** A v4 hook's permissions ARE the bottom 14 bits of
///    its address (D28), so the hook only exists at a CREATE2 salt found by search, and
///    `BaseCustomAccounting` binds ONE `PoolKey` one-shot — so every currency needs its own
///    mined hook. The search must hash the exact constructor arguments it deploys with
///    (`Addresses.POOL_MANAGER`, `ssammA`) or the mined address will not match. Note the
///    deployer identity trap: inside a broadcast, `new X{salt: ...}` goes through
///    `Addresses.CREATE2_PROXY`, so the address to mine against is the PROXY, not the
///    sender — unlike `test/ForkFixture.sol:_deployHookFor`, which mines against the test
///    contract. Getting that wrong produces a hook at an address whose bits do not encode
///    its permissions, and v4 refuses the pool.
/// 6. Fund the float. `MetaVifi.registerCurrency` draws the WHOLE `provision` (plus the
///    `zeta` buffer) out of `A_U`, and the only way dollars enter `A_U` is `putFloat`, which
///    is `onlyFloatStrategy`. **This is the step that is blocked, not merely unwritten** —
///    `setFloatStrategy` is unbound because the vault layer does not exist (see
///    `DeployVifi._reportVifiUsdc`). Until it does, `03` cannot produce a funded genesis on
///    a real chain whatever this script says.
/// 7. `factory.createCurrency(p)`, inside the broadcast, and print the returned
///    `id = keccak256(symbol)` alongside the FT/RT/pool addresses.
/// 8. `output/` run report.
///
/// # What this script deliberately does NOT do
///
/// `ViFiFactory.seedCurrency` — the Issuer's genesis Guarantor leg. It is `onlyIssuer`, it
/// pulls the Issuer's own `W_F` and an equal amount of rwaFiat, and the Issuer is not the
/// deployer. It is the Issuer's transaction and belongs in `script/interactions/`, not in a
/// deploy script that would have to hold their tokens.
///
/// # Why the currency scripts are NUMBERED rather than parameterized by path
///
/// Two of `CurrencyParams`' fields are third-party addresses — the fiat leg (`Addresses.CNGN`)
/// and the oracle behind the rate source (`Addresses.NGN_USD_FEED`). Section 8 requires those
/// to be Solidity constants so solc checksums them and a typo is a build error; a
/// `rwa_fiat = "0x..."` key in the TOML, or a `symbol -> address` lookup table, is exactly
/// the silent-miss shape it rules out. So the per-currency file carries only what ViFi tunes,
/// and the two constants live in the script. A second currency is a sibling
/// `04_CreateXxx.s.sol` whose three lines differ — the config path and the two constants —
/// not a flag on this one.
///
/// # Libraries
///
/// This script embeds no `MetaVifi` creation code, and `ViFiFactory`, `FT`, `RT`,
/// `SSAMMHook` and `ChainlinkRateSource` all link against nothing. Forge deploys no
/// libraries for it. It does CREATE2 through `Addresses.CREATE2_PROXY` for the hook, which is
/// unrelated to library linking.
contract CreateCurrency is Script {
    /// @dev Thrown where the construction would begin. Not in `src/utils/Errors.sol`:
    /// scripts are not protocol surface, and this error exists only until the body is
    /// written.
    error NotImplemented();

    struct Deployment {
        bytes32 id;
        address rateSource;
        address ssammHook;
        uint256 chainId;
    }

    string internal constant CONFIG_PATH = "config.toml";
    string internal constant CURRENCY_CONFIG_PATH = "config/ngn.config.toml";

    function run(address factory) public view returns (Deployment memory) {
        address owner = Deploy.resolveOwner(vm.readFile(CONFIG_PATH));

        // The two deploy-produced addresses are zero here BECAUSE the steps that produce
        // them are step 4 and step 5, which are not written. Passing zeros keeps the
        // resolver's signature honest about what it does and does not read from the file.
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveNgnCurrency(vm.readFile(CURRENCY_CONFIG_PATH), address(0), address(0));

        console.log("--- resolved from %s ---", CURRENCY_CONFIG_PATH);
        console.log("name:            %s", p.name);
        console.log("symbol:          %s", p.symbol);
        console.log("issuer:          %s", p.issuer);
        console.log("rwaFiat (const): %s", p.rwaFiat);
        console.log("feed (const):    %s", Addresses.NGN_USD_FEED);
        console.log("provision (6dp): %s", p.provision);
        console.log("premium I_R:     %s", p.premium);
        console.log("buffer zeta:     %s", p.buffer);
        console.log("gamma:           %s", p.gamma);
        console.log("alpha (bps):     %s", p.alphaBps);
        console.log("A^ss:            %s", p.ssammA);
        console.log("f^ss:            %s", p.ssammFee);
        console.log("vpAMM fee:       %s", p.vpammFee);
        console.log("vpAMM spacing:   %s", vm.toString(int256(p.vpammTickSpacing)));
        console.log("--- pending inputs ---");
        console.log("owner / sender:  %s", owner);
        console.log("factory:         %s", factory);
        console.log("rateSource:      to be deployed (step 4)");
        console.log("ssammHook:       to be mined (step 5)");

        revert NotImplemented();
    }
}
