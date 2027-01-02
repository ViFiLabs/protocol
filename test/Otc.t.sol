// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Vm} from "@forge-std/Vm.sol";
import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {OtcRawPost} from "test/utils/OtcRawPost.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IOTCDesk} from "src/interfaces/core/IOTCDesk.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {Errors} from "src/utils/Errors.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice The OTC desk's routing: the shared entry branches into the parked-book rows when a door is open,
/// prices at the core's own street and mint prices, and never takes a parked book below its genesis-measured
/// floor. No mode, no declaration, no Allocator-callable fill: the branch chooses.
/// @dev The entries run inside a lock, so most tests drive them through a `TestSwapper` and read the books
/// afterwards; the end-to-end test goes through the swapper's composed user route. The fixture's currency has a
/// 20 bps fee and a funded hub, and the first touch of every test's block is the call under test
contract OtcTest is OtcDeskFixture {
    /// @dev The F25 arm, in WAD: the retention fraction the study recommends for the `Z_F` dial.
    uint256 internal constant FLOOR_F25 = 0.25e18;

    /// @dev 30 bps, `Fees.t.sol`'s own rate for the entry-path cliff.
    uint256 internal constant GAMMA_30BPS = 0.003e18;

    /// @dev A floor this close to the genesis level leaves the desk a book of about 0.1% of it to sell, far under
    /// what the NAV cap allows, so the floor binds first.
    uint256 internal constant FLOOR_NEAR_GENESIS = 0.999e18;

    /// @dev The differential fills' ceiling in USDC. A fill this small moves nav() by well under the desk's cap
    /// even at an 8% gap between the street and mint prices, so the cap clips none of them.
    uint256 internal constant DIFFERENTIAL_FILL = 100e6;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The controls                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_setOtcFloors_refusesPastTheCapAndRecords() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__OtcFloorTooHigh.selector, 1e18 + 1, 1e18));
        meta.setOtcFloors(id, 1e18 + 1, 0);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__OtcFloorTooHigh.selector, 1e18 + 1, 1e18));
        meta.setOtcFloors(id, 0, 1e18 + 1);

        vm.expectEmit(address(meta));
        emit IOTCDesk.OtcFloorsSet(id, FLOOR_F25, FLOOR_F25);
        meta.setOtcFloors(id, FLOOR_F25, FLOOR_F25);
        assertEq(meta.otc(id).floorZF, FLOOR_F25, "the Z_F dial");
        assertEq(meta.otc(id).floorZR, FLOOR_F25, "the R dial");
    }

    /// @dev The split of authority the owner's follow-up pinned: the door prices are the Allocator's, the floors
    /// are the Curator's, and each refuses the other's door.
    function test_gating_eachParameterRefusesTheOtherRole() public {
        address allocator = makeAddr("allocator");
        address curator = makeAddr("curator");
        governance.grantRole(governance.ALLOCATOR_ROLE(), allocator, 0);
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, curator, MetaVifi.setOtcPrices.selector)
        );
        meta.setOtcPrices(id, 1e21, 1e21);

        vm.prank(allocator);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, allocator, MetaVifi.setOtcFloors.selector)
        );
        meta.setOtcFloors(id, FLOOR_F25, 0);

        _withinCapacity();
        uint256 s = _street(id);
        uint256 floor = _floorAtCap(id);
        vm.prank(allocator);
        meta.setOtcPrices(id, s, s);
        vm.prank(curator);
        meta.setOtcFloors(id, floor, 0);
        assertEq(meta.otc(id).pFwd, s, "the Allocator's forward price");
        assertEq(meta.otc(id).pRev, s, "the Allocator's reverse price");
        assertEq(meta.otc(id).floorZF, floor, "the Curator's");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The forward branch                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev An open forward door routes a USD-in request through the parked book: the fiat comes out of `Z_F` at
    /// the clearing price, no supply moves, and the pool is untouched.
    function test_expansion_routesForwardAtTheClearingPriceWhenTheDoorIsOpen() public {
        _post(_street(id) / 2, 0);
        uint256 p = _forwardClearing(id);

        uint256 zFBefore = meta.currency(id).zF;
        uint256 hUBefore = meta.currency(id).hU;
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        uint256 pRBefore = _pR(meta, id);
        uint256 rhoBefore = _rho(meta, id);

        uint256 usdIn = 1_000e6;
        uint256 fee = Math.mulDiv(usdIn, GAMMA_20BPS, 1e18, Math.Rounding.Ceil);
        uint256 expectedFiat = Math.mulDiv((usdIn - fee) * USDC_TO_WAD, p, 1e18);
        uint256 fiatOut = _asRouter(id, usdIn, user, true);

        assertEq(fiatOut, expectedFiat, "the fill prices at the clearing price, to the unit");
        assertEq(IERC20(address(meta.currency(id).ft)).balanceOf(user), fiatOut, "and the user received it");
        assertEq(meta.currency(id).zF, zFBefore - fiatOut, "Z_F sold down by the fiat leg");
        assertEq(meta.currency(id).hU - hUBefore, usdIn - fee, "the net lands in the Hub");
        assertEq(meta.currency(id).qU, fee, "and the fee in the vault's book at alpha = 1");
        assertEq(meta.currency(id).ft.totalSupply(), supplyBefore, "no issuance: the VARQ is untouched");
        assertEq(_pR(meta, id), pRBefore, "the protocol rate is unmoved");
        assertEq(_rho(meta, id), rhoBefore, "and so is the pool price");
    }

    /// @dev The floor binds the sell-down: a request past it partial-fills at the cap, and the rest runs through
    /// ordinary expansion in the same call. The whole input is taken, nothing is refunded, and the floor holds.
    function test_forward_stopsAtTheGenesisFloorAndExpandsTheRest() public {
        _post(_street(id) / 2, 0);
        meta.setOtcFloors(id, FLOOR_NEAR_GENESIS, 0);

        uint256 floorLevel = _floorZF(id);
        assertGt(floorLevel, 0, "not vacuous: the floor retains a real level");

        // The cap, mirrored from the PRE-fill book so the assertion is independent of the return
        // value: `(zF - floor)/((1-gamma)p)`, less the fee-floor slack.
        uint256 p = _forwardClearing(id);
        uint256 cap;
        {
            uint256 backed = meta.currency(id).zF - floorLevel;
            uint256 slack = p / 1e6;
            backed = backed > slack ? backed - slack : 0;
            cap = Math.mulDiv(Math.mulDiv(backed, 1e18, p), 1e18, 1e18 - meta.currency(id).gamma) / USDC_TO_WAD;
        }
        assertGt(cap, 0, "the book above the floor can pay");

        uint256 request = cap + 1_000e6; // past the book, so the cap decides the OTC leg
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        fundUSDC(address(router), request);
        vm.recordLogs();
        uint256 fiatOut = router.expansion(id, request, user);

        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 topic = keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)");
        bool seen;
        uint256 otcFiat;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic) {
                uint256 fmr;
                uint256 amountIn;
                uint256 filled;
                uint256 moved;
                (fmr, amountIn, filled, moved,) =
                    abi.decode(logs[i].data, (uint256, uint256, uint256, uint256, uint256));
                assertEq(amountIn, request, "the event carries the whole request");
                assertEq(filled, cap, "the cap sized the fill");
                assertEq(fmr, p, "at the clearing price");
                otcFiat = moved;
                seen = true;
            }
        }
        assertTrue(seen, "the OTC leg fired");
        assertGt(fiatOut, otcFiat, "one output: the fill plus the expansion of the rest");
        assertGt(meta.currency(id).ft.totalSupply(), supplyBefore, "the rest minted through expansion");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(router)), 0, "the whole input was taken, none refunded");
        assertGe(meta.currency(id).zF, floorLevel, "the floor held");
    }

    /// @notice The forward fill's fee rounds UP, as the entry path's does: `fee = ceil(filled * gamma)`, so a
    /// fill one unit under the old floor's cliff (`ceilDiv(1e18, gamma)`, 334 micro-units at 30 bps) still pays
    /// one unit. The fee-to-zero class is closed on the parked-book path too.
    function test_forward_everyNonzeroFillPaysAtLeastOneUnit() public {
        rateSource = _gateFor("NGNF"); // a fresh currency name needs its own bound gate
        _fillFloat(GENESIS_FLOAT);
        bytes32 feeId = _createCurrency("NGNF", PROVISION, GAMMA_30BPS, ALPHA_BPS);
        OtcRawPost.post(address(meta), feeId, _street(feeId) / 2, 0);

        uint256 cliff = Math.ceilDiv(1e18, GAMMA_30BPS);
        assertEq(Math.mulDiv(cliff - 1, GAMMA_30BPS, 1e18), 0, "the floor would have charged nothing here");

        // Under the old cliff: the fill sells Z_F down and the one-unit fee lands (alpha = 1 here).
        uint256 zFBefore = meta.currency(feeId).zF;
        uint256 hUBefore = meta.currency(feeId).hU;
        uint256 fiatOut = _asRouter(feeId, cliff - 1, user, true);
        assertGt(fiatOut, 0, "not vacuous: the small fill is a real fill, not a refusal");
        assertEq(meta.currency(feeId).qU + meta.currency(feeId).bU, 1, "the two buckets took one unit");
        assertEq(meta.currency(feeId).qU, 1, "all of it to Q_U at alpha = 1");
        assertEq(meta.currency(feeId).hU - hUBefore, cliff - 2, "and H_U took the rest of the gross");
        assertLt(meta.currency(feeId).zF, zFBefore, "Z_F sold down");
    }

    /// @dev With no price set there is no facility: the entry runs its normal path, which mints.
    function test_expansion_fallsThroughWithoutAPrice() public {
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        uint256 out = _asRouter(id, 1_000e6, user, true);

        assertGt(out, 0, "the normal path served the request");
        assertGt(meta.currency(id).ft.totalSupply(), supplyBefore, "and it minted: OTC did not route");
        assertEq(meta.currency(id).hU, HUB, "the Hub took nothing");
    }

    /// @dev A door price above the street price is shut, and the normal path runs.
    function test_expansion_fallsThroughWhenThePriceIsAboveTheStreet() public {
        _post(_street(id) + 1, 0);
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        _asRouter(id, 1_000e6, user, true);
        assertGt(meta.currency(id).ft.totalSupply(), supplyBefore, "the normal path ran");
    }

    /// @dev A stale rate is no door: the open forward book stands aside and the normal path mints.
    function test_expansion_fallsThroughOnAStaleRate() public {
        _post(_street(id) / 2, 0);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(true));

        uint256 zFBefore = meta.currency(id).zF;
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        _asRouter(id, 1_000e6, user, true);
        assertEq(meta.currency(id).zF, zFBefore, "the parked book is untouched");
        assertGt(meta.currency(id).ft.totalSupply(), supplyBefore, "and the normal path minted");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The reverse branch                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev An open reverse door routes a fiat-in request the other way: the Hub pays USD at the street price, `Z_F`
    /// takes the fiat, and the user's fiat leaves circulation without a burn.
    function test_contraction_routesReverseWhenTheDoorIsOpen() public {
        _post(0, _street(id) / 2);

        uint256 zFBefore = meta.currency(id).zF;
        uint256 hUBefore = meta.currency(id).hU;
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        uint256 fiatIn = 1_000e18;
        deal(address(meta.currency(id).ft), address(router), fiatIn);
        uint256 p = _street(id);
        uint256 gross = Math.mulDiv(fiatIn, 1e18, p) / USDC_TO_WAD;
        uint256 fee = Math.mulDiv(gross, GAMMA_20BPS, 1e18, Math.Rounding.Ceil);
        uint256 usdOut = router.contraction(id, fiatIn, user);

        assertEq(usdOut, gross - fee, "the reverse prices at the street price, to the unit");
        assertEq(IERC20(Addresses.USDC).balanceOf(user), usdOut, "and the user received the USD");
        assertEq(meta.currency(id).zF, zFBefore + fiatIn, "the parked book took the fiat");
        assertEq(meta.currency(id).hU, hUBefore - gross, "the Hub paid the gross");
        assertEq(meta.currency(id).ft.totalSupply(), supplyBefore, "the supply is unmoved");
    }

    /// @dev The Hub's dollars bound a reverse fill. With the Hub emptied the open door has nothing to pay with: the
    /// desk takes none of the sale and VARQ serves it
    function test_contraction_fallsThroughWithAnEmptyHub() public {
        _post(0, _street(id) / 2);
        uint256 fiatIn = 1_000e18;
        uint256 snapshot = vm.snapshotState();
        uint256 zFBefore = meta.currency(id).zF;
        _asRouter(id, fiatIn, user, false);
        assertEq(meta.currency(id).zF, zFBefore + fiatIn, "control: with a funded Hub the desk takes the whole sale");
        vm.revertToState(snapshot);

        meta.pullFromHub(id, meta.currency(id).hU);
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        vm.recordLogs();
        uint256 out = _asRouter(id, fiatIn, user, false);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics[0] != IOTCDesk.OtcFilled.selector, "and the desk logs no fill");
        }
        assertGt(out, 0, "the sale is served");
        assertEq(meta.currency(id).hU, 0, "the Hub paid nothing");
        assertLt(meta.currency(id).zF - zFBefore, fiatIn, "the parked book took no fill, only the leftover");
        assertLt(meta.currency(id).ft.totalSupply(), supplyBefore + fiatIn, "and the normal path burned");
    }

    /// @dev The mirror of the stale forward case: the open reverse book stands aside and the normal contraction
    /// burns. The parked book still takes the exit's leftover FT, so the check is that it did not take the fill.
    function test_contraction_fallsThroughOnAStaleRate() public {
        _post(0, _street(id) / 2);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(true));

        uint256 zFBefore = meta.currency(id).zF;
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        uint256 fiatIn = 1_000e18;
        _asRouter(id, fiatIn, user, false);
        assertLt(meta.currency(id).zF - zFBefore, fiatIn, "the parked book took no fill, only the leftover");
        assertLt(meta.currency(id).ft.totalSupply(), supplyBefore + fiatIn, "and the normal path burned");
        assertEq(meta.currency(id).hU, HUB, "the Hub paid no fill");
    }

    /// @dev The desk does not fill while an accepted print waits, so it never fills at a rate a newer print is
    /// about to replace. The print counts as pending until a poke commits it: at its deadline the gate already
    /// serves it, and the desk still waits for the commit.
    function test_expansion_fallsThroughWhileAPrintIsPending() public {
        _post(_street(id) / 2, 0);
        _bindTestWitness(id);
        uint32 t = uint32(vm.getBlockTimestamp());
        uint256 newRate = oracleGate.rate(id) * 9_900 / 10_000;
        OracleZk(oracleGate.zk()).publishRate(id, _testRateProof(id, newRate, t));
        assertTrue(oracleGate.isPending(id), "the print is pending");

        _assertForwardFallsThrough();
        vm.warp(uint256(t) + oracleGate.ACTIVATION_DELAY());
        assertEq(oracleGate.rate(id), newRate, "at the deadline the gate serves the print");
        assertTrue(oracleGate.isPending(id), "and it is still pending until a poke");
        _assertForwardFallsThrough();

        oracleGate.poke(id);
        assertFalse(oracleGate.isPending(id));
        _nextBlock();
        _post(_street(id) / 2, 0);
        uint256 zFBefore = meta.currency(id).zF;
        _asRouter(id, 1_000e6, user, true);
        assertLt(meta.currency(id).zF, zFBefore, "after the commit the desk fills again");
    }

    /// @dev A Curator reset waits in the same pending slot, so the desk stands aside for its whole delay and
    /// after its deadline until a poke commits it.
    function test_expansion_fallsThroughWhileAResetIsPending() public {
        _post(_street(id) / 2, 0);
        _bindTestWitness(id);
        uint32 t = uint32(vm.getBlockTimestamp());
        uint256 step = oracleGate.rate(id) * 13_000 / 10_000;
        OracleZk(oracleGate.zk()).publishRate(id, _testRateProof(id, step, t));
        assertFalse(oracleGate.isPending(id), "the band refuses the step");
        uint256 snapshot = vm.snapshotState();
        uint256 zFBefore = meta.currency(id).zF;
        _asRouter(id, 1_000e6, user, true);
        assertLt(meta.currency(id).zF, zFBefore, "control: with nothing pending the desk fills");
        vm.revertToState(snapshot);

        oracleGate.approveAnchorReset(id, step, step);
        oracleGate.resetAnchor(id, step, step);
        assertTrue(oracleGate.isPending(id), "the reset is pending");
        _assertForwardFallsThrough();
        vm.warp(uint256(t) + oracleGate.ACTIVATION_DELAY());
        assertEq(oracleGate.rate(id), step, "at its deadline the gate serves the reset");
        assertTrue(oracleGate.isPending(id), "and it is still pending until a poke");
        _assertForwardFallsThrough();
        oracleGate.poke(id);
        assertFalse(oracleGate.isPending(id));
        _nextBlock();
        // the reset moved the oracle rate far above the protocol rate: the mint price is over the street price
        // and the core is crossed, so the desk stays shut for that reason after the commit
        assertGt(_mintPrice(id), _street(id), "crossed after the reset");
    }

    function test_contraction_fallsThroughWhileAPrintIsPending() public {
        _post(0, _street(id) / 2);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isPending.selector), abi.encode(true));

        uint256 hUBefore = meta.currency(id).hU;
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        _asRouter(id, 1_000e18, user, false);
        assertEq(meta.currency(id).hU, hUBefore, "the Hub paid no fill");
        assertLt(meta.currency(id).ft.totalSupply(), supplyBefore + 1_000e18, "and the normal path burned");
    }

    /// @dev Both exact-output doors read the same rate as the exact-input fills, so both stand aside too.
    function test_exactOut_fallsThroughWhileAPrintIsPending() public {
        _post(_street(id) / 2, _street(id) / 2);
        fundUSDC(address(router), 20_000e6);
        uint256 hUBefore = meta.currency(id).hU;
        uint256 snapshot = vm.snapshotState();
        router.expand(id, int256(100e18), user);
        assertGt(meta.currency(id).hU, hUBefore, "control: with no print pending the forward door fills");
        vm.revertToState(snapshot);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isPending.selector), abi.encode(true));
        router.expand(id, int256(100e18), user);
        assertEq(meta.currency(id).hU, hUBefore, "the forward exact-output door booked no fill into the Hub");
        vm.clearMockedCalls();

        deal(address(meta.currency(id).ft), address(router), 100_000e18);
        hUBefore = meta.currency(id).hU;
        snapshot = vm.snapshotState();
        router.contract_(id, int256(10e6), user);
        assertLt(meta.currency(id).hU, hUBefore, "control: with no print pending the reverse door fills");
        vm.revertToState(snapshot);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isPending.selector), abi.encode(true));
        router.contract_(id, int256(10e6), user);
        assertEq(meta.currency(id).hU, hUBefore, "the reverse exact-output door stands aside");
    }

    function _assertForwardFallsThrough() internal {
        uint256 zFBefore = meta.currency(id).zF;
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        _asRouter(id, 1_000e6, user, true);
        assertEq(meta.currency(id).zF, zFBefore, "the parked book is untouched");
        assertGt(meta.currency(id).ft.totalSupply(), supplyBefore, "and the normal path minted");
    }

    /// @notice The reverse fill's fee rounds UP too: `OtcLib._bookReverse` derives
    /// `gross = mulDiv(f.filled, 1e18, f.p) / USDC_TO_WAD` and then charges `fee = ceil(gross * gamma)`, so a
    /// gross under the old floor's cliff still pays one unit.
    function test_reverse_everyNonzeroFillPaysAtLeastOneUnit() public {
        rateSource = _gateFor("NGNF2"); // a fresh currency name needs its own bound gate
        _fillFloat(GENESIS_FLOAT); // a second currency draws its own provision from A_U
        bytes32 feeId = _createCurrency("NGNF2", PROVISION, GAMMA_30BPS, ALPHA_BPS);
        _fillFloat(GENESIS_FLOAT); // and pushToHub draws from A_U too; keep it funded
        meta.pushToHub(feeId, 1_000e6);
        OtcRawPost.post(address(meta), feeId, 0, _street(feeId) / 2);

        uint256 grossCliff = Math.ceilDiv(1e18, GAMMA_30BPS);
        assertEq(grossCliff, 334, "the same 334 micro-units cliff as the entry and forward-fill paths");
        // a fiat amount worth about one raw unit under the cliff at the street price, so the gross is just under it
        uint256 p = _street(feeId);
        uint256 fiatIn = Math.mulDiv(grossCliff - 1, p, 1e6);
        deal(address(meta.currency(feeId).ft), address(router), fiatIn);
        uint256 gross = Math.mulDiv(fiatIn, 1e18, p) / USDC_TO_WAD;
        assertEq(Math.mulDiv(gross, GAMMA_30BPS, 1e18), 0, "not vacuous: the floor would have charged nothing");
        assertGt(gross, 0, "and the gross is a real amount");

        uint256 zFBefore = meta.currency(feeId).zF;
        uint256 hUBefore = meta.currency(feeId).hU;
        uint256 usdOut = router.contraction(feeId, fiatIn, user);
        assertEq(usdOut, gross - 1, "the gross less its one-unit fee");
        assertEq(meta.currency(feeId).qU + meta.currency(feeId).bU, 1, "the two buckets took one unit");
        assertEq(meta.currency(feeId).zF - zFBefore, fiatIn, "Z_F took the whole fiat leg");
        assertEq(hUBefore - meta.currency(feeId).hU, gross, "and the Hub paid the gross");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Differential oracle                     */
    /*.•°:°.´+˚.*°.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/

    /// @notice Differential oracle for `OtcLib`'s exact-in fills (`test/differential/otc_fill.py`): an
    /// independent Python replica of the fill sizing and booking and of `CoreLib.splitFee`, on exact integer
    /// arithmetic. Drives REAL fills through a fresh fee-bearing currency over a small grid of state and floor
    /// corners and checks the resulting ledger deltas against the reference.
    /// @dev The reference takes the clearing price as a premium over a zero rate, with the protocol rate set so
    /// its own trigger is always crossed. The price rules are checked by `OtcPricing.t.sol`; this checks what
    /// a fill does with a price.
    /// @dev EVERY FILL IS SIZED TO LAND FULLY INSIDE THE OTC BOOK: `usdIn`/`fiatIn` is chosen as a fraction of the
    /// CURRENT cap, read fresh before each fill, and held under DIFFERENTIAL_FILL so the NAV cap leaves it whole.
    /// A fill past either cap blends into ordinary expansion or contraction, which this reference does not model.
    function test_differential_forwardAndReverseFillsMatchTheReference() public {
        rateSource = _gateFor("NGND");
        _fillFloat(GENESIS_FLOAT);
        bytes32 id2 = _createCurrency("NGND", PROVISION, GAMMA_30BPS, 6_000);
        meta.pushToHub(id2, 50_000e6);

        // the strengthening, in bps of the protocol rate, and the floor of each forward corner
        uint256[3] memory strengths = [uint256(0), 300, 800];
        uint256[3] memory floorZFs = [uint256(0.25e18), 0, 0.9e18];
        for (uint256 i = 0; i < strengths.length; i++) {
            uint256 snap = vm.snapshotState();
            if (strengths[i] != 0) _mockRateBelow(id2, strengths[i]);
            meta.setOtcFloors(id2, floorZFs[i], 0);
            OtcRawPost.post(address(meta), id2, _street(id2) / 2, 0);
            _assertForwardMatchesReference(id2, floorZFs[i]);
            vm.revertToState(snap);
            vm.clearMockedCalls();
        }

        uint256[2] memory pushes = [uint256(0), 400e6]; // the street price at the start, and after a small mint
        for (uint256 i = 0; i < pushes.length; i++) {
            uint256 snap = vm.snapshotState();
            if (pushes[i] != 0) {
                fundUSDC(address(router), pushes[i]);
                router.expansion(id2, pushes[i], address(router));
                _nextBlock();
            }
            OtcRawPost.post(address(meta), id2, 0, _street(id2) / 2);
            _assertReverseMatchesReference(id2);
            vm.revertToState(snap);
        }
    }

    /// @dev The oracle prints bps below the protocol rate, which puts the mint price under the street price
    function _mockRateBelow(bytes32 ccy, uint256 bps) internal {
        vm.mockCall(
            rateSource,
            abi.encodeWithSelector(IRateSource.rate.selector),
            abi.encode(Math.mulDiv(_pR(meta, ccy), 10_000 - bps, 10_000))
        );
    }

    /// @dev One forward corner: reads the CURRENT state, sizes `usdIn` to a safe fraction of the cap that state
    /// implies, asks the reference what it expects, drives the real fill, and checks the ledger deltas
    function _assertForwardMatchesReference(bytes32 ccy, uint256 floorZFWad) internal {
        uint256 p = _forwardClearing(ccy);
        (uint256 usdIn, uint256[6] memory want) = _setupForward(ccy, p, floorZFWad);
        if (usdIn == 0) return; // this corner left no room to fill; skip rather than assert a vacuous zero

        DataTypes.Currency memory c = meta.currency(ccy);
        uint256 zFBefore = c.zF;
        uint256 hUBefore = c.hU;
        uint256 qUBefore = c.qU;
        uint256 bUBefore = c.bU;
        uint256 ftOut = _asRouter(ccy, usdIn, user, true);

        DataTypes.Currency memory c2 = meta.currency(ccy);
        assertEq(ftOut, want[4], "ftOut matches the reference");
        assertEq(zFBefore - c2.zF, want[4], "Z_F fell by exactly ftOut");
        assertEq(c2.hU - hUBefore, want[0] - want[1], "H_U rose by filled - fee");
        assertEq(c2.qU - qUBefore, want[2], "Q_U took the alpha share");
        assertEq(c2.bU - bUBefore, want[3], "B_U took the beta share");
    }

    /// @dev Sizes `usdIn` and runs the FFI reference for one forward corner. Returns `usdIn == 0` for a corner
    /// with no room to fill; `want` is then unset and must not be read.
    function _setupForward(bytes32 ccy, uint256 p, uint256 floorZFWad)
        internal
        returns (uint256 usdIn, uint256[6] memory want)
    {
        DataTypes.Currency memory c = meta.currency(ccy);
        uint256 totalShares = ssAMMHook(address(c.ssammKey.hooks)).totalShares();

        {
            uint256 floorLevel = Math.mulDiv(floorZFWad, _genesisZF(ccy), 1e18);
            uint256 held = floorLevel + p / 1e6;
            uint256 backed = c.zF > held ? c.zF - held : 0;
            uint256 cap = Math.mulDiv(Math.mulDiv(backed, 1e18, p), 1e18, 1e18 - c.gamma) / USDC_TO_WAD;
            usdIn = cap / 10 < DIFFERENTIAL_FILL ? cap / 10 : DIFFERENTIAL_FILL;
        }
        if (usdIn == 0) return (0, want);

        want = _referenceForward(
            OtcReferenceParams({
                provisionWad: c.provision * USDC_TO_WAD,
                oR: c.genesisOr,
                genesisPremium: c.premium,
                buffer: c.buffer,
                floorZFWad: floorZFWad,
                zF: c.zF,
                gamma: c.gamma,
                price: p,
                amountWad: usdIn,
                totalShares: totalShares,
                alphaBps: c.alphaBps
            })
        );
        assertEq(want[5], 0, "not vacuous: the reference's own cap math admits this usdIn");
        assertGt(want[0], 0, "not vacuous: the reference predicts a real fill");
    }

    /// @dev One reverse corner, the mirror of `_assertForwardMatchesReference`
    function _assertReverseMatchesReference(bytes32 ccy) internal {
        (uint256 fiatIn, uint256[6] memory want) = _setupReverse(ccy);
        if (fiatIn == 0) return;

        DataTypes.Currency memory c = meta.currency(ccy);
        uint256 zFBefore = c.zF;
        uint256 hUBefore = c.hU;
        uint256 qUBefore = c.qU;
        uint256 bUBefore = c.bU;
        uint256 usdcOut = _asRouter(ccy, fiatIn, user, false);

        DataTypes.Currency memory c2 = meta.currency(ccy);
        assertEq(usdcOut, want[4], "usdcOut matches the reference");
        assertEq(c2.zF - zFBefore, fiatIn, "Z_F rose by exactly the fiat taken");
        // H_U falls by the gross USDC: gross = usdcOut + fee, both already USDC-scale.
        assertEq(hUBefore - c2.hU, want[4] + want[1], "H_U fell by the gross, usdcOut + fee");
        assertEq(c2.qU - qUBefore, want[2], "Q_U took the alpha share");
        assertEq(c2.bU - bUBefore, want[3], "B_U took the beta share");
    }

    /// @dev Sizes `fiatIn` and runs the FFI reference for one reverse corner. Returns `fiatIn == 0` for a corner
    /// with no room to fill; `want` is then unset and must not be read.
    function _setupReverse(bytes32 ccy) internal returns (uint256 fiatIn, uint256[6] memory want) {
        DataTypes.Currency memory c = meta.currency(ccy);
        uint256 totalShares = ssAMMHook(address(c.ssammKey.hooks)).totalShares();

        fiatIn = Math.mulDiv(_street(ccy), c.hU, 1e6) / 10;
        uint256 ceiling = Math.mulDiv(_street(ccy), DIFFERENTIAL_FILL, 1e6);
        if (fiatIn > ceiling) fiatIn = ceiling;
        if (fiatIn == 0) return (0, want);
        uint256 p = _street(ccy);

        want = _referenceReverse(c.hU, c.gamma, p, fiatIn, totalShares, c.alphaBps);
        assertEq(want[5], 0, "not vacuous: the reference's own cap math admits this fiatIn");
        assertGt(want[0], 0, "not vacuous: the reference predicts a real fill");
    }

    /// @dev Shared shape for `_referenceForward` and `_referenceForwardExactOut`'s FFI arguments, passed by
    /// reference (one memory pointer) rather than 13 scalar parameters so the call site stays under the
    /// stack-too-deep ceiling `forge coverage` hits with `viaIR` off. `amountWad` is `usdIn` for a forward fill,
    /// `ftOutTarget` for a forward exact-out fill. The reference clears at `price`, WAD
    struct OtcReferenceParams {
        uint256 provisionWad;
        uint256 oR;
        uint256 genesisPremium;
        uint256 buffer;
        uint256 floorZFWad;
        uint256 zF;
        uint256 gamma;
        uint256 price;
        uint256 amountWad;
        uint256 totalShares;
        uint256 alphaBps;
    }

    /// @dev The forward reference over FFI, ABI-decoded as the six words it prints.
    function _referenceForward(OtcReferenceParams memory p) internal returns (uint256[6] memory out) {
        string[] memory inputs = new string[](14);
        inputs[0] = "python3";
        inputs[1] = "test/differential/otc_fill.py";
        inputs[2] = "forward";
        inputs[3] = vm.toString(p.provisionWad);
        inputs[4] = vm.toString(p.oR);
        inputs[5] = vm.toString(p.genesisPremium);
        inputs[6] = vm.toString(p.buffer);
        inputs[7] = vm.toString(p.floorZFWad);
        inputs[8] = vm.toString(p.zF);
        inputs[9] = vm.toString(p.gamma);
        inputs[10] = vm.toString(p.price);
        inputs[11] = vm.toString(p.amountWad);
        inputs[12] = vm.toString(p.totalShares);
        inputs[13] = vm.toString(p.alphaBps);
        return abi.decode(vm.ffi(inputs), (uint256[6]));
    }

    /// @dev The reverse reference over FFI, ABI-decoded as the six words it prints.
    function _referenceReverse(
        uint256 hU,
        uint256 gamma,
        uint256 price,
        uint256 fiatIn,
        uint256 totalShares,
        uint256 alphaBps
    ) internal returns (uint256[6] memory out) {
        string[] memory inputs = new string[](9);
        inputs[0] = "python3";
        inputs[1] = "test/differential/otc_fill.py";
        inputs[2] = "reverse";
        inputs[3] = vm.toString(hU);
        inputs[4] = vm.toString(gamma);
        inputs[5] = vm.toString(price);
        inputs[6] = vm.toString(fiatIn);
        inputs[7] = vm.toString(totalShares);
        inputs[8] = vm.toString(alphaBps);
        return abi.decode(vm.ffi(inputs), (uint256[6]));
    }

    /// @notice Differential oracle for the forward EXACT-OUT door, `OtcLib.tryForwardExactOut`: a thin wrapper
    /// that grosses a target `ftOut` up into the `usdIn` the exact-in fill above needs (`VARQMath.grossUp`, two
    /// ceiling steps so the fill never undershoots), then refunds any ceiling overshoot back to `Z_F` rather than
    /// handing it to the caller. Driven through `TestSwapper.expand`'s positive `amountSpecified`, which already
    /// routes this currency's VARQ pool through `VARQLib.forward`'s own sign branch.
    /// @dev SIZED SO THE OTC LEG ALONE COVERS THE WHOLE TARGET: `ftOutTarget` is priced off a small fraction of the
    /// exact-in cap, well under what the ceiling-grossed `usdIn` the door computes can cover, so `rest == 0` and
    /// the swap settles inside this one fill.
    function test_differential_forwardExactOutMatchesTheReference() public {
        rateSource = _gateFor("NGND3");
        _fillFloat(GENESIS_FLOAT);
        bytes32 id3 = _createCurrency("NGND3", PROVISION, GAMMA_30BPS, 6_000);
        meta.setOtcFloors(id3, 0.25e18, 0);
        OtcRawPost.post(address(meta), id3, _street(id3) / 2, 0);

        uint256 p = _forwardClearing(id3);
        (uint256 ftOutTarget, uint256 cap, uint256[6] memory want) = _setupForwardExactOut(id3, p);

        DataTypes.Currency memory c = meta.currency(id3);
        fundUSDC(address(router), cap); // ample: exact-out pays what the swap ends up owing
        uint256 zFBefore = c.zF;
        uint256 hUBefore = c.hU;
        uint256 qUBefore = c.qU;
        uint256 bUBefore = c.bU;

        uint256 ftOut = router.expand(id3, int256(ftOutTarget), user);

        DataTypes.Currency memory c2 = meta.currency(id3);
        assertEq(ftOut, ftOutTarget, "the whole target was delivered, with nothing left for the pool leg");
        assertEq(zFBefore - c2.zF, want[4], "Z_F fell by exactly the clipped otcFt");
        assertEq(c2.hU - hUBefore, want[0] - want[1], "H_U rose by filled - fee, the UNCLIPPED booking");
        assertEq(c2.qU - qUBefore, want[2], "Q_U took the alpha share");
        assertEq(c2.bU - bUBefore, want[3], "B_U took the beta share");
    }

    /// @dev Sizes the exact-out target and runs the FFI reference
    function _setupForwardExactOut(bytes32 id3, uint256 p)
        internal
        returns (uint256 ftOutTarget, uint256 cap, uint256[6] memory want)
    {
        DataTypes.Currency memory c = meta.currency(id3);
        uint256 totalShares = ssAMMHook(address(c.ssammKey.hooks)).totalShares();

        {
            uint256 floorLevel = Math.mulDiv(0.25e18, _genesisZF(id3), 1e18);
            uint256 held = floorLevel + p / 1e6;
            uint256 backed = c.zF > held ? c.zF - held : 0;
            cap = Math.mulDiv(Math.mulDiv(backed, 1e18, p), 1e18, 1e18 - c.gamma) / USDC_TO_WAD;
        }
        // Extra headroom under the exact-in cap: the exact-out door grosses `usdIn` UP from
        // this safe USD budget, so the actual spend is a little more than `usdInSafe`.
        ftOutTarget = Math.mulDiv((cap / 20) * USDC_TO_WAD, p, 1e18);
        assertGt(ftOutTarget, 0, "not vacuous: the fixture's cap leaves room for a real target");

        want = _referenceForwardExactOut(
            OtcReferenceParams({
                provisionWad: c.provision * USDC_TO_WAD,
                oR: c.genesisOr,
                genesisPremium: c.premium,
                buffer: c.buffer,
                floorZFWad: 0.25e18,
                zF: c.zF,
                gamma: c.gamma,
                price: p,
                amountWad: ftOutTarget,
                totalShares: totalShares,
                alphaBps: c.alphaBps
            })
        );
        assertEq(want[5], 0, "not vacuous: the reference's own cap math admits this ftOut");
        assertGt(want[0], 0, "not vacuous: the reference predicts a real fill");
        assertEq(want[4], ftOutTarget, "not vacuous: the reference predicts the OTC leg alone meets the target");
    }

    /// @dev The forward-exact-out reference over FFI, ABI-decoded as the six words it prints.
    function _referenceForwardExactOut(OtcReferenceParams memory p) internal returns (uint256[6] memory out) {
        string[] memory inputs = new string[](14);
        inputs[0] = "python3";
        inputs[1] = "test/differential/otc_fill.py";
        inputs[2] = "forward_exact_out";
        inputs[3] = vm.toString(p.provisionWad);
        inputs[4] = vm.toString(p.oR);
        inputs[5] = vm.toString(p.genesisPremium);
        inputs[6] = vm.toString(p.buffer);
        inputs[7] = vm.toString(p.floorZFWad);
        inputs[8] = vm.toString(p.zF);
        inputs[9] = vm.toString(p.gamma);
        inputs[10] = vm.toString(p.price);
        inputs[11] = vm.toString(p.amountWad);
        inputs[12] = vm.toString(p.totalShares);
        inputs[13] = vm.toString(p.alphaBps);
        return abi.decode(vm.ffi(inputs), (uint256[6]));
    }

    /// @notice Differential oracle for the reverse EXACT-OUT door, `OtcLib.tryReverseExactOut`: the mirror of the
    /// forward one, grossing a target `usdcOut` up into the `fiatIn` the exact-in fill needs and refunding any
    /// ceiling overshoot to `H_U`. Driven through `TestSwapper.contract_`'s positive `amountSpecified`, the same
    /// door a live user's exact-out contraction takes.
    function test_differential_reverseExactOutMatchesTheReference() public {
        rateSource = _gateFor("NGND4");
        _fillFloat(GENESIS_FLOAT);
        bytes32 id4 = _createCurrency("NGND4", PROVISION, GAMMA_30BPS, 6_000);
        _fillFloat(GENESIS_FLOAT);
        meta.pushToHub(id4, 1_000e6);
        OtcRawPost.post(address(meta), id4, 0, _street(id4) / 2);

        DataTypes.Currency memory c = meta.currency(id4);
        uint256 totalShares = ssAMMHook(address(c.ssammKey.hooks)).totalShares();
        uint256 usdcOutTarget = c.hU / 20;
        assertGt(usdcOutTarget, 0, "not vacuous: the fixture's cap leaves room for a real target");

        deal(address(c.ft), address(router), c.ft.totalSupply()); // ample: pays what the swap owes
        uint256 p = _street(id4);
        uint256[6] memory want = _referenceReverseExactOut(c.hU, c.gamma, p, usdcOutTarget, totalShares, c.alphaBps);
        assertEq(want[5], 0, "not vacuous: the reference's own cap math admits this usdcOut");
        assertGt(want[0], 0, "not vacuous: the reference predicts a real fill");
        assertEq(want[4], usdcOutTarget, "not vacuous: the reference predicts the OTC leg alone meets the target");

        uint256 zFBefore = c.zF;
        uint256 hUBefore = c.hU;
        uint256 qUBefore = c.qU;
        uint256 bUBefore = c.bU;

        uint256 usdcOut = router.contract_(id4, int256(usdcOutTarget), user);

        DataTypes.Currency memory c2 = meta.currency(id4);
        assertEq(usdcOut, usdcOutTarget, "the whole target was delivered, with nothing left for the pool leg");
        assertEq(c2.zF - zFBefore, want[0], "Z_F rose by the UNCLIPPED filled fiat");
        // H_U falls by gross = fee + the UNCLIPPED otcUsdc, then is refunded the clip's overshoot
        // (otcUsdcUnclipped - usdcOutTarget) back, netting to fee + the CLIPPED otcUsdc (want[4]).
        assertEq(hUBefore - c2.hU, want[1] + want[4], "H_U fell by fee + the clipped otcUsdc");
        assertEq(c2.qU - qUBefore, want[2], "Q_U took the alpha share");
        assertEq(c2.bU - bUBefore, want[3], "B_U took the beta share");
    }

    /// @dev The reverse-exact-out reference over FFI, ABI-decoded as the six words it prints.
    function _referenceReverseExactOut(
        uint256 hU,
        uint256 gamma,
        uint256 price,
        uint256 usdcOutTarget,
        uint256 totalShares,
        uint256 alphaBps
    ) internal returns (uint256[6] memory out) {
        string[] memory inputs = new string[](9);
        inputs[0] = "python3";
        inputs[1] = "test/differential/otc_fill.py";
        inputs[2] = "reverse_exact_out";
        inputs[3] = vm.toString(hU);
        inputs[4] = vm.toString(gamma);
        inputs[5] = vm.toString(price);
        inputs[6] = vm.toString(usdcOutTarget);
        inputs[7] = vm.toString(totalShares);
        inputs[8] = vm.toString(alphaBps);
        return abi.decode(vm.ffi(inputs), (uint256[6]));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The shared user entry                   */
    /*.•°:°.´+˚.*.•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/

    /// @dev PERMISSIONLESS AND AUTOMATIC: a plain user calls the ordinary route and the core routes the flow
    /// through OTC on its own. The user never learns which door served them.
    function test_userRoute_isServedByOtcWithoutChoosingIt() public {
        _post(_street(id) / 2, 0);

        uint256 usdIn = 5e6;
        fundUSDC(user, usdIn);
        vm.startPrank(user);
        IERC20(Addresses.USDC).approve(address(router), usdIn);
        vm.recordLogs();
        uint256 cngnOut = router.usdcToFiat(id, usdIn, 0, user);
        vm.stopPrank();

        assertGt(cngnOut, 0, "the user was served");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool otc;
        for (uint256 i = 0; i < logs.length; i++) {
            if (
                logs[i].topics.length > 0
                    && logs[i].topics[0]
                        == keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)")
            ) {
                otc = true;
            }
        }
        assertTrue(otc, "the core chose the OTC branch for a permissionless user route");
    }
}
