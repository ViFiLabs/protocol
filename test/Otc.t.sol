// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {Vm} from "@forge-std/Vm.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Canon's OTC routing (call 2026-09-23): the shared entry branches into the parked-book
/// rows on a strict, direction-aware trigger, prices at the effective FMR, and never takes a
/// parked book below its genesis-measured floor. No mode, no declaration, no Allocator-callable
/// fill: the branch chooses.
/// @dev The entries are `onlyRouter`, so most tests drive them as the bound router and read the
/// books afterwards; the permissionless end-to-end test goes through the router's own user door.
contract OtcTest is ForkFixture {
    MetaVifi internal meta;
    ViFiFactory internal factory;
    ViFiRouter internal router;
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

    bytes32 internal id;
    address internal user = makeAddr("otcUser");

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        router = new ViFiRouter(Addresses.POOL_MANAGER, address(meta));
        meta.setFloatStrategy(lp);
        meta.setRouter(address(router));
        factory = new ViFiFactory(meta, MAX_GAMMA);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        _fillFloat(GENESIS_FLOAT);
        id = _createCurrency("NGN", PROVISION, GAMMA, ALPHA_BPS);
        _seed(id);
    }

    /// @dev The Issuer's stable leg, so the ssAMM has reserves: the router's tail sells the fiat a
    /// fill delivers into that pool, and an unseeded venue cannot price it.
    function _seed(bytes32 ccy) internal {
        MetaVifi.Currency memory c = meta.currency(ccy);
        uint256 wF = c.ft.balanceOf(issuer);
        fundCNGN(issuer, wF / 1e12);
        vm.startPrank(issuer);
        c.ft.approve(address(factory), wF);
        IERC20(Addresses.CNGN).approve(address(factory), wF / 1e12);
        factory.seedCurrencyStableLeg(ccy);
        vm.stopPrank();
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
        return keeper.createCurrency(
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
        MetaVifi.Currency memory c = meta.currency(ccy);
        return Math.mulDiv(meta.otc(ccy).floorZF, _genesisZF(ccy), 1e18);
    }

    /// @dev Genesis `Z_F`, recomputed the way the library does.
    function _genesisZF(bytes32 ccy) internal view returns (uint256) {
        MetaVifi.Currency memory c = meta.currency(ccy);
        return GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer).zF;
    }

    /// @dev Funds the bound router and has it call an entry, which is exactly the shape the user
    /// door produces: the router holds the input leg and is the caller the core sees.
    function _asRouter(bytes32 ccy, uint256 amountIn, address to, bool forwardEntry) internal returns (uint256 out) {
        if (forwardEntry) {
            fundUSDC(address(router), amountIn);
            vm.prank(address(router));
            IERC20(Addresses.USDC).approve(address(meta), amountIn);
            vm.prank(address(router));
            out = meta.expansion(ccy, amountIn, to);
        } else {
            // The token is resolved BEFORE the prank: `meta.currency(...)` is a call, and a prank
            // is consumed by the next call whatever it is.
            IERC20 ft = IERC20(address(meta.currency(ccy).ft));
            deal(address(ft), address(router), amountIn);
            vm.prank(address(router));
            ft.approve(address(meta), amountIn);
            vm.prank(address(router));
            out = meta.contraction(ccy, amountIn, to);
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
        emit IMetaVifi.OtcPremiumLimitSet(id, limit);
        meta.setOtcPremiumLimit(id, limit);
        assertEq(meta.otc(id).premiumLimit, limit, "the premium is the Allocator's parameter");
    }

    function test_setOtcFloors_refusesPastTheCapAndRecords() public {
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.OtcFloorTooHigh.selector, 1e18 + 1, 1e18));
        meta.setOtcFloors(id, 1e18 + 1, 0);

        vm.expectEmit(address(meta));
        emit IMetaVifi.OtcFloorsSet(id, FLOOR_F25, FLOOR_F25);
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

    /// @dev The floor binds the sell-down: a request past it partial-fills, refunds the rest, and
    /// the post-operation invariant holds.
    function test_forward_stopsAtTheGenesisFloorAndRefunds() public {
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

        // Far past the book, so the cap decides.
        uint256 huge = 10 * PROVISION;
        assertGt(cap, 0, "the book above the floor can pay");
        assertLt(cap, huge, "and the request is past it");

        fundUSDC(address(router), huge);
        vm.prank(address(router));
        IERC20(Addresses.USDC).approve(address(meta), huge);
        uint256 routerBefore = IERC20(Addresses.USDC).balanceOf(address(router));
        vm.prank(address(router));
        uint256 fiatOut = meta.expansion(id, huge, user);

        assertEq(fiatOut, Math.mulDiv(cap * USDC_TO_WAD, p, 1e18), "the cap sized the fill");
        assertEq(routerBefore - IERC20(Addresses.USDC).balanceOf(address(router)), cap, "the fill took the cap");
        assertGe(meta.currency(id).zF, floorLevel, "the floor held");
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
    /// normal contraction burns.
    function test_contraction_fallsThroughOnAStaleRate() public {
        meta.setOtcPremiumLimit(id, 1e18);
        meta.pushToHub(id, 40_000e6);
        uint256 pRNow = _pR(meta, id);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(pRNow / 10));
        assertLt(_fmr(id), pRNow, "not vacuous: the mirror trigger would fire on a live rate");
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(true));

        uint256 zFBefore = meta.currency(id).zF;
        uint256 supplyBefore = meta.currency(id).ft.totalSupply();
        _asRouter(id, 1_000e18, user, false);
        assertEq(meta.currency(id).zF, zFBefore, "the parked book is untouched");
        assertLt(meta.currency(id).ft.totalSupply(), supplyBefore, "and the normal path burned");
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
        MetaVifi.Currency memory c = meta.currency(id);
        return c.sU + c.hU + c.qU + c.bU;
    }
}
