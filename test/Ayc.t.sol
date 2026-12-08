// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Errors} from "src/utils/Errors.sol";
import {aycValueOf, aycFrozenHeldOf} from "test/utils/AycViews.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, BUFFER_FLOOR_DIVISOR} from "src/MetaVifi.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {BackingBound} from "./BackingBound.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";
import {IManagerFees} from "src/interfaces/core/IManagerFees.sol";

/// @notice The core's AYC seam: binding the venue, deploying idle dollars into it, paying
/// exact dollars back out of it, and canon's singleton backing bound over every path that
/// moves money.
/// @dev The fixture is `Mint.t.sol`'s -- float, factory, hook, router, one or two
/// registered currencies -- plus the venue, because the invariant under test is a statement
/// about `A_U` AND every `S_U(i)` at once and cannot be posed against a core with no
/// registry. `meta` is a `MetaVifiHarness` so the mint helper below can drive `_mint`
/// directly, the same reason `Mint.t.sol` needs one -- `split`, the function this fixture
/// used to call, is gone now that `expansion` supersedes it.
abstract contract AycFixture is ForkFixture {
    /// @dev The venue's plausibility ceiling: a gain may not exceed 20% over the cost
    /// basis. Far above anything sUSDS earns on these horizons -- 30 days is ~0.5% --
    /// so it never binds on honest yield, while a venue claiming a multiple of what
    /// went in is clamped to the basis plus this.
    uint256 internal constant MAX_GAIN_BPS = 2_000;

    // How far above par sUSDS may be priced before a deploy refuses; see
    // `SusdsAdapter.maxPremiumBps`. 2,000 bps admits the live rate at `FORK_BLOCK`.
    uint256 internal constant MAX_PREMIUM_BPS = 2_000;

    MetaVifiHarness internal meta;
    SusdsAdapter internal adapter;
    ViFiFactory internal factory;
    ssAMMHook internal hook;
    address internal rateSource;

    address internal router = makeAddr("router");

    uint256 internal constant GENESIS_FLOAT = 100_000e6;
    // HALVED WHEN THE AIRLOCK SPLIT LANDED, and halved rather than the float being raised.
    // Genesis commits the WHOLE provision to the currency now -- `(1-zeta)` to its escrow
    // and `zeta` to its hub -- where it used to commit only the `(1-zeta)` mint leg and
    // leave the buffer in `A_U`. Every friction figure in this suite is a MEASURED PSM3
    // rounding on a specific pair of amounts, so the fixture that had to be preserved is
    // `A_U = 50,000` with `100,000` idle, not the provision: 50,000 at zeta = 0.5 commits
    // exactly what 100,000 used to, leaving the venue's arithmetic untouched. Raising the
    // float instead moves every deposit and every withdrawal onto different amounts, and
    // the measured 1-unit frictions below silently become zero.
    uint256 internal constant PROVISION = 50_000e6;
    uint256 internal constant BUFFER = 0.5e18;

    uint256 internal constant MINT_IN = 10_000e6;

    // A second currency, so the sum in the invariant is a sum. Its provision and its mint
    // are deliberately unequal to the first's: with two equal terms, a Sigma is
    // indistinguishable from twice the first element.
    uint256 internal constant PROVISION_2 = 30_000e6;
    uint256 internal constant MINT_IN_2 = 4_000e6;

    // I_R is 5% of the fixture gate genesis rate.
    uint256 internal constant PREMIUM = 66650670505745287797;

    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public virtual override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployCore();
        // `lp` stands in for the vault, as `Genesis.t.sol` binds it.
        meta.setVault(lp);
        adapter = new SusdsAdapter(
            address(meta),
            Addresses.USDC,
            Addresses.SUSDS,
            Addresses.PSM3,
            Addresses.USDC,
            Addresses.SUSDS,
            Addresses.PSM3,
            MAX_PREMIUM_BPS
        );
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
    }

    /// @dev A fresh core with no venue and no strategy -- what the pointer guards below
    /// need, since setUp's bind is once-only. Mirrors `Float.t.sol`'s `_deployCore`.
    function _deployCore() internal virtual returns (MetaVifiHarness) {
        return _deployGovernedHarness(RR_MAX);
    }

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _refreshSusdsRho() internal {
        vm.mockCall(
            IPSM3(Addresses.PSM3).rateProvider(), abi.encodeWithSignature("getRho()"), abi.encode(block.timestamp)
        );
    }

    function _createNgn() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        return _createCurrency("NGN", PROVISION);
    }

    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`, so the
    /// second currency here cannot reuse the first's. `hook` keeps the most recent, which is
    /// all this suite ever reads it for.
    function _createCurrency(string memory currencyName, uint256 provision) internal returns (bytes32) {
        return _createCurrency(currencyName, provision, GAMMA);
    }

    /// @dev Fee-bearing variant. The two-term/four-term `E_U` split below is invisible at
    /// `GAMMA = 0`, so a test that can tell them apart needs a currency that actually accrues
    /// `Q_U`/`B_U`.
    function _createCurrency(string memory currencyName, uint256 provision, uint256 gamma_) internal returns (bytes32) {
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
                gamma: gamma_,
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

    function _mint(bytes32 id, uint256 usdcIn) internal {
        fundUSDC(router, usdcIn);
        vm.startPrank(router);
        IERC20(Addresses.USDC).transfer(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
        vm.stopPrank();
    }

    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta));
    }

    /// @dev The buffer floor `deployIdle` leaves idle, one percent of `navL()`.
    function _idleFloor() internal view returns (uint256) {
        return meta.navL() / BUFFER_FLOOR_DIVISOR;
    }

    /// @dev The most `deployIdle` takes now: every idle dollar above the buffer floor.
    function _deployableIdle() internal view returns (uint256) {
        return _idle() - _idleFloor();
    }

    /// @dev The idle dollars the friction tests keep, above the buffer floor, and the venue pull a purse that
    /// exceeds them by `PURSE_OVER_IDLE` makes. The pull is the amount whose 1-unit PSM3 rounding was measured.
    uint256 internal constant KEPT_IDLE = 1_000e6;
    uint256 internal constant PURSE_OVER_IDLE = 2_500e6;

    /// @dev Deploys every idle dollar but `kept`, which must sit at or above the buffer floor.
    function _deployLeavingIdle(uint256 kept) internal {
        assertGe(kept, _idleFloor(), "the dollars kept clear the buffer floor");
        meta.deployIdle(address(adapter), _idle() - kept);
    }

    function _ids(bytes32 a) internal pure returns (bytes32[] memory ids) {
        ids = new bytes32[](1);
        ids[0] = a;
    }

    function _ids(bytes32 a, bytes32 b) internal pure returns (bytes32[] memory ids) {
        ids = new bytes32[](2);
        ids[0] = a;
        ids[1] = b;
    }

    /// @dev Canon's singleton row, `core-maths.md:154`:
    /// `M_U = A_U + Sum E_U(i) <= value(USDC) + value(AYC)`, with `E_U` the FULL four-term
    /// escrow `S_U + Q_U + B_U + H_U` (`:147`). Asserted on every path below that moves money,
    /// the way `Mint.t.sol`'s `_assertParkedBooksAreCovered` is.
    /// @dev THE `qU`/`bU` TERMS ARE THE FEE'S, AND THE BOUND WAS UNDERSTATED WITHOUT THEM. This read
    /// `aU + Sum (sU + hU)` while the protocol charged nothing — the same number only because
    /// `Q_U = B_U = 0`. Canon's P1 row books `+alpha*Delta^in_U*gamma` and
    /// `+beta*Delta^in_U*gamma` into those two buckets (`:597`) against an `E_U` rising by the
    /// GROSS `Delta^in_U`, so at any nonzero `gamma` a sum that stopped at `sU + hU` would fall
    /// short of the custodied dollars by exactly the fee and pass this bound for the one reason
    /// it must never pass for: a bucket dropped from the left-hand side. The suites in this file
    /// all register at `GAMMA = 0`, so the two terms are zero here and the assertions below are
    /// unchanged in value — `Fees.t.sol` is where they are made to carry weight.
    /// @dev IT SUMS `bU` EVEN THOUGH `navL()` DOES NOT, AND THE TWO ARE ASKING DIFFERENT
    /// QUESTIONS. This is a SOLVENCY bound over `M_U` — every dollar the singleton is
    /// accountable for, whoever it is owed to — and Proposition 9 assigns `B_U` to the Beta
    /// claimant `pi_U` (`:671`), which is still inside `M_U`. `navL()` is the vault's book
    /// alone, so it takes `Q_U` and leaves `B_U` out. Dropping `B_U` here would let rent owed
    /// to the Guarantor go unbacked and unnoticed.
    /// @dev THE `H_U` TERM IS WHAT KEEPS THIS HONEST ACROSS THE AIRLOCK SPLIT. Genesis draws
    /// the buffer out of `A_U` into the currency's hub, so a Sigma that summed `sU` alone
    /// would under-report `M_U` by `zeta*Delta^gen_U` per currency and pass this bound for
    /// the one reason it must never pass for: a bucket dropped on the left-hand side.
    /// @dev AN INEQUALITY, WHERE AN IDLE-ASSET BUILD COULD ASSERT AN EQUALITY, and the generalisation is the
    /// point. `aU + Sum sU == usdc.balanceOf(core)` was true only while the assets sat idle;
    /// once they earn, the asset side may exceed the buckets and the equality has to go. The
    /// direction that survives is the one that matters: buckets ABOVE backing is the protocol
    /// owing more than it holds, and backing above buckets is unrecognised yield, which is
    /// safe and is what `markYield` turns into headroom.
    /// @dev The Sigma is taken over ids the caller names rather than off `currencyIds`,
    /// which exposes no length -- and passing them explicitly is what lets the two-currency
    /// journey below assert a real sum rather than a read of the first element.
    function _assertBackingCoversBuckets(bytes32[] memory ids, string memory when) internal view {
        assertLe(_mU(ids), _valueAum(), string.concat("M_U <= value(USDC) + value(AYC) ", when));
    }

    /// @dev Both sides of the bound come from `BackingBound`, not from this file. `Impairment.t.sol`
    /// measures the SLACK in the same bound, `value(AUM) - M_U`, on a different venue; one
    /// definition is what stops the quantity a mark may absorb and the quantity this suite checks
    /// the protocol against from drifting apart.
    function _mU(bytes32[] memory ids) internal view returns (uint256) {
        return BackingBound.mU(meta, ids);
    }

    function _valueAum() internal view returns (uint256) {
        return BackingBound.valueAum(meta);
    }
}

contract AycTest is AycFixture {
    /*  the venue pointer  */

    function test_listAdapter_listsTheVenue() public {
        MetaVifi fresh = _deployCore();
        SusdsAdapter venue = new SusdsAdapter(
            address(fresh),
            Addresses.USDC,
            Addresses.SUSDS,
            Addresses.PSM3,
            Addresses.USDC,
            Addresses.SUSDS,
            Addresses.PSM3,
            MAX_PREMIUM_BPS
        );
        assertEq(fresh.adapterCount(), 0, "unbound until set");
        fresh.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        vm.snapshotGasLastCall("listAdapter");
        assertEq(fresh.adapters(0), address(venue), "bound");
    }

    /// @dev Admission is a Curator action. The fixture assigns no role to lp.
    function test_listAdapter_revertsForAnUnappointedCaller() public {
        MetaVifi fresh = _deployCore();
        SusdsAdapter venue = new SusdsAdapter(
            address(fresh),
            Addresses.USDC,
            Addresses.SUSDS,
            Addresses.PSM3,
            Addresses.USDC,
            Addresses.SUSDS,
            Addresses.PSM3,
            MAX_PREMIUM_BPS
        );
        vm.prank(lp);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, lp, MetaVifi.listAdapter.selector));
        fresh.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    /// @dev The narrow getter returns the listed gain ceiling and zero for a venue that is not listed
    function test_gainCeilingBps_returnsTheListedCeilingAndZeroForAnUnlistedVenue() public {
        assertEq(meta.gainCeilingBps(address(adapter)), MAX_GAIN_BPS, "the listed ceiling");
        assertEq(meta.gainCeilingBps(address(adapter)), meta.admissionParams(address(adapter)).maxGainBps, "the row's");
        assertEq(meta.gainCeilingBps(makeAddr("unlistedVenue")), 0, "zero when not listed");
        // A ceiling that differs from the gain rate and from the fixture's, so the getter cannot read another field
        SusdsAdapter second =
            new SusdsAdapter(address(meta), Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, MAX_PREMIUM_BPS);
        meta.listAdapter(
            address(second),
            DataTypes.AdmissionParams(0, 1_234, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        assertEq(meta.gainCeilingBps(address(second)), 1_234, "the second venue's ceiling");
    }

    /// @dev A new listing keeps the first venue reachable and preserves listing order.
    function test_listAdapter_acceptsASecondVenue() public {
        SusdsAdapter second = new SusdsAdapter(
            address(meta),
            Addresses.USDC,
            Addresses.SUSDS,
            Addresses.PSM3,
            Addresses.USDC,
            Addresses.SUSDS,
            Addresses.PSM3,
            MAX_PREMIUM_BPS
        );
        meta.listAdapter(
            address(second),
            DataTypes.AdmissionParams(0, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        assertEq(meta.adapterCount(), 2);
        assertEq(meta.adapters(1), address(second));
    }

    /// @dev Delisting is the Curator's door too, and an empty venue leaves through it.
    function test_delistAdapter_removesAnEmptyVenue() public {
        vm.expectEmit(true, false, false, false, address(meta));
        emit IAYCRegistry.AdapterDelisted(address(adapter));
        meta.delistAdapter(address(adapter));
        assertEq(meta.adapterCount(), 0);
        assertEq(aycValueOf(meta), 0);
    }

    function test_delistAdapter_revertsForAnUnappointedCaller() public {
        vm.prank(lp);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, lp, MetaVifi.delistAdapter.selector));
        meta.delistAdapter(address(adapter));
    }

    function test_delistAdapter_revertsWhileTheVenueHoldsDollars() public {
        _createNgn();
        meta.deployIdle(address(adapter), 25_000e6);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.AYC__VenueNotEmpty.selector,
                address(adapter),
                adapter.principal(),
                meta.aycMarked(address(adapter)),
                adapter.valuationInUSDC()
            )
        );
        meta.delistAdapter(address(adapter));
        assertEq(meta.adapterCount(), 1);
    }

    function test_listAdapter_revertsForZeroAdapter() public {
        MetaVifi fresh = _deployCore();
        vm.expectRevert(Errors.AYC__ZeroAdapter.selector);
        fresh.listAdapter(
            address(0),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    /*  the valuation  */

    /// @dev Zero rather than a revert, because zero is the true answer: a core with no venue
    /// holds no AYC, and canon's bound is then `M_U <= value(USDC)` with the second
    /// term absent rather than a question that cannot be asked.
    function test_aycValue_isZeroWhenNoVenueIsBound() public {
        MetaVifi fresh = _deployCore();
        assertEq(aycValueOf(fresh), 0, "no venue, no AYC");
    }

    /// @dev The core reports the VENUE's own realizable number and does not recompute or
    /// remember it. A cost basis would drift the moment sUSDS appreciated, in the dangerous
    /// direction once anything was withdrawn against it.
    function test_aycValue_isTheVenuesRealizableValuation() public {
        _createNgn();
        meta.deployIdle(address(adapter), 25_000e6);
        assertGt(aycValueOf(meta), 0, "not vacuous: dollars really are deployed");
        assertEq(aycValueOf(meta), adapter.valuationInUSDC(), "the core reports the venue's own valuation");
    }

    /*  deploying idle dollars  */

    /// @dev Both sides: the USDC must actually leave the core, and the venue must actually
    /// hold a position worth it. A version that approved and never deposited would still
    /// pass an `aycValue() > 0` assertion on a venue somebody else had funded.
    function test_deployIdle_movesIdleDollarsIntoTheVenue() public {
        _createNgn();
        uint256 idleBefore = _idle();

        meta.deployIdle(address(adapter), 25_000e6);
        vm.snapshotGasLastCall("deployIdle");

        assertEq(idleBefore - _idle(), 25_000e6, "the dollars left the core");
        assertEq(IERC20(Addresses.SUSDS).balanceOf(address(meta)), 0, "and the core holds no sUSDS itself");
        assertApproxEqAbs(aycValueOf(meta), 25_000e6, 1, "the venue holds them, realizable to within its own rounding");
    }

    function test_deployIdle_revertsForAnUnappointedCaller() public {
        _createNgn();
        vm.prank(lp);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, lp, IAYCRegistry.deployIdle.selector));
        meta.deployIdle(address(adapter), 25_000e6);
    }

    /// @dev The guard buys a MESSAGE, not a safety property, and the distinction is worth
    /// stating: without it the call still refuses, but as `ERC20: approve to the zero
    /// address` out of USDC (measured by mutation), which reads as an
    /// unrelated token failure rather than as "this core has no venue bound".
    function test_deployIdle_revertsWhenNoVenueIsBound() public {
        MetaVifi fresh = _deployCore();
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, address(0)));
        fresh.deployIdle(address(0), 1e6);
    }

    /// @dev THE BUCKETS DO NOT MOVE (canon `:89`). Deploying reclassifies nothing:
    /// every `S_U` is untouched, and `A_U` moves only by the venue's rounding friction --
    /// not by the amount deployed. `A_U` is USDC DEPLOYED INTO A VENUE, not an idle balance,
    /// so deploying it does not make the bucket become the venue's balance.
    function test_deployIdle_leavesEveryBucketWhereItWas() public {
        bytes32 a = _createNgn();
        bytes32 b = _createCurrency("GHS", PROVISION_2);
        uint256 sABefore = meta.currency(a).sU;
        uint256 sBBefore = meta.currency(b).sU;
        uint256 floatBefore = meta.aU();

        uint256 floor_ = _idleFloor();

        meta.deployIdle(address(adapter), _deployableIdle());

        assertEq(meta.currency(a).sU, sABefore, "NGN's escrow is untouched");
        assertEq(meta.currency(b).sU, sBBefore, "GHS's escrow is untouched");
        assertApproxEqAbs(meta.aU(), floatBefore, 2, "the float moves only by the venue's rounding, not by the amount");
        assertEq(_idle(), floor_, "and yet every idle dollar above the buffer floor really did leave");
    }

    /// @dev PSM3 FLOORS, AND THE FLOAT PAYS FOR IT. `swapExactIn` rounds down converting into
    /// sUSDS and `valuationInUSDC` rounds down pricing the position back, so the realizable
    /// value that lands is under what left. Measured at this fixture's construction: exactly
    /// 1 raw USDC unit on a 25,000e6 deposit. Booking it against `A_U` is what keeps canon's
    /// bound true -- unbooked, those units are backing the protocol has told itself it has
    /// and does not.
    function test_deployIdle_booksTheVenuesFrictionAgainstTheFloat() public {
        bytes32 id = _createNgn();
        uint256 floatBefore = meta.aU();
        uint256 backingBefore = _idle() + aycValueOf(meta);

        meta.deployIdle(address(adapter), 25_000e6);

        uint256 charged = floatBefore - meta.aU();
        uint256 lost = backingBefore - (_idle() + aycValueOf(meta));
        assertEq(charged, 1, "the measured friction: 1 raw USDC unit, charged to the float");
        assertEq(charged, lost, "the float is debited exactly what the backing lost, no more and no less");
        _assertBackingCoversBuckets(_ids(id), "after deployIdle");
    }

    function test_deployIdle_frictionCanUseTheLastUnreservedUnit() public {
        bytes32 id = _createNgn();
        uint256 reserved = meta.aU() - 1;
        vm.prank(lp);
        assertEq(meta.reserveFloat(reserved), reserved);
        uint256 backingBefore = _idle() + aycValueOf(meta);

        meta.deployIdle(address(adapter), 25_000e6);

        assertEq(backingBefore - (_idle() + aycValueOf(meta)), 1, "the venue cost one raw USDC unit");
        assertEq(meta.aU(), reserved, "the last free unit paid the cost");
        assertEq(meta.aResU(), reserved, "the nominal reserve did not change");
        assertEq(meta.maxDraw(), reserved, "every reservation is still backed");
        _assertBackingCoversBuckets(_ids(id), "after friction uses the last free unit");
    }

    function test_deployIdle_frictionCannotUseReservedFloat() public {
        _createNgn();
        uint256 reserved = meta.aU();
        vm.prank(lp);
        assertEq(meta.reserveFloat(reserved), reserved);
        uint256 idleBefore = _idle();

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.FrictionExceedsFloat.selector, 1, 0));
        meta.deployIdle(address(adapter), 25_000e6);

        assertEq(meta.aU(), reserved);
        assertEq(meta.aResU(), reserved);
        assertEq(_idle(), idleBefore, "the refused deployment moved no USDC");
        assertEq(aycValueOf(meta), 0);
    }

    function test_deployIdle_frictionDoesNotReadCurrencyTokens() public {
        bytes32 id = _createNgn();
        address rt = address(meta.currency(id).rt);
        uint256 floatBefore = meta.aU();

        // The buffer floor reads `navL()`, which reads the token's supply. Booking the friction adds no read.
        vm.record();
        meta.navL();
        (bytes32[] memory floorReads,) = vm.accesses(rt);
        assertGt(floorReads.length, 0, "not vacuous: the floor reads the token");

        vm.record();
        meta.deployIdle(address(adapter), 25_000e6);
        (bytes32[] memory reads, bytes32[] memory writes) = vm.accesses(rt);

        assertEq(floatBefore - meta.aU(), 1, "exercise nonzero venue friction");
        assertEq(reads.length, floorReads.length, "friction must not scan currency token storage beyond the floor");
        assertEq(writes.length, 0);
    }

    /// @dev Once `A_U` is exhausted a deployment's friction has nowhere to go: a deployment is
    /// optional, so unlike a payout it never reaches a currency's books. Refusing is the ruled
    /// behaviour, not a missing feature.
    /// @dev Reached without fabricating anything: the strategy draws the whole float
    /// (legitimately -- nothing is deployed yet, so the draw takes no friction), which
    /// leaves `A_U` at zero with every escrowed dollar still sitting idle and deployable.
    function test_deployIdle_refusesWhenTheFloatCannotAbsorbTheFriction() public {
        _createNgn();
        uint256 max = meta.maxDraw();
        vm.prank(lp);
        meta.drawFloat(max);
        assertEq(meta.aU(), 0, "the float is empty");
        assertGt(_idle(), 25_000e6, "and the escrow's dollars are still here to deploy");

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.FrictionExceedsFloat.selector, 1, 0));
        meta.deployIdle(address(adapter), 25_000e6);
    }

    /*  paying out of the venue  */

    /// @dev `maxDraw` REPORTS THE LEDGER AND NEVER THE IDLE BALANCE: the bucket
    /// says what is allocatable, and where the assets sit is the venue's problem. A
    /// balance-fed `maxDraw` would answer zero here and refuse a draw the float is entirely
    /// entitled to make.
    function test_maxDraw_boundsByTheFloatLedgerNotTheIdleBalance() public {
        _createNgn();
        uint256 floor_ = _idleFloor();
        meta.deployIdle(address(adapter), _deployableIdle());

        assertEq(_idle(), floor_, "only the buffer floor is left idle");
        assertEq(meta.maxDraw(), meta.aU(), "maxDraw is the float ledger");
        assertGt(meta.maxDraw(), _idle(), "which says far more is allocatable than the idle balance holds");
    }

    /// @dev The other half of that: the draw the ledger permits actually pays, out of the
    /// venue, in exact dollars. Both sides checked -- the strategy receives precisely what
    /// it asked for and the venue's position falls by it.
    function test_drawFloat_paysOutOfTheVenueWhenIdleIsShort() public {
        bytes32 id = _createNgn();
        meta.deployIdle(address(adapter), _deployableIdle());
        uint256 aycBefore = aycValueOf(meta);
        uint256 idleBefore = _idle();
        uint256 draw = 20_000e6;

        vm.prank(lp);
        meta.drawFloat(draw);

        assertEq(IERC20(Addresses.USDC).balanceOf(lp), draw, "the strategy received exactly what it asked for");
        assertEq(_idle(), 0, "the core kept none of it back");
        assertApproxEqAbs(
            aycBefore - aycValueOf(meta), draw - idleBefore, 1, "and the venue's position fell by what idle was short"
        );
        _assertBackingCoversBuckets(_ids(id), "after a drawFloat that reached into the venue");
    }

    /// @dev Collecting the manager purse pays out of the venue when idle is short, in exact
    /// dollars, the same way `drawFloat` does. This contract holds the Owner role here.
    function test_collectManagerFee_paysOutOfTheVenueWhenIdleIsShort() public {
        bytes32 id = _createNgn();
        vm.prank(lp);
        meta.accrueManagerFee(1_000e6);
        meta.deployIdle(address(adapter), _deployableIdle());
        uint256 aycBefore = aycValueOf(meta);
        uint256 idleBefore = _idle();
        uint256 before = IERC20(Addresses.USDC).balanceOf(address(this));
        assertLt(idleBefore, 1_000e6, "not vacuous: the buffer floor is less than the purse, so idle is short");

        meta.collectManagerFee(address(this), 1_000e6);

        assertEq(IERC20(Addresses.USDC).balanceOf(address(this)) - before, 1_000e6, "the Owner was paid in full");
        assertEq(meta.tU(), 0, "the purse is empty");
        assertApproxEqAbs(
            aycBefore - aycValueOf(meta),
            1_000e6 - idleBefore,
            1,
            "and the venue's position fell by what idle was short"
        );
        _assertBackingCoversBuckets(_ids(id), "after a purse collection that reached into the venue");
    }

    /// @dev The venue's friction books against the float, as it does on every other payout: the
    /// Vault directs the AYC and captures its return, so it bears its costs (core-maths E-9,
    /// "junior by control and by reward"). The purse is paid in full and the event names the
    /// friction. 2,500e6 is a measured 1-unit PSM3 rounding on this fixture.
    function test_collectManagerFee_theFloatBearsTheVenueFriction() public {
        bytes32 id = _createNgn();
        vm.prank(lp);
        meta.accrueManagerFee(PURSE_OVER_IDLE + KEPT_IDLE);
        _deployLeavingIdle(KEPT_IDLE);
        uint256 aUBefore = meta.aU();
        uint256 mUBefore = _mU(_ids(id));
        uint256 before = IERC20(Addresses.USDC).balanceOf(address(this));

        vm.expectEmit(address(meta));
        emit IManagerFees.ManagerFeeCollected(address(this), PURSE_OVER_IDLE + KEPT_IDLE, 1);
        meta.collectManagerFee(address(this), PURSE_OVER_IDLE + KEPT_IDLE);

        assertEq(
            IERC20(Addresses.USDC).balanceOf(address(this)) - before,
            PURSE_OVER_IDLE + KEPT_IDLE,
            "the Owner was paid in full"
        );
        assertEq(meta.tU(), 0, "the whole purse was collected in one call");
        assertEq(aUBefore - meta.aU(), 1, "the float bore the venue's 1-unit friction");
        assertEq(mUBefore - _mU(_ids(id)), PURSE_OVER_IDLE + KEPT_IDLE + 1, "M_U fell by the payout and the friction");
        _assertBackingCoversBuckets(_ids(id), "after a purse collection that paid friction");
    }

    /// @dev With the float wholly reserved for a redeemer, a 1-unit friction has no unreserved float to book
    /// against. It books on the Vault's per-currency stages instead: hub, then vault fee book, then
    /// headroom. The reservation never pays. This currency charges no fee and has no hub, so its headroom
    /// pays the unit.
    function test_collectManagerFee_theHeadroomBearsTheFrictionWhenNoUnreservedFloatCanAbsorbIt() public {
        bytes32 id = _createNgn();
        vm.prank(lp);
        meta.accrueManagerFee(PURSE_OVER_IDLE + KEPT_IDLE);
        _deployLeavingIdle(KEPT_IDLE);
        vm.prank(lp);
        meta.reserveFloat(type(uint256).max);
        DataTypes.Currency memory before = meta.currency(id);
        uint256 aUBefore = meta.aU();
        uint256 reservedBefore = meta.aResU();
        assertEq(before.hU, 0, "not vacuous: the hub is empty");
        assertEq(before.qU, 0, "and so is the fee book");
        uint256 paidBefore = IERC20(Addresses.USDC).balanceOf(address(this));

        vm.expectEmit(address(meta));
        emit IManagerFees.ManagerFeeCollected(address(this), PURSE_OVER_IDLE + KEPT_IDLE, 1);
        meta.collectManagerFee(address(this), PURSE_OVER_IDLE + KEPT_IDLE);

        assertEq(
            IERC20(Addresses.USDC).balanceOf(address(this)) - paidBefore,
            PURSE_OVER_IDLE + KEPT_IDLE,
            "the Owner was paid in full"
        );
        assertEq(meta.aU(), aUBefore, "the float did not pay");
        assertEq(meta.aResU(), reservedBefore, "and the reservation did not pay");
        assertEq(before.sU - meta.currency(id).sU, 1, "the headroom bore the 1-unit friction");
        assertEq(meta.currency(id).bU, before.bU, "the rent did not");
        _assertBackingCoversBuckets(_ids(id), "after a purse collection whose friction the headroom bore");
    }

    /// @dev `T_U` is a booked USD claim that does not ride vault risk, so a stale venue that holds
    /// value does not close its collection.
    function test_collectManagerFee_paysWhileAStaleVenueHoldsValue() public {
        _createNgn();
        vm.prank(lp);
        meta.accrueManagerFee(1_000e6);
        FaultyAYCAdapter sibling = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        _listAboveTheRamp(
            meta,
            address(sibling),
            DataTypes.AdmissionParams(
                OPEN_CAP, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        meta.deployIdle(address(sibling), 1_000e6);
        uint256 held = meta.aycMarked(address(sibling));
        sibling.setPriceUpdatedAt(block.timestamp - 21 days - 1);
        assertEq(aycFrozenHeldOf(meta), held);

        meta.collectManagerFee(address(this), 1_000e6);

        assertEq(meta.tU(), 0);
    }

    /// @dev A draw the core can cover out of idle USDC must not touch the venue at all --
    /// a `_fund` that withdrew unconditionally would pay PSM3's rounding on every draw and
    /// churn the position for nothing.
    function test_drawFloat_leavesTheVenueAloneWhenIdleCovers() public {
        _createNgn();
        meta.deployIdle(address(adapter), 25_000e6);
        uint256 aycBefore = aycValueOf(meta);

        vm.prank(lp);
        meta.drawFloat(10_000e6);

        assertEq(aycValueOf(meta), aycBefore, "the venue was not touched");
        assertGt(_idle(), 0, "because the core still held idle dollars to pay from");
    }

    /// @dev The last unit of the float comes with the venue's rounding and no free float to book it
    /// against, so the draw pays that much less instead of reverting. The dollars
    /// withheld stay in the core, which keeps the books square.
    function test_drawFloat_withholdsTheFrictionTheFreeFloatCannotAbsorb() public {
        bytes32 id = _createNgn();
        meta.deployIdle(address(adapter), _deployableIdle());
        uint256 max = meta.maxDraw();

        vm.prank(lp);
        uint256 delivered = meta.drawFloat(max);

        assertEq(delivered, max - 1, "the claim pays the amount less the 1-unit friction");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), max - 1, "and the vault stand-in received exactly that");
        assertEq(meta.aU(), 0, "the whole float left the ledger");
        _assertBackingCoversBuckets(_ids(id), "after a draw that withheld the friction");
    }

    /// @dev With one unit of free float behind the draw, the friction is absorbed and nothing is
    /// withheld, so the claimant is paid in full.
    function test_drawFloat_paysInFullWhenTheFreeFloatAbsorbsTheFriction() public {
        _createNgn();
        meta.deployIdle(address(adapter), _deployableIdle());
        uint256 max = meta.maxDraw();

        vm.prank(lp);
        uint256 delivered = meta.drawFloat(max - 1);

        assertEq(delivered, max - 1, "paid in full");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), max - 1);
        assertEq(meta.aU(), 0, "the last unit of float paid the friction");
    }

    /// @dev Use real donated sUSDS and leave the watermark unchanged.
    function test_drawFloat_preservesUnmarkedYieldAfterALargeWithdrawal() public {
        _drawWithUnmarkedYield(9_900, 1_800);
    }

    function test_fuzz_drawFloat_preservesUnmarkedYield(uint256 fractionSeed, uint256 yieldSeed) public {
        _drawWithUnmarkedYield(bound(fractionSeed, 0, 10_000), bound(yieldSeed, 1, MAX_GAIN_BPS));
    }

    function _drawWithUnmarkedYield(uint256 fractionBps, uint256 yieldBps) internal {
        // No currency claims: almost 100% of principal can leave through the float door.
        _fillFloat(GENESIS_FLOAT);
        meta.deployIdle(address(adapter), _deployableIdle());
        uint256 basis = adapter.principal();
        uint256 idleBefore = _idle();
        uint256 marked = meta.aycMarked(address(adapter));
        uint256 donation = basis * yieldBps / 10_000;
        fundUSDC(address(this), donation);
        IERC20(Addresses.USDC).approve(Addresses.PSM3, donation);
        IPSM3(Addresses.PSM3).swapExactIn(Addresses.USDC, Addresses.SUSDS, donation, 0, address(adapter), 0);
        assertEq(meta.aycMarked(address(adapter)), marked, "a donation does not write the watermark");
        assertGt(aycValueOf(meta), marked, "the position has real unmarked yield");
        uint256 before = aycValueOf(meta);
        uint256 draw = Math.min(basis * fractionBps / 10_000, meta.maxDraw() - 10);

        vm.prank(lp);
        meta.drawFloat(draw);

        uint256 gross = IPSM3(Addresses.PSM3)
            .previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, IERC20(Addresses.SUSDS).balanceOf(address(adapter)));
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), draw, "the strategy received the exact payout");
        assertApproxEqAbs(aycValueOf(meta), gross, 4, "the remaining yield is visible after the withdrawal");
        uint256 pulled = draw > idleBefore ? draw - idleBefore : 0;
        assertApproxEqAbs(before - aycValueOf(meta), pulled, 4, "only rounding is charged as friction");
        assertLe(meta.aycMarked(address(adapter)), aycValueOf(meta));
        _assertBackingCoversBuckets(new bytes32[](0), "after a draw against unmarked yield");
    }

    /// @dev Genesis draws against `A_U`, not against the idle balance, so a currency can be
    /// registered with every dollar in the core already earning. The float's USDC does not move at
    /// genesis -- `A_U` falls and `S_U` and `H_U` rise between them -- which is exactly why it
    /// does not care where the assets sit. Only the Issuer's stake arrives, idle.
    function test_registerCurrency_succeedsWithEveryDollarDeployed() public {
        _fillFloat(GENESIS_FLOAT);
        uint256 floor_ = _idleFloor();
        meta.deployIdle(address(adapter), _deployableIdle());
        assertEq(_idle(), floor_, "every dollar above the buffer floor is in the venue before the currency exists");

        bytes32 id = _createCurrency("NGN", PROVISION);

        assertEq(meta.currency(id).sU, PROVISION, "the whole provision was booked as escrow, Definition 10");
        assertEq(_cU(meta, id), PROVISION / 2, "of which the zeta buffer is the purse, out of the same deployed float");
        assertEq(meta.currency(id).hU, 0, "and the hub is empty, having only been passed through");
        assertEq(
            _idle(), floor_ + GenesisMath.issuerUsdc(PROVISION), "and the only USDC that moved is the Issuer's stake"
        );
        _assertBackingCoversBuckets(_ids(id), "after a genesis funded entirely out of AYC");
    }

    /*  canon's singleton bound  */

    /// @dev core-maths.md:154 -- `M_U = A_U + Sum E_U(i) <= value(USDC + AYC)`. An idle-asset
    /// build could assert the EQUALITY; once the assets earn, the asset side may exceed
    /// the buckets and only the inequality holds. The direction is the whole point: buckets
    /// above backing is the protocol owing more than it holds.
    function test_backing_coversEveryBucket() public {
        bytes32 id = _createNgn();
        meta.deployIdle(address(adapter), meta.aU() / 2);
        DataTypes.Currency memory c = meta.currency(id);
        uint256 mU = meta.aU() + c.sU + c.hU + c.qU + c.bU;
        // Not vacuous, and the guard is load-bearing: an `aycValue` stuck at zero makes
        // `deployIdle` charge the WHOLE deployment to the float as friction, which drops
        // `M_U` by the same amount the backing dropped and leaves the inequality below true
        // for entirely the wrong reason. The bound is only a statement about backing while
        // there is an AYC term on the right-hand side to be wrong about.
        assertGt(aycValueOf(meta), 0, "not vacuous: the AYC term is real");
        assertLe(mU, IERC20(Addresses.USDC).balanceOf(address(meta)) + aycValueOf(meta), "M_U <= value(AUM)");
    }

    /// @dev AND IT IS NOT VACUOUS. `assertLe` passes for free against a backing figure that
    /// is merely large, so this pins how much slack there actually is: none. At the moment
    /// dollars are deployed the two sides are equal to the unit, which is what makes the
    /// mutation proof meaningful -- an `aycValue` that under-reported by even one unit would
    /// break the bound rather than eat into a cushion.
    function test_backing_hasNoSlackTheInequalityCouldHideBehind() public {
        bytes32 id = _createNgn();
        uint256 floor_ = _idleFloor();
        meta.deployIdle(address(adapter), _deployableIdle());
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(meta.aU() + c.sU + c.hU + c.qU + c.bU, _idle() + aycValueOf(meta), "M_U == value(USDC) + value(AYC)");
        assertEq(_idle(), floor_, "and the right-hand side is the AYC term and the buffer floor");
    }

    /// @dev AN INVARIANT ASSERTED ONCE IS A SNAPSHOT. This drives the whole money-moving
    /// surface in one go -- genesis, a mint, a deployment, a second currency, a second mint,
    /// and a draw that has to reach into the venue to pay -- and re-asserts the bound after
    /// each. Two currencies with unequal escrow, so the Sigma is a sum rather than a read of
    /// `currencyIds[0]`.
    function test_backing_holdsAcrossEveryPathThatMovesMoney() public {
        bytes32 a = _createNgn();
        _assertBackingCoversBuckets(_ids(a), "after genesis");

        _mint(a, MINT_IN);
        _assertBackingCoversBuckets(_ids(a), "after a mint");

        meta.deployIdle(address(adapter), _idle() / 2);
        _assertBackingCoversBuckets(_ids(a), "after deployIdle");

        bytes32 b = _createCurrency("GHS", PROVISION_2);
        _assertBackingCoversBuckets(_ids(a, b), "after a second genesis");

        _mint(b, MINT_IN_2);
        _assertBackingCoversBuckets(_ids(a, b), "after a mint on the second currency");

        // Deploy everything above the buffer floor so the draw below MUST come out of the venue -- otherwise the
        // last assertion measures an idle balance and the whole test proves nothing new.
        uint256 floor_ = _idleFloor();
        meta.deployIdle(address(adapter), _deployableIdle());
        assertEq(_idle(), floor_, "only the buffer floor is left to pay from");
        _assertBackingCoversBuckets(_ids(a, b), "with every dollar above the floor deployed");

        uint256 draw = meta.maxDraw() / 2;
        vm.prank(lp);
        meta.drawFloat(draw);
        assertGt(aycValueOf(meta), 0, "the venue paid and still holds a position");
        _assertBackingCoversBuckets(_ids(a, b), "after a drawFloat that reached into the venue");

        // The two escrows are unequal, so neither can stand in for the sum above.
        assertTrue(meta.currency(a).sU != meta.currency(b).sU, "the Sigma has two distinct terms");
    }

    /// @dev The point of parking the dollars. `navL()` reads ledgers, and no ledger moves on
    /// its own, so sUSDS appreciating is invisible until something recognizes it — the float
    /// would earn a return no depositor ever saw. Canon §5.5 puts the stream in as headroom,
    /// `S_U += y` hence `C_U += y` (row P4, `core-maths.md:600`), and that is now where it
    /// lands: the float is untouched, the currency's purse gains the whole recognition.
    /// @dev THE FLOAT ASSERTION IS THE POINT, not scaffolding. Until `C_U` existed the credit
    /// went to `aU`, which is what `maxDraw()` returns — the yield stream was withdrawable by
    /// the float strategy the instant it was marked. Canon routes it the long way (`:427`):
    /// the purse refills first and only its overflow reaches vault liquidity, through P5.
    /// `test_markYield_leavesTheFloatUntilP5AndThenTheHubHarvestIt` is the other half of it.
    function test_markYield_raisesNavByTheAppreciation() public {
        bytes32 id = _createNgn();
        meta.deployIdle(address(adapter), 25_000e6);

        uint256 navBefore = meta.navL();
        uint256 floatBefore = meta.aU();
        uint256 purseBefore = _cU(meta, id);

        // Real appreciation from the real venue, not a mock: sUSDS accrues per second.
        vm.warp(block.timestamp + 30 days);
        _refreshSusdsRho();

        uint256 unrecognized = aycValueOf(meta) - meta.aycMarked(address(adapter));
        assertGt(unrecognized, 0, "the venue earned something over 30 days");
        assertEq(meta.navL(), navBefore, "and navL cannot see it until it is marked");

        uint256 y = keeper.markYield();
        assertEq(y, unrecognized, "the mark recognizes exactly the unrecognized gain");
        assertEq(_cU(meta, id) - purseBefore, y, "which lands in the convergence purse, canon's P4 row");
        assertEq(meta.aU(), floatBefore, "and not in the float, where it used to be immediately drawable");
        assertEq(meta.currency(id).hU, 0, "P4 carries Delta H_U = 0, so the hub is untouched");
        assertEq(meta.navL() - navBefore, y, "navL rises by exactly that and no more");
        _assertBackingCoversBuckets(_ids(id), "after markYield");
    }

    /// @dev The guard that stops a deposit being recognized as income. `deployIdle` raises
    /// `aycValue()` by roughly what it sent; if `aycMarked` did not follow, the next mark
    /// would credit the float with principal that was already the float's — inventing money
    /// out of a location change, the same error `V_R(Z_R)` exists to prevent on the R side.
    function test_markYield_doesNotRecognizeDepositedPrincipal() public {
        _createNgn();
        uint256 floatBefore = meta.aU();

        meta.deployIdle(address(adapter), 25_000e6);
        uint256 y = keeper.markYield();

        assertEq(y, 0, "a deposit in the same block earned nothing and is recognized as nothing");
        // The float moved only by the venue's friction, never by the 25,000 that was sent.
        assertEq(floatBefore - meta.aU(), 1, "the float moved by the friction alone");
    }

    /// @dev And the mirror on the way out: a withdrawal lowers `aycValue()`, so without the
    /// same bookkeeping the next mark would read a loss where only principal left.
    function test_markYield_doesNotRecognizeWithdrawnPrincipal() public {
        _createNgn();
        // EVERY idle dollar above the buffer floor, so the draw below has no choice but to reach into the venue.
        // Deploying a fixed amount and leaving idle behind makes `_fund` a no-op and the
        // test vacuous — it then passes whether or not the withdrawal is booked at all.
        meta.deployIdle(address(adapter), _deployableIdle());
        uint256 aycBefore = aycValueOf(meta);

        vm.prank(lp);
        meta.drawFloat(4_000e6);
        assertLt(aycValueOf(meta), aycBefore, "the draw really came out of the venue");

        uint256 y = keeper.markYield();
        assertEq(y, 0, "principal leaving is not a loss, and nothing is recognized");
    }

    /// @notice THE DONATION ITS TWO SIBLINGS ABOVE DO NOT COVER. Both check that principal
    /// moved through the protocol's OWN tracked door (`deployIdle`/`drawFloat`) is correctly
    /// excluded from yield. Neither sends a token directly to the adapter, bypassing that
    /// door entirely -- which is exactly what `SusdsAdapter._grossValueUSD`'s raw
    /// `SUSDS.balanceOf(address(this))` cannot tell apart from organic appreciation.
    /// `aycMarked[venue]` only ever advances through `deployIdle`/`markYield`/`_fund`, so a
    /// transfer that skips all three raises `live` with no matching rise in `marked`, and
    /// `markYield`'s `y = live - marked` reads the whole thing as a gain.
    /// @dev THE SHARE RETURNED IS NOT THE DONOR'S. `_markGain` spreads `y` across every LIVE
    /// currency's `sU`, proportional to that currency's whole `_escrowTotal`, not to any
    /// single holder's claim on it -- see `WaterfallLib.markYield`'s own docblock, "THE
    /// CROSS-VFE SPLIT IS CANON'S `PROPTO E_U`". A donor with no claim on a currency's escrow
    /// recovers none of what they sent through that currency; this test measures the
    /// mechanism, not a profitable extraction, which would need the donor to already hold
    /// the registry's claims in a specific, concentrated shape this fixture does not set up.
    /// @dev CONFIRMED BY THE OWNER AS CORRECT, NOT A BUG. The donation is real value the
    /// protocol can actually redeem, and recognizing it as yield causes no loss anywhere in
    /// the system -- the same conclusion already reached for the analogous USDC-donation case
    /// `WaterfallLib.markYield`'s own docblock reasons through. This test stays as a record of
    /// the mechanism, not as a regression this pass expects fixed.
    function test_markYield_recognizesARawDonationToTheAdapterAsYield() public {
        bytes32 id = _createNgn();
        meta.deployIdle(address(adapter), 25_000e6);
        keeper.markYield(); // settles the fixture to a clean baseline before the donation

        uint256 markedBefore = meta.aycMarked(address(adapter));
        uint256 sUBefore = meta.currency(id).sU;

        address donor = makeAddr("donor");
        uint256 donation = 10_000e18; // sUSDS, WAD
        deal(Addresses.SUSDS, donor, donation, true);
        vm.prank(donor);
        IERC20(Addresses.SUSDS).transfer(address(adapter), donation);
        vm.warp(vm.getBlockTimestamp() + 7 days);
        _refreshSusdsRho();

        uint256 y = keeper.markYield();

        assertGt(y, 0, "a raw transfer to the adapter is recognized as yield, same as real appreciation");
        assertGt(meta.aycMarked(address(adapter)), markedBefore, "the watermark advanced over the donation");
        assertGt(meta.currency(id).sU, sUBefore, "and the gain landed in the currency's escrow as headroom");
    }

    /// @dev Idempotent: the second mark in the same block recognizes nothing, because the
    /// first one moved the watermark up to the live valuation.
    function test_markYield_isIdempotentWithinABlock() public {
        _createNgn();
        meta.deployIdle(address(adapter), 25_000e6);
        vm.warp(block.timestamp + 30 days);
        _refreshSusdsRho();

        uint256 first = keeper.markYield();
        assertGt(first, 0, "the first mark recognizes the gain");
        assertEq(keeper.markYield(), 0, "the second recognizes nothing");
    }

    /// @dev Canon's `y < 0` branch is a five-stage seniority waterfall — slack, then the
    /// Vault claim `A_U -> H_U -> Q_U -> C_U`, then forced realization of position equity,
    /// then Beta, then Fiat. Stages 1 and 2 are built, so a loss no longer refuses: with
    /// the books tight there is no slack for stage 1, and the Vault claim takes it off its
    /// first stage, the float. Forced here by making the venue report less than the watermark,
    /// which sUSDS itself will not do.
    /// @dev THIS ASSERTS THE SEAM, NOT THE WATERFALL. `test/Impairment.t.sol` owns the stage
    /// order, the per-VFE spread and the exhaustion refusal, on the ERC-4626 venue whose share
    /// price can genuinely fall; what belongs here is only that the AYC seam's own mark reaches
    /// the branch and books it. It used to assert that an impairment of ANY size refused —
    /// the pre-waterfall posture — and is rewritten rather than deleted because the state it
    /// drives, one raw unit of loss against tight books, is still worth pinning at this seam.
    function test_markYield_absorbsAnImpairmentAgainstTheVaultClaim() public {
        _createNgn();
        meta.deployIdle(address(adapter), 25_000e6);

        uint256 marked = meta.aycMarked(address(adapter));
        uint256 floatBefore = meta.aU();
        uint256 navBefore = meta.navL();
        vm.mockCall(
            address(adapter), abi.encodeWithSelector(BaseAYCAdapter.valuationInUSDC.selector), abi.encode(marked - 1)
        );

        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");
        assertEq(meta.aU(), floatBefore - 1, "the Vault claim's first stage, A_U, booked it");
        assertEq(navBefore - meta.navL(), 1, "and navL fell by exactly it");
        assertEq(meta.aycMarked(address(adapter)), marked - 1, "the watermark fell by what was booked out");
    }

    /// @dev THE OTHER HALF OF THE P4 RE-POINT, and the half that says why it mattered.
    /// Crediting `aU` made the yield stream withdrawable by the float strategy the instant it
    /// was marked, because `maxDraw()` returns `aU`. Canon routes it the long way: the stream
    /// "first refills the convergence purse (SS4) before overflow reaches vault liquidity via
    /// P5" (`core-maths.md:427`). So the mark moves `maxDraw()` by nothing, P5 moves it by
    /// nothing either (the harvest lands in `H_U`), and only `pullFromHub` -- canon's access
    /// invariant, `:423` -- makes it float again.
    /// @dev THE HARVEST IS MEASURED AGAINST A SNAPSHOT OF THE UNMARKED STATE rather than
    /// against a hardcoded figure, so the claim is "P5 carries out exactly the recognized
    /// yield and nothing else". This fixture already sits above `RR^max` at genesis
    /// (`RR = 1/(1-zeta) = 2` against 1.5), so a P5 that ignored the mark entirely would
    /// still harvest something -- which is precisely what the snapshot subtracts off.
    function test_markYield_leavesTheFloatUntilP5AndThenTheHubHarvestIt() public {
        bytes32 id = _createNgn();
        meta.deployIdle(address(adapter), 25_000e6);
        vm.warp(block.timestamp + 30 days);
        _refreshSusdsRho();

        uint256 drawBefore = meta.maxDraw();
        uint256 snapshot = vm.snapshotState();
        uint256 harvestWithoutTheYield = meta.convertExcessHeadroom(id);
        vm.revertToState(snapshot);

        uint256 y = keeper.markYield();
        assertGt(y, 0, "the venue earned something to recognize");
        assertEq(meta.maxDraw(), drawBefore, "recognizing it did not grow the float by a unit");

        uint256 harvested = meta.convertExcessHeadroom(id);
        assertEq(harvested, harvestWithoutTheYield + y, "P5 carries out exactly the recognized yield and no more");
        assertEq(meta.maxDraw(), drawBefore, "which is still not float: P5 lands in H_U");

        meta.pullFromHub(id, harvested);
        assertEq(meta.maxDraw(), drawBefore + harvested, "only H_U -> A_U makes it drawable, canon's access invariant");
    }

    /// @dev Canon's cross-VFE split for the yield mark is `proportional to E_U`
    /// (`core-maths.md:427`, map D-G), on the four-term escrow this POC keeps,
    /// `E_U = S_U + H_U`. Two currencies with deliberately unequal provisions, so a split
    /// that credited the first, or split evenly, cannot pass: the shares are asserted
    /// against `mulDiv` on each currency's own `E_U` rather than against each other.
    /// @dev AND THE FLOORED REMAINDER STAYS UNRECOGNIZED. Each share floors, so the two can
    /// sum a unit under the gain; the watermark advances by what was BOOKED, so the residue
    /// is still canon's slack (`:158`) and a later mark picks it up. Asserted both ways --
    /// the watermark equals the booked total, and the gap to the live valuation is the
    /// remainder rather than zero.
    function test_markYield_splitsAcrossCurrenciesInProportionToEu() public {
        bytes32 a = _createNgn();
        bytes32 b = _createCurrency("GHS", PROVISION_2);
        meta.deployIdle(address(adapter), 25_000e6);
        vm.warp(block.timestamp + 30 days);

        uint256 eA = meta.currency(a).sU + meta.currency(a).hU;
        uint256 eB = meta.currency(b).sU + meta.currency(b).hU;
        assertTrue(eA != eB, "not a vacuous split: the two escrows are unequal");

        uint256 purseA = _cU(meta, a);
        uint256 purseB = _cU(meta, b);
        uint256 markedBefore = meta.aycMarked(address(adapter));
        uint256 gain = aycValueOf(meta) - markedBefore;

        uint256 y = keeper.markYield();

        assertEq(_cU(meta, a) - purseA, Math.mulDiv(gain, eA, eA + eB), "NGN took its E_U share");
        assertEq(_cU(meta, b) - purseB, Math.mulDiv(gain, eB, eA + eB), "GHS took its own, not the same one");
        assertEq((_cU(meta, a) - purseA) + (_cU(meta, b) - purseB), y, "and the two shares are the whole recognition");
        assertEq(meta.aycMarked(address(adapter)), markedBefore + y, "the watermark advanced by what was booked");
        assertEq(aycValueOf(meta) - meta.aycMarked(address(adapter)), gain - y, "the floored remainder is still slack");
        _assertBackingCoversBuckets(_ids(a, b), "after a split mark");
    }

    /// @dev With no currency registered there is no VFE to hold headroom, so the mark
    /// recognizes nothing and says so -- and the gain is NOT lost: the watermark does not
    /// move, so it is still unrecognized slack when the first currency arrives. Booking it to
    /// `aU` instead would re-open exactly the divergence the P4 re-point closed, on the one
    /// path where nobody would notice.
    /// @notice The cross-VFE yield split weights by canon's FOUR-TERM escrow, and this is the
    /// test that can tell the difference.
    /// @dev `test_markYield_splitsAcrossCurrenciesInProportionToEu` above cannot: it computes
    /// its expectation as `sU + hU` and compares it to a contract that read `sU + hU`, so both
    /// sides shared the same stale definition and agreed with the bug. It stayed correct only
    /// because `GAMMA = 0` makes the missing terms zero.
    /// @dev Canon's escrow is `E_U = S_U + Q_U + B_U + H_U` (`:147`) and §5.5 splits the mark
    /// `proportional to E_U`. Weighting by the two-term sum understates whichever currency has
    /// earned the most fees, apportioning yield AWAY from the currencies generating it. The two
    /// currencies below are driven at DIFFERENT entry volumes precisely so their fee buckets
    /// diverge -- with equal volume the bias cancels and this test would pass either way.
    function test_markYield_splitsByTheFourTermEscrowNotTheTwoTermOne() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 a = _createCurrency("FEE", PROVISION, 0.003e18); // gamma = 30bps
        bytes32 b = _createCurrency("GHS", PROVISION_2, 0.003e18);
        _mint(a, 40_000e6); // deliberately lopsided, so Q_U/B_U diverge
        _mint(b, 4_000e6);

        DataTypes.Currency memory ca = meta.currency(a);
        DataTypes.Currency memory cb = meta.currency(b);
        assertGt(ca.qU + ca.bU, cb.qU + cb.bU, "not vacuous: the fee buckets really differ");

        uint256 eA = ca.sU + ca.hU + ca.qU + ca.bU;
        uint256 eB = cb.sU + cb.hU + cb.qU + cb.bU;
        uint256 twoTermA = ca.sU + ca.hU;
        uint256 twoTermB = cb.sU + cb.hU;

        meta.deployIdle(address(adapter), _deployableIdle());
        vm.warp(block.timestamp + 30 days);
        _refreshSusdsRho();
        uint256 gain = aycValueOf(meta) - meta.aycMarked(address(adapter));
        uint256 purseA = _cU(meta, a);

        keeper.markYield();

        uint256 fourTerm = Math.mulDiv(gain, eA, eA + eB);
        uint256 twoTerm = Math.mulDiv(gain, twoTermA, twoTermA + twoTermB);
        assertTrue(fourTerm != twoTerm, "the two weightings must disagree, or this proves nothing");
        assertEq(_cU(meta, a) - purseA, fourTerm, "the share follows the four-term escrow");
    }

    function test_markYield_recognizesNothingWithNoCurrencyRegistered() public {
        _fillFloat(GENESIS_FLOAT);
        meta.deployIdle(address(adapter), 25_000e6);
        vm.warp(block.timestamp + 30 days);
        _refreshSusdsRho();

        uint256 marked = meta.aycMarked(address(adapter));
        uint256 floatBefore = meta.aU();
        assertGt(aycValueOf(meta), marked, "the venue earned something over 30 days");

        assertEq(keeper.markYield(), 0, "with no VFE to credit, nothing is recognized");
        assertEq(meta.aU(), floatBefore, "and nothing leaked into the float");
        assertEq(meta.aycMarked(address(adapter)), marked, "the watermark held, so the gain is still slack");
    }

    /// @dev The watermark is per venue, not one number for all of them. With a single
    /// aggregate a gain in one venue would net against an impairment in another and
    /// `markYield` would never reach its `y < 0` branch -- the seniority waterfall bypassed
    /// by arithmetic rather than by a decision. One venue is bound today, so this asserts
    /// the SHAPE: the bound venue carries a mark and an unrelated address carries none.
    function test_aycMarked_isKeyedByVenue() public {
        _createNgn();
        meta.deployIdle(address(adapter), 25_000e6);

        assertGt(meta.aycMarked(address(adapter)), 0, "the bound venue carries its own mark");
        assertEq(meta.aycMarked(makeAddr("anotherVenue")), 0, "and an unadmitted one carries none");
    }

    function test_deprecatedSelectors_refuseImplicitVenueSelection() public {
        vm.expectRevert(Errors.AYC__DeprecatedSelector.selector);
        meta.setAdapter(address(adapter));
        vm.expectRevert(Errors.AYC__DeprecatedSelector.selector);
        meta.deployIdle(0);
        assertEq(meta.adapterCount(), 1);
    }
}
