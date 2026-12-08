// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {ControlledRateSource} from "test/Factory.t.sol";
import {MetaVifiHarness} from "test/MetaVifiHarness.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {TestSwapper, CoreCaller} from "test/TestSwapper.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice Base fork regression for the funding rate while a reference rate is stale.
/// @dev The controlled source holds the same accepted rate in fresh and stale runs. It isolates
/// the mint rule; a rejected OracleGate print is outside this fixture. Gamma is 20 bps.
contract StaleFundingTest is ForkFixture {
    MetaVifiHarness internal meta;
    ViFiFactory internal factory;
    TestSwapper internal router;
    CoreCaller internal caller;
    ssAMMHook internal hook;
    ControlledRateSource internal src;

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant GENESIS_HUB = 50_000e6;
    uint256 internal constant INITIAL_RATE = 1_000e18;
    uint256 internal constant STREET = 1_150;
    uint256 internal constant GAMMA_20_BPS = 2e15;
    uint256 internal constant TAU_STALE = 72 hours;

    bytes32 internal id;
    address internal trader;
    uint256 internal admittedAt;

    function setUp() public override {
        super.setUp();
        src = new ControlledRateSource("CTL", INITIAL_RATE);
        meta = _deployGovernedHarness(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        caller = new CoreCaller(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        factory = _deployFactory(meta, address(src));
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        trader = makeAddr("trader");
    }

    function _boot() internal {
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), GENESIS_FLOAT);
        meta.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        hook = _deployHookFor(1_000);
        ViFiFactory.CurrencyParams memory p;
        p.currencyName = "CTL";
        p.rwaFiat = Addresses.CNGN;
        p.rateSource = address(src);
        p.issuer = issuer;
        p.provision = PROVISION;
        p.premium = 50e18;
        p.buffer = 0.5e18;
        p.gamma = GAMMA_20_BPS;
        p.thetaMin = THETA_MIN;
        p.alphaBps = ALPHA_BPS;
        p.ssammA = 1_000;
        p.ssammFee = 0;
        p.ssammHook = address(hook);
        p.varqHook = address(_deployVARQHookFor());
        p.vpammFee = 0;
        p.vpammTickSpacing = 60;
        id = _admit(p);
        meta.pushToHub(id, GENESIS_HUB);
        admittedAt = block.timestamp;
    }

    function _ageRate(uint256 rate) internal {
        src.setRate(rate);
        vm.warp(admittedAt + TAU_STALE + 1 hours);
    }

    /// @dev Expansion of USDC into FT, then contraction of all FT, returning USDC 6d.
    function trip(uint256 usdcIn) external returns (uint256 received) {
        uint256 before = IERC20(Addresses.USDC).balanceOf(trader);
        fundUSDC(address(router), usdcIn);
        uint256 ftOut = router.expansion(id, usdcIn, address(router));
        router.contraction(id, ftOut, trader);
        received = IERC20(Addresses.USDC).balanceOf(trader) - before;
    }

    /// @dev RwaFiat sourced outside ViFi, swapped through ssAMM and exited without minting.
    function pass(uint256 usd) external returns (uint256 out) {
        uint256 cngn = usd * STREET;
        deal(Addresses.CNGN, trader, cngn);
        vm.startPrank(trader);
        IERC20(Addresses.CNGN).approve(address(router), cngn);
        out = router.fiatToUsdc(id, cngn, 0, trader);
        vm.stopPrank();
    }

    function _compareTrip(uint256 rate) internal {
        _boot();
        _ageRate(rate);
        uint256 snapshot = vm.snapshotState();
        uint256 freshOut = this.trip(10_000e6);
        vm.revertToState(snapshot);
        src.setStale(true);
        uint256 staleOut = this.trip(10_000e6);
        emit log_named_uint("fresh USDC out (6d)", freshOut);
        emit log_named_uint("stale USDC out (6d)", staleOut);
        assertLe(staleOut, freshOut, "staleness cannot increase the round-trip payout");
    }

    function test_fork_staleRoundTripDoesNotExceedFresh() public {
        _compareTrip(1_050e18);
    }

    function test_fork_staleRoundTripAfterLargeRateStepDoesNotExceedFresh() public {
        _compareTrip(1_400e18);
    }

    function test_fork_outsideFiatSsammExitDoesNotDependOnStaleness() public {
        _boot();
        _ageRate(1_050e18);
        uint256 snapshot = vm.snapshotState();
        uint256 freshOut = this.pass(5_000e6);
        vm.revertToState(snapshot);
        src.setStale(true);
        uint256 staleOut = this.pass(5_000e6);
        emit log_named_uint("outside fiat fresh USDC out (6d)", freshOut);
        emit log_named_uint("outside fiat stale USDC out (6d)", staleOut);
        assertEq(staleOut, freshOut);
    }

    function _exactOutMeasure() external returns (uint256 usdcIn, uint256 ftOut, uint256 headroomAfter) {
        fundUSDC(address(caller), 200_000e6);
        (usdcIn, ftOut) = caller.expandIO(id, int256(5_000_000e18), trader);
        headroomAfter = _cU(meta, id);
    }

    function test_fork_staleSubsidyAndExactOutMatchFresh() public {
        _boot();
        _ageRate(800e18);
        uint256 snapshot = vm.snapshotState();
        (uint256 freshIn, uint256 freshFt, uint256 freshHeadroom) = this._exactOutMeasure();
        vm.revertToState(snapshot);
        src.setStale(true);
        (uint256 staleIn, uint256 staleFt, uint256 staleHeadroom) = this._exactOutMeasure();
        emit log_named_uint("exact-out fresh USDC in (6d)", freshIn);
        emit log_named_uint("exact-out stale USDC in (6d)", staleIn);
        emit log_named_uint("exact-out FT out (18d)", staleFt);
        emit log_named_uint("exact-out remaining headroom (6d)", staleHeadroom);
        assertEq(staleIn, freshIn, "exact-out input");
        assertEq(staleFt, freshFt, "exact-out output");
        assertEq(staleHeadroom, freshHeadroom, "headroom charge");
        assertGt(staleHeadroom, 0);
        meta.navL();
    }
}
