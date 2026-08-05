// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiRouter} from "src/interfaces/IViFiRouter.sol";
import {Actions} from "src/libraries/Actions.sol";
import {RouterFixtures} from "test/utils/RouterFixtures.sol";
import {MockToken} from "test/utils/TokenMocks.sol";

/// @notice Gas and bytecode-size gates for the router's entrypoints.
/// @dev Gas-only twin of `ViFiRouter.t.sol`, upstream `V4Router.gas.t.sol`
/// style: no correctness assertions beyond the deployability bound.
contract ViFiRouterGasTest is RouterFixtures {
    function test_execute_gas() public {
        uint256 amount = 1_000_000;
        _fundAndApproveUsdc(router, amount);
        uint256[] memory actions = _actions3(Actions.EXPAND, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(_key(address(usdc)), amount);
        params[2] = abi.encode(CCY_A, USER, uint256(0));
        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);
        vm.snapshotGasLastCall("ViFiRouter.execute expansion");
    }

    function test_execute_contraction_gas() public {
        uint256 amount = 2e18;
        core.seedHolder(CCY_A, USER, amount);
        usdc.mint(address(core), 1_000e6);
        vm.prank(USER);
        core.approve(address(router), uint256(CCY_A), amount);

        uint256[] memory actions = _actions3(Actions.CONTRACT, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, amount);
        params[1] = abi.encode(CCY_A, amount);
        params[2] = abi.encode(_key(address(usdc)), USER, uint256(0));
        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);
        vm.snapshotGasLastCall("ViFiRouter.execute contraction");
    }

    function test_quoteExactInputSingle_gas() public {
        IViFiRouter.QuoteExactSingleParams memory quoteParams = IViFiRouter.QuoteExactSingleParams({
            ccy: CCY_A, wrapper: bytes32(0), zeroForOne: true, exactAmount: 1_000_000
        });
        router.quoteExactInputSingle(quoteParams);
        vm.snapshotGasLastCall("ViFiRouter.quoteExactInputSingle expansion");
    }

    function test_execute_swap_gas() public {
        uint256 amount = 1_000e18;
        bytes32 wrapper = _key(address(0x1234));
        _seedSwapBook(wrapper);
        vm.prank(USER);
        core.approve(address(router), uint256(CCY_A), amount);

        uint256[] memory actions = _actions3(Actions.SWAP, Actions.SETTLE_ALL, Actions.TAKE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, wrapper, true, amount);
        params[1] = abi.encode(CCY_A, amount);
        params[2] = abi.encode(wrapper, USER, uint256(0));
        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);
        vm.snapshotGasLastCall("ViFiRouter.execute swap");
    }

    function test_execute_modifyLiquidity_gas() public {
        MockToken rwa = new MockToken("RWA Fiat", "RWA", 18);
        bytes32 wrapper = _key(address(rwa));
        _seedJoinBook(wrapper, address(0x1550E4));
        uint256 shares = core.totalSharesOf(CCY_A, wrapper) / 100;
        rwa.mint(USER, SEED_BOOK_LEG);
        vm.startPrank(USER);
        rwa.approve(address(router), type(uint256).max);
        core.approve(address(router), uint256(CCY_A), type(uint256).max);
        vm.stopPrank();

        uint256[] memory actions = _actions3(Actions.MODIFY_LIQUIDITY, Actions.SETTLE_ALL, Actions.SETTLE_ALL);
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(CCY_A, wrapper, int256(shares), USER);
        // SETTLE_ALL's second word is the caller's maximum-in; unbounded here
        // because this measures gas, not the slippage guard.
        params[1] = abi.encode(CCY_A, type(uint256).max);
        params[2] = abi.encode(wrapper, type(uint256).max);
        vm.prank(USER);
        router.execute(abi.encode(actions, params), block.timestamp);
        vm.snapshotGasLastCall("ViFiRouter.execute modifyLiquidity");
    }

    function test_routerBytecodeSize() public {
        vm.snapshotValue("ViFiRouter bytecode size", address(productionRouter).code.length);
        assertLe(address(productionRouter).code.length, 24_576);
    }
}
