// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {RouteTest} from "./Route.t.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Addresses} from "src/Addresses.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Canon's fee on the ENTRY path: one rate `gamma` charged on the gross
/// `Delta^in_U`, split `alpha`/`beta` between two claimants (`core-maths.md:107`,
/// `alpha + beta = 1`) and booked into `Q_U` and `B_U` by P1's own terms (`:303`). Everything
/// here drives `MetaVifi.expansion`, which is the row those terms belong to; P2's terminal skim
/// on the exit is a separate placement and is not exercised in this file.
/// @dev THE FIXTURE IS `RouteTest`'s BECAUSE THE FOLD NEEDS A REAL `S_G`. `beta`'s domain guard
/// is "defined only for `S_G > 0`: with no active shares the PFP is empty and `beta` folds to
/// `alpha`" (`:546`), so a suite that could never seed a Guarantor book could only ever observe
/// the folded branch and would pass with the split deleted. `RouteTest._seed` runs the Issuer's
/// real `seedCurrency` leg, which is what puts shares in the hook's ledger.
/// @dev ENTRIES GO THROUGH `expansion` DIRECTLY RATHER THAN THROUGH `router.usdcToFiat`. The fee
/// is charged inside `MetaVifi`, before either leg is minted; the router's ssAMM hop happens
/// afterwards and only changes what the user walks away holding. Driving the core entry point
/// keeps every figure below a statement about P1 rather than about the composed route -- and it
/// is what lets the fold test use a currency whose ssAMM was deliberately never seeded.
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
    /// domain guard collapses to when `S_G = 0` (`:546`).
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

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Fixture                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `RouteTest._createNgnWith` with the two fee parameters opened up -- it pins
    /// `gamma`/`alphaBps` at the fixture defaults (`GAMMA = 0`), which is precisely what this
    /// file needs to vary. Everything else is that helper's, unchanged, so a currency here is
    /// the same currency every other suite registers apart from the fee it charges.
    /// @dev Does NOT seed the ssAMM. `_seed` is called explicitly by the tests that need
    /// `S_G > 0`, because whether it ran is the observable in the fold test.
    function _createFeeNgn(string memory symbol, uint256 gamma, uint256 alphaBps) internal returns (bytes32 id) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        id = factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: string.concat("ViFi ", symbol),
                symbol: symbol,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: gamma,
                alphaBps: alphaBps,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev Drives `expansion` as the bound router would -- funded and approved as
    /// `address(router)`, the only address `onlyRouter` accepts. `ExpansionTest._expansion`'s
    /// own routine.
    function _expansion(bytes32 id, uint256 usdcIn, address to) internal returns (uint256 ftOut) {
        fundUSDC(address(router), usdcIn);
        vm.startPrank(address(router));
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        ftOut = meta.expansion(id, usdcIn, to);
        vm.stopPrank();
    }

    /// @dev Canon's collected fee for one entry, `Delta^in_U * gamma` (`:303`), derived here
    /// rather than read back off the contract -- a test that asked `MetaVifi` for the number it
    /// is checking `MetaVifi` against would agree with it however wrong it was.
    function _expectedFee(uint256 usdcIn, uint256 gamma) internal pure returns (uint256) {
        return Math.mulDiv(usdcIn, gamma, 1e18);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    P1's terms, to the unit                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice P1's three bucket terms, asserted against canon's own arithmetic rather than
    /// against the contract's: `E_U' = E_U + Delta^in_U`, `Q_U' = Q_U + alpha*Delta^in_U*gamma`,
    /// `B_U' = B_U + beta*Delta^in_U*gamma`, with `Delta_U = Delta^in_U(1-gamma)` driving the
    /// mint (`core-maths.md:303`).
    /// @dev SEEDED FIRST, AND THE `S_G > 0` ASSERTION IS WHAT MAKES THE SPLIT MEANINGFUL. With
    /// an empty Guarantor book `beta` folds to `alpha` (`:546`) and `B_U` would be zero however
    /// `alphaBps` was set -- so without that line this test would pass against a contract that
    /// had no split at all.
    /// @dev Production change this catches: booking the fee on the NET rather than the gross
    /// (`fee = mulDiv(net, gamma, 1e18)`) drops the collected total from 30,000,000 to
    /// 29,910,000 and fails the escrow line below; swapping the two credits fails the two
    /// bucket lines.
    function test_fees_splitsTheEntryFeeIntoQuAndBu() public {
        bytes32 id = _createFeeNgn("vNGN", GAMMA_30BPS, ALPHA_60PCT);
        _seed(id);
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

        MetaVifi.Currency memory c = meta.currency(id);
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
        bytes32 id = _createFeeNgn("vNGN", GAMMA_30BPS, ALPHA_60PCT);
        MetaVifi.Currency memory c = meta.currency(id);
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
        bytes32 charged = _createFeeNgn("vNGN", GAMMA_30BPS, ALPHA_60PCT);
        uint256 grossOut = _expansion(charged, FEE_IN, user);

        vm.revertToState(snap);
        bytes32 free = _createFeeNgn("vNGN", 0, ALPHA_60PCT);
        uint256 netOut = _expansion(free, FEE_IN - fee, user);

        emit log_named_uint("gamma arm  ftOut (18dp)     ", grossOut);
        emit log_named_uint("net-in arm ftOut (18dp)     ", netOut);
        assertEq(grossOut, netOut, "a gross entry at gamma mints exactly what the net entry mints free");
        assertGt(grossOut, 0, "not vacuous: both arms actually minted");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*        D1: navL takes Q_U and does not take B_U            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One arm of the differential: register at `alphaBps`, seed the Guarantor book, take
    /// `navL()` either side of one entry, and report the buckets it filled.
    function _runNavArm(uint256 alphaBps) internal returns (FeeArm memory arm) {
        bytes32 id = _createFeeNgn("vNGN", GAMMA_30BPS, alphaBps);
        _seed(id);
        arm.sG = hook.totalShares();

        uint256 navBefore = meta.navL();
        _expansion(id, FEE_IN, makeAddr("user"));
        arm.navDelta = int256(meta.navL()) - int256(navBefore);

        MetaVifi.Currency memory c = meta.currency(id);
        arm.qU = c.qU;
        arm.bU = c.bU;
        arm.fee = c.qU + c.bU;
    }

    /// @notice RULING D1, MADE FALSIFIABLE. `navL()` rises by the `Q_U` share and by no part of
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
    /// @dev Production change this catches, and the single most likely wrong turn in this
    /// milestone: adding `c.bU` beside `c.qU` in `navL()`'s loop makes the two arms move by the
    /// SAME amount and collapses the gap to zero. Dropping `c.qU` collapses it to zero from the
    /// other side. Both fail on the last line.
    /// @dev BOTH DELTAS ARE NEGATIVE AT THIS FIXTURE AND THAT IS NOT THE FEE'S DOING. Measured:
    /// `-162,139,234` and `-192,139,234`. An expansion pays the user `Delta^out_F`, which leaves
    /// the vault's books for `W_F` -- canon's `NAV_U`, deliberately outside `navL()` -- so at a
    /// `lambda` above par the liability handed out exceeds the dollars taken in and the L-book
    /// falls. `Expansion.t.sol` measures the same quantity from the other side. What this test
    /// reads is the GAP between two arms that share every one of those terms.
    /// @dev BOTH ARMS ARE SEEDED, WHICH IS LOAD-BEARING RATHER THAN TIDY. At `S_G = 0` canon's
    /// domain guard folds `beta` into `alpha` (`:546`), so the `ALL_BETA` arm would book its fee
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
    /*              beta's domain guard at S_G = 0                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Canon's own domain guard (`core-maths.md:546`): the rent's reward-per-share
    /// accounting is "defined only for `S_G > 0`: with no active shares the PFP is empty and
    /// `beta` folds to `alpha`". A currency whose ssAMM has not been seeded books the WHOLE fee
    /// to `Q_U`, at an `alphaBps` that would otherwise send 40% of it to `B_U`.
    /// @dev THE CONTRAST IS IN THE SAME TEST, AND WITHOUT IT THE FOLD IS UNFALSIFIABLE. A
    /// contract that had simply never implemented the split would pass the unseeded half on its
    /// own. The seeded currency below is registered at the SAME `alphaBps` and given the SAME
    /// entry, so the only thing separating the two results is whether `S_G` is zero.
    /// @dev Production change this catches: deleting the `totalShares() == 0` branch in
    /// `_splitFee` leaves 12 USDC of rent standing in a `B_U` that `:686` says accrues only to
    /// `S_G` -- claimable by nobody, and still counted against the escrow.
    function test_fees_betaFoldsToAlphaWhenTheGuarantorBookIsEmpty() public {
        uint256 fee = _expectedFee(FEE_IN, GAMMA_30BPS);

        bytes32 empty = _createFeeNgn("vNGN", GAMMA_30BPS, ALPHA_60PCT);
        assertEq(hook.totalShares(), 0, "the ssAMM was never seeded: S_G = 0");
        _expansion(empty, FEE_IN, makeAddr("user"));
        MetaVifi.Currency memory unseeded = meta.currency(empty);
        assertEq(unseeded.qU, fee, "the whole fee folded into the vault's share");
        assertEq(unseeded.bU, 0, "no rent accrued to a book with no holder");

        bytes32 live = _createFeeNgn("vGHS", GAMMA_30BPS, ALPHA_60PCT);
        _seed(live);
        assertGt(hook.totalShares(), 0, "the second currency's Guarantor book is live");
        _expansion(live, FEE_IN, makeAddr("user"));
        MetaVifi.Currency memory seeded = meta.currency(live);
        assertEq(seeded.qU, Math.mulDiv(fee, ALPHA_60PCT, 10_000), "and there the split is honoured");
        assertEq(seeded.bU, fee - Math.mulDiv(fee, ALPHA_60PCT, 10_000), "beta's share really is rent");
        assertGt(seeded.bU, 0, "not vacuous: the unfolded branch books a nonzero B_U");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   gamma = 0 changes nothing                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice At `gamma = 0` the entry path is exactly what it was before this milestone: the
    /// whole `Delta^in_U` becomes escrow and neither bucket is written. That is the property
    /// every other suite in this repo depends on, and they are the real evidence for it -- all
    /// 337 pre-existing tests register at `ForkFixture.GAMMA = 0` and none of them was adjusted.
    /// @dev Asserted here anyway rather than left implicit, because "the rest of the suite still
    /// passes" is evidence about a run and not a statement in the code. `Delta_U = Delta^in_U`
    /// at `gamma = 0` is canon's own degenerate case of `:303`.
    function test_fees_gammaZeroBooksTheWholeInputAsEscrow() public {
        bytes32 id = _createFeeNgn("vNGN", 0, ALPHA_60PCT);
        _seed(id);
        uint256 sUBefore = meta.currency(id).sU;

        _expansion(id, FEE_IN, makeAddr("user"));

        MetaVifi.Currency memory c = meta.currency(id);
        assertEq(c.sU - sUBefore, FEE_IN, "S_U rose by the whole input, with no fee taken off it");
        assertEq(c.qU, 0, "Q_U untouched");
        assertEq(c.bU, 0, "B_U untouched");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             D2: the four-term backing bound                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice RULING D2. Canon's singleton bound `M_U = A_U + Sum E_U(i) <= value(USDC + AYC)`
    /// (`core-maths.md:154`) over the FULL four-term escrow `E_U = S_U + Q_U + B_U + H_U`
    /// (`:147`), asserted after a fee-bearing entry with real dollars in the venue.
    /// @dev THE SECOND ASSERTION IS THE RULING. `Ayc.t.sol` asserted this bound as
    /// `aU + Sum (sU + hU)`, which was the same number only while `Q_U = B_U = 0`. Here the gap
    /// that three-term sum leaves against the backing is measured, and it is exactly the fee --
    /// so the pre-M5 form would have passed this state while under-reporting `M_U` by 30 USDC.
    /// @dev THE VENUE TERM IS MADE REAL FIRST. Half the float is deployed into the ERC-4626
    /// adapter before the entry, so `aycValue()` is nonzero and the right-hand side is a claim
    /// about backing rather than about an idle balance -- `Ayc.t.sol`'s own non-vacuity
    /// discipline, kept here.
    /// @dev A SECOND `_fillFloat` IS WHAT MAKES THAT POSSIBLE. This suite's `GENESIS_FLOAT`
    /// equals its `PROVISION`, so `registerCurrency` commits the entire float and leaves
    /// `A_U = 0` -- `deployIdle(aU / 2)` would deploy nothing and the venue term would be
    /// vacuously zero. `RouteTest.test_fiatToUsdc_paysByLiquidatingTheVenue` hits the same wall
    /// and sizes around it the other way, by shrinking the provision.
    function test_fees_backingBoundCoversBothFeeBuckets() public {
        bytes32 id = _createFeeNgn("vNGN", GAMMA_30BPS, ALPHA_60PCT);
        _seed(id);
        _fillFloat(GENESIS_FLOAT);
        meta.deployIdle(meta.aU() / 2);
        assertGt(meta.aycValue(), 0, "not vacuous: the AYC term is real");

        _expansion(id, FEE_IN, makeAddr("user"));

        MetaVifi.Currency memory c = meta.currency(id);
        assertGt(c.qU, 0, "not vacuous: the entry really booked into Q_U");
        assertGt(c.bU, 0, "and into B_U");

        uint256 backing = IERC20(Addresses.USDC).balanceOf(address(meta)) + meta.aycValue();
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
        vm.expectRevert(abi.encodeWithSelector(ViFiFactory.AlphaShareOutOfRange.selector, tooLarge));
        factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: "ViFi vNGN",
                symbol: "vNGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA_30BPS,
                alphaBps: tooLarge,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @notice `gamma` past 1 is refused by name, for the mirror reason: `Delta_U =
    /// Delta^in_U(1-gamma)` (`:303`) is negative past the whole, so `_mint`'s `usdcIn - fee`
    /// underflows on every expansion the currency would ever see.
    /// @dev `gamma = 1` ITSELF IS ACCEPTED, which is why the payload here is one wei past it
    /// rather than at it. The degenerate end is merely useless -- the buckets take everything
    /// and nothing mints -- not broken, and a bound drawn tighter than the arithmetic requires
    /// would be a policy this POC has no RBAC to set.
    function test_createCurrency_revertsForAFeeRateAboveOne() public {
        uint256 tooLarge = 1e18 + 1;
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        vm.expectRevert(abi.encodeWithSelector(ViFiFactory.FeeRateOutOfRange.selector, tooLarge));
        factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: "ViFi vNGN",
                symbol: "vNGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: tooLarge,
                alphaBps: ALPHA_60PCT,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @notice And the boundary is inclusive on both parameters: `alpha = 1` and `gamma = 1` are
    /// legal values, not merely unrejected ones. `alpha = 1` is what canon's own domain guard
    /// collapses to when `S_G = 0` (`:546`), so it could not be an error.
    /// @dev Registers rather than merely not-reverting -- the currency is read back, so this
    /// asserts a working entry at the boundary and not just the absence of a revert.
    function test_createCurrency_acceptsTheWholeFeeAndTheWholeAlphaShare() public {
        bytes32 id = _createFeeNgn("vNGN", 1e18, ALL_ALPHA);
        MetaVifi.Currency memory c = meta.currency(id);
        assertEq(c.gamma, 1e18, "gamma = 1 is a legal registration");
        assertEq(c.alphaBps, ALL_ALPHA, "and so is alpha = 1");
    }
}
