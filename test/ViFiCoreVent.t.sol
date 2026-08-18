// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {Valuations} from "src/libraries/Valuations.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";
import {AirlockHarness} from "test/utils/AirlockHarness.sol";
import {SettableAdapter} from "test/utils/AYCMocks.sol";
import {CoreStateDiff} from "test/utils/CoreStateDiff.sol";
import {ClearingRouter, LockHarness} from "test/utils/LockHarness.sol";
import {MockToken} from "test/utils/TokenMocks.sol";

/// @notice The core's `vent` P5 keeper entry (spec 3.7.3).
/// @dev The Airlock suite proves the row. This suite proves what the entry
/// owns: the identity gate, direct-door lock, touched checkpoint, and log.
contract ViFiCoreVentTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    bytes32 internal constant UNKNOWN_CCY = keccak256("UNKNOWN.v1");
    bytes32 internal constant OTHER_CCY = keccak256("OTHER.v1");
    address internal constant GOVERNANCE = address(0xBEEF);
    address internal constant KEEPER = address(0xCAFE);
    address internal constant PROXY = address(0xF1A7);

    uint256 internal constant WAD = 1e18;
    uint256 internal constant SR = 100e18;
    uint256 internal constant SF = 1800e18;
    uint256 internal constant XR = 100e18;
    uint256 internal constant YF = 1000e18;
    uint256 internal constant WF = 500e18;
    uint256 internal constant ZF = 300e18;
    uint256 internal constant CU = 5e18;
    uint256 internal constant RR_MAX = 1.04e18;
    uint256 internal constant EXCESS = 1e18;

    AirlockHarness internal core;

    function setUp() public {
        core = new AirlockHarness(GOVERNANCE, address(1));
        core.seedVfe(CCY, SR, SF, XR, YF, 0, ZF, WF, CU);
        core.seedParams(CCY, RR_MAX);
        core.seedProxy(CCY, PROXY);
    }

    /// @dev A stranger can call the keeper door and receives no caller-specific
    /// treatment. The event carries the one computed excess at 18d.
    function test_vent_isPermissionlessAndEmitsTheExactExcess() public {
        vm.expectEmit(true, false, false, true, address(core));
        emit IViFiCore.Vented(CCY, EXCESS);

        vm.prank(KEEPER);
        core.vent(CCY);

        (uint256 sU,,,,,,, uint256 hU,) = core.row(CCY);
        assertEq(sU, Math.mulDiv(RR_MAX, SR, WAD), "did not rest at RR_max");
        assertEq(hU, EXCESS, "hub did not receive the excess");
    }

    function test_vent_revertsForAnUnregisteredCurrency() public {
        vm.expectRevert(Errors.VFC__NotVFiat.selector);
        core.vent(UNKNOWN_CCY);
    }

    /// @dev The direct door touches this VFE and therefore exits through the
    /// real I1-I5 close assertion after the row is complete.
    function test_vent_closesTheCurrencyCheckpoint() public {
        core.checkVfe(CCY);

        core.vent(CCY);

        core.checkVfe(CCY);
    }

    /// @dev The checkpoint is reached because `vent` registers the currency in
    /// the touched set, and only a broken ledger proves it. `checkVfe` as a
    /// separate external view never observes the registration, so without this
    /// the `_touch` call could be deleted with every other test still green -
    /// leaving P5 the one S_U/H_U write path with no I1-I5 assertion behind it.
    function test_vent_registersItsCurrencyInTheTouchedSet() public {
        core.seedEscrowAggregate(CCY, 0);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__I1EscrowMismatch.selector, CCY, 0, 105e18));
        core.vent(CCY);
    }

    /// @dev A direct P5 row is local to one VFE. The unrelated registry member
    /// is an intentional negative control: touching the whole registry, as
    /// `mark` must, would make its broken checkpoint revert this call.
    function test_vent_touchesOnlyItsCurrency() public {
        core.register(CCY);
        core.seedVfe(OTHER_CCY, SR, SF, XR, YF, 0, ZF, WF, CU);
        core.seedEscrowAggregate(OTHER_CCY, 0);
        core.register(OTHER_CCY);

        core.vent(CCY);

        core.checkVfe(CCY);
    }

    /// @dev `selfLock` and an open router session are mutually exclusive. A
    /// keeper cannot enter P5 from inside the plan door.
    function test_vent_revertsInsideAnOpenSession() public {
        vm.expectRevert(Errors.VFC__AlreadyUnlocked.selector);
        core.ventWhileUnlocked(CCY);
    }

    function test_vent_gas() public {
        core.vent(CCY);
        vm.snapshotGasLastCall("ViFiCore.vent (P5)");
    }
}

