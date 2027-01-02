// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice The airlock's third boundary, canon `core-maths.md` §5.4: `H_U <-> C_U`, the
/// deploy and convert legs — **P6** `(+d, 0, 0, 0, -d | +d, 0)` and **P5**
/// `(-e, 0, 0, 0, +e | -e, 0)`, both `E_U`-neutral (`:601`, `:602`).
/// @dev WHAT THIS PAIR MADE POSSIBLE, and it is more than two functions. `C_U` is canon's
/// convergence purse: the over-collateralization that pays for repricing (§4). Until the
/// airlock separated the buckets this POC could not name it — the buffer sat inside `aU`,
/// where `maxDraw()` handed it to the float strategy — so `GenesisMath:52`'s `g.cU` had no
/// consumer, `RR = S_U/S_R` could not be computed, and the yield mark had nowhere
/// canon-shaped to land. All three close here.
/// @dev THERE IS NO `Currency.cU` FIELD AND THAT IS DELIBERATE. Canon defines `C_U = S_U - S_R` as an IDENTITY
/// (`core-maths.md:72`, `:100`, `:149`) and leaves it out of the four-term escrow
/// `E_U = S_U + Q_U + B_U + H_U` — Theorem 1 prints `Delta C_U` after the bar for exactly
/// that reason (`:596`). A stored fifth bucket would have four sites to drift from the
/// identity; derived, P1's and P7's `+Delta_U(1-lambda)` fall out for free and P2's and
/// P8's sub-unit dust books itself. The consequence this suite asserts is that the
/// `E_U`-neutral sum is `sU + hU`, NOT `sU + hU + cU` — a sum with the purse in it
/// double-counts and moves by `+/-d` across both passages.
/// @dev GENESIS IS NOW DEFINITION 10, WHICH IS WHY THE HUB OPENS EMPTY. Canon says the
/// buffer arrives "by the float-leg and P6 rows" (`:566`); `registerCurrency` runs both, so
/// the published state is `S_U = E_U = Delta^gen_U`, `H_U = 0`, `C_U = zeta*Delta^gen_U`.
/// Every P6 test below therefore funds the hub with the float leg first — canon's own
/// composite, "an empty hub is replenished first via the float leg" (`:420`).
contract HeadroomTest is ForkFixture {
    /// @dev The keeper bound to each factory this suite deploys: several cores live side by side.
    mapping(address factory => VifiKeeper) internal keeperOf;

    MetaVifi internal meta;
    ViFiFactory internal factory;
    ssAMMHook internal hook;
    address internal rateSource;

    // Airlock.t.sol's fixture, so the two suites read against the same construction: float
    // 200,000, provision 100,000, zeta = 0.5.
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;

    // Definition 10 at this fixture, all four terms. `S_R = (1-zeta)*Delta^gen_U` is what
    // the mint leg seeded; `S_U` is the whole provision; the purse is the difference.
    uint256 internal constant GENESIS_SR = 50_000e6;
    uint256 internal constant GENESIS_PURSE = 50_000e6;

    // `RR = S_U/S_R = 100,000/50,000` at genesis, against ForkFixture's `RR^max = 1.5`.
    uint256 internal constant GENESIS_RR = 2e18;

    // P5's harvest at that state: `e = S_U - RR^max*S_R = 100,000 - 1.5*50,000`.
    uint256 internal constant EXCESS = 25_000e6;

    // What the float leg pushes in before a P6, and what P6 then deploys. Unequal, so a
    // passage that drained the hub flat would not pass a test written for a partial one.
    uint256 internal constant HUB_FUNDING = 40_000e6;
    uint256 internal constant DEPLOY = 15_000e6;

    // I_R is 5% of the fixture gate genesis rate.
    uint256 internal constant PREMIUM = 66650670505745287797;

    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        (meta, factory) = _deployAt(RR_MAX);
    }

    /// @dev A core and its factory at a chosen `RR^max`. Taken as a parameter because the
    /// cap is a constructor immutable, so the at-the-cap boundary below cannot be reached by
    /// moving the state — it needs a differently-capped core.
    function _deployAt(uint256 cap) internal returns (MetaVifi metaVifi, ViFiFactory f) {
        metaVifi = _deployGovernedCore(cap);
        // `lp` stands in for the Task-9 float strategy, as every other suite binds it: the
        // float pair is gated, so `_fillFloat` reverts `Core__NotVault` without this.
        metaVifi.setVault(lp);
        f = _deployFactory(metaVifi);
        metaVifi.setFactory(address(f));
        keeperOf[address(f)] = _deployKeeper(metaVifi, f);
    }

    function _fillFloat(MetaVifi metaVifi, uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), amount);
        metaVifi.putFloat(amount);
        vm.stopPrank();
    }

    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`.
    function _createCurrency(ViFiFactory f, string memory currencyName, uint256 provision) internal returns (bytes32) {
        hook = _deployHookFor(SSAMM_A);
        return _admit(keeperOf[address(f)], _currencyParams(currencyName, provision));
    }

    /// @dev The admission parameters, built out of line so each caller stays inside the compiler's stack limit.
    function _currencyParams(string memory currencyName, uint256 provision)
        internal
        returns (ViFiFactory.CurrencyParams memory)
    {
        return ViFiFactory.CurrencyParams({
            currencyName: currencyName,
            rwaFiat: Addresses.CNGN,
            rateSource: _rateSourceFor(currencyName, rateSource),
            issuer: issuer,
            provision: provision,
            premium: PREMIUM,
            buffer: BUFFER,
            gamma: GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: SSAMM_FEE,
            ssammHook: address(hook),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: VPAMM_FEE,
            vpammTickSpacing: VPAMM_TICK_SPACING
        });
    }

    function _genesis() internal returns (bytes32 id) {
        _fillFloat(meta, GENESIS_FLOAT);
        id = _createCurrency(factory, "NGN", PROVISION);
    }

    /// @dev Canon's four-term escrow `E_U = S_U + Q_U + B_U + H_U` (`core-maths.md:147`),
    /// reduced to the two buckets this POC keeps. Written out here rather than read off the
    /// core so a core that dropped a term cannot agree with it — and written WITHOUT `cU`,
    /// which is the whole point: the purse lives inside `S_U`, not beside it.
    function _eU(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return c.sU + c.hU;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*        `C_U` itself: the identity, and its genesis value      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `C_U = S_U - S_R` (`core-maths.md:72`), asserted against the two supplies read
    /// INDEPENDENTLY of the core's own view — `S_R` off the RT token's total supply, which
    /// the R-location invariant `S_R = X_R + Z_R` (`:150`) is what makes a legitimate read.
    /// A `cU()` that returned a stored number could agree with itself; it cannot agree with
    /// this.
    function test_cU_isTheOverCollateralizationIdentity() public {
        bytes32 id = _genesis();
        DataTypes.Currency memory c = meta.currency(id);

        assertEq(_cU(meta, id), c.sU - c.rt.totalSupply() / 1e12, "C_U = S_U - S_R, off the supply itself");
        assertEq(_cU(meta, id), GENESIS_PURSE, "which at this genesis is zeta*Delta^gen_U");
        assertEq(c.rt.totalSupply() / 1e12, GENESIS_SR, "against the (1-zeta) mint leg as S_R");
    }

    /// @dev `RR = S_U/S_R` (Definition 5, `core-maths.md:218`) — the ratio the whole convert
    /// leg keys on, and one this POC could not compute before the airlock: with the buffer
    /// inside `aU` the escrow this divides was not the escrow canon names.
    /// @dev `1/(1-zeta)` EXACTLY, which is Definition 10 read as a ratio rather than as four
    /// amounts, and it is above `ForkFixture.RR_MAX` — so a fresh genesis already has excess
    /// for P5 to harvest.
    function test_rr_atGenesisIsOneOverOneMinusZeta() public {
        bytes32 id = _genesis();
        assertEq(_rr(meta, id), GENESIS_RR, "RR = S_U/S_R = 1/(1-zeta)");
        assertGt(_rr(meta, id), RR_MAX, "and the genesis state opens above the cap");
    }

    /// @dev The cap is a constructor immutable and canon makes `RR = 1` a floor rather than a
    /// band ("the pause cannot re-arm below RR = 1", `core-maths.md:236`), so a sub-par cap
    /// is refused at construction: below par P5 would harvest the purse past empty and into
    /// the escrow standing behind live claims. Pinned by selector with the offending value.
    /// @dev Constructed directly rather than through `_deployGovernedCore`, and that is not
    /// stylistic: the helper deploys a `VifiGovernance` FIRST, which would consume the
    /// `expectRevert` on a construction that is supposed to succeed and leave the assertion
    /// measuring nothing. A test that pins a constructor's own refusal has to call that
    /// constructor as the very next call.
    function test_constructor_refusesARrMaxBelowPar() public {
        address gov = address(_deployGovernance(address(this)));
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__RrMaxBelowPar.selector, 1e18 - 1));
        _implementationWith(gov, 1e18 - 1, DEFEND_CAP_BPS);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             P6 — deploy, `H_U -> C_U` (governance)           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canon's P6 row term by term (`core-maths.md:602`): `Delta S_U = +d`,
    /// `Delta H_U = -d`, `Delta C_U = +d`, and every other column zero. `S_R` is asserted
    /// unchanged because that is what makes the purse move at all — `C_U` is the difference,
    /// so a P6 that touched the supply would deploy a different number than it debited.
    function test_deployHubToHeadroom_movesTheHubIntoThePurse() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);

        DataTypes.Currency memory before = meta.currency(id);
        uint256 purseBefore = _cU(meta, id);
        uint256 supplyBefore = before.rt.totalSupply();

        meta.deployHubToHeadroom(id, DEPLOY);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.hU, before.hU - DEPLOY, "H_U fell by exactly d");
        assertEq(c.sU, before.sU + DEPLOY, "S_U rose by exactly d");
        assertEq(_cU(meta, id), purseBefore + DEPLOY, "and the purse gained it: Delta C_U = +d");
        assertEq(c.rt.totalSupply(), supplyBefore, "Delta S_R = 0, so nothing was minted to fund it");
        assertEq(c.zR, before.zR, "and neither parked book moved");
        assertEq(c.zF, before.zF, "");
    }

    /// @dev `E_U`-neutrality, and the sum is the one canon's escrow identity names —
    /// `S_U + Q_U + B_U + H_U` with the last two zero (`core-maths.md:147`). The second
    /// assertion is the interesting one: `sU + hU + cU` is NOT invariant, by exactly `d`,
    /// because the purse is a slice of `S_U` rather than a bucket beside it. Asserted rather
    /// than omitted, so a future reader who reaches for the three-term sum finds the answer
    /// here instead of a passing test that has quietly stopped meaning anything.
    function test_deployHubToHeadroom_isEuNeutralOnTheFourTermEscrow() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);

        uint256 eBefore = _eU(id);
        uint256 threeTermBefore = eBefore + _cU(meta, id);
        uint256 floatBefore = meta.aU();
        uint256 custodied = IERC20(Addresses.USDC).balanceOf(address(meta));

        meta.deployHubToHeadroom(id, DEPLOY);

        assertEq(_eU(id), eBefore, "E_U = S_U + H_U is invariant: canon's P6 row closes at zero");
        assertEq(_eU(id) + _cU(meta, id), threeTermBefore + DEPLOY, "and sU + hU + cU is not, by exactly d");
        assertEq(meta.aU(), floatBefore, "the float is not this passage's to spend");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(meta)), custodied, "and no dollar left the contract");
    }

    /// @dev The reclassification test: `navL()` adds `H_U` and `C_U` at par, both outside the
    /// WAD truncation the two marks share, so a bit-identical equality is available rather
    /// than a tolerance. A `navL()` that moved here would mean the deploy invented or
    /// destroyed vault equity out of a change of ledger.
    function test_deployHubToHeadroom_doesNotMoveNavL() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);

        uint256 nav = meta.navL();
        meta.deployHubToHeadroom(id, DEPLOY);

        emit log_named_uint("navL before P6", nav);
        emit log_named_uint("navL after    ", meta.navL());
        assertEq(meta.navL(), nav, "P6 moved no value: navL is bit-identical");
    }

    /// @dev The hub is the bound, and `Core__PullExceedsHub` is reused rather than a near-duplicate
    /// error minted for it: this is a third claim on the one hub ledger, after `pullFromHub`
    /// and `addDepth`. Pinned by selector with both operands, so the refusal cannot be
    /// satisfied by an underflow panic.
    function test_deployHubToHeadroom_refusesMoreThanTheHub() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__PullExceedsHub.selector, HUB_FUNDING + 1, HUB_FUNDING));
        meta.deployHubToHeadroom(id, HUB_FUNDING + 1);
    }

    /// @dev Canon's actor for P6 is GOVERNANCE — the deploy is "a *spend* of the capital
    /// owners' money in defense of a strengthening currency, gated accordingly" (`:420`) —
    /// and canon's gate for it is `onlyAllocatorWithinCapOrCurator`. A caller holding neither
    /// role is refused with the error every other role gate uses. Pinned by selector: a bare
    /// `expectRevert` would pass with the gate deleted, because the body reverts after it.
    /// @dev The prank is spent on `deployHubToHeadroom` and nothing before it — no view call
    /// stands between them, which is what `Airlock.t.sol` learned the hard way.
    function test_deployHubToHeadroom_revertsForAnUnappointedCaller() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);

        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, lp, MetaVifi.deployHubToHeadroom.selector)
        );
        vm.prank(lp);
        meta.deployHubToHeadroom(id, DEPLOY);
    }

    /// @dev An id nothing was ever registered at must be refused by name rather than credit a
    /// zero entry `navL()` never walks — the same guard both float-leg passages carry.
    function test_deployHubToHeadroom_revertsForAnUnknownCurrency() public {
        _genesis();
        bytes32 id = keccak256("NOPE");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        meta.deployHubToHeadroom(id, 1e6);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              P5 — convert, `C_U -> H_U` (keeper)             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canon's harvest `e = C_U - (RR^max - 1) S_R` (`core-maths.md:419`), computed
    /// against the fixture by hand so the assertion is not the contract's own arithmetic
    /// read back: `C_U = 50,000`, `S_R = 50,000`, `RR^max = 1.5`, so
    /// `e = 50,000 - 0.5*50,000 = 25,000`. Both of canon's forms are asserted — the stated
    /// one and the `S_U - RR^max*S_R` collapse the source computes — because they agree only
    /// if `C_U` really is `S_U - S_R`.
    function test_convertExcessHeadroom_harvestsTheExcessOverTheCap() public {
        bytes32 id = _genesis();
        DataTypes.Currency memory before = meta.currency(id);

        uint256 e = meta.convertExcessHeadroom(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(e, EXCESS, "e = C_U - (RR^max - 1) S_R, computed by hand at this fixture");
        assertEq(e, GENESIS_PURSE - (RR_MAX - 1e18) * GENESIS_SR / 1e18, "canon's stated form");
        assertEq(e, before.sU - RR_MAX * GENESIS_SR / 1e18, "and the collapse the source computes");
        assertEq(c.hU, before.hU + e, "H_U rose by exactly e");
        assertEq(c.sU, before.sU - e, "S_U fell by exactly e");
        assertEq(_cU(meta, id), GENESIS_PURSE - e, "and the purse gave up exactly it");
        assertEq(c.rt.totalSupply(), before.rt.totalSupply(), "Delta S_R = 0: no claim was burned to raise it");
    }

    /// @dev The cap is where the harvest STOPS, which is the property that makes P5 a cap
    /// rather than a drain: `RR` lands exactly on `RR^max`, and a second call is refused.
    function test_convertExcessHeadroom_leavesTheCurrencyExactlyAtTheCap() public {
        bytes32 id = _genesis();
        meta.convertExcessHeadroom(id);

        assertEq(_rr(meta, id), RR_MAX, "RR is the cap exactly, not under it");
        assertEq(_cU(meta, id), (RR_MAX - 1e18) * GENESIS_SR / 1e18, "so C_U is the (RR^max - 1) S_R canon retains");

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__HeadroomWithinCap.selector, RR_MAX, RR_MAX));
        meta.convertExcessHeadroom(id);
    }

    /// @dev `E_U`- and `navL()`-neutral, the exact mirror of P6's pair, and `A_U` untouched:
    /// P5 relocates capital inside the VFE, it does not return it to the float. The return is
    /// a separate row (`pullFromHub`), which is canon's access invariant (`:423`) and is
    /// asserted end to end in `Airlock.t.sol`.
    function test_convertExcessHeadroom_isEuNeutralAndMovesNoValue() public {
        bytes32 id = _genesis();
        uint256 eBefore = _eU(id);
        uint256 threeTermBefore = eBefore + _cU(meta, id);
        uint256 nav = meta.navL();
        uint256 floatBefore = meta.aU();
        uint256 custodied = IERC20(Addresses.USDC).balanceOf(address(meta));

        uint256 e = meta.convertExcessHeadroom(id);

        assertEq(_eU(id), eBefore, "E_U = S_U + H_U is invariant: canon's P5 row closes at zero");
        assertEq(_eU(id) + _cU(meta, id), threeTermBefore - e, "and sU + hU + cU is not, by exactly e");
        assertEq(meta.navL(), nav, "P5 moved no value: navL is bit-identical");
        assertEq(meta.aU(), floatBefore, "the float did not gain it: that needs the separate H_U -> A_U row");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(meta)), custodied, "and no dollar left the contract");
    }

    /// @dev Canon's actor for P5 is a KEEPER, and canon says why in the same breath:
    /// "mechanical, a cap not a judgment" (`core-maths.md:419`). The judgment is `RR^max`,
    /// fixed at construction; what is left is arithmetic anyone may run, so the entry point
    /// carries no gate (AGENTS.md section 6). Driven from an address that is neither the
    /// deployer nor the float strategy, and the harvest is asserted rather than merely the
    /// absence of a revert.
    function test_convertExcessHeadroom_isPermissionless() public {
        bytes32 id = _genesis();
        address keeper = makeAddr("keeper");

        vm.prank(keeper);
        uint256 e = meta.convertExcessHeadroom(id);

        assertEq(e, EXCESS, "an unprivileged keeper harvested the excess");
        assertEq(meta.currency(id).hU, e, "and it landed in the hub");
    }

    /// @dev The refusal below the cap, and it takes a differently-capped core to reach:
    /// `RR^max` is a constructor immutable, so at `RR^max = 2` a genesis opens EXACTLY at the
    /// cap (`RR = 1/(1-zeta) = 2`) and canon's trigger is a strict inequality — `RR > RR^max`
    /// — so the boundary itself does not harvest. That is the sharpest available statement of
    /// the comparison: an implementation using `>=` passes every other test in this file.
    function test_convertExcessHeadroom_refusesAtAndBelowTheCap() public {
        (MetaVifi metaVifi, ViFiFactory f) = _deployAt(GENESIS_RR);
        _fillFloat(metaVifi, GENESIS_FLOAT);
        bytes32 id = _createCurrency(f, "CAP", PROVISION);

        assertEq(_rr(metaVifi, id), GENESIS_RR, "the genesis state sits exactly on this core's cap");

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__HeadroomWithinCap.selector, GENESIS_RR, GENESIS_RR));
        metaVifi.convertExcessHeadroom(id);
    }

    /// @dev THE RETAINED LEG ROUNDS UP, and this is the only test that can see it: at
    /// `RR^max = 1.5` against `S_R = 50,000` the product divides exactly, so floor and ceiling
    /// agree and a floored implementation passes every other test in this file (measured by
    /// mutation). A cap of `1 + 1 wei` does not divide: `RR^max * S_R = 50,000 + 5e10/1e18`,
    /// so the ceiling retains one raw unit more and the harvest is one raw unit less.
    /// @dev THE DIRECTION IS FAVOUR-THE-PROTOCOL, per this file's rounding convention, and
    /// here that is a live currency's repricing capacity rather than dust: a floor would
    /// harvest the purse a unit BELOW the cap on every call that does not divide exactly.
    function test_convertExcessHeadroom_roundsTheRetainedLegUp() public {
        uint256 cap = 1e18 + 1;
        (MetaVifi metaVifi, ViFiFactory f) = _deployAt(cap);
        _fillFloat(metaVifi, GENESIS_FLOAT);
        bytes32 id = _createCurrency(f, "RND", PROVISION);

        // The two roundings, written out rather than named, so the assertion is arithmetic
        // this test did rather than a call into the code under test.
        uint256 retainedFloored = cap * GENESIS_SR / 1e18;
        uint256 retainedCeiled = retainedFloored + 1;
        assertEq(retainedFloored, GENESIS_SR, "the cap is a hair over par, so the floor loses the hair");

        uint256 e = metaVifi.convertExcessHeadroom(id);

        assertEq(e, PROVISION - retainedCeiled, "the harvest is against the CEILED retention");
        assertEq(e, PROVISION - retainedFloored - 1, "one raw unit less than a floor would have taken");
        assertGe(_cU(metaVifi, id), (cap - 1e18) * GENESIS_SR / 1e18, "so C_U is left at or above the cap, never under");
    }

    function test_convertExcessHeadroom_revertsForAnUnknownCurrency() public {
        _genesis();
        bytes32 id = keccak256("NOPE");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        meta.convertExcessHeadroom(id);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The pair, composed                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev P5 then P6 returns the entry to the state it started in, to the unit and in every
    /// bucket — the two rows really are mirrors (`core-maths.md:420`, "the exact mirror of
    /// convert") rather than a pair that happens to net out in one aggregate. There is no
    /// rounding anywhere on either path, so this is an equality and not a tolerance.
    function test_convertThenDeploy_returnsToTheStart() public {
        bytes32 id = _genesis();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 purseBefore = _cU(meta, id);
        uint256 nav = meta.navL();

        uint256 e = meta.convertExcessHeadroom(id);
        assertGt(e, 0, "not a vacuous round trip: the harvest moved something");
        meta.deployHubToHeadroom(id, e);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.sU, before.sU, "S_U is exactly where it started");
        assertEq(c.hU, before.hU, "as is H_U");
        assertEq(_cU(meta, id), purseBefore, "and the purse");
        assertEq(meta.navL(), nav, "and navL never moved at either leg");
    }

    /// @dev The genesis composite as a COMPOSITION rather than as a published state: the
    /// float leg followed by P6 is what `registerCurrency` runs, so running the two rows by
    /// hand out of a hub reaches the same place. Asserted against a second currency built on
    /// the same core, which is also what pins that the purse is per-VFE rather than a
    /// singleton wearing a mapping.
    function test_theGenesisCompositeIsTheTwoLivePassages() public {
        bytes32 first = _genesis();
        bytes32 second = _createCurrency(factory, "GHS", 40_000e6);

        // Definition 10 for the second currency, straight off the library.
        GenesisMath.Genesis memory g =
            GenesisMath.construct(40_000e6 * 1e12, meta.currency(second).genesisOr, PREMIUM, BUFFER);
        assertEq(_cU(meta, second), g.cU / 1e12, "the second currency's purse is its OWN zeta share");
        assertEq(_cU(meta, first), GENESIS_PURSE, "and the first's is untouched by it");
        assertEq(meta.currency(second).hU, 0, "both hubs opened empty");

        // The same two rows by hand, on top of the first currency: float leg, then P6.
        uint256 purseBefore = _cU(meta, first);
        meta.pushToHub(first, HUB_FUNDING);
        meta.deployHubToHeadroom(first, HUB_FUNDING);

        assertEq(_cU(meta, first), purseBefore + HUB_FUNDING, "the composite raised the purse by the whole push");
        assertEq(meta.currency(first).hU, 0, "leaving the hub empty, exactly as genesis does");
        assertEq(_cU(meta, second), g.cU / 1e12, "and the other currency's purse is still its own");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              P6's defend cap: 25% of `E_U` per window         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canon gates P6 on **governance** because the deploy is "a *spend* of the capital
    /// owners' money in defense of a strengthening currency, gated accordingly" (`:420`), and names
    /// the gate `onlyAllocatorWithinCapOrCurator` (`vificore:153-155`): "Allocator within the
    /// per-defend-window cap, Curator above it". The cap is what turns "gated" into a bound: the
    /// Allocator may spend up to a quarter of `E_U` per window on its own authority, and any
    /// Curator may go past it without spending that budget (`vificore:644`).
    /// @dev THE CAP IS STATE-RELATIVE, WHICH IS WHY IT CANNOT BE RENTED. `AccessManager` can say
    /// who may call a selector; it cannot evaluate 25% of a number that moves with every
    /// issuance and every exit. That read is the reason this one clamp stayed in the core.

    /// @dev The Allocator inside its budget: one spend under the cap goes through untouched, and
    /// the accumulator records it. Without this the refusals below could pass on a gate that
    /// refused everything.
    function test_deployHubToHeadroom_allocatorSpendsInsideTheCap() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);
        address allocator = _appointAllocator();

        vm.prank(allocator);
        meta.deployHubToHeadroom(id, DEPLOY);

        assertEq(meta.defendSpentOf(id), DEPLOY, "the spend accumulated");
    }

    /// @dev And past it, it is refused. The second spend alone is legal; it is the SUM that
    /// breaches, which is what makes this an accumulator rather than a per-call bound.
    /// @dev THE PRINCIPAL HERE HOLDS THE ALLOCATOR ROLE ALONE, which is what keeps it capped: the
    /// gate asks `isCurator` first, and only a Curator takes the uncapped branch.
    function test_deployHubToHeadroom_allocatorIsRefusedPastTheCap() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);
        address allocator = _appointAllocator();
        uint256 cap = _defendCap(id);

        vm.startPrank(allocator);
        meta.deployHubToHeadroom(id, cap - 1);
        vm.expectPartialRevert(Errors.Core__DefendCapExceeded.selector);
        meta.deployHubToHeadroom(id, 2);
        vm.stopPrank();
    }

    /// @dev The boundary is inclusive: a spend that lands exactly on the cap is legal, and the
    /// very next raw unit is not.
    function test_deployHubToHeadroom_theCapIsInclusive() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);
        address allocator = _appointAllocator();
        uint256 cap = _defendCap(id);

        vm.startPrank(allocator);
        meta.deployHubToHeadroom(id, cap);
        assertEq(meta.defendSpentOf(id), cap, "exactly the cap is spendable");
        vm.expectPartialRevert(Errors.Core__DefendCapExceeded.selector);
        meta.deployHubToHeadroom(id, 1);
        vm.stopPrank();
    }

    /// @dev The window rolls: once it has elapsed the accumulator resets at the next spend, so
    /// the cap is a RATE and not a lifetime budget. Canon's Allocator defends continuously.
    function test_deployHubToHeadroom_theWindowResetsTheAccumulator() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);
        address allocator = _appointAllocator();
        uint256 cap = _defendCap(id);

        vm.prank(allocator);
        meta.deployHubToHeadroom(id, cap);

        vm.warp(block.timestamp + DEFEND_WINDOW);

        vm.prank(allocator);
        meta.deployHubToHeadroom(id, 1);
        assertEq(meta.defendSpentOf(id), 1, "a fresh window starts from zero");
    }

    /// @dev And it does NOT roll early. One second before the window closes the accumulator is
    /// still standing, which is the half of the boundary an off-by-one would silently widen.
    function test_deployHubToHeadroom_theWindowDoesNotResetEarly() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);
        address allocator = _appointAllocator();
        uint256 cap = _defendCap(id);

        vm.prank(allocator);
        meta.deployHubToHeadroom(id, cap);

        vm.warp(block.timestamp + DEFEND_WINDOW - 1);

        vm.prank(allocator);
        vm.expectPartialRevert(Errors.Core__DefendCapExceeded.selector);
        meta.deployHubToHeadroom(id, 1);
    }

    /// @dev THE ESCALATION: past the cap, for a CURATOR-ONLY principal. This is canon's gate taken
    /// literally -- the Curator holds no `ALLOCATOR_ROLE` and needs none, because
    /// `onlyAllocatorWithinCapOrCurator` asks `isCurator` before the role table. The spend lands in
    /// full and the accumulator stays at zero.
    function test_deployHubToHeadroom_aCuratorOnlyPrincipalPassesTheCap() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);
        address curator = _appointCurator();
        uint256 cap = _defendCap(id);
        (bool isAllocator,) = governance.hasRole(governance.ALLOCATOR_ROLE(), curator);
        assertFalse(isAllocator, "the principal holds the Curator role alone");

        vm.prank(curator);
        meta.deployHubToHeadroom(id, cap + 1);

        assertEq(meta.currency(id).hU, HUB_FUNDING - (cap + 1), "the escalated spend went through in full");
        assertEq(meta.defendSpentOf(id), 0, "and charged none of the Allocator's budget");
    }

    /// @dev A PRINCIPAL APPOINTED TO BOTH ROLES TAKES THE CURATOR BRANCH. The gate asks `isCurator`
    /// first, so holding the Allocator role as well changes nothing here: uncapped, uncharged.
    function test_deployHubToHeadroom_aDualAppointedPrincipalTakesTheCuratorBranch() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);
        address curator = _appointCuratorAsAllocatorToo();
        uint256 cap = _defendCap(id);

        vm.prank(curator);
        meta.deployHubToHeadroom(id, cap + 1);

        assertEq(meta.currency(id).hU, HUB_FUNDING - (cap + 1), "the spend past the cap went through");
        assertEq(meta.defendSpentOf(id), 0, "and was not charged as an Allocator spend");
    }

    /// @dev AND IT DOES NOT CONSUME THE ACCUMULATOR, which is the load-bearing half. If the
    /// escalation spent the Allocator's budget, a single escalated defend would silently disarm the
    /// Allocator for the rest of the window -- turning an escalation into a denial of the very role
    /// it is escalating over.
    function test_deployHubToHeadroom_theEscalationLeavesTheAccumulatorUntouched() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);
        address curator = _appointCurator();
        address allocator = _appointAllocator();

        vm.prank(curator);
        meta.deployHubToHeadroom(id, DEPLOY);
        assertEq(meta.defendSpentOf(id), 0, "the Curator spent none of the Allocator's budget");

        // And the Allocator's own budget is whole: it spends next and the accumulator starts from
        // zero rather than from what the Curator moved. Both spends are sized under the cap
        // deliberately -- the escalation PAST the cap is its own test above, and mixing the two
        // here would leave this one asserting the hub's balance instead of the accumulator.
        vm.prank(allocator);
        meta.deployHubToHeadroom(id, DEPLOY);
        assertEq(meta.defendSpentOf(id), DEPLOY, "the Allocator's budget started from zero");
    }

    /// @dev A SCHEDULED CALL IS ALWAYS AN ALLOCATOR SPEND, CAPPED AND CHARGED. An Allocator whose
    /// grant carries an execution delay is refused a direct call, so it schedules; `execute` then
    /// reaches the core with `msg.sender == VifiGovernance`, which is not a Curator, and `canCall`
    /// admits it mid-`execute`. The spend is charged like a direct one, and a scheduled spend past
    /// the cap is refused by `Core__DefendCapExceeded` just as a direct one is.
    function test_deployHubToHeadroom_aScheduledAllocatorSpendIsCappedAndCharged() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);
        uint32 delay = 1 hours;
        address allocator = makeAddr("delayedAllocator");
        governance.grantRole(governance.ALLOCATOR_ROLE(), allocator, delay);
        uint256 cap = _defendCap(id);

        // The delay is real: the direct call is refused, so the path below is the only one open.
        vm.prank(allocator);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Core__NotAuthorized.selector, allocator, MetaVifi.deployHubToHeadroom.selector
            )
        );
        meta.deployHubToHeadroom(id, DEPLOY);

        bytes memory within = abi.encodeCall(MetaVifi.deployHubToHeadroom, (id, DEPLOY));
        vm.prank(allocator);
        governance.schedule(address(meta), within, 0);
        vm.warp(block.timestamp + delay);
        vm.prank(allocator);
        governance.execute(address(meta), within);
        assertEq(meta.defendSpentOf(id), DEPLOY, "the scheduled spend was charged to the Allocator's budget");

        bytes memory past = abi.encodeCall(MetaVifi.deployHubToHeadroom, (id, cap - DEPLOY + 1));
        vm.prank(allocator);
        governance.schedule(address(meta), past, 0);
        vm.warp(block.timestamp + delay);
        vm.prank(allocator);
        vm.expectPartialRevert(Errors.Core__DefendCapExceeded.selector);
        governance.execute(address(meta), past);
    }

    /// @dev A CURATOR CANNOT PUT THE DEFEND IN THE SCHEDULE. The selector is mapped to the Allocator
    /// and the Curator holds no `ALLOCATOR_ROLE`, so `AccessManager.schedule` refuses it by name. The
    /// escalation therefore has exactly one path, the direct call, and it is immediate.
    function test_deployHubToHeadroom_aCuratorCannotScheduleTheDefend() public {
        bytes32 id = _genesis();
        address curator = _appointCurator();
        bytes memory data = abi.encodeCall(MetaVifi.deployHubToHeadroom, (id, DEPLOY));

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerUnauthorizedCall.selector,
                curator,
                address(meta),
                MetaVifi.deployHubToHeadroom.selector
            )
        );
        governance.schedule(address(meta), data, 0);
    }

    /// @dev THE ESCALATION IS NEVER TIMELOCKED, EVEN FOR A CURATOR WHOSE ADMISSIONS ARE. Canon's
    /// timelocked set is "registration, admission, cap step" (`vificore:1754`) and a defend is not in
    /// it. `isCurator` is membership and ignores execution delay, so this Curator's `setAdapter`
    /// waits its delay while its defend past the cap lands in the same block.
    function test_deployHubToHeadroom_aDelayedCuratorStillEscalatesAtOnce() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);
        uint32 curatorDelay = 2 days;
        address curator = makeAddr("delayedCurator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, curatorDelay);
        uint256 cap = _defendCap(id);

        (bool immediate, uint32 delay) = governance.canCall(curator, address(meta), MetaVifi.listAdapter.selector);
        assertFalse(immediate, "the Curator's admissions are timelocked");
        assertEq(delay, curatorDelay, "by its own delay");

        vm.prank(curator);
        meta.deployHubToHeadroom(id, cap + 1);

        assertEq(meta.currency(id).hU, HUB_FUNDING - (cap + 1), "and its defend past the cap landed at once");
        assertEq(meta.defendSpentOf(id), 0, "uncharged");
    }

    /// @dev THE PAUSE BLOCKS NEITHER BRANCH. Only a Curator or an Allocator can reach the defend door, so it reads no
    /// pause: both branches run under a pause of the currency and under a global pause, and the Allocator's spend is
    /// still charged against the cap.
    /// @dev Killed by: the currency or the global pause gate put back on `deployHubToHeadroom`.
    function test_deployHubToHeadroom_thePauseBlocksNeitherBranch() public {
        bytes32 id = _genesis();
        meta.pushToHub(id, HUB_FUNDING);
        address curator = _appointCurator();
        address allocator = _appointAllocator();
        uint256 hub = meta.currency(id).hU;
        uint256 step = DEPLOY / 4; // four spends in all, which the hub and the cap both cover

        meta.pause(false, id, 1 days);
        assertTrue(_isPaused(meta, id), "not vacuous: the currency is stopped");

        vm.prank(curator);
        meta.deployHubToHeadroom(id, step);
        vm.prank(allocator);
        meta.deployHubToHeadroom(id, step);
        assertEq(meta.currency(id).hU, hub - 2 * step, "both branches spent the hub under the currency pause");
        assertEq(meta.defendSpentOf(id), step, "and only the Allocator's spend was charged");

        meta.pause(false, id, 0);
        meta.pause(true, bytes32(0), 1 days);
        assertTrue(_isPausedGlobal(meta), "not vacuous: the protocol is stopped");

        vm.prank(curator);
        meta.deployHubToHeadroom(id, step);
        vm.prank(allocator);
        meta.deployHubToHeadroom(id, step);
        assertEq(meta.currency(id).hU, hub - 4 * step, "both branches spent the hub under the global pause");
        assertEq(meta.defendSpentOf(id), 2 * step, "the Allocator's spend was charged again");
    }

    /*  defend-cap fixture  */

    /// @dev Canon's 25% of `E_U`, computed off the FOUR-TERM escrow the identity names
    /// (`core-maths.md:147`) and written out here rather than read off a core getter, so a core
    /// that dropped a term cannot agree with it.
    function _defendCap(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return (c.sU + c.qU + c.bU + c.hU) / 4;
    }

    /// @dev A DISTINCT, ALLOCATOR-ONLY principal. The shared fixture appoints this test contract to
    /// all five roles -- Curator and Allocator both -- so a test driven from it would take the
    /// escalation on every call and never reach the cap at all.
    function _appointAllocator() internal returns (address allocator) {
        allocator = makeAddr("allocator");
        governance.grantRole(governance.ALLOCATOR_ROLE(), allocator, 0);
    }

    /// @dev A DISTINCT, CURATOR-ONLY principal: the one canon's escalation is for. It holds no
    /// `ALLOCATOR_ROLE`, so every pass it makes at the defend door is the gate's Curator branch.
    function _appointCurator() internal returns (address curator) {
        curator = makeAddr("curator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
    }

    /// @dev A Curator the Owner has DELIBERATELY also appointed an Allocator. Both grants are
    /// written out because the constructor forces neither: a Curator is not an Allocator unless
    /// someone makes it one.
    function _appointCuratorAsAllocatorToo() internal returns (address curator) {
        curator = makeAddr("curator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
        governance.grantRole(governance.ALLOCATOR_ROLE(), curator, 0);
    }

    /*  the cap as a configured value inside its compiled ceiling  */

    /// @dev Zero is what a missing or misspelled `defend_cap_bps` key parses to, and nothing
    /// downstream refuses it: the cap would be zero, every Allocator defend would revert, and
    /// canon's continuous defence would stop entirely on a deployment that reads as fully wired.
    function test_constructor_refusesAZeroDefendCap() public {
        address gov = address(_deployGovernance(address(this)));
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DefendCapBpsOutOfRange.selector, uint256(0)));
        _implementationWith(gov, RR_MAX, 0);
    }

    /// @dev Config may tighten canon's 25% and never loosen it (D77). The ceiling is compiled
    /// because it bounds a RUNTIME actor against a DEPLOY-TIME mistake, and those are different
    /// parties -- a fat finger here would hand the Allocator the whole escrow per window.
    function test_constructor_refusesADefendCapPastTheCompiledCeiling() public {
        address gov = address(_deployGovernance(address(this)));
        uint256 tooLarge = DEFEND_CAP_BPS + 1;
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DefendCapBpsOutOfRange.selector, tooLarge));
        _implementationWith(gov, RR_MAX, tooLarge);
    }

    /// @notice A deployer who submits a defend window under one day, such as one given in hours or left at zero,
    /// gets no core: the Allocator's cap would refill faster than a day
    function test_constructor_refusesADefendWindowUnderADay() public {
        address gov = address(_deployGovernance(address(this)));
        uint256[3] memory windows = [uint256(0), 24, 1 days - 1];
        for (uint256 i = 0; i < windows.length; i++) {
            vm.expectRevert(abi.encodeWithSelector(Errors.Core__DefendWindowTooShort.selector, windows[i]));
            new MetaVifi(
                Addresses.USDC,
                Addresses.POOL_MANAGER,
                RR_MAX,
                gov,
                PAUSE_MAX,
                windows[i],
                DEFEND_CAP_BPS,
                _terminationParams(),
                address(this)
            );
        }
    }

    /// @dev The ceiling itself is admitted, so canon's own 25% is a legal deployment and not one
    /// wei under it.
    function test_constructor_admitsTheCompiledCeiling() public {
        MetaVifi metaVifi = _coreAtDefendCap(address(_deployGovernance(address(this))), DEFEND_CAP_BPS);
        assertGt(address(metaVifi).code.length, 0, "canon's 25% is deployable");
    }

    /// @dev AND THE TIGHTENED VALUE ACTUALLY BINDS, which is the whole point of the knob: a core
    /// built at half canon's cap refuses the Allocator at half the spend. Asserted by driving a
    /// real P6 rather than by reading the getter back, because a constructor that stored the
    /// value and never read it would pass a getter test.
    function test_deployHubToHeadroom_aTightenedCapBindsSooner() public {
        (MetaVifi tight, ViFiFactory tightFactory) = _deployAtDefendCap(DEFEND_CAP_BPS / 2);
        bytes32 id = _genesisOn(tight, tightFactory);
        tight.pushToHub(id, HUB_FUNDING);

        address allocator = makeAddr("tightAllocator");
        governance.grantRole(governance.ALLOCATOR_ROLE(), allocator, 0);

        // The tightened cap really is half of canon's, computed off THIS core's own `E_U` --
        // `_defendCap` reads the suite's default core, which never held this currency.
        DataTypes.Currency memory c = tight.currency(id);
        uint256 eU = c.sU + c.qU + c.bU + c.hU;
        uint256 halfCap = _defendCapOn(tight, id, DEFEND_CAP_BPS / 2);
        assertLt(halfCap, (eU * DEFEND_CAP_BPS) / 10_000, "strictly under what canon's 25% would allow");

        vm.startPrank(allocator);
        tight.deployHubToHeadroom(id, halfCap);
        vm.expectPartialRevert(Errors.Core__DefendCapExceeded.selector);
        tight.deployHubToHeadroom(id, 1);
        vm.stopPrank();
    }

    /// @dev And the escalation is unaffected by the tightening: a Curator passes the tightened cap
    /// exactly as it passes the default one, and still consumes none of the accumulator. A config
    /// knob that quietly began binding the escalation would invert canon's.
    function test_deployHubToHeadroom_theCuratorStillPassesATightenedCap() public {
        (MetaVifi tight, ViFiFactory tightFactory) = _deployAtDefendCap(DEFEND_CAP_BPS / 2);
        bytes32 id = _genesisOn(tight, tightFactory);
        tight.pushToHub(id, HUB_FUNDING);

        address curator = makeAddr("tightCurator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);

        vm.prank(curator);
        tight.deployHubToHeadroom(id, _defendCapOn(tight, id, DEFEND_CAP_BPS / 2) + 1);

        assertEq(tight.defendSpentOf(id), 0, "the escalation consumed none of the Allocator's budget");
    }

    /// @dev One core at a chosen defend cap. Taken as a parameter for `_deployAt`'s reason: the
    /// cap is a constructor immutable, so a tightened one cannot be reached by moving state.
    function _coreAtDefendCap(address gov, uint256 capBps) internal returns (MetaVifi) {
        return _coreWith(gov, RR_MAX, capBps);
    }

    /// @dev The one place this suite constructs a core, with the committed termination and ramp values. Kept out of
    /// line so that each caller stays inside the compiler's stack limit.
    function _coreWith(address gov, uint256 rrMax, uint256 capBps) internal returns (MetaVifi) {
        address implementation = address(_implementationWith(gov, rrMax, capBps));
        return MetaVifi(CoreProxy.wrap(implementation, _rampParams()));
    }

    /// @dev The constructor alone, which is where a bad value is refused
    function _implementationWith(address gov, uint256 rrMax, uint256 capBps) internal returns (MetaVifi) {
        return _newImplementation(gov, rrMax, PAUSE_MAX, capBps);
    }

    /// @dev A whole protocol at a chosen defend cap: core, governance, float strategy, factory.
    function _deployAtDefendCap(uint256 capBps) internal returns (MetaVifi metaVifi, ViFiFactory f) {
        governance = _deployGovernance(address(this));
        metaVifi = _coreAtDefendCap(address(governance), capBps);
        governance.bindMetaVifi(address(metaVifi));
        metaVifi.setVault(lp);
        f = _deployFactory(metaVifi);
        metaVifi.setFactory(address(f));
        keeperOf[address(f)] = _deployKeeper(metaVifi, f);
    }

    function _genesisOn(MetaVifi metaVifi, ViFiFactory f) internal returns (bytes32 id) {
        _fillFloat(metaVifi, GENESIS_FLOAT);
        id = _createCurrency(f, "NGN", PROVISION);
    }

    /// @dev The cap on a NAMED core, since the tightened one is not `meta`.
    function _defendCapOn(MetaVifi metaVifi, bytes32 id, uint256 capBps) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        return ((c.sU + c.qU + c.bU + c.hU) * capBps) / 10_000;
    }
}
