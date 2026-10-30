// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console2} from "forge-std/console2.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {StableBook} from "./StableBook.sol";
import {Spike170Base, OutsideLiquidity} from "./Spike170Base.sol";

/// @title Spike170
/// @notice Issue #170 spike measurements. Each test prints a table; only the reconciliation test asserts.
/// @dev Run with `FOUNDRY_FFI=false`, since this suite compiles third-party code.
contract Spike170 is Spike170Base {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /*  measurements  */

    /// @notice Price impact of FT-in swaps (draining the rwa leg) and swap gas
    function test_spike_priceImpact() public {
        uint256[6] memory sizes = [uint256(100), 1_000, 5_000, 10_000, 25_000, 50_000];
        console2.log("pool | FT in | loss vs 1:1 (bps x100) | gas");
        for (uint256 c = 0; c < 5; c++) {
            uint256 snap = vm.snapshotState();
            (PoolKey memory key,, string memory name) = _open(c);
            for (uint256 i = 0; i < sizes.length; i++) {
                uint256 inner = vm.snapshotState();
                uint256 amountIn = sizes[i] * 1e18;
                (uint256 outWad, uint256 gasUsed) = _swapIn(key, true, amountIn);
                _log(name, vm.toString(sizes[i]), (amountIn - outWad) * 1e6 / amountIn, gasUsed);
                vm.revertToState(inner);
            }
            vm.revertToState(snap);
        }
    }

    /// @notice 500 FT out and back, in the same block and across one block
    function test_spike_roundTrip500() public {
        console2.log("pool | blocks between | round-trip loss (bps x100) | fees to book (WAD)");
        for (uint256 c = 0; c < 5; c++) {
            for (uint256 gap = 0; gap < 2; gap++) {
                uint256 snap = vm.snapshotState();
                (PoolKey memory key, StableBook book, string memory name) = _open(c);
                (uint256 fiatWad,) = _swapIn(key, true, 500e18);
                if (gap == 1) vm.roll(block.number + 1);
                (uint256 ftBack,) = _swapIn(key, false, fiatWad / SCALE);
                uint256 fees;
                if (address(book) != address(0)) {
                    book.collect();
                    fees = ftFirst ? book.fees0() + book.fees1() * SCALE : book.fees1() + book.fees0() * SCALE;
                }
                _log(name, vm.toString(gap), (500e18 - ftBack) * 1e6 / 500e18, fees);
                vm.revertToState(snap);
            }
        }
    }

    /// @notice Buy 69% of the rwa leg, wait a block, sell it back
    function test_spike_drain69() public {
        console2.log("pool | step | bps x100 | value (WAD)");
        uint256 drain = SEED_FIAT * 69 / 100;
        for (uint256 c = 0; c < 5; c++) {
            uint256 snap = vm.snapshotState();
            (PoolKey memory key, StableBook book, string memory name) = _open(c);
            uint256 paid = _buyFiat(key, drain);
            _log(name, "drain premium", (paid - drain * SCALE) * 1e6 / (drain * SCALE), paid);
            vm.roll(block.number + 1);
            (uint256 ftBack,) = _swapIn(key, false, drain);
            _log(name, "net round-trip loss", (paid - ftBack) * 1e6 / paid, paid - ftBack);
            if (address(book) != address(0)) {
                book.collect();
                uint256 fees = ftFirst ? book.fees0() + book.fees1() * SCALE : book.fees1() + book.fees0() * SCALE;
                _log(name, "fees to book", fees * 1e6 / paid, fees);
            }
            vm.revertToState(snap);
        }
    }

    /// @notice The restoring-direction fee after a 20% drain, block by block (Base: about 2 s a block)
    function test_spike_feeDecay() public {
        console2.log("blocks after drain | seconds on Base | fee FT-in (E6) | fee fiat-in (E6)");
        (PoolKey memory key,,) = _open(2); // +-0.5%
        _buyFiat(key, SEED_FIAT / 5);
        // A swap in the next block stores the decaying fee for that block.
        vm.roll(block.number + 1);
        _swapIn(key, true, 1e18);
        uint256 start = block.number;
        uint256[7] memory steps = [uint256(0), 1, 2, 3, 5, 10, 20];
        for (uint256 i = 0; i < steps.length; i++) {
            vm.roll(start + steps[i]);
            (uint24 f01, uint24 f10) = spHook.getFee(key);
            (uint24 ftInFee, uint24 fiatInFee) = ftFirst ? (f01, f10) : (f10, f01);
            _log(vm.toString(steps[i]), vm.toString(steps[i] * 2), ftInFee, fiatInFee);
        }
    }

    /// @notice A drain past the range edge leaves no active liquidity, so the same swap carries the price to its
    /// limit for free. The restore fee then starts from that extreme price; this shows how long it takes to fall
    /// at Uniswap's k and at the Base-adjusted k.
    function test_spike_emptyRangePush() public {
        console2.log("k (Q24) | blocks after drain | fee fiat-in (E6)");
        uint24[2] memory ks = [K_UNISWAP, uint24(15_808_946)];
        uint256[8] memory steps = [uint256(1), 5, 10, 20, 50, 100, 150, 300];
        for (uint256 j = 0; j < ks.length; j++) {
            uint256 snap = vm.snapshotState();
            (PoolKey memory key,) = _openStablePair(10, OPTIMAL_FEE_E6, ks[j]);
            (uint256 fiatOut,) = _swapIn(key, true, 300_000e18); // more FT than the range can absorb
            (uint160 sqrtPrice,,,) = IPoolManager(Addresses.POOL_MANAGER).getSlot0(key.toId());
            console2.log("cNGN out:", fiatOut / 1e18);
            console2.log("price tick after the swap:", int256(TickMath.getTickAtSqrtPrice(sqrtPrice)));
            uint256 start = block.number;
            for (uint256 i = 0; i < steps.length; i++) {
                vm.roll(start + steps[i]);
                (uint24 f01, uint24 f10) = spHook.getFee(key);
                _log(vm.toString(ks[j]), vm.toString(steps[i]), ftFirst ? f10 : f01, 0);
            }
            vm.revertToState(snap);
        }
    }

    /// @notice The book reconciles: shares, the tau lock, the liquidity gate, theta syncs, and a full exit
    function test_spike_bookReconciles() public {
        (PoolKey memory key, StableBook book,) = _open(2); // +-0.5%
        uint256 seedShares = book.shares(issuer);
        assertGt(seedShares, 0, "the Issuer holds the first shares");
        assertEq(book.shares(address(0)), book.MINIMUM_SHARES(), "dead shares locked");

        // A second Guarantor adds half the seed and gets half the shares.
        (uint256 a0, uint256 a1) = _seedAmounts();
        uint256 lpShares;
        (lpShares,) = book.add(address(this), lp, a0 / 2, a1 / 2);
        assertApproxEqRel(lpShares * 2, seedShares + book.MINIMUM_SHARES(), 1e12, "pro-rata on liquidity");

        // Only the book may add liquidity.
        OutsideLiquidity outsider = new OutsideLiquidity(IPoolManager(Addresses.POOL_MANAGER));
        vm.expectRevert();
        outsider.add(key, book.tickLower(), book.tickUpper());

        // Every swap reaches syncTheta with the bound currency.
        _swapIn(key, true, 1_000e18);
        _swapIn(key, false, 500e6);
        vm.roll(block.number + 1);
        _swapIn(key, true, 2_000e18);
        assertEq(counter.calls(), 3, "one theta sync per swap");
        assertEq(counter.last(), bytes32("NGN"), "the bound currency");

        // The tau lock holds the Issuer's shares.
        vm.expectRevert();
        book.remove(issuer, seedShares, issuer);
        vm.warp(block.timestamp + SSAMM_TAU);

        // A full exit (the claimBook path) pays what the position held.
        (uint256 p0, uint256 p1) = book.positionAmounts();
        (uint256 i0, uint256 i1) = book.remove(issuer, seedShares, issuer);
        (uint256 l0, uint256 l1) = book.remove(lp, lpShares, lp);
        (uint256 d0, uint256 d1) = book.positionAmounts(); // the dead shares' slice stays
        assertApproxEqAbs(i0 + l0 + d0, p0, 2, "leg 0 reconciles");
        assertApproxEqAbs(i1 + l1 + d1, p1, 2, "leg 1 reconciles");
        uint256 rwaHeld = ftFirst ? p1 : p0;
        console2.log("rwa leg in the position before exit (token units):", rwaHeld);
    }
}
