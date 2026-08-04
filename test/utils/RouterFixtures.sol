// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {Actions} from "src/libraries/Actions.sol";
import {LockHarness} from "test/utils/LockHarness.sol";
import {RouterHarness} from "test/utils/RouterHarness.sol";
import {DecodeRouterHarness} from "test/utils/DecodeRouterHarness.sol";
import {MockToken} from "test/utils/TokenMocks.sol";

/// @notice Shared fixture for the router suites: one LockHarness core, a USDC
/// mock, the three router variants, and plan-building helpers.
/// @dev vFiat legs run against LockHarness because registerCurrency is #36;
/// the router is typed against IViFiCore, so the harness satisfies it with no
/// production concession. Each suite picks the router variant matching what it
/// observes: `productionRouter` (shipped bytecode), `router` (primitive arms
/// completed with placeholder effects), `decoder` (records decoded tuples).
abstract contract RouterFixtures is Test {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Constant Variables                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    bytes32 internal constant CCY_A = keccak256("NGN.v1");
    bytes32 internal constant CCY_B = keccak256("KES.v1");
    address internal constant PROXY_A = address(0xA11CE);
    address internal constant PROXY_B = address(0xB0B);
    address internal constant USER = address(0xCA11);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      State variables                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    LockHarness internal core;
    MockToken internal usdc;
    ViFiRouter internal productionRouter;
    RouterHarness internal router;
    DecodeRouterHarness internal decoder;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Setup                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Deploys production, primitive-complete, and decode-recording router variants.
    function setUp() public virtual {
        usdc = new MockToken("USD Coin", "USDC", 6);
        core = new LockHarness(address(usdc));
        productionRouter = new ViFiRouter(IViFiCore(address(core)), address(usdc));
        router = new RouterHarness(core, address(usdc));
        decoder = new DecodeRouterHarness(IViFiCore(address(core)), address(usdc));

        core.seedCurrency(CCY_A, PROXY_A);
        core.seedCurrency(CCY_B, PROXY_B);
        vm.label(USER, "user");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Plan-building helpers                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _fundAndApproveUsdc(RouterHarness target, uint256 amount) internal {
        usdc.mint(USER, amount);
        vm.prank(USER);
        usdc.approve(address(target), amount);
    }

    /// @dev Wraps one action and its tuple in the router's outer plan encoding.
    function _executeOne(ViFiRouter target, uint256 action, bytes memory actionParams) internal {
        uint256[] memory actions = new uint256[](1);
        actions[0] = action;
        bytes[] memory params = new bytes[](1);
        params[0] = actionParams;
        target.execute(abi.encode(actions, params), block.timestamp);
    }

    function _executeExpansion(RouterHarness target, address token, uint256 amount, uint256 minOut) internal {
        uint256[] memory actions = _actions3(Actions.EXPAND, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(_key(token), amount);
        params[2] = abi.encode(CCY_A, USER, minOut);
        target.execute(abi.encode(actions, params), block.timestamp);
    }

    function _executeContraction(RouterHarness target, address token, uint256 amount) internal {
        uint256[] memory actions = _actions3(Actions.CONTRACT, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(CCY_A, amount);
        params[2] = abi.encode(_key(token), USER, amount);
        target.execute(abi.encode(actions, params), block.timestamp);
    }

    function _actions3(uint256 a, uint256 b, uint256 c) internal pure returns (uint256[] memory actions) {
        actions = new uint256[](3);
        actions[0] = a;
        actions[1] = b;
        actions[2] = c;
    }

    /// @dev Matches the router's left-padded external-token delta key.
    function _key(address token) internal pure returns (bytes32) {
        return bytes32(uint256(uint160(token)));
    }
}
