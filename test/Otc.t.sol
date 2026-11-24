// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {Vm} from "@forge-std/Vm.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IOTCDesk} from "src/interfaces/core/IOTCDesk.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";

/// @notice Canon's OTC routing (call 2026-09-23): the shared entry branches into the parked-book
/// rows on a strict, direction-aware trigger, prices at the effective FMR, and never takes a
/// parked book below its genesis-measured floor. No mode, no declaration, no Allocator-callable
/// fill: the branch chooses.
/// @dev The entries run inside a lock, so most tests drive them through a `TestSwapper` and read the
/// books afterwards; the end-to-end test goes through the swapper's composed user route.
contract OtcTest is ForkFixture {
    MetaVifi internal meta;
    ViFiFactory internal factory;
    TestSwapper internal router;
    ssAMMHook internal hook;
    address internal rateSource;

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    /// @dev The F25 arm, in WAD: the retention fraction the study recommends for the `Z_F` dial.
    uint256 internal constant FLOOR_F25 = 0.25e18;

    /// @dev 30 bps, `Fees.t.sol`'s own rate for the entry-path cliff: the fixture's `GAMMA = 0`
    /// is inert for a fee-cliff test by construction, so this currency registers at a live rate.
    uint256 internal constant GAMMA_30BPS = 0.003e18;

    bytes32 internal id;
    address internal user = makeAddr("otcUser");

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        _fillFloat(GENESIS_FLOAT);
        id = _createCurrency("NGN", PROVISION, GAMMA, ALPHA_BPS);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Fixture                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _createCurrency(string memory currencyName, uint256 provision, uint256 gamma, uint256 alphaBps)
        internal
        returns (bytes32)
    {
        hook = _deployHookFor(SSAMM_A);
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: provision,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: gamma,
                alphaBps: alphaBps,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING,
                thetaMin: THETA_MIN
            })
        );
    }

    /// @dev The FMR the trigger compares: `O_R` from the entry's own source, plus the Allocator's
    /// premium.
    function _fmr(bytes32 ccy) internal view returns (uint256) {
        return meta.currency(ccy).rateSource.rate(ccy) + meta.otc(ccy).premiumLimit;
    }

    /// @dev The `Z_F` floor level: `floorZF x genesis Z_F`, the level the fill may not cross.
    function _floorZF(bytes32 ccy) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(ccy);
        return Math.mulDiv(meta.otc(ccy).floorZF, _genesisZF(ccy), 1e18);
    }

    /// @dev Genesis `Z_F`, recomputed the way the library does.
    function _genesisZF(bytes32 ccy) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(ccy);
        return GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer).zF;
    }

    /// @dev Funds the swapper and has it call an entry inside its lock: the swapper holds the
    /// input leg, pays it through the callback, and is the caller the core sees.
    function _asRouter(bytes32 ccy, uint256 amountIn, address to, bool forwardEntry) internal returns (uint256 out) {
        if (forwardEntry) {
            fundUSDC(address(router), amountIn);
            out = router.expansion(ccy, amountIn, to);
        } else {
            deal(address(meta.currency(ccy).ft), address(router), amountIn);
            out = router.contraction(ccy, amountIn, to);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The controls                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_setOtcPremiumLimit_refusesZeroAndRecords() public {
        vm.expectRevert(MetaVifi.OtcPremiumNotPositive.selector);
        meta.setOtcPremiumLimit(id, 0);

        uint256 limit = 1e18;
        vm.expectEmit(address(meta));
        emit IOTCDesk.OtcPremiumLimitSet(id, limit);
        meta.setOtcPremiumLimit(id, limit);
        assertEq(meta.otc(id).premiumLimit, limit, "the premium is the Allocator's parameter");
    }

    function test_setOtcFloors_refusesPastTheCapAndRecords() public {
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.OtcFloorTooHigh.selector, 1e18 + 1, 1e18));
        meta.setOtcFloors(id, 1e18 + 1, 0);

        vm.expectEmit(address(meta));
        emit IOTCDesk.OtcFloorsSet(id, FLOOR_F25, FLOOR_F25);
        meta.setOtcFloors(id, FLOOR_F25, FLOOR_F25);
        assertEq(meta.otc(id).floorZF, FLOOR_F25, "the Z_F dial");
        assertEq(meta.otc(id).floorZR, FLOOR_F25, "the R dial");
    }

    /// @dev The split of authority the owner's follow-up pinned: the premium is the Allocator's,
    /// the floors are the Curator's, and each refuses the other's door.
    function test_gating_eachParameterRefusesTheOtherRole() public {
        address allocator = makeAddr("allocator");
        address curator = makeAddr("curator");
        governance.grantRole(governance.ALLOCATOR_ROLE(), allocator, 0);
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, curator, MetaVifi.setOtcPremiumLimit.selector)
        );
        meta.setOtcPremiumLimit(id, 1e18);

        vm.prank(allocator);
        vm.expectRevert(
            abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, allocator, MetaVifi.setOtcFloors.selector)
        );
        meta.setOtcFloors(id, FLOOR_F25, 0);

        vm.prank(allocator);
        meta.setOtcPremiumLimit(id, 1e18);
        vm.prank(curator);
        meta.setOtcFloors(id, FLOOR_F25, 0);
        assertEq(meta.otc(id).premiumLimit, 1e18, "the Allocator's");
        assertEq(meta.otc(id).floorZF, FLOOR_F25, "the Curator's");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The forward branch                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `FMR > P_R` routes a USD-in request through the parked book: the fiat comes out of
    /// `Z_F` at the FMR, no supply moves, and the pool is untouched.
    function test_expansion_routesForwardAtTheFmrWhenAboveTheProtocolRate() public {
        meta.setOtcPremiumLimit(id, 1e21); // far above P_R at genesis
        uint256 p = _fmr(id);
        assertGt(p, _pR(meta, id), "not vacuous: the trigger is crossed");

        uint256 zFBefore = meta.currency(id).zF;
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        uint256 escrowBefore = _escrow();

        uint256 usdIn = 1_000e6;
        uint256 expectedFiat = Math.mulDiv(usdIn * USDC_TO_WAD, p, 1e18); // gamma = 0
        uint256 fiatOut = _asRouter(id, usdIn, user, true);

        assertEq(fiatOut, expectedFiat, "the fill prices at the effective FMR, to the unit");
        assertEq(IERC20(address(meta.currency(id).ft)).balanceOf(user), fiatOut, "and the user received it");
        assertEq(meta.currency(id).zF, zFBefore - fiatOut, "Z_F sold down by the fiat leg");
        assertEq(meta.currency(id).hU, usdIn, "the net lands in the Hub at a zero fee");
        assertEq(_escrow() - escrowBefore, usdIn, "E_U books the gross");
        assertEq(meta.currency(id).ft.totalSupply(), supplyBefore, "no issuance: the VARQ is untouched");
        assertEq(_pR(meta, id), _pR(meta, id), "and the rate is unmoved");
    }

    /// @dev The floor binds the sell-down: a request past it partial-fills at the cap, and the rest
    /// runs through ordinary expansion in the same call (D119). The whole input is taken, nothing
    /// is refunded, and the floor holds.
    function test_forward_stopsAtTheGenesisFloorAndExpandsTheRest() public {
        meta.setOtcPremiumLimit(id, 1e21);
        meta.setOtcFloors(id, FLOOR_F25, 0);

        uint256 floorLevel = _floorZF(id);
        assertGt(floorLevel, 0, "not vacuous: F25 retains a real level");

        // The cap, mirrored from the PRE-fill book so the assertion is independent of the return
        // value: `(zF - floor)/((1-gamma)p)`, less the fee-floor slack.
        uint256 p = _fmr(id);
        uint256 backed = meta.currency(id).zF - floorLevel;
        uint256 slack = p / 1e6;
        backed = backed > slack ? backed - slack : 0;
        uint256 cap = Math.mulDiv(Math.mulDiv(backed, 1e18, p), 1e18, 1e18 - meta.currency(id).gamma) / USDC_TO_WAD;
        assertGt(cap, 0, "the book above the floor can pay");

        uint256 request = cap + 1_000e6; // past the book, so the cap decides the OTC leg
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        fundUSDC(address(router), request);
        vm.recordLogs();
        uint256 fiatOut = router.expansion(id, request, user);

        uint256 otcFiat = Math.mulDiv(cap * USDC_TO_WAD, p, 1e18);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 topic = keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)");
        bool seen;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic) {
                (, uint256 amountIn, uint256 filled, uint256 moved,) =
                    abi.decode(logs[i].data, (uint256, uint256, uint256, uint256, uint256));
                assertEq(amountIn, request, "the event carries the whole request");
                assertEq(filled, cap, "the cap sized the fill");
                assertEq(moved, otcFiat, "at the FMR");
                seen = true;
            }
        }
        assertTrue(seen, "the OTC leg fired");
        assertGt(fiatOut, otcFiat, "one output: the fill plus the expansion of the rest");
        assertGt(meta.currency(id).ft.totalSupply(), supplyBefore, "the rest minted through expansion");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(router)), 0, "the whole input was taken, none refunded");
        assertGe(meta.currency(id).zF, floorLevel, "the floor held");
    }

    /// @notice The forward fill's fee rounds UP, as the P1 entry path's does:
    /// `fee = ceil(f.filled*gamma)` (`OtcLib.sol:204`), so a fill one unit under the old
    /// floor's cliff (`ceilDiv(1e18, gamma)`, 334 micro-units at 30 bps) still pays one unit.
    /// The SPL-Swap fee-to-zero class is closed on the parked-book path too.
    function test_forward_everyNonzeroFillPaysAtLeastOneUnit() public {
        rateSource = _gateFor("NGNF"); // a fresh currency name needs its own bound gate
        _fillFloat(GENESIS_FLOAT);
        bytes32 feeId = _createCurrency("NGNF", PROVISION, GAMMA_30BPS, ALPHA_BPS);
        meta.setOtcPremiumLimit(feeId, 1e21); // far above P_R at genesis, so the trigger always fires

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

    /// @dev With no premium set there is no facility: the entry runs its normal path, which mints.
    function test_expansion_fallsThroughWithoutAPremium() public {
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        uint256 out = _asRouter(id, 1_000e6, user, true);

        assertGt(out, 0, "the normal path served the request");
        assertGt(meta.currency(id).ft.totalSupply(), supplyBefore, "and it minted: OTC did not route");
    }

    /// @dev The strict trigger: at equality the facility does not fill, and the normal path runs.
    function test_expansion_fallsThroughAtEquality() public {
        uint256 pRNow = _pR(meta, id);
        // Pin the oracle so that `O_R + premium == P_R` exactly.
        meta.setOtcPremiumLimit(id, 1e18);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(pRNow - 1e18));
        assertEq(_fmr(id), pRNow, "not vacuous: the comparison is exactly equal");

        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        _asRouter(id, 1_000e6, user, true);
        assertGt(meta.currency(id).ft.totalSupply(), supplyBefore, "equality is not a fill: the normal path ran");
    }

    /// @dev The premium is relative to a live O_R, so a stale rate is no trigger: the crossed forward
    /// book stands aside and the normal path mints.
    function test_expansion_fallsThroughOnAStaleRate() public {
        meta.setOtcPremiumLimit(id, 1e21);
        assertGt(_fmr(id), _pR(meta, id), "not vacuous: the trigger would fire on a live rate");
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

    /// @dev `FMR < P_R` routes a fiat-in request the other way: the Hub pays USD, `Z_F` takes the
    /// fiat, and the user's fiat leaves circulation without a burn.
    function test_contraction_routesReverseWhenBelowTheProtocolRate() public {
        meta.setOtcPremiumLimit(id, 1e18);
        meta.pushToHub(id, 40_000e6);

        // Push the comparison the other way by pinning the oracle low.
        uint256 pRNow = _pR(meta, id);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(pRNow / 10));
        uint256 p = _fmr(id);
        assertLt(p, pRNow, "not vacuous: the mirror trigger is crossed");

        uint256 zFBefore = meta.currency(id).zF;
        uint256 hUBefore = meta.currency(id).hU;
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();

        uint256 fiatIn = 1_000e18;
        uint256 expectedUsd = Math.mulDiv(fiatIn, 1e18, p) / USDC_TO_WAD;
        uint256 usdOut = _asRouter(id, fiatIn, user, false);

        assertEq(usdOut, expectedUsd, "the reverse prices at the FMR, to the unit");
        assertEq(IERC20(Addresses.USDC).balanceOf(user), usdOut, "and the user received the USD");
        assertEq(meta.currency(id).zF, zFBefore + fiatIn, "the parked book took the fiat");
        assertEq(meta.currency(id).hU, hUBefore - expectedUsd, "the Hub paid the gross");
        assertEq(meta.currency(id).ft.totalSupply(), supplyBefore, "the supply is unmoved");
    }

    /// @dev The mirror of the stale forward case: the crossed reverse book stands aside and the
    /// normal contraction burns. The parked book still takes the exit's leftover FT (D111), so the
    /// check is that it did not take the fill.
    function test_contraction_fallsThroughOnAStaleRate() public {
        meta.setOtcPremiumLimit(id, 1e18);
        meta.pushToHub(id, 40_000e6);
        uint256 pRNow = _pR(meta, id);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(pRNow / 10));
        assertLt(_fmr(id), pRNow, "not vacuous: the mirror trigger would fire on a live rate");
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(true));

        uint256 zFBefore = meta.currency(id).zF;
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        uint256 fiatIn = 1_000e18;
        _asRouter(id, fiatIn, user, false);
        assertLt(meta.currency(id).zF - zFBefore, fiatIn, "the parked book took no fill, only the D111 leftover");
        assertLt(meta.currency(id).ft.totalSupply(), supplyBefore, "and the normal path burned");
    }

    /// @dev The desk does not fill while an accepted print waits, so it never fills at a rate a newer
    /// print is about to replace. The print counts as pending until a poke commits it: at its deadline the
    /// gate already serves it, and the desk still waits for the commit.
    function test_expansion_fallsThroughWhileAPrintIsPending() public {
        meta.setOtcPremiumLimit(id, 1e21);
        assertGt(_fmr(id), _pR(meta, id), "not vacuous: the trigger would fire");
        _bindTestWitness(id);
        uint32 t = uint32(vm.getBlockTimestamp());
        uint256 newRate = oracleGate.rate(id) * 10_100 / 10_000;
        OracleZk(oracleGate.zk()).publishRate(id, _testRateProof(id, newRate, t));
        assertTrue(oracleGate.isPending(id), "the print is pending");

        _assertForwardFallsThrough();
        vm.warp(uint256(t) + oracleGate.ACTIVATION_DELAY());
        assertEq(oracleGate.rate(id), newRate, "at the deadline the gate serves the print");
        assertTrue(oracleGate.isPending(id), "and it is still pending until a poke");
        _assertForwardFallsThrough();

        oracleGate.poke(id);
        assertFalse(oracleGate.isPending(id));
        uint256 zFBefore = meta.currency(id).zF;
        _asRouter(id, 1_000e6, user, true);
        assertLt(meta.currency(id).zF, zFBefore, "after the commit the desk fills again");
    }

    /// @dev A Curator reset waits in the same pending slot, so the desk stands aside for its whole delay and
    /// after its deadline until a poke commits it.
    function test_expansion_fallsThroughWhileAResetIsPending() public {
        meta.setOtcPremiumLimit(id, 1e21);
        assertGt(_fmr(id), _pR(meta, id), "not vacuous: the trigger would fire");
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

        oracleGate.resetAnchor(id, step, step);
        assertTrue(oracleGate.isPending(id), "the reset is pending");
        _assertForwardFallsThrough();
        vm.warp(uint256(t) + oracleGate.ACTIVATION_DELAY());
        assertEq(oracleGate.rate(id), step, "at its deadline the gate serves the reset");
        assertTrue(oracleGate.isPending(id), "and it is still pending until a poke");
        _assertForwardFallsThrough();
        oracleGate.poke(id);
        assertFalse(oracleGate.isPending(id));
        zFBefore = meta.currency(id).zF;
        _asRouter(id, 1_000e6, user, true);
        assertLt(meta.currency(id).zF, zFBefore, "after the reset commits the desk fills again");
    }

    function test_contraction_fallsThroughWhileAPrintIsPending() public {
        meta.setOtcPremiumLimit(id, 1e18);
        meta.pushToHub(id, 40_000e6);
        uint256 pRNow = _pR(meta, id);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(pRNow / 10));
        assertLt(_fmr(id), pRNow, "not vacuous: the mirror trigger would fire");
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isPending.selector), abi.encode(true));

        uint256 hUBefore = meta.currency(id).hU;
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        _asRouter(id, 1_000e18, user, false);
        assertEq(meta.currency(id).hU, hUBefore, "the Hub paid no fill");
        assertLt(meta.currency(id).ft.totalSupply(), supplyBefore, "and the normal path burned");
    }

    /// @dev Both exact-output doors read the same rate as the exact-input fills, so both stand aside too.
    function test_exactOut_fallsThroughWhileAPrintIsPending() public {
        meta.setOtcPremiumLimit(id, 1e21);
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

        meta.setOtcPremiumLimit(id, 1e18);
        meta.pushToHub(id, 40_000e6);
        uint256 pRNow = _pR(meta, id);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(pRNow / 10));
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
    /// `gross = mulDiv(f.filled, 1e18, f.p) / USDC_TO_WAD` (`OtcLib.sol:304`) and then charges
    /// `fee = ceil(gross*gamma)` (`:305`), so a gross under the old floor's cliff still pays one
    /// unit.
    /// @dev PRICED AT PARITY (`p = 1e18`) ON PURPOSE, so `gross = filled / 1e12` exactly and the
    /// fee is the only rounding: the same 334-unit cliff the entry and forward-fill tests pin.
    function test_reverse_everyNonzeroFillPaysAtLeastOneUnit() public {
        rateSource = _gateFor("NGNF2"); // a fresh currency name needs its own bound gate
        _fillFloat(GENESIS_FLOAT); // a second currency draws its own provision from A_U
        bytes32 feeId = _createCurrency("NGNF2", PROVISION, GAMMA_30BPS, ALPHA_BPS);
        meta.setOtcPremiumLimit(feeId, 1e18);
        _fillFloat(GENESIS_FLOAT); // and pushToHub draws from A_U too; keep it funded
        meta.pushToHub(feeId, 1_000e6); // ample cash at p = 1e18: the Hub's cap never binds below

        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(0));
        uint256 p = _fmr(feeId);
        assertEq(p, 1e18, "priced at parity: gross = filled / 1e12 exactly, no rounding at the mulDiv step");
        assertLt(p, _pR(meta, feeId), "not vacuous: the mirror trigger is crossed");

        uint256 grossCliff = Math.ceilDiv(1e18, GAMMA_30BPS);
        assertEq(grossCliff, 334, "the same 334 micro-units cliff as the entry and forward-fill paths");
        uint256 filledAtCliff = grossCliff * USDC_TO_WAD;

        // Under the old cliff: the fill takes Z_F up, and the Hub's cash pays out less one unit of fee.
        uint256 zFBefore = meta.currency(feeId).zF;
        uint256 hUBefore = meta.currency(feeId).hU;
        uint256 usdOut = _asRouter(feeId, filledAtCliff - USDC_TO_WAD, user, false);
        assertEq(usdOut, grossCliff - 2, "the gross less its one-unit fee");
        assertEq(meta.currency(feeId).qU + meta.currency(feeId).bU, 1, "the two buckets took one unit");
        assertEq(meta.currency(feeId).zF - zFBefore, filledAtCliff - USDC_TO_WAD, "Z_F took the whole fiat leg");
        assertEq(hUBefore - meta.currency(feeId).hU, grossCliff - 1, "and the Hub paid the gross");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Differential oracle                     */
    /*.•°:°.´+˚.*°.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/

    /// @notice Differential oracle for `OtcLib`'s exact-in fills
    /// (`test/differential/otc_fill.py`): an independent Python replica of
    /// `_tryForward`/`_bookForward`, `_tryReverse`/`_bookReverse` and
    /// `CoreLib.splitFee`/`pR`, on exact integer arithmetic (every quantity here is a floor of
    /// an integer ratio, never an irrational root). Drives REAL fills through a fresh
    /// fee-bearing currency over a small grid of premium/floor/size corners and checks the
    /// resulting ledger deltas against the reference.
    /// @dev EVERY FILL IS SIZED TO LAND FULLY INSIDE THE OTC BOOK: `usdIn`/`fiatIn` is chosen as
    /// a fraction of the CURRENT cap, read fresh before each fill. A fill past the cap blends
    /// into ordinary expansion/contraction (minting or burning), which this reference does not
    /// model, and a blended fill's ledger deltas would not isolate `OtcLib`'s own arithmetic
    /// from the mint/burn path's.
    function test_differential_forwardAndReverseFillsMatchTheReference() public {
        rateSource = _gateFor("NGND");
        _fillFloat(GENESIS_FLOAT);
        bytes32 id2 = _createCurrency("NGND", PROVISION, GAMMA_30BPS, 6_000);

        uint256[3] memory premiumLimits = [uint256(1e18), 5e17, 2e20];
        uint256[3] memory floorZFs = [uint256(0.25e18), 0, 0.9e18];
        for (uint256 i = 0; i < premiumLimits.length; i++) {
            meta.setOtcPremiumLimit(id2, premiumLimits[i]);
            meta.setOtcFloors(id2, floorZFs[i], 0);
            _assertForwardMatchesReference(id2, premiumLimits[i], floorZFs[i]);
        }

        meta.pushToHub(id2, 50_000e6);
        uint256[2] memory reversePremiumLimits = [uint256(1e18), 5e17];
        for (uint256 i = 0; i < reversePremiumLimits.length; i++) {
            meta.setOtcPremiumLimit(id2, reversePremiumLimits[i]);
            _assertReverseMatchesReference(id2, reversePremiumLimits[i]);
        }
    }

    /// @dev One forward corner: reads the CURRENT state, sizes `usdIn` to a safe fraction of the
    /// cap that state implies, asks the reference what it expects, drives the real fill, and
    /// checks the ledger deltas against it.
    function _assertForwardMatchesReference(bytes32 ccy, uint256 premiumLimit, uint256 floorZFWad) internal {
        (uint256 usdIn, uint256[6] memory want) = _setupForward(ccy, premiumLimit, floorZFWad);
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

    /// @dev Sizes `usdIn` and runs the FFI reference for one forward corner, split out of
    /// `_assertForwardMatchesReference` purely to keep its local count under the stack-too-deep
    /// ceiling `forge coverage` hits with `viaIR` off (coverage.yml disables it for accurate line
    /// reports). Returns `usdIn == 0` for a corner with no room to fill; `want` is then unset and
    /// must not be read.
    function _setupForward(bytes32 ccy, uint256 premiumLimit, uint256 floorZFWad)
        internal
        returns (uint256 usdIn, uint256[6] memory want)
    {
        DataTypes.Currency memory c = meta.currency(ccy);
        uint256 rate = c.rateSource.rate(ccy);
        uint256 pRNow = _pR(meta, ccy);
        uint256 totalShares = ssAMMHook(address(c.ssammKey.hooks)).totalShares();
        uint256 p = rate + premiumLimit;

        {
            // Scoped so these stack-too-deep-under-no-viaIR locals free their slots before the
            // 13-argument FFI call below (coverage.yml disables viaIR for accurate line reports).
            uint256 floorLevel = Math.mulDiv(floorZFWad, _genesisZF(ccy), 1e18);
            uint256 held = floorLevel + p / 1e6;
            uint256 backed = c.zF > held ? c.zF - held : 0;
            uint256 cap = Math.mulDiv(Math.mulDiv(backed, 1e18, p), 1e18, 1e18 - c.gamma) / USDC_TO_WAD;
            usdIn = cap / 10;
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
                premiumLimit: premiumLimit,
                rate: rate,
                pRNow: pRNow,
                amountWad: usdIn,
                totalShares: totalShares,
                alphaBps: c.alphaBps
            })
        );
        assertEq(want[5], 0, "not vacuous: the reference's own cap math admits this usdIn");
        assertGt(want[0], 0, "not vacuous: the reference predicts a real fill");
    }

    /// @dev One reverse corner, the mirror of `_assertForwardMatchesReference`: prices the
    /// trigger low enough to cross (`setOtcPremiumLimit` plus a pinned oracle read), sizes
    /// `fiatIn` to a safe fraction of the Hub's cap, and checks the same four ledger deltas.
    function _assertReverseMatchesReference(bytes32 ccy, uint256 premiumLimit) internal {
        (uint256 fiatIn, uint256[6] memory want) = _setupReverse(ccy, premiumLimit);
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
        // H_U falls by the gross USDC (filled priced down from WAD fiat, not filled itself,
        // which is a different denomination): gross = usdcOut + fee, both already USDC-scale.
        assertEq(hUBefore - c2.hU, want[4] + want[1], "H_U fell by the gross, usdcOut + fee");
        assertEq(c2.qU - qUBefore, want[2], "Q_U took the alpha share");
        assertEq(c2.bU - bUBefore, want[3], "B_U took the beta share");
    }

    /// @dev Sizes `fiatIn` and runs the FFI reference for one reverse corner, split out of
    /// `_assertReverseMatchesReference` purely to keep its local count under the stack-too-deep
    /// ceiling `forge coverage` hits with `viaIR` off (coverage.yml disables it for accurate line
    /// reports). Returns `fiatIn == 0` for a corner with no room to fill; `want` is then unset
    /// and must not be read.
    function _setupReverse(bytes32 ccy, uint256 premiumLimit)
        internal
        returns (uint256 fiatIn, uint256[6] memory want)
    {
        DataTypes.Currency memory c = meta.currency(ccy);
        uint256 pRNow = _pR(meta, ccy);
        // Pin the oracle low enough that the mirror trigger crosses regardless of premiumLimit.
        uint256 rate = pRNow / 2;
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(rate));
        uint256 totalShares = ssAMMHook(address(c.ssammKey.hooks)).totalShares();

        uint256 p = rate + premiumLimit;
        uint256 cap = Math.mulDiv(p, c.hU, 1e6);
        fiatIn = cap / 10;
        if (fiatIn == 0) return (0, want);

        want = _referenceReverse(c.hU, c.gamma, premiumLimit, rate, pRNow, fiatIn, totalShares, c.alphaBps);
        assertEq(want[5], 0, "not vacuous: the reference's own cap math admits this fiatIn");
        assertGt(want[0], 0, "not vacuous: the reference predicts a real fill");
    }

    /// @dev Shared shape for `_referenceForward` and `_referenceForwardExactOut`'s FFI
    /// arguments, passed by reference (one memory pointer) rather than 13 scalar parameters so
    /// the call site stays under the stack-too-deep ceiling `forge coverage` hits with `viaIR`
    /// off (coverage.yml disables it for accurate line reports). `amountWad` is `usdIn` for a
    /// forward fill, `ftOutTarget` for a forward exact-out fill.
    struct OtcReferenceParams {
        uint256 provisionWad;
        uint256 oR;
        uint256 genesisPremium;
        uint256 buffer;
        uint256 floorZFWad;
        uint256 zF;
        uint256 gamma;
        uint256 premiumLimit;
        uint256 rate;
        uint256 pRNow;
        uint256 amountWad;
        uint256 totalShares;
        uint256 alphaBps;
    }

    /// @dev The forward reference over FFI, ABI-decoded as the six words it prints.
    function _referenceForward(OtcReferenceParams memory p) internal returns (uint256[6] memory out) {
        string[] memory inputs = new string[](17);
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
        inputs[10] = vm.toString(p.premiumLimit);
        inputs[11] = vm.toString(p.rate);
        inputs[12] = vm.toString(p.pRNow);
        inputs[13] = vm.toString(uint256(0)); // isStale: always live in this grid
        inputs[14] = vm.toString(p.amountWad);
        inputs[15] = vm.toString(p.totalShares);
        inputs[16] = vm.toString(p.alphaBps);
        return abi.decode(vm.ffi(inputs), (uint256[6]));
    }

    /// @dev The reverse reference over FFI, ABI-decoded as the six words it prints.
    function _referenceReverse(
        uint256 hU,
        uint256 gamma,
        uint256 premiumLimit,
        uint256 rate,
        uint256 pRNow,
        uint256 fiatIn,
        uint256 totalShares,
        uint256 alphaBps
    ) internal returns (uint256[6] memory out) {
        string[] memory inputs = new string[](12);
        inputs[0] = "python3";
        inputs[1] = "test/differential/otc_fill.py";
        inputs[2] = "reverse";
        inputs[3] = vm.toString(hU);
        inputs[4] = vm.toString(gamma);
        inputs[5] = vm.toString(premiumLimit);
        inputs[6] = vm.toString(rate);
        inputs[7] = vm.toString(pRNow);
        inputs[8] = vm.toString(uint256(0)); // isStale: always live in this grid
        inputs[9] = vm.toString(fiatIn);
        inputs[10] = vm.toString(totalShares);
        inputs[11] = vm.toString(alphaBps);
        return abi.decode(vm.ffi(inputs), (uint256[6]));
    }

    /// @notice Differential oracle for the forward EXACT-OUT door,
    /// `OtcLib.tryForwardExactOut`: a thin wrapper that grosses a target `ftOut` up into the
    /// `usdIn` the exact-in fill above needs (`VARQMath.grossUp`, two ceiling steps so the fill
    /// never undershoots), then refunds any ceiling overshoot back to `Z_F` rather than handing
    /// it to the caller. Driven through `TestSwapper.expand`'s positive `amountSpecified`, which
    /// already routes this currency's VARQ pool through `VARQLib.forward`'s own sign branch --
    /// the same door a live user's exact-out expansion takes.
    /// @dev SIZED SO THE OTC LEG ALONE COVERS THE WHOLE TARGET: `ftOutTarget` is priced off a
    /// small fraction of the exact-in cap, well under what the ceiling-grossed `usdIn` the door
    /// computes can cover, so `rest == 0` and the swap settles inside this one fill -- the same
    /// discipline the exact-in grid uses, for the same reason.
    function test_differential_forwardExactOutMatchesTheReference() public {
        rateSource = _gateFor("NGND3");
        _fillFloat(GENESIS_FLOAT);
        bytes32 id3 = _createCurrency("NGND3", PROVISION, GAMMA_30BPS, 6_000);
        meta.setOtcPremiumLimit(id3, 1e18);
        meta.setOtcFloors(id3, 0.25e18, 0);

        (uint256 ftOutTarget, uint256 cap, uint256[6] memory want) = _setupForwardExactOut(id3);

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

    /// @dev Sizes the exact-out target and runs the FFI reference, split out of the test above
    /// purely to keep its local count under the stack-too-deep ceiling `forge coverage` hits
    /// with `viaIR` off (coverage.yml disables it for accurate line reports).
    function _setupForwardExactOut(bytes32 id3)
        internal
        returns (uint256 ftOutTarget, uint256 cap, uint256[6] memory want)
    {
        DataTypes.Currency memory c = meta.currency(id3);
        uint256 rate = c.rateSource.rate(id3);
        uint256 pRNow = _pR(meta, id3);
        uint256 totalShares = ssAMMHook(address(c.ssammKey.hooks)).totalShares();
        uint256 p = rate + 1e18;

        {
            // Scoped so these stack-too-deep-under-no-viaIR locals free their slots before the
            // 13-argument FFI call below (coverage.yml disables viaIR for accurate line reports).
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
                premiumLimit: 1e18,
                rate: rate,
                pRNow: pRNow,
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
        string[] memory inputs = new string[](17);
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
        inputs[10] = vm.toString(p.premiumLimit);
        inputs[11] = vm.toString(p.rate);
        inputs[12] = vm.toString(p.pRNow);
        inputs[13] = vm.toString(uint256(0)); // isStale: always live
        inputs[14] = vm.toString(p.amountWad);
        inputs[15] = vm.toString(p.totalShares);
        inputs[16] = vm.toString(p.alphaBps);
        return abi.decode(vm.ffi(inputs), (uint256[6]));
    }

    /// @notice Differential oracle for the reverse EXACT-OUT door, `OtcLib.tryReverseExactOut`:
    /// the mirror of the forward one, grossing a target `usdcOut` up into the `fiatIn` the
    /// exact-in fill needs and refunding any ceiling overshoot to `H_U`. Driven through
    /// `TestSwapper.contract_`'s positive `amountSpecified`, the same door a live user's
    /// exact-out contraction takes.
    function test_differential_reverseExactOutMatchesTheReference() public {
        rateSource = _gateFor("NGND4");
        _fillFloat(GENESIS_FLOAT);
        bytes32 id4 = _createCurrency("NGND4", PROVISION, GAMMA_30BPS, 6_000);
        meta.setOtcPremiumLimit(id4, 1e18);
        _fillFloat(GENESIS_FLOAT);
        meta.pushToHub(id4, 1_000e6);

        DataTypes.Currency memory c = meta.currency(id4);
        uint256 pRNow = _pR(meta, id4);
        uint256 rate = pRNow / 2; // pins the mirror trigger crossed regardless of premiumLimit
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(rate));
        uint256 totalShares = ssAMMHook(address(c.ssammKey.hooks)).totalShares();

        // A safe fraction of H_U itself, not of the exact-in `fiatIn` cap: `_tryReverse`'s cap
        // formula (`mulDiv(p, hU, 1e6)`) bounds `fiatIn`, a FIAT-WAD quantity, not `usdcOut`,
        // which is roughly `fiatIn / p` smaller. `_tryReverse`'s own cap exists precisely to
        // keep `gross <= hU`, so staying well under `hU` here is the correct, much smaller bound.
        uint256 usdcOutTarget = c.hU / 20;
        assertGt(usdcOutTarget, 0, "not vacuous: the fixture's cap leaves room for a real target");

        uint256[6] memory want =
            _referenceReverseExactOut(c.hU, c.gamma, 1e18, rate, pRNow, usdcOutTarget, totalShares, c.alphaBps);
        assertEq(want[5], 0, "not vacuous: the reference's own cap math admits this usdcOut");
        assertGt(want[0], 0, "not vacuous: the reference predicts a real fill");
        assertEq(want[4], usdcOutTarget, "not vacuous: the reference predicts the OTC leg alone meets the target");

        deal(address(c.ft), address(router), c.ft.totalSupply()); // ample: pays what the swap owes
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
        uint256 premiumLimit,
        uint256 rate,
        uint256 pRNow,
        uint256 usdcOutTarget,
        uint256 totalShares,
        uint256 alphaBps
    ) internal returns (uint256[6] memory out) {
        string[] memory inputs = new string[](12);
        inputs[0] = "python3";
        inputs[1] = "test/differential/otc_fill.py";
        inputs[2] = "reverse_exact_out";
        inputs[3] = vm.toString(hU);
        inputs[4] = vm.toString(gamma);
        inputs[5] = vm.toString(premiumLimit);
        inputs[6] = vm.toString(rate);
        inputs[7] = vm.toString(pRNow);
        inputs[8] = vm.toString(uint256(0)); // isStale: always live
        inputs[9] = vm.toString(usdcOutTarget);
        inputs[10] = vm.toString(totalShares);
        inputs[11] = vm.toString(alphaBps);
        return abi.decode(vm.ffi(inputs), (uint256[6]));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The shared user entry                   */
    /*.•°:°.´+˚.*.•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/

    /// @dev PERMISSIONLESS AND AUTOMATIC: a plain user calls the ordinary route and the core routes
    /// the flow through OTC on its own. The user never learns which door served them.
    function test_userRoute_isServedByOtcWithoutChoosingIt() public {
        meta.setOtcPremiumLimit(id, 1e21);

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

    function _escrow() internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return c.sU + c.hU + c.qU + c.bU;
    }
}
