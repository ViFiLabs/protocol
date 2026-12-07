// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Deploys one currency's two hooks. The addresses can be used for several proposal runs.
contract DeployCurrencyHooks is ScriptUtils {
    /// @dev `ssammSaltRetry`/`varqSaltRetry` are 0 on a first attempt (mine fresh) or the salt
    /// this script printed on an earlier, front-run attempt: a fresh mine always
    /// skips an address that already has code, so it can never find the front-runner's address
    /// again and reuse it, only a genuinely new one. Passing the known salt back in skips the mine
    /// entirely and lets `ssammHookViaProxy`/`varqHookViaProxy` decide whether to reuse it.
    function run(address keeper, string memory currencyConfigPath, uint256 ssammSaltRetry, uint256 varqSaltRetry)
        external
        returns (address ssammHook, address varqHook, uint256 ssammSalt, uint256 varqSalt)
    {
        _requireCode(keeper, "keeper");
        MetaVifi core = VifiKeeper(keeper).metaVifi();
        _requireCode(address(core), "core");
        string memory toml = _currencyConfig(currencyConfigPath);
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveCurrency(toml, block.chainid, address(0), address(0), address(0));
        _requireCode(p.rwaFiat, "rwa");
        uint256 a = p.ssammA;
        uint256 tau = Deploy.resolveCommitmentLock(toml);

        vm.startBroadcast(msg.sender);
        ssammSalt = ssammSaltRetry;
        if (ssammSalt == 0) {
            (, ssammSalt) = Deploy.minessAMMHook(Addresses.CREATE2_PROXY, a, tau, 0);
        }
        ssammHook = address(Deploy.ssammHookViaProxy(a, tau, bytes32(ssammSalt)));

        varqSalt = varqSaltRetry;
        if (varqSalt == 0) {
            (, varqSalt) = Deploy.mineVARQHook(
                Addresses.CREATE2_PROXY, address(core.poolManager()), address(core), address(core.usdc()), 0
            );
        }
        varqHook = address(
            Deploy.varqHookViaProxy(address(core.poolManager()), address(core), address(core.usdc()), bytes32(varqSalt))
        );
        Deploy.attestHooks(VifiKeeper(keeper).factory(), ssammHook, ssammSalt, varqHook, varqSalt);
        vm.stopBroadcast();

        console.log("ssAMMHook:      %s", ssammHook);
        console.log("  salt:         %s", ssammSalt);
        console.log("VARQHook:       %s", varqHook);
        console.log("  salt:         %s", varqSalt);
        console.log("tau:            %s", tau);
        console.log("both hooks are recorded with the factory, which admits no other hook.");
        console.log("pass both salts to sign-issuer-permit and propose-currency-admission (SSAMM_SALT=, VARQ_SALT=):");
        console.log("  each recomputes the CREATE2 address from them and refuses a mismatch.");
        console.log("if a front-run reverted this call, rerun with the SAME salts to reuse it.");
    }
}