/// @notice Composite P3/P4/P5 timing and griefing properties.
/// @dev Expansion uses the real unlock, settle, and mint plan. Mark and vent
/// use their real direct doors. The harness adds only missing genesis writers.
contract ViFiCoreVentSequenceTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    address internal constant PROXY = address(0xF1A7);
    address internal constant USER = address(0xA11CE);
    address internal constant KEEPER = address(0xCAFE);

    uint256 internal constant WAD = 1e18;
    uint256 internal constant SR = 100e18;
    uint256 internal constant SF = 1800e18;
    uint256 internal constant OR_EQ = 18e18;
    uint256 internal constant CU = 20e18;
    uint256 internal constant RR_MAX = 1.1e18;
    uint256 internal constant EXPANSION_IN = 1e6;

    uint8 internal constant OP_EXPANSION = 0;
    uint8 internal constant OP_MARK = 1;
    uint8 internal constant OP_VENT = 2;

    VentSequenceHarness internal core;
    ClearingRouter internal router;
    MockToken internal usdc;
    SettableAdapter internal adapter;

    function setUp() public {
        usdc = new MockToken("USD Coin", "USDC", 6);
        (core, router, adapter) = _deployFixture();
    }

    function _deployFixture()
        internal
        returns (VentSequenceHarness deployedCore, ClearingRouter deployedRouter, SettableAdapter deployedAdapter)
    {
        deployedCore = new VentSequenceHarness(address(usdc));
        deployedRouter = new ClearingRouter(deployedCore);
        deployedAdapter = new SettableAdapter(200e6);

        usdc.mint(address(deployedRouter), 1_000_000e6);
        deployedCore.seedCurrency(CCY, PROXY);
        deployedCore.seedVfe(CCY, SR, SF, SF, OR_EQ, CU, 0, 0);
        deployedCore.seedParams(CCY, RR_MAX);
        deployedCore.register(CCY);

        DataTypes.AdmissionParams memory p = DataTypes.AdmissionParams({
            exposureCap: 1_000_000e6, haircut: 0, trustBand: WAD, staleness: 1 days, harvestCadence: 1 days, validAt: 0
        });
        vm.prank(address(1));
        deployedCore.listAdapter(address(deployedAdapter), p);
        deployedCore.seedBooked(address(deployedAdapter), 200e18);
        deployedCore.checkVfe(CCY);
    }

    function _operationAt(uint8 permutation, uint256 index) internal pure returns (uint8) {
        uint8[18] memory operations = [
            OP_EXPANSION,
            OP_MARK,
            OP_VENT,
            OP_EXPANSION,
            OP_VENT,
            OP_MARK,
            OP_MARK,
            OP_EXPANSION,
            OP_VENT,
            OP_MARK,
            OP_VENT,
            OP_EXPANSION,
            OP_VENT,
            OP_EXPANSION,
            OP_MARK,
            OP_VENT,
            OP_MARK,
            OP_EXPANSION
        ];
        return operations[uint256(permutation) * 3 + index];
    }

    function _runOperation(uint8 operation) internal {
        if (operation == OP_EXPANSION) {
            router.expansionPlan(usdc, CCY, EXPANSION_IN, USER);
        } else if (operation == OP_MARK) {
            vm.warp(block.timestamp + 1);
            adapter.set(201e6);
            core.mark(address(adapter));
        } else {
            (uint256 pR0, uint256 rho0) = core.rates(CCY);
            uint256 nav0 = Dollars.unwrap(core.nav());

            vm.prank(KEEPER);
            core.vent(CCY);

            (uint256 pR1, uint256 rho1) = core.rates(CCY);
            assertEq(pR1, pR0, "vent moved P_R inside the sequence");
            assertEq(rho1, rho0, "vent moved rho inside the sequence");
            assertEq(Dollars.unwrap(core.nav()), nav0, "vent moved NAV inside the sequence");
        }
        core.checkVfe(CCY);
    }

    /// @dev Every permutation runs expansion through a fully settled session,
    /// mark through P4, and vent through P5. Each rest state closes the I-suite;
    /// the equilibrium expansion and both direct doors preserve P_R end to end.
    /// @dev The domain is six orderings, so it is walked exhaustively rather
    /// than sampled: a bounded parameter under a fuzzer spends every run after
    /// the sixth re-testing a case it has already covered.
    function test_vent_timingAcrossEveryExpansionAndMarkOrdering() public {
        uint256 clean = vm.snapshotState();

        for (uint8 permutation = 0; permutation < 6; permutation++) {
            (uint256 pR0,) = core.rates(CCY);

            for (uint256 i = 0; i < 3; i++) {
                _runOperation(_operationAt(permutation, i));
            }

            (uint256 pR1,) = core.rates(CCY);
            assertEq(pR1, pR0, "the sequence moved P_R");
            assertGt(core.balanceOf(USER, uint256(CCY)), 0, "expansion did not settle its caller output");

            vm.revertToState(clean);
        }
    }

    /// @dev Vent has no caller-dependent term, delta, or token movement. One
    /// due call pays the keeper nothing; repeated early calls revert with the
    /// not-due reason and write nothing; and the same equilibrium expansion
    /// returns the control output.
    /// @dev The control fixture is built once, outside the repeat loop:
    /// redeploying it per iteration dominated the run and measured nothing.
    function test_vent_spamCannotExtractValueOrDistortExpansion() public {
        (VentSequenceHarness control, ClearingRouter controlRouter,) = _deployFixture();
        uint256 keeperUsdc0 = usdc.balanceOf(KEEPER);
        uint256 keeperFiat0 = core.balanceOf(KEEPER, uint256(CCY));

        vm.prank(KEEPER);
        core.vent(CCY);
        assertEq(usdc.balanceOf(KEEPER), keeperUsdc0, "keeper received USDC");
        assertEq(core.balanceOf(KEEPER, uint256(CCY)), keeperFiat0, "keeper received vFiat");

        // The rested state is the ceiling itself, so the repeat reverts with
        // both operands equal. Pinned in full rather than by selector: a future
        // wrong-reason revert would keep a bare `assertFalse(ok)` green.
        uint256 ceiling = Math.mulDiv(RR_MAX, SR, WAD);
        bytes memory notDue = abi.encodeWithSelector(Errors.AIRLOCK__VentNotDue.selector, CCY, ceiling, ceiling);

        CoreStateDiff.Snapshot memory rested = CoreStateDiff.snapshot(vm, address(core), CCY);
        for (uint256 i = 0; i < 16; i++) {
            vm.prank(KEEPER);
            vm.expectRevert(notDue);
            core.vent(CCY);
        }
        assertTrue(
            CoreStateDiff.identical(rested, CoreStateDiff.snapshot(vm, address(core), CCY)),
            "reverted spam changed state"
        );

        router.expansionPlan(usdc, CCY, EXPANSION_IN, USER);
        controlRouter.expansionPlan(usdc, CCY, EXPANSION_IN, USER);

        assertEq(router.recordedAmount0(), controlRouter.recordedAmount0(), "USDC leg changed");
        assertEq(router.recordedAmount1(), controlRouter.recordedAmount1(), "vFiat output changed");
        assertEq(
            core.balanceOf(USER, uint256(CCY)), control.balanceOf(USER, uint256(CCY)), "settled caller claim changed"
        );
    }
}

