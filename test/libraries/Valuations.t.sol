// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Test, stdError} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {VARQ} from "src/libraries/VARQ.sol";
import {Dollars} from "src/utils/Money.sol";
import {Errors} from "src/utils/Errors.sol";
import {NavHarness} from "test/utils/NavHarness.sol";
import {MockToken} from "test/utils/TokenMocks.sol";

/// @notice NAV tests at the real core boundary: exact unit vectors, booked
/// versus live balances, neutral ledger reclassifications, the claimant
/// partition, and gas growth over the append-only registry.
contract ValuationsTest is Test {
    uint256 internal constant WAD = 1e18;
    bytes32 internal constant CCY = keccak256("TTD.v1");

    NavHarness internal core;

    function setUp() public {
        core = new NavHarness();
    }

    function _register(bytes32 ccy, NavHarness.VfeNavState memory state) internal {
        core.seedVfeNav(ccy, state);
        core.appendCurrencyId(ccy);
    }

    function _exactState() internal pure returns (NavHarness.VfeNavState memory state) {
        state.sU = 105e18;
        state.sR = 100e18;
        state.sF = 100e18;
        state.xR = 100e18;
        state.yF = 100e18;
        state.zF = 20e18;
        state.zR = 20e18;
        state.qU = 2e18;
        state.hU = 3e18;
    }

    /// @dev CM Example 6: P_R = 26, rho = 2, D = 28. Its four marks
    /// floor to 82.142857142857142855 USD, three wei below the rational sum.
    function _exampleSix() internal pure returns (NavHarness.VfeNavState memory state) {
        state.sU = 105e18;
        state.sR = 100e18;
        state.sF = 2_600e18;
        state.xR = 500e18;
        state.yF = 1_000e18;
        state.wF = 500e18;
        state.zF = 100e18;
        state.zR = 100e18;
        state.eU = 111e18;
        state.qU = 2e18;
        state.bU = 1e18;
        state.hU = 3e18;
    }

    function _invariantState() internal pure returns (NavHarness.VfeNavState memory state) {
        state.sU = 100e18;
        state.sR = 100e18;
        state.sF = 100e18;
        state.xR = 80e18;
        state.yF = 80e18;
        state.zF = 20e18;
        state.zR = 20e18;
        state.eU = 110e18;
        state.qU = 2e18;
        state.bU = 3e18;
        state.hU = 5e18;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    NAV boundary vectors                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_nav_emptyProtocolReturnsFloat() public {
        core.seedFloat(7e18);
        assertEq(Dollars.unwrap(core.nav()), 7e18);
    }

    function test_nav_knownLedgerPins18DecimalUnit() public {
        core.seedFloat(10e18);
        _register(CCY, _exactState());

        // C_U = 5, USD buckets = 10, marks = 120, float = 10.
        assertEq(Dollars.unwrap(IViFiCore(address(core)).nav()), 140e18);
    }

    function test_nav_aggregatesEveryRegisteredCurrency() public {
        core.seedFloat(11e18);
        NavHarness.VfeNavState memory first = _exactState();
        NavHarness.VfeNavState memory second = _exactState();
        second.qU = 7e18;
        _register(keccak256("TTD.v1"), first);
        _register(keccak256("JPY.v1"), second);

        // first NAV_LP = 130, second = 135, singleton float = 11.
        assertEq(Dollars.unwrap(core.nav()), 276e18);
    }

    function test_nav_ignoresDirectTokenDonation() public {
        core.seedFloat(10e18);
        _register(CCY, _exactState());
        uint256 beforeDonation = Dollars.unwrap(core.nav());

        MockToken usdc = new MockToken("USD Coin", "USDC", 6);
        usdc.mint(address(this), 1_000_000e6);
        assertTrue(usdc.transfer(address(core), 1_000_000e6), "donation transfer");

        assertEq(usdc.balanceOf(address(core)), 1_000_000e6, "donation arrived");
        assertEq(Dollars.unwrap(core.nav()), beforeDonation, "live balance leaked into booked NAV");
    }

    function test_nav_ignoresNativeBalance() public {
        core.seedFloat(10e18);
        _register(CCY, _exactState());
        uint256 beforeDonation = Dollars.unwrap(core.nav());

        vm.deal(address(core), 10 ether);

        assertEq(address(core).balance, 10 ether, "native balance forced in");
        assertEq(Dollars.unwrap(core.nav()), beforeDonation, "native balance leaked into booked NAV");
    }

    function test_nav_ignoresAycPositionBalance() public {
        core.seedFloat(10e18);
        _register(CCY, _exactState());
        uint256 beforeAyc = Dollars.unwrap(core.nav());

        core.seedAycBalance(address(0xA7C), 1_000_000e18);

        assertEq(Dollars.unwrap(core.nav()), beforeAyc, "AYC double-counted after its mark was booked");
    }

    function test_nav_ignoresManagerTreasuryClaim() public {
        core.seedFloat(10e18);
        _register(CCY, _exactState());
        uint256 beforeTreasury = Dollars.unwrap(core.nav());

        core.seedManagerTreasury(1_000_000e18);

        assertEq(Dollars.unwrap(core.nav()), beforeTreasury, "T_U manager claim leaked into Vault NAV");
    }

    /// @dev A drained pool is a live P8 resting state, not an absent VFE. Rho
    /// takes its zero continuation, so D collapses to P_R and the parked fiat
    /// still marks; W_F stays out as a senior claim. The state is I2/I3-exact,
    /// which the deleted boundary branch used to require before it would price
    /// anything at all.
    function test_nav_emptyPoolMarksTheParkedFiatAtItsRedemptionPrice() public {
        NavHarness.VfeNavState memory state;
        state.sU = 105e18;
        state.sR = 100e18;
        state.sF = 100e18;
        state.zR = 100e18; // I3: the pool drained flat, all R parked
        state.zF = 20e18;
        state.wF = 80e18; // I2: S_F = W_F + Y_F + Z_F
        state.qU = 2e18;
        state.hU = 3e18;
        _register(CCY, state);

        // Buckets 2 + (105 - 100) + 3 = 10, plus Z_F marked at P_R = 1.
        assertEq(core.navLPOf(CCY), 30e18);
        assertEq(Dollars.unwrap(core.nav()), 30e18);
    }

    function test_nav_zeroRedemptionSupplyReturnsBucketSum() public {
        NavHarness.VfeNavState memory state = _exactState();
        state.sU = 10e18;
        state.sR = 0;
        _register(CCY, state);

        assertEq(core.navLPOf(CCY), 15e18);
    }

    /// @dev Only an empty supply has no denominator. An empty pool has one:
    /// `rho -> 0` leaves `D = P_R`, which is the single reading `denominator`,
    /// `navLP` and I5 now share at the boundary.
    function test_denominator_emptyPoolCollapsesToRedemptionPrice() public {
        NavHarness.VfeNavState memory state = _exactState();
        state.xR = 0;
        core.seedVfeNav(CCY, state);
        assertEq(core.denominatorOf(CCY), 1e18, "zero X_R: D = P_R");

        state.xR = 100e18;
        state.sR = 0;
        core.seedVfeNav(CCY, state);
        assertEq(core.denominatorOf(CCY), 0, "zero S_R");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Definition 4 arithmetic                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_denominator_cmExampleTwo() public {
        core.seedVfeNav(CCY, _exampleSix());
        assertEq(core.denominatorOf(CCY), 28e18);
    }

    function test_navLP_cmExampleSixDifferentialFixture() public {
        core.seedVfeNav(CCY, _exampleSix());
        assertEq(core.navLPOf(CCY), 92_142_857_142_857_142_855);
    }

    function test_navLP_subUnitFractionalRatesRetainWadPrecision() public {
        NavHarness.VfeNavState memory state;
        state.sU = 3e18;
        state.sR = 3e18;
        state.sF = 1e18;
        state.xR = 2e18;
        state.yF = 1e18;
        state.zF = 5e18;
        state.zR = 7e18;
        core.seedVfeNav(CCY, state);

        assertEq(core.denominatorOf(CCY), 833_333_333_333_333_333);
        // Independent denominator floors put this three wei above the exact
        // 12.6e18 rational mark; pin that specified integer behavior.
        assertEq(core.navLPOf(CCY), 12_600_000_000_000_000_003);
    }

    function test_navLP_largeSuppliesAvoidTripleProductOverflow() public {
        NavHarness.VfeNavState memory state;
        state.sU = 1e40;
        state.sR = 1e40;
        state.sF = 1e40;
        state.xR = 1e40;
        state.yF = 1e40;
        state.zF = 1e40;
        state.zR = 1e40;
        core.seedVfeNav(CCY, state);

        assertEq(core.denominatorOf(CCY), 2e18);
        assertEq(core.navLPOf(CCY), 2e40);
    }

    function test_navLP_groupedMarks_cmExampleWithinFloorTolerance() public {
        NavHarness.VfeNavState memory state = _exampleSix();
        core.seedVfeNav(CCY, state);

        uint256 d = core.denominatorOf(CCY);
        uint256 rho = Math.mulDiv(state.yF, WAD, state.xR);
        uint256 groupedNumerator = state.yF + state.zF + Math.mulDiv(state.xR + state.zR, rho, WAD);
        uint256 groupedMarks = Math.mulDiv(groupedNumerator, WAD, d);
        uint256 individualMarks = core.navLPOf(CCY) - 10e18;

        assertApproxEqAbs(individualMarks, groupedMarks, 3, "independent floors exceeded four-mark tolerance");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Claimant partition                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_navLP_propositionEight_cmExampleWithinFloorTolerance() public {
        NavHarness.VfeNavState memory state = _exampleSix();
        core.seedVfeNav(CCY, state);

        uint256 vFWF = Math.mulDiv(state.wF, WAD, core.denominatorOf(CCY));
        uint256 partition = core.navLPOf(CCY) + state.bU + vFWF;

        assertApproxEqAbs(partition, state.eU, 3, "Vault, Beta, and Fiat claims do not partition E_U");
    }

    /// @dev Exact rational reference over whole-token bounded states. Flooring
    /// P_R and rho can move the integer result in either direction; the bound
    /// accounts for at most two denominator wei on V_F, one ratio wei on V_R,
    /// the five independent mark floors, and the exact aggregate's own floor.
    function test_fuzz_navLP_propositionEightWithinDerivedFloorTolerance(
        uint256 sRUnits,
        uint256 sFUnits,
        uint256 xRUnits,
        uint256 yFUnits,
        uint256 zFUnits,
        uint256 zRUnits,
        uint256 wFUnits
    ) public {
        sRUnits = bound(sRUnits, 1, 1_000_000);
        sFUnits = bound(sFUnits, 1, 1_000_000);
        xRUnits = bound(xRUnits, 1, 1_000_000);
        yFUnits = bound(yFUnits, 1, 1_000_000);
        zFUnits = bound(zFUnits, 0, 1_000_000);
        zRUnits = bound(zRUnits, 0, 1_000_000);
        wFUnits = bound(wFUnits, 0, 1_000_000);

        NavHarness.VfeNavState memory state;
        state.sR = sRUnits * WAD;
        state.sU = state.sR + 3e18;
        state.sF = sFUnits * WAD;
        state.xR = xRUnits * WAD;
        state.yF = yFUnits * WAD;
        state.zF = zFUnits * WAD;
        state.zR = zRUnits * WAD;
        state.wF = wFUnits * WAD;
        state.qU = 2e18;
        state.bU = 7e18;
        state.hU = 5e18;

        uint256 cross = sFUnits * xRUnits + yFUnits * sRUnits;
        uint256 fiatTotalUnits = yFUnits + zFUnits + wFUnits;
        uint256 rTotalUnits = xRUnits + zRUnits;
        uint256 exactNumeratorUnits = fiatTotalUnits * sRUnits * xRUnits + rTotalUnits * yFUnits * sRUnits;
        uint256 exactMarks = Math.mulDiv(exactNumeratorUnits, WAD, cross);
        state.eU = 17e18 + exactMarks;
        core.seedVfeNav(CCY, state);

        uint256 d = core.denominatorOf(CCY);
        uint256 partition = core.navLPOf(CCY) + state.bU + Math.mulDiv(state.wF, WAD, d);
        uint256 fiatTotal = fiatTotalUnits * WAD;
        uint256 rTotal = rTotalUnits * WAD;
        uint256 tolerance = Math.ceilDiv(2 * fiatTotal * WAD, d * d) + Math.ceilDiv(rTotal, d) + 6;

        assertApproxEqAbs(partition, state.eU, tolerance, "Proposition 8 exceeded derived integer tolerance");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                Neutral reclassification                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_fuzz_nav_neutralAcrossFloatAndBucketPassages(uint256 amount) public {
        amount = bound(amount, 0, 100e18);
        NavHarness.VfeNavState memory state = _exactState();
        state.hU = 200e18;
        core.seedFloat(200e18);
        _register(CCY, state);
        uint256 initial = Dollars.unwrap(core.nav());

        // FloatToHub
        core.seedFloat(200e18 - amount);
        state.hU = 200e18 + amount;
        core.seedVfeNav(CCY, state);
        assertEq(Dollars.unwrap(core.nav()), initial);

        // HubToFloat
        core.seedFloat(200e18);
        state.hU = 200e18;
        core.seedVfeNav(CCY, state);
        assertEq(Dollars.unwrap(core.nav()), initial);

        // HubToHeadroom: C_U rises through S_U by exactly what H_U releases.
        state.hU = 200e18 - amount;
        state.sU = 105e18 + amount;
        core.seedVfeNav(CCY, state);
        assertEq(Dollars.unwrap(core.nav()), initial);
    }

    function test_fuzz_nav_neutralAcrossVentReserveReclassification(uint256 rAmount) public {
        rAmount = bound(rAmount, 0, 50e18);
        NavHarness.VfeNavState memory state;
        state.sU = 100e18;
        state.sR = 100e18;
        state.sF = 100e18;
        state.xR = 100e18;
        state.yF = 200e18;
        state.zF = 100e18;
        state.zR = 50e18;
        _register(CCY, state);
        uint256 initial = Dollars.unwrap(core.nav());

        // Move a rho-matched pair between the pool and parked books. Totals
        // and rho stay fixed, so the four marked terms are reclassified only.
        state.xR -= rAmount;
        state.yF -= 2 * rAmount;
        state.zR += rAmount;
        state.zF += 2 * rAmount;
        core.seedVfeNav(CCY, state);

        assertApproxEqAbs(
            Dollars.unwrap(core.nav()), initial, 3, "reserve reclassification exceeded four-mark floor tolerance"
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Invariant Checks                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_check_acceptsFullyParkedP7Boundary() public {
        NavHarness.VfeNavState memory state;
        state.sU = 105e18;
        state.sR = 100e18;
        state.sF = 1800e18;
        state.wF = 500e18;
        state.wTknF = 500e18;
        state.zF = 1300e18;
        state.zR = 100e18;
        state.eU = 105e18;
        core.seedVfeNav(CCY, state);

        core.checkpoint(CCY);

        // At X_R == 0 the denominator is P_R, and W_F stays a senior claim, so
        // NAV_LP books (S_U - S_R) plus the junior fiat legs only: 5 + 1300/18.
        assertEq(core.navLPOf(CCY), 77_222_222_222_222_222_222, "fully parked marks were dropped");

        // CM Prop. 8 at the boundary. `denominatorOf` reads zero with no pool,
        // so the senior fiat mark is taken against P_R directly.
        uint256 pR = Math.mulDiv(state.sF, WAD, state.sR);
        uint256 partition = core.navLPOf(CCY) + state.bU + Math.mulDiv(state.wF, WAD, pR);
        assertApproxEqAbs(partition, state.eU, 3, "Vault, Beta, and Fiat claims do not partition E_U");
    }

    /// @dev Raw seeding is deliberate here: the checkpoint exists to detect
    /// impossible states, so a seeded violation is the only negative control
    /// for a branch that correct protocol writers must never reach.
    function test_check_revertsOnI1EscrowMismatch() public {
        NavHarness.VfeNavState memory state = _invariantState();
        state.eU = 109e18;
        core.seedVfeNav(CCY, state);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__I1EscrowMismatch.selector, CCY, 109e18, 110e18));
        core.checkpoint(CCY);
    }

    function test_check_panicsOnConservationSumOverflow() public {
        NavHarness.VfeNavState memory state;
        state.sU = type(uint256).max;
        state.qU = 1;
        core.seedVfeNav(CCY, state);

        vm.expectRevert(stdError.arithmeticError);
        core.checkpoint(CCY);
    }

    function test_check_revertsOnI2FiatConservation() public {
        NavHarness.VfeNavState memory state = _invariantState();
        state.sF = 99e18;
        core.seedVfeNav(CCY, state);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__I2FiatConservation.selector, CCY, 99e18, 100e18));
        core.checkpoint(CCY);
    }

    function test_check_revertsOnI3RedemptionLocation() public {
        NavHarness.VfeNavState memory state = _invariantState();
        state.zR = 19e18;
        core.seedVfeNav(CCY, state);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__I3RedemptionLocation.selector, CCY, 100e18, 99e18));
        core.checkpoint(CCY);
    }

    function test_check_revertsOnI4NegativeHeadroom() public {
        NavHarness.VfeNavState memory state = _invariantState();
        state.sU = 99e18;
        state.eU = 109e18;
        core.seedVfeNav(CCY, state);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__I4HeadroomNegative.selector, CCY, 99e18, 100e18));
        core.checkpoint(CCY);
    }

    function test_check_revertsOnI5UnrepresentableCoverage() public {
        NavHarness.VfeNavState memory state;
        state.sU = 2e18;
        state.sR = 2e18;
        state.sF = 1;
        state.xR = 2e18;
        state.yF = 1;
        state.eU = 2e18;
        core.seedVfeNav(CCY, state);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__I5CoverageDrift.selector, CCY, 0, 2e18, 0));
        core.checkpoint(CCY);
    }

    function test_check_revertsOnI5MissingReserveLeg() public {
        NavHarness.VfeNavState memory state;
        state.sU = 2e18;
        state.sR = 2e18;
        state.zR = 2e18;
        state.eU = 2e18;
        core.seedVfeNav(CCY, state);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__I5CoverageDrift.selector, CCY, 0, 2e18, 0));
        core.checkpoint(CCY);
    }

    function test_check_revertsOnI5StrandedFiatAtZeroRedemptionSupply() public {
        NavHarness.VfeNavState memory state;
        state.sF = 1e18;
        state.wF = 1e18;
        state.wTknF = 1e18;
        core.seedVfeNav(CCY, state);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__I5CoverageDrift.selector, CCY, 1e18, 0, 0));
        core.checkpoint(CCY);
    }

    function test_check_revertsOnI9ModalityMismatch() public {
        NavHarness.VfeNavState memory state = _invariantState();
        state.wTknF = 1;
        core.seedVfeNav(CCY, state);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__I9ModalityChecksum.selector, CCY, 0, 1));
        core.checkpoint(CCY);
    }

    function test_check_acceptsExactHeadroomEquality() public {
        core.seedVfeNav(CCY, _invariantState());
        core.checkpoint(CCY);
    }

    function test_check_acceptsCoverageInsideDerivedTolerance() public {
        NavHarness.VfeNavState memory state;
        state.sU = 3e18;
        state.sR = 3e18;
        state.sF = 3e18;
        state.xR = 2e18;
        state.yF = 1e18;
        state.wF = 1e18;
        state.wTknF = 1e18;
        state.zF = 1e18;
        state.zR = 1e18;
        state.eU = 3e18;
        core.seedVfeNav(CCY, state);

        core.checkpoint(CCY);
    }

    function test_fuzz_check_acceptsConservedState(
        uint256 xRUnits,
        uint256 zRUnits,
        uint256 yFUnits,
        uint256 zFUnits,
        uint256 wFUnits
    ) public {
        xRUnits = bound(xRUnits, 1, 1_000_000);
        zRUnits = bound(zRUnits, 0, 1_000_000);
        yFUnits = bound(yFUnits, 1, 1_000_000);
        zFUnits = bound(zFUnits, 0, 1_000_000);
        wFUnits = bound(wFUnits, 0, 1_000_000);

        NavHarness.VfeNavState memory state;
        state.xR = xRUnits * WAD;
        state.zR = zRUnits * WAD;
        state.sR = state.xR + state.zR;
        state.yF = yFUnits * WAD;
        state.zF = zFUnits * WAD;
        state.wF = wFUnits * WAD;
        state.wTknF = state.wF;
        state.sF = state.yF + state.zF + state.wF;
        state.sU = state.sR + 3e18;
        state.qU = 2e18;
        state.bU = 7e18;
        state.hU = 5e18;
        state.eU = state.sU + state.qU + state.bU + state.hU;
        core.seedVfeNav(CCY, state);

        core.checkpoint(CCY);
    }

    function test_check_acceptsEmptyVfe() public {
        core.checkpoint(CCY);
    }

    function test_deferredInvariantSeams_acceptUntilImplementationsLand() public view {
        core.checkGlobal();
        core.checkStableRow(CCY);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   I6 - the removal bound                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The bound: a removal must leave the pool at or above the
    /// `W_F`-service reserve it held when the removal was priced (CM Def. 8).
    function test_checkRemovalBound_acceptsAPoolStillHoldingItsServiceReserve() public {
        NavHarness.VfeNavState memory state = _exampleSix();
        uint256 pR = Math.mulDiv(state.sF, WAD, state.sR);
        uint256 requiredR = VARQ.optimalR(state.xR, state.yF, pR, state.wF);
        assertGt(requiredR, 0, "fixture has no service reserve to protect");

        core.seedVfeNav(CCY, state);
        core.checkRemovalBound(CCY, requiredR);
    }

    /// @dev The same before-image against a pool drawn one wei below it.
    function test_checkRemovalBound_revertsOnAPoolDrawnBelowTheBeforeImage() public {
        NavHarness.VfeNavState memory state = _exampleSix();
        uint256 pR = Math.mulDiv(state.sF, WAD, state.sR);
        uint256 requiredR = VARQ.optimalR(state.xR, state.yF, pR, state.wF);

        state.xR = requiredR - 1;
        core.seedVfeNav(CCY, state);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__I6RemovalBound.selector, CCY, state.xR, requiredR));
        core.checkRemovalBound(CCY, requiredR);
    }

    /// @dev Why the before-image is a parameter and not a re-read. The root is
    /// bounded by the pool it is computed on - `a - s <= 2 P_R X_R` squares to
    /// `4 Y_F P_R X_R >= 0` - so a post-state comparison is a theorem, not a
    /// check, and would pass on the very state the bound exists to reject.
    function test_checkRemovalBound_thePostStateAloneCannotWitnessTheBreach() public {
        NavHarness.VfeNavState memory state = _exampleSix();
        uint256 pR = Math.mulDiv(state.sF, WAD, state.sR);
        uint256 requiredR = VARQ.optimalR(state.xR, state.yF, pR, state.wF);

        state.xR = requiredR - 1;
        core.seedVfeNav(CCY, state);

        // Re-read on the drained pool, the root falls with it and the same
        // state passes.
        uint256 reread = VARQ.optimalR(state.xR, state.yF, pR, state.wF);
        assertLe(reread, state.xR, "the root outran its own pool");
        core.checkRemovalBound(CCY, reread);
    }

    /// @dev A removal that took nothing from the pool carries a zero
    /// before-image: the parked layer covered it, or the pool was already
    /// drained. Neither leaves anything for the bound to bind on.
    function test_checkRemovalBound_aRemovalThatSlicedNothingHasNoBound() public {
        core.seedVfeNav(CCY, _exampleSix());
        core.checkRemovalBound(CCY, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Gas                                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_nav_zeroCurrencies_gas() public {
        core.nav();
        vm.snapshotGasLastCall("nav (zero currencies)");
    }

    function test_nav_oneCurrency_gas() public {
        _register(CCY, _exactState());
        core.nav();
        vm.snapshotGasLastCall("nav (one currency)");
    }

    function test_nav_severalCurrencies_gas() public {
        NavHarness.VfeNavState memory state = _exactState();
        for (uint256 i = 0; i < 4; i++) {
            _register(bytes32(i + 1), state);
        }
        core.nav();
        vm.snapshotGasLastCall("nav (four currencies)");
    }

    function test_check_directDoor_gas() public {
        core.seedVfeNav(CCY, _invariantState());
        core.checkpoint(CCY);
        vm.snapshotGasLastCall("checkpoint (direct door, one currency)");
    }

    /// @dev I5's band cannot fire while I2 and I3 hold, and this pins that.
    ///
    /// Substituting I2 (`S_F = W_F + Y_F + Z_F`) and I3 (`S_R = X_R + Z_R`)
    /// collapses the marked sum to `(S_R * rho + S_F * WAD) / D`. Writing
    /// `S_F * WAD = P_R * S_R + r` with `r < S_R` (the floored `P_R`), and
    /// using `D = P_R + rho`, that is `(S_R * D + r) / D = S_R + r/D`. So the
    /// real drift is under `S_R / D`, minus at most the five mulDiv floors -
    /// which is exactly the band. D cancels: it divides a numerator it helped
    /// build, so its own quantization cannot move the result.
    ///
    /// The consequence is that no I2/I3-consistent state can exceed the
    /// tolerance, so a negative test for the band is not constructible through
    /// `check`. This asserts the reachable half instead: over any consistent
    /// state with a live denominator, the checkpoint passes. That is what makes
    /// the tightened band safe, since tightening risks false positives and this
    /// is the property a false positive would break.
    function test_fuzz_i5BandNeverFiresWhileI2AndI3Hold(uint256 xR, uint256 zR, uint256 yF, uint256 zF, uint256 wF)
        public
    {
        // A live denominator: both P_R and rho must survive their WAD floors.
        xR = bound(xR, 1e12, 1e30);
        zR = bound(zR, 0, 1e30);
        yF = bound(yF, 1e12, 1e30);
        zF = bound(zF, 0, 1e30);
        wF = bound(wF, 0, 1e30);

        NavHarness.VfeNavState memory st;
        st.xR = xR;
        st.zR = zR;
        st.sR = xR + zR; // I3
        st.yF = yF;
        st.zF = zF;
        st.wF = wF;
        st.wTknF = wF; // I9
        st.sF = yF + zF + wF; // I2
        st.sU = st.sR; // I4
        st.eU = st.sU; // I1
        core.seedVfeNav(CCY, st);

        core.checkpoint(CCY);
    }
}
