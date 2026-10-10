// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "v4-core/src/types/PoolOperation.sol";
import {Actions} from "v4-periphery/src/libraries/Actions.sol";
import {PathKey} from "v4-periphery/src/libraries/PathKey.sol";
import {IV4Quoter} from "v4-periphery/src/interfaces/IV4Quoter.sol";
import {IV4Router} from "v4-periphery/src/interfaces/IV4Router.sol";
import {IImmutableState} from "v4-periphery/src/interfaces/IImmutableState.sol";
import {IAllowanceTransfer} from "v4-periphery/lib/permit2/src/interfaces/IAllowanceTransfer.sol";

interface IUniversalRouter {
    function execute(bytes calldata commands, bytes[] calldata inputs, uint256 deadline) external payable;
}

/// @notice Uniswap's stock v4 stack on Arc testnet: the rented addresses, and one swap through the
/// router and the quoter on a plain pool. Skipped when `RPC_ARC_TESTNET` is unset.
/// @dev THE ARC ROUTER DECODES THE 5-FIELD `ExactInputParams` (`minHopPriceX36`), the vendored
/// v4-periphery shape. Base's router decodes the 4-field one that `UniversalRouter.t.sol` declares.
contract ArcUniswapTest is Test, IUnlockCallback {
    uint8 internal constant V4_SWAP = 0x10;

    PoolKey internal key;
    MockFiat internal t0;
    MockFiat internal t1;
    address internal alice = makeAddr("alice");

    function setUp() public {
        string memory rpc = vm.envOr("RPC_ARC_TESTNET", string(""));
        if (bytes(rpc).length == 0) vm.skip(true);
        vm.createSelectFork(rpc);

        MockFiat a = new MockFiat("A", "A", 6);
        MockFiat b = new MockFiat("B", "B", 6);
        (t0, t1) = address(a) < address(b) ? (a, b) : (b, a);
        t0.mint(address(this), 1e24);
        t1.mint(address(this), 1e24);
        key = PoolKey(V4Currency.wrap(address(t0)), V4Currency.wrap(address(t1)), 3000, 60, IHooks(address(0)));
        IPoolManager(Addresses.POOL_MANAGER_ARC_TESTNET).initialize(key, 2 ** 96);
        IPoolManager(Addresses.POOL_MANAGER_ARC_TESTNET).unlock("");

        t0.mint(alice, 1_000e6);
        vm.startPrank(alice);
        t0.approve(Addresses.PERMIT2, type(uint256).max);
        IAllowanceTransfer(Addresses.PERMIT2)
            .approve(
                address(t0), Addresses.UNIVERSAL_ROUTER_ARC_TESTNET, type(uint160).max, uint48(block.timestamp + 1 days)
            );
        vm.stopPrank();
    }

    function test_arcStackIsBoundToTheMappedPoolManager() public view {
        address pm = Addresses.POOL_MANAGER_ARC_TESTNET;
        assertGt(pm.code.length, 0, "poolmanager");
        assertEq(address(IImmutableState(Addresses.UNIVERSAL_ROUTER_ARC_TESTNET).poolManager()), pm, "router");
        assertEq(address(IImmutableState(Addresses.V4_QUOTER_ARC_TESTNET).poolManager()), pm, "quoter");
        assertEq(address(IImmutableState(Addresses.STATE_VIEW_ARC_TESTNET).poolManager()), pm, "state view");
    }

    /// @dev The router takes the 5-field struct and the quoter's quote matches what the trade pays out.
    function test_routerSwapsWithTheFiveFieldStruct() public {
        (uint256 quoted,) = IV4Quoter(Addresses.V4_QUOTER_ARC_TESTNET)
            .quoteExactInput(
                IV4Quoter.QuoteExactParams({exactCurrency: key.currency0, path: _path(), exactAmount: 100e6})
            );

        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(
            IV4Router.ExactInputParams(key.currency0, _path(), new uint256[](0), uint128(100e6), uint128(0))
        );
        params[1] = abi.encode(key.currency0, uint256(100e6));
        params[2] = abi.encode(key.currency1, quoted);

        vm.prank(alice);
        IUniversalRouter(Addresses.UNIVERSAL_ROUTER_ARC_TESTNET)
            .execute(abi.encodePacked(V4_SWAP), _inputs(params), block.timestamp);

        assertEq(t0.balanceOf(alice), 900e6, "paid");
        assertEq(t1.balanceOf(alice), quoted, "received what the quoter said");
    }

    /// @dev The 4-field struct Base uses is refused on Arc.
    function test_routerRefusesTheFourFieldStruct() public {
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(key.currency0, _path(), uint128(100e6), uint128(0));
        params[1] = abi.encode(key.currency0, uint256(100e6));
        params[2] = abi.encode(key.currency1, uint256(0));

        vm.prank(alice);
        vm.expectRevert();
        IUniversalRouter(Addresses.UNIVERSAL_ROUTER_ARC_TESTNET)
            .execute(abi.encodePacked(V4_SWAP), _inputs(params), block.timestamp);
    }

    function unlockCallback(bytes calldata) external returns (bytes memory) {
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER_ARC_TESTNET);
        (BalanceDelta d,) = pm.modifyLiquidity(key, ModifyLiquidityParams(-600, 600, int256(1e15), bytes32(0)), "");
        _pay(pm, key.currency0, d.amount0());
        _pay(pm, key.currency1, d.amount1());
        return "";
    }

    function _pay(IPoolManager pm, V4Currency c, int128 amount) internal {
        if (amount >= 0) return;
        pm.sync(c);
        IERC20(V4Currency.unwrap(c)).transfer(address(pm), uint256(uint128(-amount)));
        pm.settle();
    }

    function _inputs(bytes[] memory params) internal pure returns (bytes[] memory inputs) {
        inputs = new bytes[](1);
        inputs[0] = abi.encode(
            abi.encodePacked(uint8(Actions.SWAP_EXACT_IN), uint8(Actions.SETTLE_ALL), uint8(Actions.TAKE_ALL)), params
        );
    }

    function _path() internal view returns (PathKey[] memory p) {
        p = new PathKey[](1);
        p[0] = PathKey(key.currency1, 3000, 60, IHooks(address(0)), "");
    }
}
