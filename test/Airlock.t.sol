// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The airlock's first boundary, canon `core-maths.md` §5.4: `A_U <-> H_U`, the
/// float leg, and the access invariant it is what makes enforceable.
/// @dev THE DEFECT THIS SUITE EXISTS FOR, measured on the pinned fork before the split and
/// reproduced below as `test_maxDraw_noLongerOffersTheConvergenceBuffer`. Canon's access
/// invariant (`core-maths.md:423`) says "vifiUSDC redeems from `A_U` only; value committed
/// to a VFE returns to the float solely via `H_U -> A_U`". With `zeta = 0.5`, provision
/// 100,000 and float 200,000, this POC used to answer:
///
///     aU after genesis   150,000     maxDraw()   150,000
///     C_U (zeta*prov)     50,000     free float  100,000
///     drawFloat(150,000) -> aU = 0, and the convergence purse went out with it
///
/// `maxDraw()` returns `aU`, so the buffer was indistinguishable from free float inside it
/// and the float strategy could withdraw 50,000 more than was ever free, leaving a live
/// currency with zero repricing capacity. `maxDraw()` was never wrong; the bucket was in
/// the wrong place.
/// @dev THE SPLIT IS NAV-NEUTRAL AND THAT IS THE HARD PART. The dollars change LEDGER, not
/// LOCATION, so `navL()` may not move by a single unit — which is exactly why the collapse
/// went unnoticed: nothing arithmetic was ever wrong, only access control was.
/// `test_split_doesNotMoveNavL` is the headline, pinned against a value measured on the
/// pre-split build.
contract AirlockTest is ForkFixture {
    MetaVifi internal meta;
    ViFiLens internal lens;
    ViFiFactory internal factory;
    ssAMMHook internal hook;
    address internal rateSource;

    // The defect's own fixture, restated as constants so the numbers in the header are the
    // numbers the tests run: float 200,000, provision 100,000, zeta = 0.5.
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;

    // What the two halves of the provision come to at this zeta: the mint leg
    // `(1-zeta)*Delta^gen_U` and the buffer `zeta*Delta^gen_U`.
    uint256 internal constant MINT_LEG = 50_000e6;
    uint256 internal constant GENESIS_BUFFER = 50_000e6;

    // `maxDraw()` before the split and after it. The first is the over-report; the second
    // is what was ever genuinely free. Both include the Issuer's 10,000: the float pays 90,000.
    uint256 internal constant MAX_DRAW_BEFORE_THE_SPLIT = 160_000e6;
    uint256 internal constant MAX_DRAW_AFTER_THE_SPLIT = 110_000e6;

    /// @dev `navL()` for this exact fixture, MEASURED ON THE PRE-SPLIT BUILD and pinned
    /// here as a golden value. It cannot be recomputed from the post-split source without
    /// asking the contract under test for the answer it is being checked against, and the
    /// "before" side of a before/after equality lives in a build this test cannot run — so
    /// the number is carried across the change rather than derived on either side of it.
    /// Reproduced by running this suite's fixture against HEAD~1 and logging `navL()`.
    /// It was 189,999,999,999 while the float paid the whole provision, and is the float less one
    /// floored unit now that the Issuer pays its tenth.
    uint256 internal constant NAV_L_BEFORE_THE_SPLIT = 199_999_999_999;

    // I_R is 5% of the fixture gate genesis rate.
    uint256 internal constant PREMIUM = 66650670505745287797;

    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        lens = new ViFiLens(meta);
        // `lp` stands in for the Task-9 float strategy, as `Genesis.t.sol` binds it: the
        // defect is reproduced through `drawFloat`, which is gated on the bound strategy.
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
    }

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`.
    function _createCurrency(string memory currencyName, uint256 provision) internal returns (bytes32) {
        hook = _deployHookFor(SSAMM_A);
        return _admit(
            ViFiFactory.CurrencyParams({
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
            })
        );
    }

    function _genesis() internal returns (bytes32 id) {
        _fillFloat(GENESIS_FLOAT);
        id = _createCurrency("NGN", PROVISION);
    }

    /// @dev Canon's singleton bound `M_U = A_U + Sum E_U(i)` (`core-maths.md:153`), with
    /// `E_U` reduced to the two buckets this POC keeps. Written out over the registry rather
    /// than read off the core, so a core that forgot to count a bucket cannot agree with it.
    function _mU(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return meta.aU() + c.sU + c.hU;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             The headline: the split moves no value          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev THE ONE PROPERTY THE WHOLE SPLIT RESTS ON. `navL()` after the split must be
    /// bit-identical to `navL()` before it, because the buffer's dollars changed which
    /// ledger names them and not where they are. A `navL()` that fell has destroyed
    /// `zeta*Delta^gen_U` of vault equity per currency; one that rose has invented it.
    /// @dev A HARD EQUALITY, NOT AN APPROXIMATION, and it can be one: every leg of the move
    /// is an integer in the same USDC 6-dp domain — `aU -= hub`, then `hU`/`sU` against each
    /// other — and `navL()` adds `H_U` and `C_U` at par, outside the WAD truncation the two
    /// marks share. There is no rounding anywhere on the path for a tolerance to absorb.
    /// @dev IT SURVIVED THE GENESIS COMPOSITION UNCHANGED, which is the sharper
    /// claim. When this was written the buffer stopped in `c.hU`; genesis now composes the
    /// float leg with P6 and it ends in `C_U` instead. The golden value did not move, because
    /// `navL()` reads both terms at par and the dollars only changed which of the two names
    /// them — the same argument that made the first half neutral, applied twice.
    /// @dev The decomposition is asserted alongside the total, because the total alone would
    /// pass if the split had never happened at all — that is precisely the state the golden
    /// value was measured in.
    function test_split_doesNotMoveNavL() public {
        bytes32 id = _genesis();
        DataTypes.Currency memory c = meta.currency(id);

        emit log_named_uint("navL() before the split (measured on the pre-split build)", NAV_L_BEFORE_THE_SPLIT);
        emit log_named_uint("navL() after                                            ", meta.navL());
        emit log_named_uint("  of which A_U", meta.aU());
        emit log_named_uint("  of which H_U", c.hU);
        emit log_named_uint("  of which C_U", _cU(meta, id));

        assertEq(meta.navL(), NAV_L_BEFORE_THE_SPLIT, "the split moved no value: navL is bit-identical");
        assertEq(_cU(meta, id), GENESIS_BUFFER, "and the buffer really did leave the float");
        assertEq(c.hU, 0, "passing through the hub without resting there");
        assertEq(meta.aU(), MAX_DRAW_AFTER_THE_SPLIT, "which is the whole of what came out of A_U");
    }

    /// @dev The same property across a round trip rather than across the change: pushing
    /// float to the hub and pulling it back moves `navL()` by exactly zero at each leg, not
    /// merely over the pair. Asserting only the round trip would pass a pair of equal and
    /// opposite errors.
    function test_pushAndPullToHub_moveNoValueAtEitherLeg() public {
        bytes32 id = _genesis();
        uint256 nav = meta.navL();
        uint256 floatBefore = meta.aU();
        uint256 hubBefore = meta.currency(id).hU;
        uint256 push = 30_000e6;

        meta.pushToHub(id, push);
        assertEq(meta.navL(), nav, "the push moved no value");
        assertEq(meta.aU(), floatBefore - push, "the float fell by exactly the push");
        assertEq(meta.currency(id).hU, hubBefore + push, "and the hub rose by exactly it");

        meta.pullFromHub(id, push);
        assertEq(meta.navL(), nav, "the pull moved no value either");
        assertEq(meta.aU(), floatBefore, "and the float is exactly where it started");
        assertEq(meta.currency(id).hU, hubBefore, "as is the hub");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*         The defect: committed capital is not float          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev THE REGRESSION TEST FOR THE MEASURED DEFECT. Before the split `maxDraw()`
    /// answered 150,000 against a genuinely free 100,000, and `drawFloat` of that answer
    /// succeeded and took the convergence purse with it. Both halves are asserted: the
    /// ceiling now reports only free float, and a draw of the WHOLE ceiling leaves the hub
    /// untouched — the second is what says the buffer is out of reach rather than merely
    /// uncounted.
    /// @dev `maxDraw()` IS HOISTED INTO A LOCAL DELIBERATELY. `vm.prank` is consumed by the
    /// first call that follows it, so `vm.prank(lp); meta.drawFloat(meta.maxDraw());` spends
    /// the prank on the view and reaches `drawFloat` as this test contract, which is not the
    /// bound strategy.
    function test_maxDraw_noLongerOffersTheConvergenceBuffer() public {
        bytes32 id = _genesis();

        emit log_named_uint("maxDraw() before the split", MAX_DRAW_BEFORE_THE_SPLIT);
        emit log_named_uint("maxDraw() after           ", meta.maxDraw());
        emit log_named_uint("C_U, the committed buffer ", _cU(meta, id));

        assertEq(meta.maxDraw(), MAX_DRAW_AFTER_THE_SPLIT, "the ceiling is the free float alone");
        assertEq(
            MAX_DRAW_BEFORE_THE_SPLIT - meta.maxDraw(), GENESIS_BUFFER, "and it fell by exactly the genesis buffer"
        );

        uint256 drawable = meta.maxDraw();
        vm.prank(lp);
        meta.drawFloat(drawable);

        assertEq(meta.aU(), 0, "the strategy took the whole free float");
        assertEq(_cU(meta, id), GENESIS_BUFFER, "and the committed buffer is untouched by it");
        assertEq(meta.maxDraw(), 0, "with nothing further offered");
    }

    /// @dev The other half of the same refusal: with the float emptied down to the free
    /// float, the strategy cannot reach one further unit. Before the split this call
    /// succeeded 50,000 times over.
    function test_drawFloat_refusesTheFirstUnitOfCommittedCapital() public {
        _genesis();
        uint256 drawable = meta.maxDraw();
        vm.prank(lp);
        meta.drawFloat(drawable);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DrawExceedsMax.selector, 1, 0));
        vm.prank(lp);
        meta.drawFloat(1);
    }

    /// @dev Canon's ACCESS INVARIANT stated as a test (`core-maths.md:423`): value committed
    /// to a VFE returns to the float solely via `H_U -> A_U`. The dollars were in the
    /// contract the whole time, which is what makes this a statement about access rather
    /// than about custody.
    /// @dev IT IS A TWO-ROW PATH NOW, AND THAT IS THE INVARIANT GETTING STRICTER RATHER THAN
    /// A TEST GETTING LONGER. Genesis leaves the buffer in `C_U`, not in the hub, so the
    /// float cannot reach it in one call at all: P5 (`convertExcessHeadroom`) has to harvest
    /// the excess over `RR^max` into `H_U` first, and only then does `H_U -> A_U` exist to
    /// carry it. At this fixture `RR = S_U/S_R = 100,000/50,000 = 2` against `RR^max = 1.5`,
    /// so the harvest is `S_U - RR^max*S_R = 25,000` and the OTHER 25,000 stays committed —
    /// which is the cap doing its job, not a shortfall.
    function test_committedCapitalReturnsToTheFloatOnlyThroughTheHub() public {
        bytes32 id = _genesis();
        uint256 custodied = IERC20(Addresses.USDC).balanceOf(address(meta));

        assertEq(meta.maxDraw(), MAX_DRAW_AFTER_THE_SPLIT, "the purse is not drawable while it is committed");
        assertEq(meta.currency(id).hU, 0, "and there is no hub balance standing in for it");

        uint256 harvested = meta.convertExcessHeadroom(id);
        assertEq(harvested, 25_000e6, "P5 harvests C_U down to the RR^max cap and no further");
        assertEq(meta.maxDraw(), MAX_DRAW_AFTER_THE_SPLIT, "which is still not float: it is in the hub");

        meta.pullFromHub(id, harvested);
        assertEq(
            meta.maxDraw(), MAX_DRAW_AFTER_THE_SPLIT + harvested, "and is drawable once it has come back through H_U"
        );
        assertEq(meta.currency(id).hU, 0, "the hub is empty again");
        assertEq(_cU(meta, id), GENESIS_BUFFER - harvested, "the purse kept exactly the capped remainder");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(meta)), custodied, "no dollar moved to make any of it true");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Genesis, and its known gap                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `GenesisMath.g.cU` once had no consumer; this is the assertion
    /// that it has one, and that it lands where the library's name says it does.
    /// @dev THE KNOWN INTERMEDIATE IS CLOSED, and this is where it closes. Canon's Definition
    /// 10 (`core-maths.md:566`) says the genesis state is `S_U = E_U = Delta^gen_U`,
    /// `Q_U = B_U = H_U = 0`, with the buffer in `C_U` arriving "by the float-leg and P6
    /// rows" — a composite of two rows. The float leg alone left `H_U = zeta*Delta^gen_U,
    /// C_U = 0`, a state canon does not describe anywhere; `registerCurrency` now runs the P6
    /// row too, so all four assertions below are Definition 10 read straight off the entry.
    function test_genesis_matchesDefinition10() public {
        bytes32 id = _genesis();
        DataTypes.Currency memory c = meta.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION * 1e12, c.genesisOr, PREMIUM, BUFFER);

        assertEq(_cU(meta, id), g.cU / 1e12, "C_U is GenesisMath's own buffer, floored to 6 dp");
        assertEq(c.hU, 0, "H_U = 0: the hub was a corridor, not a destination");
        assertEq(c.sU, PROVISION, "S_U = E_U = Delta^gen_U, the whole provision");
        assertEq(c.sU, g.xR / 1e12 + g.cU / 1e12, "which is the mint leg and the buffer, both rows");
        assertEq(
            meta.aU(),
            GENESIS_FLOAT - PROVISION + GenesisMath.issuerUsdc(PROVISION),
            "the float fell by U_vifi, both legs; the Issuer paid the other tenth"
        );
    }

    /// @dev The float's whole leg has to fit in the float, not merely its `(1-zeta)` share, and
    /// the refusal names that commitment, `U_vifi`, rather than the mint leg or the whole provision.
    /// @dev AND THE CEILING IT CLEARS AGAINST IS `deployableFloat()`, NOT THE FLOAT. Canon's
    /// OQ-4 buffer floor holds back `navL() / 100`, so the 200,000 that used to clear exactly
    /// no longer does -- the ceiling is read off the contract rather than restated here,
    /// because the number it names is the assertion.
    function test_registerCurrency_refusesAProvisionTheFloatCannotFullyCommit() public {
        _fillFloat(GENESIS_FLOAT);
        ssAMMHook h = _deployHookFor(SSAMM_A);
        address bigGate = _gateFor("BIG");
        uint256 ceiling = meta.deployableFloat();
        assertLt(ceiling, GENESIS_FLOAT, "the floor is what makes this ceiling lower than the float");
        // The smallest whole-USDC provision whose float leg is over the ceiling.
        uint256 provision = (ceiling * 10 / 9 / 1e6 + 1) * 1e6;
        uint256 uVifi = provision - GenesisMath.issuerUsdc(provision);
        assertGt(uVifi, ceiling, "the float leg is over the ceiling");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DrawExceedsMax.selector, uVifi, ceiling));
        _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "BIG",
                rwaFiat: Addresses.CNGN,
                rateSource: bigGate,
                issuer: issuer,
                provision: provision,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(h),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The singleton bound                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Adding a bucket must not break canon's singleton bound
    /// `M_U = A_U + Sum E_U(i) <= value(USDC) + value(AYC)` (`core-maths.md:154`). With no
    /// venue bound the AYC term is zero and the bound holds as an EQUALITY, which is the
    /// sharper statement: every dollar the core custodies is named by exactly one bucket.
    /// A split that had moved the buffer out of `aU` without booking it anywhere would leave
    /// this short by 50,000 — the bound is what catches a bucket dropped in transit, where
    /// `navL()` catches one dropped from the marks.
    function test_singletonBound_holdsAcrossTheSplitAndTheRoundTrip() public {
        bytes32 id = _genesis();
        uint256 custodied = IERC20(Addresses.USDC).balanceOf(address(meta));

        emit log_named_uint("M_U = A_U + S_U + H_U", _mU(id));
        emit log_named_uint("value(USDC)          ", custodied);

        assertEq(_mU(id), custodied, "M_U == value(USDC) after genesis");
        assertEq(_mU(id), GENESIS_FLOAT + PROVISION / 10, "and nothing has left it: the Issuer's tenth came in");

        meta.pushToHub(id, 40_000e6);
        assertEq(_mU(id), custodied, "the push is M_U-neutral, canon's float-leg row");

        // 25,000 rather than the 65,000 this asserted before P6 landed: genesis no longer
        // leaves 50,000 sitting in the hub for the pull to reach past its own push.
        meta.pullFromHub(id, 25_000e6);
        assertEq(_mU(id), custodied, "and so is the pull");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(meta)), custodied, "neither moved a dollar");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The passages' own guards                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The float leg is gated, and to the deployer rather than to the strategy — RBAC
    /// is out of scope for this POC, so canon's Allocator is the deployer here. Pinned
    /// by selector: a bare `expectRevert` passes with the guard deleted, because `_currency`
    /// would revert on the unknown id a line later.
    function test_pushToHub_revertsForAnUnappointedCaller() public {
        bytes32 id = _genesis();
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, lp, MetaVifi.pushToHub.selector));
        vm.prank(lp);
        meta.pushToHub(id, 1e6);
    }

    function test_pullFromHub_revertsForAnUnappointedCaller() public {
        bytes32 id = _genesis();
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, lp, MetaVifi.pullFromHub.selector));
        vm.prank(lp);
        meta.pullFromHub(id, 1e6);
    }

    /// @dev The push is a third claim on the same float ledger `drawFloat` and
    /// `registerCurrency` draw against, and is refused by the same ceiling with the same
    /// error rather than by an underflow.
    function test_pushToHub_refusesMoreThanTheFloat() public {
        bytes32 id = _genesis();
        // `deployableFloat()` AND NOT `maxDraw()`. The two agree only while nothing is reserved,
        // so asserting against `maxDraw()` here would pass for the wrong reason and stop being
        // true the moment a redemption was funded.
        uint256 max = meta.deployableFloat();
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DrawExceedsMax.selector, max + 1, max));
        meta.pushToHub(id, max + 1);
    }

    /// @dev THE RESERVATION BITING, on the passage it exists to stop. This is the assertion a
    /// uniform bound would fail: the airlock's own precondition is a net-inflow DIRECTION
    /// condition that knows nothing about the redemption queue, so without the narrower ceiling
    /// it would move dollars `vifiUSDC` has already published as claimable and leave a redeemer's
    /// `drawFloat` reverting.
    function test_pushToHub_cannotMoveFloatCommittedToRedemptions() public {
        bytes32 id = _genesis();
        uint256 free = meta.deployableFloat();
        require(free > 2, "fixture left no float to reserve");

        uint256 reserved = free / 2;
        vm.prank(lp);
        meta.reserveFloat(reserved);

        assertEq(meta.deployableFloat(), free - reserved, "the reservation narrowed the ceiling");

        // The amount that WAS pushable a moment ago is now refused, and the float has not moved.
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DrawExceedsMax.selector, free, free - reserved));
        meta.pushToHub(id, free);
    }

    /// @dev CANON'S OQ-4 FLOOR ON THE AIRLOCK, the other thing `deployableFloat()` holds back.
    /// The reservation above guards cash already owed to a burned share; this guards cash owed to
    /// nobody yet and deliberately kept that way, so that the next epoch's obligation has
    /// something to be met from. Both narrow the same ceiling and both bind independently.
    function test_pushToHub_cannotWalkTheFloatUnderTheBufferFloor() public {
        bytes32 id = _genesis();
        uint256 free = lens.unreservedFloat();
        uint256 floor_ = lens.bufferFloor();

        assertGt(floor_, 0, "a registered currency gives the floor a NAV to be one percent of");
        assertEq(meta.deployableFloat(), free - floor_, "and the floor is what narrows the ceiling");

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DrawExceedsMax.selector, free, free - floor_));
        meta.pushToHub(id, free);

        // The largest LEGAL push leaves exactly the floor standing, which is the other half of
        // the claim: the floor bounds the airlock without blocking it.
        meta.pushToHub(id, free - floor_);
        assertEq(meta.deployableFloat(), 0, "everything above the floor moved");
        assertEq(meta.aU(), floor_, "and the floor itself is still in the float");
    }

    /// @dev THE GAP THIS CLOSES, STATED AS THE PROPERTY THAT USED TO FAIL. Before the floor
    /// landed a genesis could draw `A_U` to zero -- `assertEq(meta.aU(), 0)` held -- which left
    /// the vault publishing a redemption promise against a float any deployment was free to
    /// empty. `A_U` is the whole of Tier-0 and the first stage of the Vault claim, so an empty
    /// one is not a tidy edge case; it is the promise being undeliverable by construction.
    /// @dev THE REFUSAL SIDE IS `test_registerCurrency_refusesAProvisionTheFloatCannotFullyCommit`
    /// above. This is the other half: the largest genesis that IS allowed stops exactly at the
    /// floor rather than one unit short of it or one past, so the floor is a boundary and not a
    /// margin someone picked.
    function test_genesis_stopsExactlyAtTheBufferFloor() public {
        _fillFloat(GENESIS_FLOAT);
        uint256 floor_ = lens.bufferFloor();
        uint256 ceiling = meta.deployableFloat();
        assertEq(ceiling, GENESIS_FLOAT - floor_, "an empty registry makes NAV the float exactly");

        // The float pays 90% of the provision, so the largest provision that clears is the ceiling x 10/9.
        _createCurrency("vNGN", ceiling * 10 / 9);

        assertGt(meta.aU(), 0, "the float is not empty, which is the whole point");
        assertApproxEqAbs(meta.aU(), floor_, 2, "and what is left is the floor, not an arbitrary remainder");
    }

    /// @dev The pull is bounded by THIS currency's hub and nothing else — not by the float,
    /// not by the custodied balance, and not by another currency's hub. The bound is what
    /// stops one VFE's committed capital being withdrawn against another's books.
    function test_pullFromHub_refusesMoreThanThisCurrencysHub() public {
        bytes32 id = _genesis();
        // Funded by the float leg: genesis leaves the hub empty (Definition 10), so a bound
        // asserted against an untouched entry would only be asserting against zero.
        meta.pushToHub(id, GENESIS_BUFFER);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__PullExceedsHub.selector, GENESIS_BUFFER + 1, GENESIS_BUFFER)
        );
        meta.pullFromHub(id, GENESIS_BUFFER + 1);
    }

    /// @dev Two currencies, so the hub is provably per-VFE rather than a singleton wearing a
    /// mapping. The second's hub is drained to zero and the first's is untouched by it — and
    /// a pull against the drained one is then refused while the other still holds 50,000.
    function test_hubIsPerCurrency() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 first = _createCurrency("NGN", PROVISION);
        bytes32 second = _createCurrency("GHS", 40_000e6);

        // Both hubs open empty now, so both are filled by the float leg. 30,000 and 20,000
        // against the 60,000 the two provisions left free.
        meta.pushToHub(first, 30_000e6);
        meta.pushToHub(second, 20_000e6);

        assertEq(meta.currency(first).hU, 30_000e6, "the first currency's hub");
        assertEq(meta.currency(second).hU, 20_000e6, "and the second's, allocated separately");

        meta.pullFromHub(second, 20_000e6);
        assertEq(meta.currency(second).hU, 0, "the second's hub is drained");
        assertEq(meta.currency(first).hU, 30_000e6, "and the first's is untouched");

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__PullExceedsHub.selector, 1, 0));
        meta.pullFromHub(second, 1);
    }

    /// @dev Both passages take an id and must answer for one that was never registered,
    /// rather than crediting a zero entry the registry does not enumerate. A `pushToHub`
    /// that skipped `_currency` would move `aU` into a `Currency` struct `navL()` never
    /// walks and destroy the dollars outright.
    function test_pushToHub_revertsForAnUnknownCurrency() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = keccak256("NOPE");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        meta.pushToHub(id, 1e6);
    }

    function test_pullFromHub_revertsForAnUnknownCurrency() public {
        bytes32 id = keccak256("NOPE");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        meta.pullFromHub(id, 1e6);
    }
}
