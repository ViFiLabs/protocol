// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {HookBeacon} from "src/hooks/HookBeacon.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Deploys one currency's two hooks. The addresses can be used for several proposal runs.
/// @dev The ssAMM hook is a proxy of the beacon the core's factory admits, and the VARQ hook a contract of its
/// own.
contract DeployCurrencyHooks is ScriptUtils {
    /// @dev `ssammStartSalt` is where the ssAMM proxy's mine starts, 0 for the currency's own start. The mine
    /// takes the first salt whose proxy is new or still unbound, so a rerun finds an unbound proxy again, and
    /// the salt an earlier run printed reproduces its proxy. `varqSaltRetry` is 0 on a first attempt (mine
    /// fresh) or the salt printed on an earlier, front-run attempt: a fresh mine skips an address that already
    /// has code, so passing the known salt back in skips the mine and lets `varqHookViaProxy` reuse it.
    function run(address keeper, string memory currencyConfigPath, uint256 ssammStartSalt, uint256 varqSaltRetry)
        external
        returns (address ssammHook, address varqHook, uint256 ssammSalt, uint256 varqSalt)
    {
        _requireCode(keeper, "keeper");
        MetaVifi metaVifi = VifiKeeper(keeper).metaVifi();
        _requireCode(address(metaVifi), "core");
        string memory toml = _currencyConfig(currencyConfigPath);
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveCurrency(toml, block.chainid, address(0), address(0), address(0));
        _requireCode(p.rwaFiat, "rwa");
        uint256 a = p.ssammA;
        uint256 tau = Deploy.resolveCommitmentLock(toml);
        HookBeacon beacon = Deploy.ssammBeaconOf(metaVifi);
        uint256 start = ssammStartSalt == 0 ? Deploy.ssammStartSalt(p.currencyName) : ssammStartSalt;

        vm.startBroadcast(msg.sender);
        (, ssammSalt) = Deploy.minessAMMHook(beacon, a, tau, start);
        ssammHook = address(Deploy.ssammHook(beacon, a, tau, bytes32(ssammSalt)));

        varqSalt = varqSaltRetry;
        if (varqSalt == 0) {
            (, varqSalt) = Deploy.mineVARQHook(
                Addresses.CREATE2_PROXY, address(metaVifi.poolManager()), address(metaVifi), address(metaVifi.usdc()), 0
            );
        }
        varqHook = address(
            Deploy.varqHookViaProxy(
                address(metaVifi.poolManager()), address(metaVifi), address(metaVifi.usdc()), bytes32(varqSalt)
            )
        );
        vm.stopBroadcast();

        console.log("ssAMMHook:      %s", ssammHook);
        console.log("  salt:         %s", ssammSalt);
        console.log("VARQHook:       %s", varqHook);
        console.log("  salt:         %s", varqSalt);
        console.log("tau:            %s", tau);
        console.log("pass both salts to propose-currency-admission (SSAMM_SALT=, VARQ_SALT=):");
        console.log("  it recomputes the CREATE2 address from them and refuses a mismatch.");
        console.log("if a front-run reverted the VARQ deploy, rerun with the SAME VARQ_SALT to reuse it.");
    }
}
