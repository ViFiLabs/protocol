// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console2} from "forge-std/console2.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {FT} from "src/tokens/FT.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {LPFeeLibrary} from "v4-core/src/libraries/LPFeeLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {StableFeeConfig} from "@stablepair/stable/interfaces/IStableFeeConfiguration.sol";
import {StableBook} from "./StableBook.sol";
import {Spike170Base, ISpikeHook} from "./Spike170Base.sol";

/// @title Spike170Bounds
/// @notice Issue #170 spike: the fee bounds the Curator tunes inside, the parity lock, and the book's range
/// rules. The bound values come from the spike measurements in `Spike170.t.sol`.
/// @dev Run with `FOUNDRY_FFI=false`, since this suite compiles third-party code.
contract Spike170Bounds is Spike170Base {
    using PoolIdLibrary for PoolKey;

    uint24 internal constant K_MIN = 11_744_051; // 0.70
    uint24 internal constant K_MAX = 16_273_900; // 0.97
    uint24 internal constant FEE_MIN = 1;
    uint24 internal constant FEE_MAX = 100;
    uint8 internal constant MULTIPLIER = 100;

    function _key() internal view returns (PoolKey memory) {
        (V4Currency c0, V4Currency c1) = _currencies();
        return PoolKey({
            currency0: c0,
            currency1: c1,
            fee: LPFeeLibrary.DYNAMIC_FEE_FLAG,
            tickSpacing: 1,
            hooks: IHooks(address(spHook))
        });
    }

    function _cfg(uint24 k, uint24 fee, uint8 multiplier, uint160 ref) internal pure returns (StableFeeConfig memory) {
        return StableFeeConfig({k: k, optimalFeeE6: fee, targetMultiplier: multiplier, referenceSqrtPriceX96: ref});
    }

    function _expectOutOfBounds(PoolId id, uint24 k, uint24 fee, uint8 multiplier) internal {
        vm.expectRevert(abi.encodeWithSelector(ISpikeHook.FeeConfigOutOfBounds.selector, k, fee, multiplier));
        spHook.updateFeeConfig(id, _cfg(k, fee, multiplier, _parity()));
    }

    /*  hook: parity and the reference lock  */

    function test_bounds_parityMatchesDecimals() public view {
        assertEq(spHook.parityOf(_key()), _parity());
    }

    function test_bounds_initRejectsOffParity() public {
        PoolKey memory key = _key();
        uint160 p = _parity();
        vm.expectRevert(abi.encodeWithSelector(ISpikeHook.NotParity.selector, p + 1, p));
        spHook.initializePool(key, p + 1, _cfg(K_BASE, OPTIMAL_FEE_E6, MULTIPLIER, p));
        vm.expectRevert(abi.encodeWithSelector(ISpikeHook.NotParity.selector, p + 1, p));
        spHook.initializePool(key, p, _cfg(K_BASE, OPTIMAL_FEE_E6, MULTIPLIER, p + 1));
    }

    function test_bounds_initChecksFeeBounds() public {
        uint160 p = _parity();
        vm.expectRevert(
            abi.encodeWithSelector(ISpikeHook.FeeConfigOutOfBounds.selector, K_MIN - 1, OPTIMAL_FEE_E6, MULTIPLIER)
        );
        spHook.initializePool(_key(), p, _cfg(K_MIN - 1, OPTIMAL_FEE_E6, MULTIPLIER, p));
    }

    function test_bounds_referenceLocked() public {
        (PoolKey memory key,) = _openStablePair(10, OPTIMAL_FEE_E6, K_BASE);
        uint160 p = _parity();
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(ISpikeHook.ReferenceLocked.selector, p));
        spHook.updateFeeConfig(key.toId(), _cfg(K_BASE, OPTIMAL_FEE_E6, MULTIPLIER, p + 1));
    }

    /*  hook: the Curator's bounds  */

    function test_bounds_curatorTunesInsideBounds() public {
        (PoolKey memory key,) = _openStablePair(10, OPTIMAL_FEE_E6, K_BASE);
        PoolId id = key.toId();
        uint160 p = _parity();
        vm.startPrank(curator);
        spHook.updateFeeConfig(id, _cfg(K_MIN, FEE_MIN, MULTIPLIER, p));
        spHook.updateFeeConfig(id, _cfg(K_MAX, FEE_MAX, MULTIPLIER, p));
        _expectOutOfBounds(id, K_MIN - 1, OPTIMAL_FEE_E6, MULTIPLIER);
        _expectOutOfBounds(id, K_MAX + 1, OPTIMAL_FEE_E6, MULTIPLIER);
        _expectOutOfBounds(id, K_BASE, FEE_MIN - 1, MULTIPLIER);
        _expectOutOfBounds(id, K_BASE, FEE_MAX + 1, MULTIPLIER);
        _expectOutOfBounds(id, K_BASE, OPTIMAL_FEE_E6, MULTIPLIER - 1);
        vm.stopPrank();
    }

    function test_bounds_onlyCuratorTunes() public {
        (PoolKey memory key,) = _openStablePair(10, OPTIMAL_FEE_E6, K_BASE);
        // This contract holds the admin and pool-initializer roles, not the config role.
        vm.expectRevert();
        spHook.updateFeeConfig(key.toId(), _cfg(K_MAX, OPTIMAL_FEE_E6, MULTIPLIER, _parity()));
    }

    /*  book: range width and centring  */

    function test_bounds_bookWidth() public {
        PoolKey memory key = _key();
        uint160 p = _parity();
        spHook.initializePool(key, p, _cfg(K_BASE, OPTIMAL_FEE_E6, MULTIPLIER, p));
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        int24[4] memory widths = [int24(9), 51, 10, 50];
        for (uint256 i = 0; i < widths.length; i++) {
            StableBook book = new StableBook(pm, SSAMM_TAU);
            if (i < 2) vm.expectRevert(abi.encodeWithSelector(StableBook.HalfWidthOutOfBounds.selector, widths[i]));
            book.open(key, widths[i]);
        }
    }

    /// @notice With FT sorted on either side of cNGN, the range centres on the tick nearest parity and the
    /// Issuer's seed goes in almost whole.
    function test_bounds_bookCentresOnNearestTick() public {
        address[2] memory spots = [address(uint160(Addresses.CNGN) - 1), address(uint160(Addresses.CNGN) + 1)];
        console2.log("FT first | range centre tick | FT used (ppm) | cNGN used (ppm)");
        for (uint256 i = 0; i < spots.length; i++) {
            deployCodeTo("FT.sol:FT", abi.encode("FT-NGN", "NGNV", address(this)), spots[i]);
            ft = FT(spots[i]);
            ftFirst = spots[i] < Addresses.CNGN;
            ft.mint(address(this), 10 * SEED_FT);
            uint256 ft0 = ft.balanceOf(address(this));
            uint256 fiat0 = IERC20(Addresses.CNGN).balanceOf(address(this));

            (, StableBook book) = _openStablePair(10, OPTIMAL_FEE_E6, K_BASE);

            uint256 ftUsed = (ft0 - ft.balanceOf(address(this))) * 1e6 / SEED_FT;
            uint256 fiatUsed = (fiat0 - IERC20(Addresses.CNGN).balanceOf(address(this))) * 1e6 / SEED_FIAT;
            int24 centre = book.tickLower() + 10;
            uint160 p = _parity();
            uint256 here = _gap(TickMath.getSqrtPriceAtTick(centre), p);
            assertLe(here, _gap(TickMath.getSqrtPriceAtTick(centre + 1), p), "nearest from above");
            assertLe(here, _gap(TickMath.getSqrtPriceAtTick(centre - 1), p), "nearest from below");
            assertGe(ftUsed, 994_000, "FT leg almost whole");
            assertGe(fiatUsed, 994_000, "cNGN leg almost whole");
            console2.log(
                string.concat(
                    ftFirst ? "yes" : "no",
                    " | ",
                    vm.toString(int256(centre)),
                    " | ",
                    vm.toString(ftUsed),
                    " | ",
                    vm.toString(fiatUsed)
                )
            );
        }
    }

    function _gap(uint160 a, uint160 b) internal pure returns (uint256) {
        return a > b ? a - b : b - a;
    }
}
