// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {RouteTest} from "./Route.t.sol";
import {aycValueOf} from "test/utils/AycViews.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ssAMMHook, SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Canon's fee on BOTH paths: one rate `gamma`, split `alpha`/`beta` between two
/// claimants (`core-maths.md:107`, `alpha + beta = 1`) and booked into `Q_U` and `B_U`.
/// P1 charges it on the gross `Delta^in_U` before either leg mints (`:303`); P2 charges it as a
/// terminal skim on the redeemed dollars, `Delta^out_U = Delta_U(1-gamma)` (`:348`, terms at
/// `:351`), after `ExitMath.optimalR` has already solved. The two placements are asymmetric on
/// purpose and the second half of this file is what makes that falsifiable.
/// @dev THE SPLIT NEEDS A REAL `S_G`, AND EVERY CURRENCY HAS ONE FROM BIRTH. `beta`'s domain guard
/// is "defined only for `S_G > 0`: with no active shares the PFP is empty and `beta` folds to
/// `alpha`" (`:548`). `VifiKeeper.createCurrency` seeds the Issuer's genesis book in the
/// registering lock (D116), so `totalShares` never returns to zero; the fold is reached instead
/// when every Guarantor has requested out, leaving only the hook's unowned `SSAMM_MINIMUM_LIQUIDITY` row.
/// @dev ENTRIES GO THROUGH `expansion` DIRECTLY RATHER THAN THROUGH `router.usdcToFiat`. The fee
/// is charged inside `MetaVifi`, before either leg is minted; the router's ssAMM hop happens
/// afterwards and only changes what the user walks away holding. Driving the core entry point
/// keeps every figure below a statement about P1 rather than about the composed route.
contract FeesTest is RouteTest {
    /// @dev 30 bps as canon's `gamma`, WAD. Deliberately the same size `FeeParity.t.sol`
    /// measured the vpAMM fee at, so the two files' figures are directly comparable: that one
    /// broke the exit quadratic by ~100.21 fiat units, this one is booked as USD and never
    /// reaches a pool at all.
    uint256 internal constant GAMMA_30BPS = 0.003e18;

    /// @dev `alpha = 0.6`, so `beta = 0.4`. Chosen unequal and both nonzero on purpose: at
    /// `alpha = beta` the two shares are the same number and a test cannot tell the buckets
    /// apart, which is exactly the confusion this file exists to refuse.
    uint256 internal constant ALPHA_60PCT = 6_000;

    /// @dev The whole fee to one claimant or the other. `ALL_ALPHA` is also the value canon's
    /// domain guard collapses to when no Guarantor share is live (`:548`).
    uint256 internal constant ALL_ALPHA = 10_000;
    uint256 internal constant ALL_BETA = 0;

    /// @dev The entry size. `Expansion.t.sol` drives 10,000 USDC against a 100,000 provision;
    /// this suite's genesis is 18x larger, so the vpAMM leg is nowhere near its depth. At
    /// `GAMMA_30BPS` the fee is exactly 30 USDC, which splits 18/12 at `ALPHA_60PCT` with no
    /// remainder -- the split is asserted to the unit below, and a size that produced a
    /// rounding residue would blur the thing being measured.
    uint256 internal constant FEE_IN = 10_000e6;

    /// @dev What one arm of the `navL` differential measured. A struct because the assertion is
    /// a comparison of two whole runs, and passing five returns twice reads worse than naming
    /// them once.
    struct FeeArm {
        int256 navDelta;
        uint256 fee;
        uint256 qU;
        uint256 bU;
        uint256 sG;
    }

    /// @dev Everything one exit moved, read off supply and the ledgers rather than off
    /// `contraction`'s return alone. `rBurned` and `fBurned` are the two legs of canon's VARQ
    /// redeem (`core-maths.md:347`) taken from `S_R` and `S_F` themselves, which is what lets a
    /// differential say the QUADRATIC was identical between two arms and not merely the payment.
    struct ExitArm {
        uint256 ftOut; // what the entry handed the holder, and what the exit commits
        uint256 usdcOut; // Delta^out_U, the payment
        uint256 rBurned; // Delta^opt_R, off S_R -- the root the quadratic solved
        uint256 fBurned; // Delta^opt_R * P_R, off S_F -- the exercise leg
        uint256 refund; // Delta^ref_F, the fiat that came back
        uint256 sUDrop; // -Delta S_U, which canon's P2 row puts at the GROSS Delta_U
        uint256 qU; // +alpha*Delta_U*gamma
        uint256 bU; // +beta*Delta_U*gamma
    }

    /// @dev One arm of the round-trip differential: an entry and the exit that undoes it,
    /// with `navL` read either side of the pair.
    struct RoundTrip {
        int256 navDelta;
        uint256 usdcIn;
        uint256 usdcOut;
        uint256 entryFee;
        uint256 exitFee;
        uint256 qU;
        uint256 bU;
        uint256 sG;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Fixture                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `RouteTest._createNgnWith` with the two fee parameters opened up -- it pins
    /// `gamma`/`alphaBps` at the fixture defaults (`GAMMA = 0`), which is precisely what this
    /// file needs to vary. Everything else is that helper's, unchanged, so a currency here is
    /// the same currency every other suite registers apart from the fee it charges.
    /// @dev The ssAMM is seeded inside `createCurrency` (D116), so `S_G > 0` from birth.
    function _createFeeNgn(string memory currencyName, uint256 gamma, uint256 alphaBps) internal returns (bytes32 id) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: _rateSourceFor(currencyName, rateSource),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: gamma,
                thetaMin: THETA_MIN,
                alphaBps: alphaBps,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev Drives `expansion` inside the swapper's lock, `ExpansionTest._expansion`'s own routine.
    function _expansion(bytes32 id, uint256 usdcIn, address to) internal returns (uint256 ftOut) {
        fundUSDC(address(router), usdcIn);
        ftOut = router.expansion(id, usdcIn, to);
    }

    /// @dev Canon's collected fee for one entry, `Delta^in_U * gamma` (`:303`), derived here
    /// rather than read back off the contract -- a test that asked `MetaVifi` for the number it
    /// is checking `MetaVifi` against would agree with it however wrong it was.
    function _expectedFee(uint256 usdcIn, uint256 gamma) internal pure returns (uint256) {
        return Math.mulDiv(usdcIn, gamma, 1e18, Math.Rounding.Ceil);
    }

    /// @dev Drives `contraction` inside the swapper's lock, `Contraction.t.sol`'s own routine:
    /// `exitF` sits on the swapper, which pays it through the callback.
    function _contraction(bytes32 id, address holder, uint256 exitF, address to) internal returns (uint256 usdcOut) {
        DataTypes.Currency memory c = meta.currency(id);
        vm.prank(holder);
        c.ft.transfer(address(router), exitF);
        usdcOut = router.contraction(id, exitF, to);
    }

    /// @dev One entry and the exit that undoes it, on an already-registered currency, reported
    /// as supply and ledger DELTAS rather than as end states -- so an arm is comparable against
    /// another arm whose genesis differs.
    /// @dev THE WHOLE POSITION EXITS. `ftOut` is what the entry produced and all of it is
    /// committed, which is what makes `usdcIn - usdcOut` the round trip's real cost rather than
    /// a partial one.
    function _runExit(bytes32 id, uint256 usdcIn) internal returns (ExitArm memory arm) {
        address holder = makeAddr("holder");
        address payee = makeAddr("payee");
        arm.ftOut = _expansion(id, usdcIn, holder);

        DataTypes.Currency memory c = meta.currency(id);
        uint256 sRBefore = c.rt.totalSupply();
        uint256 sFBefore = c.ft.totalSupply();
        uint256 sUBefore = c.sU;
        uint256 qUBefore = c.qU;
        uint256 bUBefore = c.bU;

        arm.usdcOut = _contraction(id, holder, arm.ftOut, payee);

        c = meta.currency(id);
        arm.rBurned = sRBefore - c.rt.totalSupply();
        arm.fBurned = sFBefore - c.ft.totalSupply();
        arm.refund = c.ft.balanceOf(payee);
        arm.sUDrop = sUBefore - c.sU;
        arm.qU = c.qU - qUBefore;
        arm.bU = c.bU - bUBefore;
    }

    /// @dev One exit arm on a fresh currency, seeded at birth (D116), so `beta` has a claimant
    /// (`S_G > 0`, `:548`).
    function _runExitArm(uint256 gamma, uint256 alphaBps, uint256 usdcIn) internal returns (ExitArm memory arm) {
        bytes32 id = _createFeeNgn("NGN", gamma, alphaBps);
        arm = _runExit(id, usdcIn);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    P1's terms, to the unit                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice P1's three bucket terms, asserted against canon's own arithmetic rather than
    /// against the contract's: `E_U' = E_U + Delta^in_U`, `Q_U' = Q_U + alpha*Delta^in_U*gamma`,
    /// `B_U' = B_U + beta*Delta^in_U*gamma`, with `Delta_U = Delta^in_U(1-gamma)` driving the
    /// mint (`core-maths.md:303`).
    /// @dev SEEDED FIRST, AND THE `S_G > 0` ASSERTION IS WHAT MAKES THE SPLIT MEANINGFUL. With
    /// an empty Guarantor book `beta` folds to `alpha` (`:548`) and `B_U` would be zero however
    /// `alphaBps` was set -- so without that line this test would pass against a contract that
    /// had no split at all.
    /// @dev Production change this catches: booking the fee on the NET rather than the gross
    /// (`fee = mulDiv(net, gamma, 1e18)`) drops the collected total from 30,000,000 to
    /// 29,910,000 and fails the escrow line below; swapping the two credits fails the two
    /// bucket lines.
    function test_fees_splitsTheEntryFeeIntoQuAndBu() public {
        bytes32 id = _createFeeNgn("NGN", GAMMA_30BPS, ALPHA_60PCT);
        assertGt(hook.totalShares(), 0, "the Guarantor book is live, so beta has a claimant");

        uint256 sUBefore = meta.currency(id).sU;
        _expansion(id, FEE_IN, makeAddr("user"));

        // Canon's terms, written out. `beta = 1 - alpha` is the complement rather than a second
        // parameter, exactly as the contract derives it.
        uint256 fee = _expectedFee(FEE_IN, GAMMA_30BPS);
        uint256 alphaShare = Math.mulDiv(fee, ALPHA_60PCT, 10_000);
        uint256 betaShare = fee - alphaShare;
        emit log_named_uint("fee   Delta^in_U*gamma      ", fee);
        emit log_named_uint("alpha share -> Q_U          ", alphaShare);
        emit log_named_uint("beta  share -> B_U          ", betaShare);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(fee, 30e6, "30 bps of a 10,000 USDC entry is 30 USDC");
        assertEq(c.qU, alphaShare, "Q_U took the alpha share");
        assertEq(c.bU, betaShare, "B_U took the beta share");
        assertTrue(c.qU != c.bU, "the two shares are unequal, so neither can stand in for the other");
        assertEq(c.sU - sUBefore, FEE_IN - fee, "S_U rose by Delta_U = Delta^in_U(1-gamma), the net");

        // Proposition 3's conservation, to the unit: `Delta E_U = Delta S_U + Delta Q_U +
        // Delta B_U` with `Delta H_U = 0` (`:311`). Nothing is lost between the three ledgers,
        // at any `gamma` and any `alphaBps`.
        assertEq((c.sU - sUBefore) + c.qU + c.bU, FEE_IN, "E_U rose by the whole gross input");
    }

    /// @notice Genesis charges no fee, even on a currency registered with a nonzero `gamma`.
    /// Canon's P0 row is zero in both fee columns (`core-maths.md:596`) and its proof says why
    /// in as many words: P0 is "the P1 row at `lambda = 1, gamma = 0`" (`:608`).
    /// @dev Production change this catches: leaving `qU`/`bU` to arrive from the factory's
    /// struct literal rather than zeroing them in `registerCurrency`.
    function test_fees_genesisBooksNothingIntoEitherBucket() public {
        bytes32 id = _createFeeNgn("NGN", GAMMA_30BPS, ALPHA_60PCT);
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.gamma, GAMMA_30BPS, "the entry really does carry a live fee rate");
        assertEq(c.qU, 0, "Q_U opens empty");
        assertEq(c.bU, 0, "B_U opens empty");
    }

    /// @notice The fee is charged on the GROSS input and only the net reaches the mint, stated
    /// as an exact equivalence rather than an inequality: entering with `Delta^in_U` at
    /// `gamma` produces byte-identical output to entering with `Delta^in_U(1-gamma)` at
    /// `gamma = 0`. Canon's `Delta_U = Delta^in_U(1-gamma)` (`:303`) says the mint sees the net
    /// and nothing else, and this is that sentence made falsifiable.
    /// @dev THE TWO ARMS RUN FROM ONE SNAPSHOT, so they are the same currency, the same hook
    /// salt, the same pool and the same oracle read -- not two currencies that merely look
    /// alike. Any difference in the output is therefore caused by the parameter that changed
    /// and by nothing else; two separately registered currencies could differ by v4 settlement
    /// rounding and the equality would be measuring the fixture rather than the fee.
    /// @dev Production change this catches: charging on the net (`mulDiv(usdcIn - fee, ...)`
    /// solved the other way) makes the gross arm mint against 9,970.09 rather than 9,970 USDC
    /// and the two outputs diverge.
    function test_fees_chargeTheGrossAndMintOnlyTheNet() public {
        address user = makeAddr("user");
        uint256 fee = _expectedFee(FEE_IN, GAMMA_30BPS);
        assertEq(fee, 30e6, "the fee this equivalence is stated across");

        uint256 snap = vm.snapshotState();
        bytes32 charged = _createFeeNgn("NGN", GAMMA_30BPS, ALPHA_60PCT);
        uint256 grossOut = _expansion(charged, FEE_IN, user);

        vm.revertToState(snap);
        bytes32 free = _createFeeNgn("NGN", 0, ALPHA_60PCT);
        uint256 netOut = _expansion(free, FEE_IN - fee, user);

        emit log_named_uint("gamma arm  ftOut (18dp)     ", grossOut);
        emit log_named_uint("net-in arm ftOut (18dp)     ", netOut);
        assertEq(grossOut, netOut, "a gross entry at gamma mints exactly what the net entry mints free");
        assertGt(grossOut, 0, "not vacuous: both arms actually minted");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*      P1's fee rounds up: no nonzero entry is fee-free       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The entry fee rounds UP, so every nonzero entry at `gamma > 0` pays at least one
    /// raw unit: `fee = ceil(usdcIn*gamma)`. Proposition 3 still holds to the unit: the whole
    /// gross reaches the ledgers, and none leaves the escrow.
    /// @dev THE SPL-SWAP CLASS, CLOSED BY THE ROUNDING. A fee that floors to zero is the
    /// shape the Solana Program Library swap was drained through: a caller splits one paying
    /// entry into many free ones. Under a floor, every entry under `ceilDiv(1e18, gamma)` (334
    /// micro-units at 30 bps) paid nothing; under the ceiling there is no such entry.
    /// @dev Both sides of the old cliff are asserted: the entry one unit under it now collects one
    /// unit, split exactly as the fixture's alpha says, and the entry at it collects the ceiling
    /// of its own product, two units.
    function test_fees_everyNonzeroEntryPaysAtLeastOneUnit() public {
        bytes32 id = _createFeeNgn("NGN", GAMMA_30BPS, ALPHA_60PCT);
        uint256 cliff = Math.ceilDiv(1e18, GAMMA_30BPS);
        assertEq(Math.mulDiv(cliff - 1, GAMMA_30BPS, 1e18), 0, "the floor would have charged nothing here");
        assertEq(_expectedFee(cliff - 1, GAMMA_30BPS), 1, "the ceiling charges one unit");

        DataTypes.Currency memory c = meta.currency(id);
        uint256 eUBefore = c.sU + c.hU + c.qU + c.bU;
        uint256 ftOut = _expansion(id, cliff - 1, makeAddr("user"));
        c = meta.currency(id);
        assertGt(ftOut, 0, "not vacuous: the small entry is a real entry, not a refusal");
        assertEq(c.qU, Math.mulDiv(1, ALPHA_60PCT, 10_000), "Q_U took the alpha share of the one unit");
        assertEq(c.qU + c.bU, 1, "and the two buckets together took exactly it");
        assertEq(c.sU + c.hU + c.qU + c.bU - eUBefore, cliff - 1, "and the escrow took the whole gross");

        uint256 fee = _expectedFee(cliff, GAMMA_30BPS);
        assertEq(fee, 2, "334 units at 30 bps is 1.002 units of fee, rounded up");
        _expansion(id, cliff, makeAddr("user"));
        c = meta.currency(id);
        assertEq(c.qU + c.bU, 1 + fee, "the second entry's buckets took its ceiling");
    }

    /// @notice One raw unit in at `gamma > 0` is all fee: its net is zero, so it mints nothing and
    /// swaps nothing, and the entry settles with zero FT out rather than reverting. The swapper's
    /// floor is its router's minimum, not the core's.
    function test_fees_aOneUnitEntryIsAllFee() public {
        bytes32 id = _createFeeNgn("NGN", GAMMA_30BPS, ALPHA_60PCT);
        DataTypes.Currency memory c = meta.currency(id);
        uint256 supplyBefore = c.ft.totalSupply();
        uint256 bucketsBefore = c.qU + c.bU;

        uint256 ftOut = _expansion(id, 1, makeAddr("user"));

        c = meta.currency(id);
        assertEq(ftOut, 0, "nothing out");
        assertEq(c.qU + c.bU - bucketsBefore, 1, "the unit is fee");
        assertEq(c.ft.totalSupply(), supplyBefore, "and nothing minted");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*            navL takes Q_U and does not take B_U            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One arm of the differential: register at `alphaBps`, seed the Guarantor book, take
    /// `navL()` either side of one entry, and report the buckets it filled.
    function _runNavArm(uint256 alphaBps) internal returns (FeeArm memory arm) {
        bytes32 id = _createFeeNgn("NGN", GAMMA_30BPS, alphaBps);
        arm.sG = hook.totalShares();

        uint256 navBefore = meta.navL();
        _expansion(id, FEE_IN, makeAddr("user"));
        arm.navDelta = int256(meta.navL()) - int256(navBefore);

        DataTypes.Currency memory c = meta.currency(id);
        arm.qU = c.qU;
        arm.bU = c.bU;
        arm.fee = c.qU + c.bU;
    }

    /// @notice MADE FALSIFIABLE: `navL()` rises by the `Q_U` share and by no part of
    /// the `B_U` share. Canon puts `Q_U` inside `NAV_LP` (`core-maths.md:661`) as "the vault's
    /// alpha-share of swap fees -- the LPs' income" (`:89`), and puts `B_U` outside it:
    /// Proposition 8's `E_U = NAV_LP + B_U + NAV_U` (`:667`) only closes because `B_U` is a term
    /// BESIDE `NAV_LP`, Proposition 9 makes it the separate claimant `pi_U` (`:671`), and `:686`
    /// is blunt that "`B_U` accrues only to `S_G`".
    /// @dev THE DIFFERENTIAL IS THE POINT. Two arms run from one snapshot -- identical genesis,
    /// identical pool, identical entry -- differing only in `alphaBps`: the first sends the whole
    /// fee to `Q_U`, the second the whole fee to `B_U`. Everything else `navL()` moves by (the
    /// position mark, both parked books, `C_U`) is bit-identical between them, so the gap
    /// between the two deltas is exactly the fee, and it is exactly the fee ONLY IF `navL` reads
    /// one bucket and not the other.
    /// @dev Production change this catches, and the single most likely wrong turn in the fee
    /// split: adding `c.bU` beside `c.qU` in `navL()`'s loop makes the two arms move by the
    /// SAME amount and collapses the gap to zero. Dropping `c.qU` collapses it to zero from the
    /// other side. Both fail on the last line.
    /// @dev BOTH DELTAS ARE NEGATIVE AT THIS FIXTURE AND THAT IS NOT THE FEE'S DOING. Measured:
    /// `-162,139,234` and `-192,139,234`. An expansion pays the user `Delta^out_F`, which leaves
    /// the vault's books for `W_F` -- canon's `NAV_U`, deliberately outside `navL()` -- so at a
    /// `lambda` above par the liability handed out exceeds the dollars taken in and the L-book
    /// falls. `Expansion.t.sol` measures the same quantity from the other side. What this test
    /// reads is the GAP between two arms that share every one of those terms.
    /// @dev BOTH ARMS ARE SEEDED, WHICH IS LOAD-BEARING RATHER THAN TIDY. With no live share canon's
    /// domain guard folds `beta` into `alpha` (`:548`), so the `ALL_BETA` arm would book its fee
    /// to `Q_U` after all, both arms would move identically, and this test would fail for a
    /// reason that has nothing to do with `navL`. The `sG` assertions are what pin that.
    function test_fees_navLTakesTheAlphaShareAndNotTheBetaShare() public {
        uint256 snap = vm.snapshotState();
        FeeArm memory allAlpha = _runNavArm(ALL_ALPHA);
        vm.revertToState(snap);
        FeeArm memory allBeta = _runNavArm(ALL_BETA);

        emit log_named_int("navL delta, whole fee to Q_U", allAlpha.navDelta);
        emit log_named_int("navL delta, whole fee to B_U", allBeta.navDelta);

        assertGt(allAlpha.sG, 0, "arm 1 has a live Guarantor book");
        assertEq(allBeta.sG, allAlpha.sG, "and arm 2 is the same genesis, so beta did not fold");

        assertEq(allAlpha.qU, allAlpha.fee, "arm 1 booked the whole fee as the vault's income");
        assertEq(allAlpha.bU, 0, "and none of it as rent");
        assertEq(allBeta.bU, allBeta.fee, "arm 2 booked the whole fee as rent");
        assertEq(allBeta.qU, 0, "and none of it as the vault's income");
        assertEq(allAlpha.fee, allBeta.fee, "the same fee was collected either way");
        assertEq(allAlpha.fee, _expectedFee(FEE_IN, GAMMA_30BPS), "and it is canon's Delta^in_U*gamma");

        assertEq(
            allAlpha.navDelta - allBeta.navDelta,
            int256(allAlpha.fee),
            "navL moved by the Q_U share and by no part of the B_U share"
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*         beta's domain guard: no active Guarantor           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Every Guarantor out of `S_G`: the Issuer, the only holder of the genesis book, requests
    /// its whole row out (D117), which leaves `totalShares` at the hook's `SSAMM_MINIMUM_LIQUIDITY` row
    /// alone. That row belongs to nobody, so the PFP has no active shares.
    function _emptyTheBook(bytes32 id) internal {
        ssAMMHook h = ssAMMHook(address(meta.currency(id).ssammKey.hooks));
        uint256 held = h.shares(issuer);
        vm.prank(issuer);
        keeper.requestRemoveLiquidity(id, held);
        assertEq(h.totalShares(), SSAMM_MINIMUM_LIQUIDITY, "only the locked row is left in S_G");
    }

    /// @notice Canon's own domain guard (`core-maths.md:548`): the rent's reward-per-share
    /// accounting is "defined only for `S_G > 0`: with no active shares the PFP is empty and
    /// `beta` folds to `alpha`". A currency whose every Guarantor has requested out books the
    /// WHOLE fee to `Q_U`, at an `alphaBps` that would otherwise send 40% of it to `B_U`.
    /// @dev EMPTY MEANS NO LIVE SHARE. Since D116 no book reaches `totalShares == 0`: the
    /// `SSAMM_MINIMUM_LIQUIDITY` row at `address(0)` never leaves it. A fold keyed on `totalShares == 0`
    /// would send the whole beta share to that row, claimable by nobody, and it is this state that
    /// says so.
    /// @dev THE CONTRAST IS IN THE SAME TEST, AND WITHOUT IT THE FOLD IS UNFALSIFIABLE. A
    /// contract that had simply never implemented the split would pass the empty half on its
    /// own. The live currency below is registered at the SAME `alphaBps` and given the SAME
    /// entry, so the only thing separating the two results is whether a Guarantor is active.
    /// @dev Production change this catches: folding only at `totalShares() == 0` rather than at
    /// zero live shares in `CoreLib.splitFee` leaves 12 USDC of rent standing in a `B_U` that
    /// `:686` says accrues only to `S_G`, claimable by nobody, and still counted against the escrow.
    function test_fees_betaFoldsToAlphaWhenTheGuarantorBookIsEmpty() public {
        uint256 fee = _expectedFee(FEE_IN, GAMMA_30BPS);

        bytes32 empty = _createFeeNgn("NGN", GAMMA_30BPS, ALPHA_60PCT);
        _emptyTheBook(empty);
        uint256 indexBefore = meta.rentIndex(empty);
        _expansion(empty, FEE_IN, makeAddr("user"));
        DataTypes.Currency memory folded = meta.currency(empty);
        assertEq(folded.qU, fee, "the whole fee folded into the vault's share");
        assertEq(folded.bU, 0, "no rent accrued to a book with no holder");
        assertEq(meta.rentIndex(empty), indexBefore, "and the accumulator did not move for the locked row");

        bytes32 live = _createFeeNgn("GHS", GAMMA_30BPS, ALPHA_60PCT);
        assertGt(hook.totalShares(), SSAMM_MINIMUM_LIQUIDITY, "the second currency's Guarantor book is live");
        _expansion(live, FEE_IN, makeAddr("user"));
        DataTypes.Currency memory seeded = meta.currency(live);
        assertEq(seeded.qU, Math.mulDiv(fee, ALPHA_60PCT, 10_000), "and there the split is honoured");
        assertEq(seeded.bU, fee - Math.mulDiv(fee, ALPHA_60PCT, 10_000), "beta's share really is rent");
        assertGt(seeded.bU, 0, "not vacuous: the unfolded branch books a nonzero B_U");
    }

    /// @notice The dead row takes no rent: a last Guarantor holding ONE live wei-share is paid the
    /// whole beta share of the next fee, and `B_U` is empty once they claim it.
    /// @dev The accumulator divides by the live shares, `totalShares - SSAMM_MINIMUM_LIQUIDITY`, so the
    /// one live share earns all of it (canon's `a_B' = a_B + beta*U*gamma/S_G`, `core-maths.md:545`,
    /// with `S_G` the Guarantors' shares). The index moves by `beta * 1e12 * 1e18 / 1`, so the
    /// figure is exact rather than a rounding bound.
    /// @dev Production change this catches: dividing by the whole `totalShares` (1001 here) pays the
    /// holder `beta / 1001` and strands the other 1000/1001 in `B_U` on the row at `address(0)`,
    /// which nobody can claim.
    function test_fees_aLastGuarantorWithOneWeiShareEarnsTheWholeBetaShare() public {
        uint256 fee = _expectedFee(FEE_IN, GAMMA_30BPS);
        uint256 beta = fee - Math.mulDiv(fee, ALPHA_60PCT, 10_000);

        bytes32 id = _createFeeNgn("NGN", GAMMA_30BPS, ALPHA_60PCT);
        ssAMMHook h = ssAMMHook(address(meta.currency(id).ssammKey.hooks));
        uint256 held = h.shares(issuer);
        vm.prank(issuer);
        keeper.requestRemoveLiquidity(id, held - 1);
        assertEq(h.totalShares(), SSAMM_MINIMUM_LIQUIDITY + 1, "one live wei-share beside the locked row");
        uint256 owedBefore = h.claimableRent(issuer);
        uint256 bUBefore = meta.currency(id).bU;

        _expansion(id, FEE_IN, makeAddr("user"));
        assertEq(meta.currency(id).bU - bUBefore, beta, "the split is honoured: one live share is not a fold");
        assertEq(h.claimableRent(issuer) - owedBefore, beta, "the one live share earns the whole beta share");

        uint256 paid = meta.claimRent(id, issuer);
        assertEq(paid, owedBefore + beta, "and it is paid out");
        assertEq(meta.currency(id).bU, bUBefore - owedBefore, "nothing stranded in B_U on the dead row");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   gamma = 0 changes nothing                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice At `gamma = 0` THE FEE IS INERT ON THE ENTRY PATH: the whole `Delta^in_U`
    /// becomes escrow and neither bucket is written. That is the property
    /// every other suite in this repo depends on, and they are the real evidence for it -- all
    /// 337 pre-existing tests register at `ForkFixture.GAMMA = 0` and none of them was adjusted.
    /// @dev Asserted here anyway rather than left implicit, because "the rest of the suite still
    /// passes" is evidence about a run and not a statement in the code. `Delta_U = Delta^in_U`
    /// at `gamma = 0` is canon's own degenerate case of `:303`.
    function test_fees_gammaZeroBooksTheWholeInputAsEscrow() public {
        bytes32 id = _createFeeNgn("NGN", 0, ALPHA_60PCT);
        uint256 sUBefore = meta.currency(id).sU;

        _expansion(id, FEE_IN, makeAddr("user"));

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.sU - sUBefore, FEE_IN, "S_U rose by the whole input, with no fee taken off it");
        assertEq(c.qU, 0, "Q_U untouched");
        assertEq(c.bU, 0, "B_U untouched");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                the four-term backing bound                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Canon's singleton bound `M_U = A_U + Sum E_U(i) <= value(USDC + AYC)`
    /// (`core-maths.md:154`) over the FULL four-term escrow `E_U = S_U + Q_U + B_U + H_U`
    /// (`:147`), asserted after a fee-bearing entry with real dollars in the venue.
    /// @dev THE SECOND ASSERTION IS THE POINT. `Ayc.t.sol` asserted this bound as
    /// `aU + Sum (sU + hU)`, which was the same number only while `Q_U = B_U = 0`. Here the gap
    /// that three-term sum leaves against the backing is measured, and it is exactly the fee --
    /// so the three-term form would have passed this state while under-reporting `M_U` by 30 USDC.
    /// @dev THE VENUE TERM IS MADE REAL FIRST. Half the float is deployed into the ERC-4626
    /// adapter before the entry, so `aycValue()` is nonzero and the right-hand side is a claim
    /// about backing rather than about an idle balance -- `Ayc.t.sol`'s own non-vacuity
    /// discipline, kept here.
    /// @dev A SECOND `_fillFloat` MAKES THE VENUE TERM LARGE. This suite's `GENESIS_FLOAT` equals its
    /// `PROVISION`, so the float keeps only a tenth after genesis.
    /// `RouteTest.test_fiatToUsdc_paysByLiquidatingTheVenue` sizes around the same limit the other
    /// way, by shrinking the provision.
    function test_fees_backingBoundCoversBothFeeBuckets() public {
        bytes32 id = _createFeeNgn("NGN", GAMMA_30BPS, ALPHA_60PCT);
        _fillFloat(GENESIS_FLOAT);
        meta.deployIdle(meta.adapters(0), meta.aU() / 2);
        assertGt(aycValueOf(meta), 0, "not vacuous: the AYC term is real");

        _expansion(id, FEE_IN, makeAddr("user"));

        DataTypes.Currency memory c = meta.currency(id);
        assertGt(c.qU, 0, "not vacuous: the entry really booked into Q_U");
        assertGt(c.bU, 0, "and into B_U");

        uint256 backing = IERC20(Addresses.USDC).balanceOf(address(meta)) + aycValueOf(meta);
        uint256 mU = meta.aU() + c.sU + c.hU + c.qU + c.bU;
        uint256 preM5Sum = meta.aU() + c.sU + c.hU;

        assertLe(mU, backing, "M_U <= value(USDC) + value(AYC)");
        assertEq(backing - preM5Sum, c.qU + c.bU, "the three-term sum understated M_U by exactly the fee");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   the parameters' own bounds               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice `alphaBps` past `alpha = 1` is refused by name. `MetaVifi` derives
    /// `beta = BPS - alphaBps` rather than storing it (`core-maths.md:107`), so a share above
    /// the whole would make every fee split underflow -- a currency that registers cleanly and
    /// then reverts anonymously on the first fee-bearing entry.
    /// @dev Funds the float and deploys the hook BEFORE arming `vm.expectRevert`, since the
    /// cheatcode binds to the FIRST call and `_fillFloat` makes several of its own.
    function test_createCurrency_revertsForAnAlphaShareAboveOne() public {
        uint256 tooLarge = 10_001;
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__AlphaShareOutOfRange.selector, tooLarge));
        _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA_30BPS,
                thetaMin: THETA_MIN,
                alphaBps: tooLarge,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @notice `gamma` past canon's `gamma_max` is refused by name. Since M11 that bound is a
    /// POLICY one -- G-48's 5%, ratified 2026-07-04 (D78) -- rather than the arithmetic 1e18
    /// this test was written against.
    /// @dev THE ARITHMETIC BOUND IS STILL THERE, TWO ORDERS OF MAGNITUDE OUT, and it is why the
    /// policy one is safe to relax only deliberately: past 1e18 the net entry
    /// `Delta_U = Delta^in_U(1-gamma)` (`:303`) is negative and `_mint`'s `usdcIn - fee`
    /// underflows on every expansion the currency would ever see. At 5e16 that wall is
    /// unreachable, so what this pins is the policy.
    /// @dev THE PAYLOAD IS ONE WEI PAST THE CEILING, not a round number past it, so the test
    /// straddles the boundary rather than sitting a long way outside it.
    function test_createCurrency_revertsForAFeeRateAboveTheCeiling() public {
        uint256 tooLarge = MAX_GAMMA + 1;
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__FeeRateOutOfRange.selector, tooLarge));
        _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: tooLarge,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_60PCT,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @notice And the boundary is inclusive on both parameters: `gamma` AT canon's 5% ceiling
    /// and `alpha = 1` are legal values, not merely unrejected ones. `alpha = 1` is what canon's
    /// own domain guard collapses to when no Guarantor share is live (`:548`), so it could not be
    /// an error.
    /// @dev THE FEE ARM MOVED FROM `gamma = 1` TO `gamma = gamma_max` WITH D78, and the change is
    /// a tightening of policy rather than a correction: `gamma = 1` was legal under the old
    /// ARITHMETIC bound because the degenerate end is useless rather than broken. G-48 makes 5%
    /// the policy ceiling, so the whole-fee registration this used to assert is now
    /// unrepresentable by design.
    /// @dev Registers rather than merely not-reverting -- the currency is read back, so this
    /// asserts a working entry at the boundary and not just the absence of a revert.
    function test_createCurrency_acceptsTheCeilingFeeAndTheWholeAlphaShare() public {
        bytes32 id = _createFeeNgn("NGN", MAX_GAMMA, ALL_ALPHA);
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.gamma, MAX_GAMMA, "gamma at canon's 5% ceiling is a legal registration");
        assertEq(c.alphaBps, ALL_ALPHA, "and so is alpha = 1");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 P2's terminal skim, to the unit            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice P2's four bucket terms, asserted against canon's own arithmetic:
    /// `E_U' = E_U - Delta^out_U`, `Q_U' = Q_U + alpha*Delta_U*gamma`,
    /// `B_U' = B_U + beta*Delta_U*gamma` (`core-maths.md:351`) with
    /// `Delta^out_U = Delta_U(1-gamma)` (`:348`). The base is `Delta_U`, the REDEEMED dollars,
    /// which is `Delta^opt_R` floored to 6dp and therefore readable off `S_R` itself.
    /// @dev `S_U` FALLS BY THE GROSS AND THAT IS THE LINE MOST LIKELY TO BE WRITTEN WRONG.
    /// Proposition 4's row is `(-Delta_U, -Delta_U, +alpha*Delta_U*gamma, +beta*Delta_U*gamma,
    /// 0 | 0, -Delta_U(1-gamma))` (`:357`): the first two columns are the SAME number, which is
    /// what makes `Delta C_U = 0` (`:359`). Debiting `c.sU` by the net payment instead would
    /// leave the fee standing as headroom on top of the buckets that already hold it -- counted
    /// twice -- and the last assertion below is what refuses that.
    /// @dev Production change this catches: `c.sU -= usdcOut` (the net) rather than
    /// `c.sU -= redeemed` fails the first and last lines by exactly the fee.
    function test_fees_skimsTheExitFeeIntoQuAndBu() public {
        ExitArm memory arm = _runExitArm(GAMMA_30BPS, ALPHA_60PCT, FEE_IN);

        uint256 redeemed = arm.rBurned / 1e12; // Delta_U = Delta^opt_R floored to 6dp
        uint256 fee = Math.mulDiv(redeemed, GAMMA_30BPS, 1e18, Math.Rounding.Ceil); // Delta_U * gamma, rounded up
        uint256 alphaShare = Math.mulDiv(fee, ALPHA_60PCT, 10_000);

        emit log_named_uint("redeemed Delta_U            ", redeemed);
        emit log_named_uint("exit fee Delta_U*gamma      ", fee);
        emit log_named_uint("alpha share -> Q_U          ", alphaShare);
        emit log_named_uint("beta  share -> B_U          ", fee - alphaShare);
        emit log_named_uint("paid out Delta^out_U        ", arm.usdcOut);

        assertGt(fee, 0, "not vacuous: the exit really was fee-bearing");
        assertEq(arm.sUDrop, redeemed, "S_U fell by the GROSS Delta_U, canon's first two columns");
        assertEq(arm.qU, alphaShare, "Q_U took alpha*Delta_U*gamma");
        assertEq(arm.bU, fee - alphaShare, "B_U took beta*Delta_U*gamma");
        assertTrue(arm.qU != arm.bU, "the two shares are unequal, so neither can stand in for the other");
        assertEq(arm.usdcOut, redeemed - fee, "the user was paid Delta^out_U = Delta_U(1-gamma)");
        assertEq(arm.sUDrop - arm.qU - arm.bU, arm.usdcOut, "Delta E_U = -Delta_U(1-gamma), exactly what left");
    }

    /// @notice MADE FALSIFIABLE: the skim is TERMINAL -- `ExitMath.optimalR` solves
    /// against the untouched `Delta^exit_F`, and `gamma` changes the USDC leg and nothing else.
    /// Canon states it as a design constraint rather than a convention -- "the fee is a terminal
    /// skim on the USDC leg; the swap and the quadratic are fee-free physics" (`:371`).
    /// @dev THE TWO ARMS RUN FROM ONE SNAPSHOT AND REACH THE SAME STATE BY TWO ROUTES. The
    /// charged arm enters with the gross `Delta^in_U` at `gamma`; the free arm enters with
    /// `Delta^in_U(1-gamma)` at `gamma = 0`. `test_fees_chargeTheGrossAndMintOnlyTheNet` already
    /// proves those two mint identically, so the pool, `S_R`, `S_F` and `c.sU` standing in front
    /// of the exit are the same numbers in both -- and the exit therefore commits the same
    /// `Delta^exit_F` into the same quadratic. Any difference below is caused by `gamma` on the
    /// exit leg and by nothing else.
    /// @dev THE ROOT IS THE ASSERTION THAT MATTERS. `rBurned` is `Delta^opt_R` read off `S_R`;
    /// if the fee were taken anywhere upstream -- off `exitF` before the solve, or off `optR`
    /// after it -- that number would move, and `fBurned` and `refund` with it. They do not. The
    /// ONLY divergence is `usdcOut`, and it is exactly `Delta_U*gamma`.
    /// @dev Production change this catches, and the mutation this test was written for: solving
    /// `optimalR` against `exitF(1-gamma)` rather than `exitF`.
    function test_fees_theExitQuadraticNeverSeesTheFee() public {
        uint256 entryFee = _expectedFee(FEE_IN, GAMMA_30BPS);

        uint256 snap = vm.snapshotState();
        ExitArm memory charged = _runExitArm(GAMMA_30BPS, ALPHA_60PCT, FEE_IN);
        vm.revertToState(snap);
        ExitArm memory free = _runExitArm(0, ALPHA_60PCT, FEE_IN - entryFee);

        uint256 exitFee = Math.mulDiv(free.usdcOut, GAMMA_30BPS, 1e18, Math.Rounding.Ceil);
        emit log_named_uint("Delta^opt_R, gamma arm      ", charged.rBurned);
        emit log_named_uint("Delta^opt_R, fee-free arm   ", free.rBurned);
        emit log_named_uint("usdcOut, gamma arm          ", charged.usdcOut);
        emit log_named_uint("usdcOut, fee-free arm       ", free.usdcOut);

        assertGt(charged.rBurned, 0, "not vacuous: both arms actually exited");
        assertEq(charged.ftOut, free.ftOut, "both arms commit the same Delta^exit_F");
        assertEq(charged.rBurned, free.rBurned, "the root is identical: Delta^opt_R never saw gamma");
        assertEq(charged.fBurned, free.fBurned, "and the exercise leg burned the same fiat");
        assertEq(charged.refund, free.refund, "and Delta^ref_F came back the same");
        assertEq(charged.sUDrop, free.sUDrop, "and S_U fell by the same gross Delta_U");

        assertGt(exitFee, 0, "not vacuous: there is a skim to find");
        assertEq(free.usdcOut - charged.usdcOut, exitFee, "the ONLY divergence is the terminal skim");
        assertEq(charged.qU + charged.bU, exitFee, "and it is exactly what the two buckets took");
        assertEq(free.qU + free.bU, 0, "the fee-free arm books nothing into either");
    }

    /// @notice At `gamma = 0` THE FEE IS INERT ON THE EXIT PATH TOO: the whole
    /// redemption is paid out and neither bucket is written. Every one of the 360 pre-existing
    /// tests runs at `ForkFixture.GAMMA = 0` and none was adjusted, which is the real evidence;
    /// this states it in the code as well.
    function test_fees_gammaZeroPaysTheWholeRedemption() public {
        ExitArm memory arm = _runExitArm(0, ALPHA_60PCT, FEE_IN);

        assertGt(arm.usdcOut, 0, "not vacuous: the exit paid something");
        assertEq(arm.usdcOut, arm.rBurned / 1e12, "Delta^out_U = Delta_U at gamma = 0");
        assertEq(arm.sUDrop, arm.usdcOut, "and S_U fell by exactly what was paid out");
        assertEq(arm.qU, 0, "Q_U untouched");
        assertEq(arm.bU, 0, "B_U untouched");
    }

    /// @notice Canon's domain guard applies to P2's row as much as to P1's: with no active shares
    /// the PFP is empty and `beta` folds to `alpha` (`core-maths.md:548`), so an exit from a
    /// currency whose every Guarantor has requested out books the WHOLE skim to `Q_U`.
    /// @dev THE POINT IS THAT `contraction` REUSES `_splitFee` RATHER THAN RE-DERIVING THE
    /// SPLIT. A second splitter on the exit path could pass every other test in this file and
    /// still leave rent accruing to a book with no holder; the contrast below is what shows the
    /// two rows go through one piece of code.
    /// @dev The emptied currency exits perfectly well: `contraction` touches the vpAMM only, so a
    /// book with no active shares is not an obstacle to it, which is what makes this observable.
    function test_fees_theExitFeeFoldsToTheVaultWhenTheGuarantorBookIsEmpty() public {
        bytes32 empty = _createFeeNgn("NGN", GAMMA_30BPS, ALPHA_60PCT);
        _emptyTheBook(empty);
        ExitArm memory folded = _runExit(empty, FEE_IN);

        assertGt(folded.qU, 0, "not vacuous: a skim was taken");
        assertEq(folded.bU, 0, "no rent accrued to a book with no holder");
        assertEq(
            folded.qU,
            Math.mulDiv(folded.rBurned / 1e12, GAMMA_30BPS, 1e18, Math.Rounding.Ceil),
            "and it is the whole skim"
        );

        bytes32 live = _createFeeNgn("GHS", GAMMA_30BPS, ALPHA_60PCT);
        assertGt(hook.totalShares(), SSAMM_MINIMUM_LIQUIDITY, "the second currency's Guarantor book is live");
        ExitArm memory seeded = _runExit(live, FEE_IN);
        assertGt(seeded.bU, 0, "so beta's share really is rent there");
        assertEq(seeded.qU, Math.mulDiv(seeded.qU + seeded.bU, ALPHA_60PCT, 10_000), "and the split is honoured");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*       the round trip: both legs, and navL across them       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One arm of the round-trip differential: register at `alphaBps`, seed the Guarantor
    /// book, take `navL()` either side of an entry AND the exit that undoes it, and report what
    /// each leg charged.
    function _runRoundTripArm(uint256 alphaBps) internal returns (RoundTrip memory t) {
        bytes32 id = _createFeeNgn("NGN", GAMMA_30BPS, alphaBps);
        t.sG = hook.totalShares();

        uint256 navBefore = meta.navL();
        t.usdcIn = FEE_IN;
        ExitArm memory arm = _runExit(id, FEE_IN);
        t.navDelta = int256(meta.navL()) - int256(navBefore);

        t.usdcOut = arm.usdcOut;
        t.exitFee = arm.qU + arm.bU;

        DataTypes.Currency memory c = meta.currency(id);
        t.qU = c.qU;
        t.bU = c.bU;
        t.entryFee = (c.qU + c.bU) - t.exitFee;
    }

    /// @notice The round trip end to end at a live `gamma`: what the user pays across both legs,
    /// what each leg booked, and the `Q_U`-only rule carried onto the exit -- `navL()` moves by the `Q_U`
    /// share of BOTH fees and by no part of the `B_U` share. Canon puts `Q_U` inside `NAV_LP`
    /// (`core-maths.md:661`) and makes Beta the separate claimant `pi_U` (Proposition 9, `:671`),
    /// with `:686` blunt that "`B_U` accrues only to `S_G`".
    /// @dev THE DIFFERENTIAL IS THE ENTRY-ONLY ONE ABOVE, EXTENDED OVER TWO ROWS. Two arms from
    /// one snapshot, identical in everything but `alphaBps`: the first sends every fee to `Q_U`,
    /// the second every fee to `B_U`. The AMM cost, the position mark, both parked books and
    /// `C_U` are bit-identical between them, so the gap between the two `navL` deltas is exactly
    /// the fee -- and it is exactly the fee ONLY IF `navL` reads one bucket and not the other.
    /// @dev THE FEE IS A FLOOR ON THE ROUND TRIP'S COST, NOT THE WHOLE OF IT. A user who enters
    /// and immediately leaves also pays the vpAMM's own path -- `expansion` swaps R forward into
    /// `Y_F` and `contraction` buys it back at a worse point on the same curve. The assertion is
    /// therefore an inequality on the cost and an equality on the fee, which is the honest shape:
    /// `Route.t.sol`'s `test_roundTrip_returnsLessThanItTook` owns the AMM half.
    /// @dev Production change this catches: adding `c.bU` beside `c.qU` in `navL()`'s loop
    /// collapses the gap to zero, and so does dropping `c.qU`. Charging the exit fee on the net
    /// rather than the redeemed leaves the two arms consistent but moves `exitFee` off canon's
    /// `Delta_U*gamma`, which the entry/exit split below pins.
    function test_fees_theRoundTripChargesBothLegsAndNavLTakesOnlyTheAlphaShare() public {
        uint256 snap = vm.snapshotState();
        RoundTrip memory allAlpha = _runRoundTripArm(ALL_ALPHA);
        vm.revertToState(snap);
        RoundTrip memory allBeta = _runRoundTripArm(ALL_BETA);

        emit log_named_uint("usdc in                     ", allAlpha.usdcIn);
        emit log_named_uint("usdc out                    ", allAlpha.usdcOut);
        emit log_named_uint("round-trip cost             ", allAlpha.usdcIn - allAlpha.usdcOut);
        emit log_named_uint("P1 entry fee                ", allAlpha.entryFee);
        emit log_named_uint("P2 exit  fee                ", allAlpha.exitFee);
        emit log_named_int("navL delta, all fees to Q_U ", allAlpha.navDelta);
        emit log_named_int("navL delta, all fees to B_U ", allBeta.navDelta);

        assertGt(allAlpha.sG, 0, "arm 1 has a live Guarantor book");
        assertEq(allBeta.sG, allAlpha.sG, "and arm 2 is the same genesis, so beta did not fold");

        // The two legs charge on different bases, which is canon's asymmetry and not a defect:
        // P1 on the gross `Delta^in_U` (`:303`), P2 on the redeemed `Delta_U` (`:351`).
        assertEq(allAlpha.entryFee, _expectedFee(FEE_IN, GAMMA_30BPS), "P1 charged Delta^in_U*gamma");
        assertGt(allAlpha.exitFee, 0, "and P2 charged a real skim on the way out");
        assertTrue(allAlpha.exitFee != allAlpha.entryFee, "on a different base, so the two are not the same number");
        assertEq(allBeta.entryFee, allAlpha.entryFee, "both arms collected the same entry fee");
        assertEq(allBeta.exitFee, allAlpha.exitFee, "and the same exit fee");
        assertEq(allBeta.usdcOut, allAlpha.usdcOut, "and paid the user identically");

        assertGe(
            allAlpha.usdcIn - allAlpha.usdcOut,
            allAlpha.entryFee + allAlpha.exitFee,
            "the two fees are a floor on what the round trip cost"
        );

        assertEq(allAlpha.qU, allAlpha.entryFee + allAlpha.exitFee, "arm 1 booked both legs as the vault's income");
        assertEq(allAlpha.bU, 0, "and none of either as rent");
        assertEq(allBeta.bU, allBeta.entryFee + allBeta.exitFee, "arm 2 booked both legs as rent");
        assertEq(allBeta.qU, 0, "and none of either as the vault's income");

        assertEq(
            allAlpha.navDelta - allBeta.navDelta,
            int256(allAlpha.qU),
            "navL moved by the Q_U share of both legs and by no part of the B_U share"
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 the shipped fee, both legs                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The launch fee rate of every currency file, 20 bps in WAD.
    uint256 internal constant LAUNCH_GAMMA = 0.002e18;

    /// @notice An expansion and a contraction of the same FT, on a currency registered at the `gamma` and
    /// `alpha_bps` a shipped currency file carries, hand back less USDC than went in, by at least the two fees.
    /// @dev THE BOUND. The entry fee is `ceil(usdcIn * gamma / 1e18)` on the gross input (`MintLib.mint`) and the
    /// exit fee `ceil(redeemed * gamma / 1e18)` on the redeemed dollars, with `usdcOut = redeemed - exitFee`
    /// (`VARQLib._bookExit`). The user pays `usdcIn - usdcOut = (usdcIn - redeemed) + exitFee`. With no rate change
    /// between the two legs, `redeemed` does not exceed the net `usdcIn - entryFee` that the entry escrowed, so the
    /// cost is at least `entryFee + exitFee`. The vpAMM's own path adds to that and is not asserted here. A rate
    /// change between the legs moves the exit price, so this is not a bound on every round trip.
    /// @dev The currency is the suite's NGN with only `gamma` and `alpha_bps` taken from the file, so each file
    /// is one arm from one snapshot.
    /// @dev Production change this catches: a file back at `gamma = 0` or off by one wei fails the rate line and
    /// the 20 USDC entry fee; a fee charged on one leg only fails the `exitFee` and bucket lines.
    function test_fees_shippedConfigsChargeBothLegsOfARoundTrip() public {
        string[4] memory files =
            ["config/ngn.config.toml", "config/cop.config.toml", "config/ttd.config.toml", "config/ars.config.toml"];
        address payee = makeAddr("payee");
        for (uint256 i = 0; i < files.length; i++) {
            uint256 snap = vm.snapshotState();
            string memory toml = vm.readFile(files[i]);
            uint256 gamma = vm.parseUint(vm.parseTomlString(toml, ".currency.fee.gamma"));
            uint256 alphaBps = vm.parseTomlUint(toml, ".currency.fee.alpha_bps");
            assertEq(gamma, LAUNCH_GAMMA, files[i]);
            assertEq(alphaBps, 10_000, files[i]);

            bytes32 id = _createFeeNgn("NGN", gamma, alphaBps);
            uint256 paid = IERC20(Addresses.USDC).balanceOf(payee);
            ExitArm memory arm = _runExit(id, FEE_IN);

            uint256 entryFee = _expectedFee(FEE_IN, gamma);
            uint256 redeemed = arm.rBurned / 1e12; // floored to 6dp, as the exit redeems it
            uint256 exitFee = Math.mulDiv(redeemed, gamma, 1e18, Math.Rounding.Ceil);
            emit log_named_uint("round-trip cost             ", FEE_IN - arm.usdcOut);
            emit log_named_uint("entry fee + exit fee        ", entryFee + exitFee);

            assertEq(entryFee, 20e6, "20 bps of 10,000 USDC");
            assertGt(exitFee, 0, "the exit was fee-bearing");
            assertEq(arm.usdcOut, redeemed - exitFee, "the user was paid the redeemed dollars net of the exit fee");
            assertEq(IERC20(Addresses.USDC).balanceOf(payee) - paid, arm.usdcOut, "and received exactly that");
            assertLt(arm.usdcOut, FEE_IN, "the round trip returned less USDC than it took in");
            assertGe(FEE_IN - arm.usdcOut, entryFee + exitFee, "by at least both fees");

            DataTypes.Currency memory c = meta.currency(id);
            assertEq(c.qU + c.bU, entryFee + exitFee, "both legs booked their fee");
            assertEq(c.bU, 0, "the whole fee is the vault's, so the Guarantors' rent is zero");
            vm.revertToState(snap);
        }
    }
}
