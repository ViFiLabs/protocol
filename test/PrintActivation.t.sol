// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {Errors} from "src/utils/Errors.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice Publishes an older genuine reading, trades through the core, and publishes the newer genuine
/// reading, all in one transaction
contract SelectivePublisher is TestSwapper {
    constructor(address _poolManager, address _metaVifi) TestSwapper(_poolManager, _metaVifi) {}

    /// @notice Round-trips through expansion and contraction between the two publications
    function roundTrip(OracleZk zk, bytes32 id, bytes calldata older, bytes calldata newer, uint256 size)
        external
        returns (uint256 usdcOut)
    {
        zk.publishRate(id, older);
        uint256 ftOut = expand(id, -int256(size), address(this));
        usdcOut = contract_(id, -int256(ftOut), address(this));
        zk.publishRate(id, newer);
    }

    /// @notice Buys rwaFiat with USDC through expansion and the ssAMM between the two publications
    function buyFiat(OracleZk zk, bytes32 id, bytes calldata older, bytes calldata newer, TestSwapper r, uint256 size)
        external
        returns (uint256 fiatOut)
    {
        zk.publishRate(id, older);
        IERC20(Addresses.USDC).approve(address(r), size);
        fiatOut = r.usdcToFiat(id, size, 0, address(this));
        zk.publishRate(id, newer);
    }
}

