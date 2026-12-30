// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {HookBeacon} from "src/hooks/HookBeacon.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Deploys one currency's two hooks. The addresses can be used for several proposal runs.
/// @dev Each hook is a proxy of the beacon the core's factory admits for its kind.
contract DeployCurrencyHooks is ScriptUtils {
    /// @dev `hookStartSalt` is where both proxies' mines start, 0 for the currency's own start. A mine takes the
    /// first salt whose proxy is new or still unbound, so a rerun finds an unbound proxy again, and the salt an
    /// earlier run printed reproduces its proxy.
    function run(address keeper, string memory currencyConfigPath, uint256 hookStartSalt)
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
        HookBeacon varqBeacon = Deploy.varqBeaconOf(metaVifi);
        uint256 start = hookStartSalt == 0 ? Deploy.hookStartSalt(p.currencyName) : hookStartSalt;

        vm.startBroadcast(msg.sender);
        (, ssammSalt) = Deploy.minessAMMHook(beacon, a, tau, start);
        ssammHook = address(Deploy.ssammHook(beacon, a, tau, bytes32(ssammSalt)));
        (, varqSalt) = Deploy.mineVARQHook(varqBeacon, start);
        varqHook = address(Deploy.varqHook(varqBeacon, bytes32(varqSalt)));
        vm.stopBroadcast();

        console.log("ssAMMHook:      %s", ssammHook);
        console.log("  salt:         %s", ssammSalt);
        console.log("VARQHook:       %s", varqHook);
        console.log("  salt:         %s", varqSalt);
        console.log("tau:            %s", tau);
        console.log("pass both salts to propose-currency-admission (SSAMM_SALT=, VARQ_SALT=):");
        console.log("  it recomputes the CREATE2 address from them and refuses a mismatch.");
    }
}
