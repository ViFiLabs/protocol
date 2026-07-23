// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test, stdError} from "@forge-std/Test.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";
import {Errors} from "src/utils/Errors.sol";
import {MoneyWrapper} from "test/utils/MoneyWrapper.sol";

/// @notice Differential suite for MoneyLibrary: every fuzz test recomputes the
/// expectation with an independent reference formula over the full input
/// domain, branching on the exact overflow predicate (aave-v4 WadRayMath /
/// v4-core FullMath depth). Round-trip invariants tie the two directions
/// together; residue conservation is the G-29 property.
contract MoneyTest is Test {
    uint256 internal constant USDC_FACTOR = 1e12; // the d = 6 instance of 10^(18 - d)

    MoneyWrapper internal w;

    function setUp() public {
        w = new MoneyWrapper();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        scaleFactor                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_scaleFactor_sixDecimalsIsUsdcScale() public view {
        assertEq(w.scaleFactor(6), USDC_FACTOR);
    }

    function test_scaleFactor_eighteenDecimalsIsIdentity() public view {
        assertEq(w.scaleFactor(18), 1);
    }

    function test_scaleFactor_zeroDecimals() public view {
        assertEq(w.scaleFactor(0), 1e18);
    }

    function test_scaleFactor_revertsAboveEighteen() public {
        vm.expectRevert(Errors.Money__DecimalsTooLarge.selector);
        w.scaleFactor(19);
    }

    function test_fuzz_scaleFactor_matchesPower(uint8 decimals) public view {
        decimals = uint8(bound(decimals, 0, 18));
        assertEq(w.scaleFactor(decimals), 10 ** (18 - uint256(decimals)));
    }

    function test_fuzz_scaleFactor_revertsAboveEighteen(uint8 decimals) public {
        decimals = uint8(bound(decimals, 19, type(uint8).max));
        vm.expectRevert(Errors.Money__DecimalsTooLarge.selector);
        w.scaleFactor(decimals);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  up-scale ( native -> 18d )                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_toDollars_oneUsdcIsOneDollar() public view {
        assertEq(Dollars.unwrap(w.toDollars(1e6, USDC_FACTOR)), 1e18);
    }

    function test_toDollars_factorOneIsNoOp() public view {
        assertEq(Dollars.unwrap(w.toDollars(123_456_789, 1)), 123_456_789);
    }

    function test_toDollars_zero() public view {
        assertEq(Dollars.unwrap(w.toDollars(0, USDC_FACTOR)), 0);
    }

    function test_toDollars_maxBoundary() public {
        uint256 boundary = type(uint256).max / USDC_FACTOR;
        assertEq(Dollars.unwrap(w.toDollars(boundary, USDC_FACTOR)), boundary * USDC_FACTOR);
        vm.expectRevert(stdError.arithmeticError);
        w.toDollars(boundary + 1, USDC_FACTOR);
    }

    function test_fuzz_toDollars_differential(uint256 native, uint8 decimals) public {
        decimals = uint8(bound(decimals, 0, 18));
        uint256 factor = 10 ** (18 - uint256(decimals));
        if (native > type(uint256).max / factor) {
            vm.expectRevert(stdError.arithmeticError);
            w.toDollars(native, factor);
        } else {
            assertEq(Dollars.unwrap(w.toDollars(native, factor)), native * factor);
        }
    }

    function test_fuzz_toFiat_differential(uint256 native, uint8 decimals) public {
        decimals = uint8(bound(decimals, 0, 18));
        uint256 factor = 10 ** (18 - uint256(decimals));
        if (native > type(uint256).max / factor) {
            vm.expectRevert(stdError.arithmeticError);
            w.toFiat(native, factor);
        } else {
            assertEq(Fiat.unwrap(w.toFiat(native, factor)), native * factor);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*            down-scale ( 18d -> native + residue )          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_toNative_dollars_floorsAndSurfacesResidue() public view {
        (uint256 native, Dollars residue) = w.toNativeDollars(Dollars.wrap(1_234_567_891_234_567_890), USDC_FACTOR);
        assertEq(native, 1_234_567);
        assertEq(Dollars.unwrap(residue), 891_234_567_890);
    }

    function test_toNative_dollars_factorOneIsNoOp() public view {
        (uint256 native, Dollars residue) = w.toNativeDollars(Dollars.wrap(987_654_321), 1);
        assertEq(native, 987_654_321);
        assertEq(Dollars.unwrap(residue), 0);
    }

    function test_toNative_dollars_subFactorIsAllResidue() public view {
        (uint256 native, Dollars residue) = w.toNativeDollars(Dollars.wrap(USDC_FACTOR - 1), USDC_FACTOR);
        assertEq(native, 0);
        assertEq(Dollars.unwrap(residue), USDC_FACTOR - 1);
    }

    function test_fuzz_toNative_dollars_differential(uint256 a, uint8 decimals) public view {
        decimals = uint8(bound(decimals, 0, 18));
        uint256 factor = 10 ** (18 - uint256(decimals));
        (uint256 native, Dollars residue) = w.toNativeDollars(Dollars.wrap(a), factor);
        assertEq(native, a / factor);
        assertEq(Dollars.unwrap(residue), a % factor);
        assertLt(Dollars.unwrap(residue), factor);
    }

    function test_fuzz_toNative_dollars_reconstructs(uint256 a, uint8 decimals) public view {
        decimals = uint8(bound(decimals, 0, 18));
        uint256 factor = 10 ** (18 - uint256(decimals));
        (uint256 native, Dollars residue) = w.toNativeDollars(Dollars.wrap(a), factor);
        assertEq(native * factor + Dollars.unwrap(residue), a);
    }

    function test_fuzz_toNative_fiat_differential(uint256 a, uint8 decimals) public view {
        decimals = uint8(bound(decimals, 0, 18));
        uint256 factor = 10 ** (18 - uint256(decimals));
        (uint256 native, Fiat residue) = w.toNativeFiat(Fiat.wrap(a), factor);
        assertEq(native, a / factor);
        assertEq(Fiat.unwrap(residue), a % factor);
        assertLt(Fiat.unwrap(residue), factor);
    }

    function test_toNative_dollars_zeroFactorPanics() public {
        vm.expectRevert(stdError.divisionError);
        w.toNativeDollars(Dollars.wrap(1e18), 0);
    }

    function test_toNative_fiat_zeroFactorPanics() public {
        vm.expectRevert(stdError.divisionError);
        w.toNativeFiat(Fiat.wrap(1e18), 0);
    }

    function test_fuzz_toNative_fiat_reconstructs(uint256 a, uint8 decimals) public view {
        decimals = uint8(bound(decimals, 0, 18));
        uint256 factor = 10 ** (18 - uint256(decimals));
        (uint256 native, Fiat residue) = w.toNativeFiat(Fiat.wrap(a), factor);
        assertEq(native * factor + Fiat.unwrap(residue), a);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    round-trip invariants                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_fuzz_roundTrip_upThenDownIsIdentity(uint256 native, uint8 decimals) public view {
        decimals = uint8(bound(decimals, 0, 18));
        uint256 factor = 10 ** (18 - uint256(decimals));
        native = bound(native, 0, type(uint256).max / factor);
        (uint256 back, Dollars residue) = w.toNativeDollars(w.toDollars(native, factor), factor);
        assertEq(back, native);
        assertEq(Dollars.unwrap(residue), 0);
    }

    function test_fuzz_roundTrip_downThenUpNeverExceeds(uint256 a, uint8 decimals) public view {
        decimals = uint8(bound(decimals, 0, 18));
        uint256 factor = 10 ** (18 - uint256(decimals));
        (uint256 native, Dollars residue) = w.toNativeDollars(Dollars.wrap(a), factor);
        uint256 up = Dollars.unwrap(w.toDollars(native, factor));
        assertLe(up, a);
        assertEq(up + Dollars.unwrap(residue), a);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         operators                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_fuzz_operators_dollarsAddSub(uint256 x, uint256 y) public {
        if (x > type(uint256).max - y) {
            vm.expectRevert(stdError.arithmeticError);
            w.addDollars(Dollars.wrap(x), Dollars.wrap(y));
        } else {
            assertEq(Dollars.unwrap(w.addDollars(Dollars.wrap(x), Dollars.wrap(y))), x + y);
        }
        if (y > x) {
            vm.expectRevert(stdError.arithmeticError);
            w.subDollars(Dollars.wrap(x), Dollars.wrap(y));
        } else {
            assertEq(Dollars.unwrap(w.subDollars(Dollars.wrap(x), Dollars.wrap(y))), x - y);
        }
    }

    function test_fuzz_operators_fiatAddSub(uint256 x, uint256 y) public {
        if (x > type(uint256).max - y) {
            vm.expectRevert(stdError.arithmeticError);
            w.addFiat(Fiat.wrap(x), Fiat.wrap(y));
        } else {
            assertEq(Fiat.unwrap(w.addFiat(Fiat.wrap(x), Fiat.wrap(y))), x + y);
        }
        if (y > x) {
            vm.expectRevert(stdError.arithmeticError);
            w.subFiat(Fiat.wrap(x), Fiat.wrap(y));
        } else {
            assertEq(Fiat.unwrap(w.subFiat(Fiat.wrap(x), Fiat.wrap(y))), x - y);
        }
    }

    function test_fuzz_operators_dollarsComparisons(uint256 x, uint256 y) public pure {
        Dollars a = Dollars.wrap(x);
        Dollars b = Dollars.wrap(y);
        assertEq(a == b, x == y);
        assertEq(a != b, x != y);
        assertEq(a < b, x < y);
        assertEq(a <= b, x <= y);
        assertEq(a > b, x > y);
        assertEq(a >= b, x >= y);
    }

    function test_fuzz_operators_fiatComparisons(uint256 x, uint256 y) public pure {
        Fiat a = Fiat.wrap(x);
        Fiat b = Fiat.wrap(y);
        assertEq(a == b, x == y);
        assertEq(a != b, x != y);
        assertEq(a < b, x < y);
        assertEq(a <= b, x <= y);
        assertEq(a > b, x > y);
        assertEq(a >= b, x >= y);
    }
}
