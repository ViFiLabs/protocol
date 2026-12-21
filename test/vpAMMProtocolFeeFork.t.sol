// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IV4FeeController, IV4FeePolicy} from "test/utils/IV4FeeController.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";

/// @notice What Base's protocol fee controller says about a vpAMM-shaped key at a pinned block: the
/// controller is still the one the PoolManager names, it prices a hooked, zero-LP-fee key with a made-up hook
/// address at zero, and its policy has no ruleset for that hook and a default fee of zero. A protocol fee on a vpAMM
/// changes nothing the core does, because the hook consumes the whole specified amount of every swap
/// (`vpAMMProtocolFee.t.sol`), so these reads are a monitor of the world, not a gate
/// @dev This pin does NOT see a fee set for the real vpAMM hook or a real vpAMM key. The policy can also price a
/// hook through a ruleset set for that hook (`setProtocolFeeRuleset`), and the controller by pool override
/// (`setPoolOverride`); the key here carries an address no one has classified, so a fee set through those levers
/// leaves it green. The real hook's ruleset and `getFee` for each live vpAMM key are a monitoring target
/// (AUDIT_READINESS sections 10 and 14)
/// @dev Forks `PINNED_BLOCK` by default, so a run is reproducible and needs `RPC_BASE`. Set `VIFI_FORK_LATEST` to
/// fork the latest block instead: it then reads live state, and a failure is a change in the world, not in this
/// repository
contract vpAMMProtocolFeeForkTest is Test {
    /// @dev The Base block the default run forks. The shared fork block is not used: the fee controller's policy
    /// contract was replaced after it, and the policy reads below are written against the current one
    uint256 internal constant PINNED_BLOCK = 73_121_501;

    /// @dev The fee controller the Base PoolManager names, as the issue recorded it
    address internal constant BASE_FEE_CONTROLLER = 0xc53DD825dedBE7814562528A1A30e8e5BCbB4b55;

    /// @dev The five permission bits the vpAMM hook's address carries
    uint160 internal constant VPAMM_HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_DONATE_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    /// @dev The tick spacings a currency's vpAMM may be opened at that the suites use, and the factory default
    int24[4] internal spacings = [int24(1), 10, 60, 200];

    IPoolManager internal pm = IPoolManager(Addresses.POOL_MANAGER);
    IV4FeeController internal controller = IV4FeeController(BASE_FEE_CONTROLLER);

    function setUp() public {
        if (vm.envOr("VIFI_FORK_LATEST", false)) vm.createSelectFork(vm.envString("RPC_BASE"));
        else vm.createSelectFork(vm.envString("RPC_BASE"), PINNED_BLOCK);
    }

    /// @dev A vpAMM-shaped key: two ascending tokens, a zero LP fee, a tick spacing, and a hook whose address
    /// carries the vpAMM hook's five permission bits
    function _vpammShapedKey(int24 tickSpacing) internal pure returns (PoolKey memory) {
        // A made-up hook address: the high bits only make it distinct, and the low 14 bits are the vpAMM hook's
        // permissions. No one has classified this address in the policy, so only the shape-based answer is read.
        address hook = address((uint160(0xC0FFEE) << 20) | VPAMM_HOOK_FLAGS);
        return PoolKey({
            currency0: V4Currency.wrap(Addresses.CNGN < Addresses.USDC ? Addresses.CNGN : Addresses.USDC),
            currency1: V4Currency.wrap(Addresses.CNGN < Addresses.USDC ? Addresses.USDC : Addresses.CNGN),
            fee: 0,
            tickSpacing: tickSpacing,
            hooks: IHooks(hook)
        });
    }

    /// @dev The PoolManager still names this controller, and the controller still serves the PoolManager
    function test_theBasePoolManagerStillNamesTheFeeController() public view {
        assertEq(pm.protocolFeeController(), BASE_FEE_CONTROLLER, "the PoolManager's fee controller");
        assertEq(controller.POOL_MANAGER(), Addresses.POOL_MANAGER, "which serves this PoolManager");
    }

    /// @dev The controller prices a hooked, zero-LP-fee key with an unclassified hook address at zero, whatever the
    /// tick spacing. A nonzero answer here means the policy's default fee is now above zero, and `triggerFeeUpdate`
    /// would write a fee into every vpAMM whose hook has no ruleset, which the core serves anyway
    function test_theControllerPricesTheVpammKeyShapeAtZero() public view {
        for (uint256 i = 0; i < spacings.length; i++) {
            assertEq(controller.getFee(_vpammShapedKey(spacings[i])), 0, "the vpAMM key shape carries no protocol fee");
        }
    }

    /// @dev The policy has no ruleset for the key's hook and its default fee is zero, which is why the answer above
    /// is zero today. The policy's native-math ruleset never prices a vpAMM: the vpAMM hook returns a swap delta
    function test_thePolicyPricesAnUnclassifiedHookAtADefaultFeeOfZero() public view {
        IV4FeePolicy policy = IV4FeePolicy(controller.policy());
        assertEq(policy.rulesets(address(_vpammShapedKey(spacings[0]).hooks)), address(0), "no ruleset for the hook");
        assertEq(policy.defaultFee(), 0, "the policy's default fee");
    }
}
