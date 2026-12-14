// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {CoreLibHarness, StubvpAMMReads} from "test/utils/CoreLibHarness.sol";

/// @notice The vpAMM reads of `CoreLib`: `rhoAt` and `reservesAt`, fork free and over both token orders.
/// @dev `rho` and `reserves` themselves are exercised end to end by the fork suites that read them; this file pins
/// the mapping from the hook's key-ordered pair to the redemption-then-fiat pair, and the rounding of the price.
contract CoreLibRhoTest is Test {
    uint256 internal constant WAD = 1e18;

    CoreLibHarness internal harness;
    StubvpAMMReads internal stub;
    PoolKey internal key;

    function setUp() public {
        harness = new CoreLibHarness();
        stub = new StubvpAMMReads();
        key = PoolKey({
            currency0: Currency.wrap(address(0x1111)),
            currency1: Currency.wrap(address(0x2222)),
            fee: 0,
            tickSpacing: 60,
            hooks: IHooks(address(stub))
        });
    }

    /// @dev The price pair in key order for a pool whose redemption reserve is x and fiat reserve is y
    function _inKeyOrder(uint256 x, uint256 y, bool ftIsCurrency0) internal pure returns (uint256 r0, uint256 r1) {
        return ftIsCurrency0 ? (y, x) : (x, y);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Boundary vectors                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_rhoAt_equalReservesAreOneWadInBothOrders() public {
        stub.set(0, 0, 5e18, 5e18);
        assertEq(harness.rhoAt(key, true), WAD, "fiat first");
        assertEq(harness.rhoAt(key, false), WAD, "fiat second");
    }

    function test_rhoAt_readsFiatPerRedemptionTokenInBothOrders() public {
        // 100 redemption tokens against 6,665 fiat tokens: 66.65 fiat per redemption token
        (uint256 r0, uint256 r1) = _inKeyOrder(100e18, 6_665e18, true);
        stub.set(0, 0, r0, r1);
        assertEq(harness.rhoAt(key, true), 66.65e18, "fiat first");

        (r0, r1) = _inKeyOrder(100e18, 6_665e18, false);
        stub.set(0, 0, r0, r1);
        assertEq(harness.rhoAt(key, false), 66.65e18, "fiat second");
    }

    function test_rhoAt_roundsAnInexactPriceUp() public {
        // 3 fiat per 7 redemption tokens: 428_571_428_571_428_571.43 in WAD
        (uint256 r0, uint256 r1) = _inKeyOrder(7, 3, true);
        stub.set(0, 0, r0, r1);
        assertEq(harness.rhoAt(key, true), 428_571_428_571_428_572, "rounded up, fiat first");

        (r0, r1) = _inKeyOrder(7, 3, false);
        stub.set(0, 0, r0, r1);
        assertEq(harness.rhoAt(key, false), 428_571_428_571_428_572, "rounded up, fiat second");
    }

    function test_rhoAt_readsThePriceNotTheLiveReserves() public {
        // The live pair is dust and the price pair is the one the pool held before it was emptied
        stub.set(1, 1, 4e18, 8e18);
        assertEq(harness.rhoAt(key, false), 2e18, "the price pair sets the price");
    }

    function test_reservesAt_mapsKeyOrderToRedemptionThenFiat() public {
        stub.set(7, 11, 1, 1);
        (uint256 xR, uint256 yF) = harness.reservesAt(key, true);
        assertEq(xR, 11, "fiat first: redemption tokens are currency1");
        assertEq(yF, 7, "and fiat is currency0");

        (xR, yF) = harness.reservesAt(key, false);
        assertEq(xR, 7, "fiat second: redemption tokens are currency0");
        assertEq(yF, 11, "and fiat is currency1");
    }

    function test_reservesAt_readsTheLivePairNotThePricePair() public {
        stub.set(3, 5, 1e18, 1e18);
        (uint256 xR, uint256 yF) = harness.reservesAt(key, false);
        assertEq(xR, 3);
        assertEq(yF, 5);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Fuzz                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev rho is the smallest WAD price that does not undervalue the fiat reserve: rho * x lies in
    /// [y * 1e18, y * 1e18 + x), in both token orders
    function test_fuzz_rhoAt_isTheCeilingOfTheRatio(uint256 x, uint256 y, bool ftIsCurrency0) public {
        x = bound(x, 1, type(uint64).max);
        y = bound(y, 1, type(uint120).max);
        (uint256 r0, uint256 r1) = _inKeyOrder(x, y, ftIsCurrency0);
        stub.set(0, 0, r0, r1);

        uint256 rho = harness.rhoAt(key, ftIsCurrency0);

        assertGe(rho * x, y * WAD, "never below the exact ratio");
        assertLt(rho * x, y * WAD + x, "and within one reserve unit of it");
    }

    /// @dev Both orders of one pool read the same price
    function test_fuzz_rhoAt_doesNotDependOnTheTokenOrder(uint256 x, uint256 y) public {
        x = bound(x, 1, type(uint64).max);
        y = bound(y, 1, type(uint120).max);
        (uint256 a0, uint256 a1) = _inKeyOrder(x, y, true);
        stub.set(0, 0, a0, a1);
        uint256 fiatFirst = harness.rhoAt(key, true);

        (uint256 b0, uint256 b1) = _inKeyOrder(x, y, false);
        stub.set(0, 0, b0, b1);

        assertEq(harness.rhoAt(key, false), fiatFirst);
    }
}