/// @notice The third-party effect of P5 on expansion pricing, demonstrated.
/// @dev `C_U` is the live lambda budget (`VARQ._issuance`), so a due vent
/// shortens the subsidised leg of a later expansion and the next caller
/// receives less than an unvented fixture would have paid them. This suite
/// exists to state that effect mechanically rather than to deny it: the
/// interface NatSpec accepts it in writing, and these numbers are what it
/// accepts. The griefing suite above runs at equilibrium, where `lambda == WAD`
/// and `_issuance` returns before it ever reads `C_U`, so it cannot see this.
contract ViFiCoreVentPricingTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    address internal constant PROXY = address(0xF1A7);
    address internal constant USER = address(0xA11CE);
    address internal constant KEEPER = address(0xCAFE);

    uint256 internal constant SR = 100e18;
    uint256 internal constant SF = 1800e18;
    // O_R below P_R (18) puts FR = 1.2 > 1: the strengthening branch, the only
    // one that reads C_U at all.
    uint256 internal constant OR_SUB = 15e18;
    uint256 internal constant CU = 20e18;
    // Ceiling 110e18 against S_U of 120e18, so the vent is due for 10e18 and
    // leaves C_U at 10e18 - halving the budget wall from 100e18 to 50e18.
    uint256 internal constant RR_MAX = 1.1e18;
    // Large enough that the post-vent wall binds and the pre-vent one does not,
    // which is precisely the window the effect lives in.
    uint256 internal constant EXPANSION_IN = 75e6;

    MockToken internal usdc;

    function setUp() public {
        usdc = new MockToken("USD Coin", "USDC", 6);
    }

    function _fixture() internal returns (VentSequenceHarness core, ClearingRouter router) {
        core = new VentSequenceHarness(address(usdc));
        router = new ClearingRouter(core);
        usdc.mint(address(router), 1_000_000e6);
        core.seedCurrency(CCY, PROXY);
        core.seedVfe(CCY, SR, SF, SF, OR_SUB, CU, 0, 0);
        // A fresh stamp matters: without it `_issuance` leaves through the
        // staleness branch before lambda is computed and the coupling is
        // invisible whatever C_U holds.
        core.seedOracle(CCY, address(0), OR_SUB, uint64(block.timestamp), 1 days);
        core.seedParams(CCY, RR_MAX);
        core.register(CCY);
        core.checkVfe(CCY);
    }

    function test_vent_shortensTheSubsidisedLegOfALaterExpansion() public {
        (VentSequenceHarness control, ClearingRouter controlRouter) = _fixture();
        (VentSequenceHarness vented, ClearingRouter ventedRouter) = _fixture();

        vm.prank(KEEPER);
        vented.vent(CCY);

        controlRouter.expansionPlan(usdc, CCY, EXPANSION_IN, USER);
        ventedRouter.expansionPlan(usdc, CCY, EXPANSION_IN, USER);

        uint256 unvented = control.balanceOf(USER, uint256(CCY));
        uint256 afterVent = vented.balanceOf(USER, uint256(CCY));
        assertGt(unvented, 0, "the control expansion paid nothing");
        assertLt(afterVent, unvented, "vent left the subsidy budget untouched");

        // The keeper is still not the beneficiary: the shortfall stays inside
        // the protocol rather than moving to whoever called vent.
        assertEq(usdc.balanceOf(KEEPER), 0, "keeper received USDC");
        assertEq(vented.balanceOf(KEEPER, uint256(CCY)), 0, "keeper received vFiat");
        vented.checkVfe(CCY);
    }
}

/// @notice Composite harness for keeper timing properties.
contract VentSequenceHarness is LockHarness {
    using Valuations for DataTypes.CoreStorage;

    uint256 internal constant WAD = 1e18;

    constructor(address usdc) LockHarness(usdc) {}

    function seedParams(bytes32 ccy, uint256 rrMax) external {
        _coreStorage().vfes[ccy].params.rrMax = rrMax;
    }

    function register(bytes32 ccy) external {
        _coreStorage().currencyIds.push(ccy);
    }

    function seedBooked(address adapter, uint256 balance) external {
        _coreStorage().ayc[adapter].balance = Dollars.wrap(balance);
    }

    function checkVfe(bytes32 ccy) external view {
        _coreStorage().check(ccy);
    }

    function rates(bytes32 ccy) external view returns (uint256 pR, uint256 rho) {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        pR = Math.mulDiv(Fiat.unwrap(vfe.sF), WAD, vfe.sR);
        rho = Math.mulDiv(Fiat.unwrap(vfe.yF), WAD, vfe.xR);
    }
}
