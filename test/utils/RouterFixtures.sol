// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {Actions} from "src/libraries/Actions.sol";
import {Deployers} from "test/utils/Deployers.sol";
import {LockHarness} from "test/utils/LockHarness.sol";
import {RouterHarness} from "test/utils/RouterHarness.sol";
import {DecodeRouterHarness} from "test/utils/DecodeRouterHarness.sol";
import {MockToken} from "test/utils/TokenMocks.sol";

/// @notice Shared fixture for the router suites: one LockHarness core, a USDC
/// mock, the three router variants, and plan-building helpers.
/// @dev vFiat legs register through the production genesis door on LockHarness,
/// then tests that need a specific mid-life row adjust it through narrow seeders.
/// The router is typed against IViFiCore, so the harness satisfies it with no
/// production concession. Each suite picks the router variant matching what it
/// observes: `productionRouter` (shipped bytecode), `router` (primitive arms
/// completed with placeholder effects), `decoder` (records decoded tuples).
abstract contract RouterFixtures is Deployers {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Constant Variables                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    bytes32 internal constant CCY_A = keccak256("NGN.v1");
    bytes32 internal constant CCY_B = keccak256("KES.v1");
    address internal constant USER = address(0xCA11);

    /// @dev Both currencies open at equilibrium (P_R = S_F/S_R = O_R = 18, pool
    /// at the same rate) with no fee, so entry runs at lambda = 1, the exit row
    /// stays legible, and the pool is the only thing that moves either output
    /// off par. All fiat starts in the pool; a suite needing circulating fiat
    /// seeds a holder, which adds to `sF` on top.
    uint256 internal constant SEED_SR = 100e18;
    uint256 internal constant SEED_YF = 1800e18;
    uint256 internal constant SEED_OR = 18e18;
    uint256 internal constant SEED_CU = 5e18;

    /// @dev A balanced wrapper book at Curve's default amplification, deep
    /// enough that a test-sized trade prices within a hair of par.
    uint256 internal constant SEED_BOOK_LEG = 1_000_000e18;
    uint256 internal constant SEED_A_SS = 1000;

    /// @dev Tokenized fiat seeded before any book takes its share.
    uint256 internal constant SEED_HOLDINGS = 2_000_000e18;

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
        core = deployLockHarness(address(usdc));
        productionRouter = new ViFiRouter(IViFiCore(address(core)), address(usdc));
        router = new RouterHarness(core, address(usdc));
        decoder = new DecodeRouterHarness(IViFiCore(address(core)), address(usdc));

        registerTestCurrency(core, CCY_A, address(usdc), SEED_OR, SEED_SR);
        registerTestCurrency(core, CCY_B, address(usdc), SEED_OR, SEED_SR);
        core.seedVfe(CCY_A, SEED_SR, SEED_YF, SEED_YF, SEED_OR, SEED_CU, 0, 0);
        core.seedVfe(CCY_B, SEED_SR, SEED_YF, SEED_YF, SEED_OR, SEED_CU, 0, 0);
        vm.label(USER, "user");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Plan-building helpers                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A core and router bound to the same boundary token. The core books
    /// either primitive's external leg against its own immutable, so a router
    /// settling a different token would leave that leg open at the close - the
    /// binding agreement the deploy path is required to verify.
    function _deployPairFor(address token) internal returns (LockHarness pairCore, RouterHarness pairRouter) {
        pairCore = deployLockHarness(token);
        pairRouter = new RouterHarness(pairCore, token);
        registerTestCurrency(pairCore, CCY_A, token, SEED_OR, SEED_SR);
        pairCore.seedVfe(CCY_A, SEED_SR, SEED_YF, SEED_YF, SEED_OR, SEED_CU, 0, 0);
    }

    /// @dev The rung a swap needs: a backed VFE, tokenized fiat in the user's
    /// hands, and a listed book that took its synthetic leg out of that fiat.
    /// Kept off the shared `setUp` because the exit arm is still a placeholder
    /// that rewrites supplies wholesale, and would trample it.
    function _seedSwapBook(bytes32 wrapper) internal {
        core.seedHolder(CCY_A, USER, SEED_HOLDINGS);
        core.seedBook(CCY_A, wrapper, SEED_BOOK_LEG, SEED_BOOK_LEG, SEED_A_SS, 0);
    }

    /// @dev A book opened the way genesis opens one, so a join has a price to
    /// take. Separate from `_seedSwapBook` because that one writes reserves
    /// directly and leaves the book with no standing commitment.
    function _seedJoinBook(bytes32 wrapper, address issuer) internal {
        core.seedHolder(CCY_A, USER, SEED_HOLDINGS);
        core.seedBookConfig(CCY_A, wrapper, SEED_A_SS, 0);
        core.seedGenesis(CCY_A, wrapper, SEED_BOOK_LEG, SEED_BOOK_LEG, issuer);
    }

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

    /// @dev The vFiat legs are 18d and the external take is native, matching
    /// what the primitives book on each side of the boundary.
    function _executeContraction(RouterHarness target, address token, uint256 amount, uint256 minOut) internal {
        uint256[] memory actions = _actions3(Actions.CONTRACT, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(CCY_A, amount);
        params[2] = abi.encode(_key(token), USER, minOut);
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
