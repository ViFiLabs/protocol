// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {ssAMMSlots} from "test/utils/ssAMMSlots.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {HookBeacon} from "src/hooks/HookBeacon.sol";
import {IHookLogic} from "src/interfaces/IHookLogic.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";

/// @notice The ssAMM hook's invariantD over any reserves, scales and amplification, held to readD taken over the
/// hook's public reads
contract ssAMMHookInvariantDTest is Test {
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant COMMITMENT_LOCK = 1 days;
    // The factory admits an amplification under this.
    uint256 internal constant MAX_A = 1_000_000;
    // The scales of an 18 dp leg and of a 6 dp leg.
    uint64 internal constant SCALE_18DP = 1;
    uint64 internal constant SCALE_6DP = 1e12;
    uint160 internal constant FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
            | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );
    address internal constant HOOK = address(FLAGS | (uint160(0x4444) << 144));
    address internal constant LOGIC = address(FLAGS | (uint160(0x5555) << 144));

    HookBeacon internal beacon;

    /// @dev This test stands in for the core the logic is built for: it answers the two calls a logic makes
    /// where it is built
    function upgrader() external view returns (address) {
        return address(this);
    }

    function poolManager() external pure returns (address) {
        return address(0xB0B);
    }

    function setUp() public {
        deployCodeTo("src/hooks/ssAMMHook.sol:ssAMMHook", abi.encode(address(this)), LOGIC);
        beacon = new HookBeacon(address(this), DataTypes.UpgradeKind.ssAMMHook, FLAGS, LOGIC);
    }

    /// @dev A beacon proxy at a flagged address with the amplification a. Its pool is not initialized
    function _hook(uint256 a) internal returns (ssAMMHook) {
        bytes memory initialization = abi.encodeCall(IHookLogic.initialize, (abi.encode(a, COMMITMENT_LOCK)));
        deployCodeTo(
            "@openzeppelin/contracts/proxy/beacon/BeaconProxy.sol:BeaconProxy",
            abi.encode(address(beacon), initialization),
            HOOK
        );
        return ssAMMHook(HOOK);
    }

    /// @dev The invariant from the hook's public reads, which is what invariantD must equal
    function _readDOverTheReads(ssAMMHook h) internal view returns (uint256) {
        (uint256 r0, uint256 r1) = h.reserves();
        (uint256 s0, uint256 s1) = h.wadScales();
        return ssAMMMath.readD(r0 * s0, r1 * s1, h.amplification());
    }

    /// @dev shape picks the region: any words, an empty or one-sided pool, a pool the factory could admit, or a
    /// badly skewed one
    /// forge-config: pr.fuzz.runs = 1024
    /// forge-config: ci.fuzz.runs = 2048
    function test_fuzz_invariantD_equalsReadDOverThePublicReads(
        uint256 a,
        uint64 s0,
        uint64 s1,
        uint128 r0,
        uint128 r1,
        uint256 shape
    ) public {
        shape %= 6;
        // initialize refuses a zero amplification and one above uint64.
        a = bound(a, 1, type(uint64).max);
        if (shape == 1) r0 = 0;
        if (shape == 2) r1 = 0;
        if (shape == 3) (r0, r1) = (0, 0);
        if (shape >= 4) {
            a = bound(a, 1, MAX_A - 1);
            (s0, s1) = (SCALE_18DP, SCALE_6DP);
            r0 = uint128(bound(r0, 1, 1e30));
            r1 = uint128(bound(r1, 1, 1e18));
        }
        if (shape == 5) r1 = uint128(bound(r1, 1, 1e6));
        ssAMMHook h = _hook(a);
        ssAMMSlots.store(h, s0, s1, r0, r1);

        uint256 got = h.invariantD();

        assertEq(got, _readDOverTheReads(h), "the same invariant");
        if (r0 == 0 || r1 == 0 || s0 == 0 || s1 == 0) assertEq(got, 0, "an empty or one-sided pool reads zero");
        assertLe(got, uint256(r0) * s0 + uint256(r1) * s1, "never above the sum of the reserves");
    }

    function test_fuzz_invariantD_equalReservesReadTwiceOne(uint256 a, uint128 r) public {
        ssAMMHook h = _hook(bound(a, 1, type(uint64).max));
        ssAMMSlots.store(h, SCALE_18DP, SCALE_18DP, r, r);
        assertEq(h.invariantD(), 2 * uint256(r), "2x");
    }

    function test_invariantD_isZeroForAnEmptyOrOneSidedPool() public {
        ssAMMHook h = _hook(SSAMM_A);
        assertEq(h.invariantD(), 0, "before the pool is initialized");
        ssAMMSlots.store(h, SCALE_18DP, SCALE_6DP, 0, 0);
        assertEq(h.invariantD(), 0, "empty");
        ssAMMSlots.store(h, SCALE_18DP, SCALE_6DP, 5e18, 0);
        assertEq(h.invariantD(), 0, "only currency0");
        ssAMMSlots.store(h, SCALE_18DP, SCALE_6DP, 0, 5e6);
        assertEq(h.invariantD(), 0, "only currency1");
    }

    /// @dev A skew of a billion to one, which the solver cannot settle in key order at this amplification
    function test_invariantD_readsTheReverseOrderWhenOnlyItSettles() public {
        uint128 r0 = 1e27;
        uint128 r1 = 1e6;
        (bool keyOk,) = ssAMMMath.tryD(r0, uint256(r1) * SCALE_6DP, SSAMM_A);
        (bool reverseOk, uint256 dReverse) = ssAMMMath.tryD(uint256(r1) * SCALE_6DP, r0, SSAMM_A);
        assertFalse(keyOk, "not vacuous: key order does not settle");
        assertTrue(reverseOk, "and reverse order does");

        ssAMMHook h = _hook(SSAMM_A);
        ssAMMSlots.store(h, SCALE_18DP, SCALE_6DP, r0, r1);
        assertEq(h.invariantD(), dReverse, "the reverse order's invariant");
    }

    /// @dev The largest amplification with the largest reserves and scales overflows the solver in both orders
    function test_invariantD_readsTheSumWhenNeitherOrderSettles() public {
        ssAMMHook h = _hook(type(uint64).max);
        ssAMMSlots.store(h, type(uint64).max, type(uint64).max, type(uint128).max, 1);
        assertEq(h.invariantD(), (uint256(type(uint128).max) + 1) * type(uint64).max, "the sum of the largest reserve");
    }
}
