// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Addresses} from "script/helpers/Addresses.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {IFullRangeV4Reference} from "test/utils/IFullRangeV4Reference.sol";
import {VpammCoreFixture} from "test/utils/VpammCoreFixture.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {vpAMMMath} from "src/math/vpAMMMath.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The vpAMM through the real core against a v4 full-range pool seeded with the amounts the pool took at
/// genesis, the pool the old design priced on. Every swap the core makes on the hook is replayed on the reference
/// and the two are compared
contract vpAMMDifferentialTest is VpammCoreFixture {
    /// @dev Wei of slack on any swap, besides the relative term
    uint256 internal constant TOLERANCE_WEI = 3;
    /// @dev The relative term of the tolerance, as a divisor: 1e-15 of the swap's amount
    uint256 internal constant TOLERANCE_DIVISOR = 1e15;

    /// @dev What the fixed sweep measured on the pinned fork block: 16 swaps, the largest gap in wei of the compared
    /// leg, and the largest gap over its amount in 1e-21. The tolerance is 1e-15 of the amount, so it is far looser
    /// than the measurement
    uint256 internal constant SWEPT_SWAPS = 16;
    uint256 internal constant MEASURED_WORST_WEI = 1898;
    uint256 internal constant MEASURED_WORST_RELATIVE = 4;

    struct Gap {
        uint256 swaps;
        uint256 worstWei; // the largest gap, in wei of the compared leg
        uint256 worstRelative; // the largest gap over the compared amount, in 1e-21
    }

    TestSwapper internal swapper;

    function _tolerance(uint256 amount) internal pure returns (uint256) {
        return TOLERANCE_WEI + amount / TOLERANCE_DIVISOR;
    }

    /// @dev A reference seeded with the pool's reserves now, at the price they sit at, in the key's order
    function _referenceFor(bytes32 id) internal returns (IFullRangeV4Reference ref) {
        (uint256 r0, uint256 r1) = _keyLegs(id);
        ref = _deployReference(vpAMMMath.sqrtPriceX96Of(r0, r1), r0, r1);
    }

    /// @dev The pool's live reserves in the key's currency order
    function _keyLegs(bytes32 id) internal view returns (uint256 r0, uint256 r1) {
        DataTypes.Currency memory c = meta.currency(id);
        (uint256 xR, uint256 yF) = _legs(id);
        return c.ftIsCurrency0 ? (yF, xR) : (xR, yF);
    }

    function _record(Gap memory g, uint256 core, uint256 ref) internal pure {
        uint256 gap = core > ref ? core - ref : ref - core;
        g.swaps++;
        if (gap > g.worstWei) g.worstWei = gap;
        uint256 relative = core == 0 ? 0 : gap * 1e21 / core;
        if (relative > g.worstRelative) g.worstRelative = relative;
        assertLe(gap, _tolerance(core), "the core's swap is within the tolerance of the v4 pool");
    }

    /// @dev One expansion and one contraction, the amounts of each from the seed; each swap the core makes on the
    /// hook is replayed on the reference and compared
    function _round(bytes32 id, IFullRangeV4Reference ref, uint256 usdcIn, uint256 sellBps, Gap memory g) internal {
        DataTypes.Currency memory c = meta.currency(id);
        bool ftFirst = c.ftIsCurrency0;

        // Expansion: the redemption tokens it minted go into the pool, exact-in, and fiat comes out.
        (uint256 xR, uint256 yF) = _legs(id);
        fundUSDC(address(swapper), usdcIn);
        uint256 ft = swapper.expansion(id, usdcIn, address(swapper));
        (uint256 xR2, uint256 yF2) = _legs(id);
        assertGt(xR2, xR, "the expansion put redemption tokens into the pool");
        _record(g, yF - yF2, ref.swapExactIn(!ftFirst, xR2 - xR));

        // Contraction: fiat goes into the pool, exact-out, and redemption tokens come out.
        (xR, yF) = (xR2, yF2);
        uint256 sell = ft * sellBps / 10_000;
        swapper.contraction(id, sell, address(swapper));
        (xR2, yF2) = _legs(id);
        assertGt(xR, xR2, "the contraction took redemption tokens out of the pool");
        _record(g, yF2 - yF, ref.swapExactOut(ftFirst, xR - xR2));
    }

    function _setUpFor(bytes32 id) internal returns (IFullRangeV4Reference ref) {
        swapper = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        ref = _referenceFor(id);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°•.*•´.*:*/
    /*                     Core against v4                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice A fixed sweep of growing expansions and contractions on the standing currency, and the largest gap
    /// to the reference it measured
    function test_differential_coreAgainstTheV4Pool() public {
        bytes32 id = _genesis();
        IFullRangeV4Reference ref = _setUpFor(id);
        Gap memory g;
        uint256[8] memory sizes = [uint256(1e6), 25e6, 400e6, 3_000e6, 6_000e6, 9_000e6, 12_000e6, 15_000e6];
        for (uint256 i = 0; i < sizes.length; i++) {
            _round(id, ref, sizes[i], 6_000, g);
        }
        assertEq(g.swaps, SWEPT_SWAPS, "swaps compared");
        assertEq(g.worstWei, MEASURED_WORST_WEI, "the largest gap, in wei");
        assertEq(g.worstRelative, MEASURED_WORST_RELATIVE, "the largest gap over the amount, in 1e-21");
    }

    /// @notice The same, across pool sizes, expansion sizes and both token orders
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_differential_coreAgainstTheV4Pool(uint256 usdcSeed, uint256 sellSeed, bool ftFirst) public {
        (bytes32 a, bytes32 b) = _bothOrders(20_000e6);
        bytes32 id = ftFirst ? a : b;
        IFullRangeV4Reference ref = _setUpFor(id);
        Gap memory g;
        for (uint256 i = 0; i < 3; i++) {
            uint256 usdcIn = bound(uint256(keccak256(abi.encode(usdcSeed, i))), 1e6, 6_000e6);
            uint256 sellBps = bound(uint256(keccak256(abi.encode(sellSeed, i))), 1, 9_000);
            _round(id, ref, usdcIn, sellBps, g);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°•.*•´.*:*/
    /*                   Exact-out expansion                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice An exact-out expansion delivers at least the target, whatever the pool holds and whichever way its
    /// key is ordered: the sizing's one raw unit of padding covers the pool's rounding
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_exactOutExpansion_deliversAtLeastTheTarget(uint256 priorSeed, uint256 targetSeed, bool ftFirst)
        public
    {
        (bytes32 a, bytes32 b) = _bothOrders(20_000e6);
        bytes32 id = ftFirst ? a : b;
        swapper = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        fundUSDC(address(swapper), 3_000e6);
        swapper.expansion(id, bound(priorSeed, 1e6, 3_000e6), address(swapper));

        uint256 target = bound(targetSeed, 1e18, 200_000e18);
        fundUSDC(address(swapper), 20_000e6);
        uint256 before = meta.currency(id).ft.balanceOf(address(swapper));
        uint256 got = swapper.expand(id, int256(target), address(swapper));
        assertGe(got, target, "the expansion delivers at least the target");
        assertGe(meta.currency(id).ft.balanceOf(address(swapper)) - before, target, "and the recipient holds it");
    }
}