/// @notice A holder of two genuine readings cannot make the older one price a trade inside its own
/// transaction. Each accepted print waits the gate's activation delay, so a trade between the two
/// publications prices at the live rate, exactly as it does when the newer reading is published first.
/// @dev The currency charges gamma = 20 bps, the launch fee, with a fee-free ssAMM, the case most
/// favourable to the publisher. The OTC desk is off.
contract PrintActivationTest is ForkFixture {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;
    /// @dev 20 bps, the launch entry fee.
    uint256 internal constant GAMMA_20BPS = 0.002e18;
    /// @dev The audit report's best round-trip size for a high reading, used for both directions.
    uint256 internal constant SIZE = 20_000e6;

    MetaVifi internal meta;
    TestSwapper internal router;
    OracleZk internal zk;
    bytes32 internal id;
    uint256 internal anchor;
    uint32 internal t0;
    bytes internal newer;

    function setUp() public override {
        super.setUp();
        address rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        meta.setVault(lp);
        fundUSDC(lp, 200_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), type(uint256).max);
        meta.putFloat(200_000e6);
        vm.stopPrank();
        ssAMMHook hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA_20BPS,
                thetaMin: THETA_MIN,
                alphaBps: 10_000,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
        _bindTestWitness(id);
        zk = OracleZk(oracleGate.zk());
        anchor = oracleGate.rate(id);
        t0 = uint32(vm.getBlockTimestamp());
        vm.warp(t0 + 10);
        // The newer genuine reading: back at the anchor, signed after the older one.
        newer = _testRateProof(id, anchor + 1, t0 + 5);
    }

    /// @dev Readings 0.2% (the audit report's dip), 1%, 5% and 10% below the anchor, then the newer one back
    /// at it: the round trip between them pays exactly what it pays when the newer reading lands first,
    /// and never more than it put in.
    function test_publishRate_aRoundTripAtASupersededLowPrintGainsNothing() public {
        _assertRoundTripsGainNothing([int256(-20), -100, -500, -1_000]);
    }

    /// @dev Readings 1%, 2%, 5% and 10% (the band's edge) above the anchor, then the newer one back at it.
    function test_publishRate_aRoundTripAtASupersededHighPrintGainsNothing() public {
        _assertRoundTripsGainNothing([int256(100), 200, 500, 1_000]);
    }

    /// @dev The audit report's main payoff: buying the Guarantors' rwaFiat through expansion and the ssAMM
    /// at a high reading. The publisher buys exactly what the latest-first order buys, at 5% and at the 10%
    /// band edge, across sizes up to past the book's depth.
    function test_publishRate_anSsammBuyAtASupersededHighPrintGainsNothing() public {
        uint256[2] memory bumpsBps = [uint256(500), 1_000];
        uint256[3] memory sizes = [uint256(5_000e6), 9_000e6, 20_000e6];
        for (uint256 b = 0; b < bumpsBps.length; b++) {
            bytes memory older = _testRateProof(id, anchor * (10_000 + bumpsBps[b]) / 10_000, t0 + 1);
            for (uint256 i = 0; i < sizes.length; i++) {
                uint256 snapshot = vm.snapshotState();
                uint256 honest = _honestBuyFiat(sizes[i]);
                uint256 selected = _selectedBuyFiat(older, sizes[i]);
                assertEq(selected, honest, "the older print buys no extra rwaFiat");
                assertEq(oracleGate.rate(id), anchor, "the live rate never moved inside the transaction");
                vm.revertToState(snapshot);
            }
        }
    }

    /// @dev A 40% source step is refused by the gate after an accepted 5% print. Once the
    /// accepted rate ages out, the same round trip must keep its funding rate.
    function test_staleFunding_afterRejectedLargeStepKeepsTheAcceptedRate() public {
        uint256 acceptedRate = anchor * 105 / 100;
        zk.publishRate(id, _testRateProof(id, acceptedRate, t0 + 1));
        vm.warp(uint256(t0) + 10 + oracleGate.ACTIVATION_DELAY());
        assertEq(oracleGate.rate(id), acceptedRate);

        zk.publishRate(id, _testRateProof(id, anchor * 140 / 100, uint32(block.timestamp)));
        assertEq(oracleGate.rate(id), acceptedRate, "the large step is refused by the gate");
        assertEq(oracleGate.currencyState(id).pendingRate, 0, "no large print waits for activation");
        assertEq(oracleGate.lastAcceptedPublishedAt(id), t0 + 1, "the large print was not accepted");

        uint256 snapshot = vm.snapshotState();
        uint256 freshOut = _settledRoundTrip(10_000e6);
        vm.revertToState(snapshot);
        vm.warp(block.timestamp + 3 days + 1);
        assertTrue(oracleGate.isStale(id));
        uint256 staleOut = _settledRoundTrip(10_000e6);
        emit log_named_uint("rejected step fresh USDC out (6d)", freshOut);
        emit log_named_uint("rejected step stale USDC out (6d)", staleOut);
        assertEq(staleOut, freshOut);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _assertRoundTripsGainNothing(int256[4] memory movesBps) internal {
        for (uint256 i = 0; i < movesBps.length; i++) {
            uint256 older = uint256(int256(anchor) * (10_000 + movesBps[i]) / 10_000);
            bytes memory olderProof = _testRateProof(id, older, t0 + 1);
            uint256 snapshot = vm.snapshotState();
            uint256 honest = _honestRoundTrip(SIZE);
            uint256 selected = _selectedRoundTrip(olderProof, SIZE);
            assertEq(selected, honest, "the older print does not price the publisher's trade");
            assertLe(selected, SIZE, "the round trip gains nothing");
            assertEq(oracleGate.rate(id), anchor, "the live rate never moved inside the transaction");
            _assertNewerWins(olderProof);
            vm.revertToState(snapshot);
        }
    }

    /// @dev Runs an expansion and contraction at the gate's served rate.
    function _settledRoundTrip(uint256 size) internal returns (uint256 usdcOut) {
        fundUSDC(address(router), size);
        uint256 ftOut = router.expansion(id, size, address(router));
        usdcOut = router.contraction(id, ftOut, address(router));
    }

    /// @dev Latest first: the newer reading is published, then the same round trip runs. Reverted after.
    function _honestRoundTrip(uint256 size) internal returns (uint256 usdcOut) {
        uint256 snapshot = vm.snapshotState();
        zk.publishRate(id, newer);
        fundUSDC(address(router), size);
        uint256 ftOut = router.expansion(id, size, address(router));
        usdcOut = router.contraction(id, ftOut, address(router));
        vm.revertToState(snapshot);
    }

    function _selectedRoundTrip(bytes memory older, uint256 size) internal returns (uint256 usdcOut) {
        SelectivePublisher attacker = new SelectivePublisher(Addresses.POOL_MANAGER, address(meta));
        fundUSDC(address(attacker), size);
        usdcOut = attacker.roundTrip(zk, id, older, newer, size);
        assertEq(IERC20(address(meta.currency(id).ft)).balanceOf(address(attacker)), 0, "the attacker is flat FT");
    }

    function _honestBuyFiat(uint256 size) internal returns (uint256 fiatOut) {
        uint256 snapshot = vm.snapshotState();
        zk.publishRate(id, newer);
        fundUSDC(address(this), size);
        IERC20(Addresses.USDC).approve(address(router), size);
        fiatOut = router.usdcToFiat(id, size, 0, address(this));
        vm.revertToState(snapshot);
    }

    function _selectedBuyFiat(bytes memory older, uint256 size) internal returns (uint256 fiatOut) {
        SelectivePublisher attacker = new SelectivePublisher(Addresses.POOL_MANAGER, address(meta));
        fundUSDC(address(attacker), size);
        fiatOut = attacker.buyFiat(zk, id, older, newer, router, size);
    }

    /// @dev After the selected order, the newer reading is the pending print and goes live at the first
    /// deadline; the older reading can never be published again.
    function _assertNewerWins(bytes memory older) internal {
        assertEq(oracleGate.currencyState(id).pendingRate, anchor + 1, "the newer reading replaced the older one");
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofNotNewer.selector, t0 + 1, t0 + 5));
        zk.publishRate(id, older);
        vm.warp(uint256(t0) + 10 + oracleGate.ACTIVATION_DELAY());
        assertEq(oracleGate.rate(id), anchor + 1, "the newer reading goes live at the first deadline");
    }
}
