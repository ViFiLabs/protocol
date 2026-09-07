// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {BackingBound} from "./BackingBound.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ERC4626Adapter} from "src/ERC4626Adapter.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

/// @notice Canon's impairment waterfall (§5.5, the signed mark at `core-maths.md:429`), stage
/// one and only stage one: a loss that fits inside the slack `value(AUM) - M_U` books NOTHING
/// -- "nothing booked was destroyed, so nothing books" -- and a loss past it still refuses,
/// because what comes next is the Vault claim `A_U -> H_U -> Q_U -> C_U`, which is M6 Task 2.
/// @dev THE VENUE IS THE MORPHO ERC-4626 VAULT, NOT sUSDS, AND THE CHOICE IS ABOUT HONESTY
/// RATHER THAN CONVENIENCE. `SusdsAdapter._grossValueUSD` (`src/SusdsAdapter.sol:57`) prices the
/// position through `PSM.previewSwapExactIn` -- a Sky oracle rate, which does not fall, so a
/// falling sUSDS mark is close to an impossible state and reaching it would be the fabrication
/// `CLAUDE.md` section 11 forbids. `ERC4626Adapter._grossValueUSD` (`src/ERC4626Adapter.sol:82`)
/// prices it through `vault.previewRedeem` -- a SHARE PRICE, `totalAssets/totalSupply`, and a
/// lending vault's `totalAssets` genuinely falls when a Morpho Blue market it supplies takes bad
/// debt. An ERC-4626 venue losing value is the expected failure mode the whole waterfall exists
/// for, so that is the venue this suite impairs.
/// @dev THE FALL IS MOCKED AT THE VAULT, AND THAT IS SAID PLAINLY RATHER THAN DRESSED UP. The
/// pinned fork cannot supply the event in either direction -- MEASURED at `FORK_BLOCK` against
/// `MORPHO_PRIME_USDC`: `previewRedeem` on a 1,000,000 USDC position is 999,999.999999 at the
/// block, unchanged after a 30-day warp, unchanged after a 395-day warp, and unchanged by a bare
/// 500,000 USDC transfer into the vault (Vaults V2 keeps `totalAssets` as stored state, so it
/// moves on interaction and not on time). So `_repriceVenue` mocks the VAULT's `previewRedeem`.
/// @dev MOCKING THE VAULT RATHER THAN THE ADAPTER IS THE POINT OF DOING IT THIS WAY. The vault
/// is a third-party contract at a real trust boundary and its share price really does move both
/// ways; everything first-party stays live code -- `_grossValueUSD`'s `shares == 0` guard, and
/// `BaseAYCAdapter.valuationInUSDC`'s `maxGainBps` plausibility clamp over `principal`, which is
/// what the core actually reads. Nothing reaches inside `MetaVifi`'s own storage to force a
/// state, which is the fabrication the house rule refuses.
/// @dev THE SLACK IS SUPPLIED BY A BARE USDC DONATION TO THE CORE, AND IT HAS TO BE.
/// `M_U == idle USDC + aycMarked` holds across every path in `MetaVifi` (the pre-AYC half of it
/// is written up at `src/MetaVifi.sol:269`), so `slack == aycValue() - aycMarked` -- which is
/// negative exactly when the impairment branch is entered.
/// `test_slack_isTheUnrecognizedGainWhileTheBooksAreTight` pins that identity. A donation is the
/// one thing in reach that raises the asset side without booking a bucket: it is permissionless
/// -- USDC is a plain ERC-20 and anyone may transfer to the core -- and the core already reasons
/// about it (`_fund`: a donation "changes no book"). In the protocol's general shape the same
/// slack comes from a SECOND venue's unrecognized gain, which is why `aycMarked` is keyed by
/// venue; this POC binds one adapter, so the donation stands in for it.
contract ImpairmentTest is ForkFixture {
    /// @dev The venue's plausibility ceiling, 20% over the cost basis. Mirrors `Ayc.t.sol`'s and
    /// `Contraction.t.sol`'s exactly; every reprice below stays well inside it, so the clamp
    /// never silently becomes the number under test.
    uint256 internal constant MAX_GAIN_BPS = 2_000;

    uint256 internal constant GENESIS_FLOAT = 100_000e6;
    uint256 internal constant PROVISION = 50_000e6;
    /// @dev Deliberately unequal to `PROVISION`: with two equal escrows a per-VFE spread is
    /// indistinguishable from a singleton write, which is exactly what a stage firing in the
    /// wrong branch would look like.
    uint256 internal constant PROVISION_2 = 30_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant DEPLOYED = 25_000e6;
    uint256 internal constant MINT_IN = 10_000e6;

    /// @dev The unbooked backing every absorption test spends, USDC 6 dp. Comfortably above 1,
    /// which is what makes "strictly inside the slack" and "exactly at it" two distinguishable
    /// states, and far inside the venue's `maxGainBps` ceiling.
    uint256 internal constant DONATION = 1_000e6;

    /// @dev I_R at the pinned block, derived off-chain from the feed's raw answer exactly as the
    /// other suites derive it: O_R = 1e26 / 75018, I_R = O_R / 20.
    uint256 internal constant PREMIUM = 66650670505745287797;

    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    MetaVifiHarness internal meta;
    ERC4626Adapter internal adapter;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    address internal rateSource;
    address internal donor = makeAddr("donor");

    /// @dev `Contraction.t.sol`'s and `Route.t.sol`'s bind, which is where the ERC-4626 venue is
    /// already exercised end to end. `meta` is a harness so the fee-bearing entry below can drive
    /// `_mint` directly without standing up a router this suite has no other use for.
    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED));
        meta = new MetaVifiHarness(Addresses.USDC, Addresses.POOL_MANAGER, Addresses.POSITION_MANAGER, RR_MAX);
        meta.setFloatStrategy(lp);
        adapter = new ERC4626Adapter(address(meta), MAX_GAIN_BPS, Addresses.MORPHO_PRIME_USDC);
        meta.setAdapter(address(adapter));
        factory = new ViFiFactory(meta);
        meta.setFactory(address(factory));
    }

    /*  fixture  */

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _createNgn() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        return _createCurrency("vNGN", PROVISION, GAMMA);
    }

    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`, so a second
    /// currency cannot reuse the first's. `gamma` is a parameter because the four-term escrow is
    /// invisible at the fixture default of zero.
    function _createCurrency(string memory symbol, uint256 provision, uint256 gamma_) internal returns (bytes32) {
        hook = _deployHookFor(SSAMM_A);
        return factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: string.concat("ViFi ", symbol),
                symbol: symbol,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: provision,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: gamma_,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    function _mint(bytes32 id, uint256 usdcIn) internal {
        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
    }

    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta));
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

    /*  the two sides of the bound, and the slack between them  */

    function _mU(bytes32[] memory ids) internal view returns (uint256) {
        return BackingBound.mU(meta, ids);
    }

    function _valueAum() internal view returns (uint256) {
        return BackingBound.valueAum(meta);
    }

    /// @dev Canon's slack, `value(AUM) - M_U`, off the suite's one definition of each side.
    function _slack(bytes32[] memory ids) internal view returns (uint256) {
        return _valueAum() - _mU(ids);
    }

    function _assertBackingCoversBuckets(bytes32[] memory ids, string memory when) internal view {
        assertLe(_mU(ids), _valueAum(), string.concat("M_U <= value(USDC) + value(AYC) ", when));
    }

    /*  driving the venue and the backing  */

    /// @dev Moves the VAULT's share price, which is what a lending venue repricing actually is:
    /// `previewRedeem` is `totalAssets/totalSupply`, it rises as the underlying markets accrue
    /// interest and falls when one of them takes bad debt. Both directions are mocked because the
    /// pinned fork supplies neither -- see the file header for the measurements. The adapter's own
    /// arithmetic is untouched and still runs.
    function _repriceVenue(uint256 grossUsdc) internal {
        vm.mockCall(
            address(adapter.vault()), abi.encodeWithSelector(IERC4626.previewRedeem.selector), abi.encode(grossUsdc)
        );
    }

    /// @dev Unbooked backing, arriving the only way it can: a plain ERC-20 transfer from an
    /// address the protocol has never heard of. Nothing is minted, no bucket is credited, and
    /// `M_U` does not move -- which is the whole point.
    function _donate(uint256 amount) internal {
        fundUSDC(donor, amount);
        vm.prank(donor);
        IERC20(Addresses.USDC).transfer(address(meta), amount);
    }

    /// @dev Genesis, a FUNDED HUB, a deployed venue position, and `DONATION` of unbooked backing
    /// on top -- the state every absorption test below starts from. There is no warp: the venue
    /// does not accrue on this fork, so every dollar of slack here is the donation.
    /// @dev THE `pushToHub` LEG IS WHAT GIVES THE `H_U` ASSERTIONS TEETH, and without it they
    /// assert nothing. `registerCurrency` ends on `_deployToHeadroom` (`src/MetaVifi.sol:1209`),
    /// so canon's published genesis state is `S_U = E_U = Delta^gen_U` with **`H_U = 0`** (`:566`)
    /// -- and "H_U unmoved" against a hub that was empty to begin with is 0 == 0. Canon's `H_U`
    /// stage is the SECOND rung of the Vault claim, so a suite that could not tell an untouched
    /// hub from an absent one would pass with that rung firing here. The amounts are unequal per
    /// currency for the same reason the provisions are. `M_U` does not move: `A_U` and `H_U` are
    /// both inside it, so this shifts nothing across the bound and the slack is still the
    /// donation.
    function _fixtureWithSlack(bytes32[] memory ids) internal {
        for (uint256 i = 0; i < ids.length; i++) {
            meta.pushToHub(ids[i], 2_000e6 * (i + 1));
            assertGt(meta.currency(ids[i]).hU, 0, "the hub is funded, so an H_U assertion can fail");
        }
        meta.deployIdle(DEPLOYED);
        _donate(DONATION);
        assertGt(_slack(ids), 1, "the fixture really has slack to absorb into");
    }

    /*  what a mark must not move  */

    /// @dev Every bucket stage 1 is forbidden to touch, plus the two numbers that would report it
    /// if one moved anyway: `navL()` and the watermark. `cU` is carried even though it is derived
    /// from `sU` -- canon's `C_U` stage is implemented as an `S_U` decrement (D43), so a purse
    /// read is the assertion that would survive that stage being written in the wrong branch.
    struct Ledger {
        uint256 aU;
        uint256 navL;
        uint256 marked;
        uint256[] sU;
        uint256[] hU;
        uint256[] qU;
        uint256[] bU;
        uint256[] cU;
    }

    function _read(bytes32[] memory ids) internal view returns (Ledger memory l) {
        l.aU = meta.aU();
        l.navL = meta.navL();
        l.marked = meta.aycMarked(address(adapter));
        l.sU = new uint256[](ids.length);
        l.hU = new uint256[](ids.length);
        l.qU = new uint256[](ids.length);
        l.bU = new uint256[](ids.length);
        l.cU = new uint256[](ids.length);
        for (uint256 i = 0; i < ids.length; i++) {
            MetaVifi.Currency memory c = meta.currency(ids[i]);
            l.sU[i] = c.sU;
            l.hU[i] = c.hU;
            l.qU[i] = c.qU;
            l.bU[i] = c.bU;
            l.cU[i] = meta.cU(ids[i]);
        }
    }

    function _assertUnmoved(Ledger memory was, bytes32[] memory ids, string memory when) internal view {
        assertEq(meta.aU(), was.aU, string.concat("A_U unmoved ", when));
        assertEq(meta.navL(), was.navL, string.concat("navL unmoved ", when));
        assertEq(meta.aycMarked(address(adapter)), was.marked, string.concat("the watermark did not advance ", when));
        for (uint256 i = 0; i < ids.length; i++) {
            MetaVifi.Currency memory c = meta.currency(ids[i]);
            assertEq(c.sU, was.sU[i], string.concat("S_U unmoved ", when));
            assertEq(c.hU, was.hU[i], string.concat("H_U unmoved ", when));
            assertEq(c.qU, was.qU[i], string.concat("Q_U unmoved ", when));
            assertEq(c.bU, was.bU[i], string.concat("B_U unmoved ", when));
            assertEq(meta.cU(ids[i]), was.cU[i], string.concat("C_U unmoved ", when));
        }
    }

    /*  stage 1: slack absorbs, and nothing books  */

    /// @dev Canon `:429`, stage 1 verbatim: the loss "nets against the *unrecognized* gain
    /// `value(AUM) - M_U` with **no bucket entry at all** -- nothing booked was destroyed, so
    /// nothing books". One unit inside the slack, so the loss is unambiguously absorbed and the
    /// bound is still a STRICT inequality afterwards.
    /// @dev TWO CURRENCIES, so "no bucket moved" is a statement about the registry rather than
    /// about one entry: canon's booked stages spread per-VFE `∝ E_U`, so a stage that fired in
    /// this branch by mistake would move both, and one currency could not tell a spread from a
    /// singleton write.
    /// @dev THE CORE READS THE FALL THROUGH LIVE ADAPTER CODE, which the first assertion pins:
    /// `aycValue()` is `previewRedeem` clamped at `principal + maxGainBps`, and only the vault's
    /// side of that is mocked.
    function test_markYield_slackAbsorbsALossInsideItAndBooksNothing() public {
        bytes32 a = _createNgn();
        bytes32 b = _createCurrency("vGHS", PROVISION_2, GAMMA);
        bytes32[] memory ids = _ids(a, b);
        _fixtureWithSlack(ids);

        uint256 loss = _slack(ids) - 1; // strictly inside
        uint256 impaired = meta.aycValue() - loss;
        Ledger memory was = _read(ids);
        assertLt(impaired, was.marked, "not vacuous: the venue really falls below the watermark");

        _repriceVenue(impaired);
        assertEq(meta.aycValue(), impaired, "the core reads the fall through the adapter's own valuation");
        assertEq(meta.markYield(), 0, "a loss inside the slack recognizes nothing");

        _assertUnmoved(was, ids, "after a loss inside the slack");
        assertEq(_slack(ids), 1, "the slack absorbed the loss and the last unit of it survives");
        _assertBackingCoversBuckets(ids, "after a loss inside the slack");
    }

    /// @dev The boundary: a loss of exactly the slack. `value(AUM)` lands ON `M_U`, canon's bound
    /// holds as the equality it is written as an inequality to allow, and stage 1 still books
    /// nothing -- the residual canon hands stage 2 is "the portion that would push `value(AUM)`
    /// BELOW `M_U`", and at the boundary that portion is zero.
    function test_markYield_absorbsALossOfExactlyTheSlack() public {
        bytes32 id = _createNgn();
        bytes32[] memory ids = _ids(id);
        _fixtureWithSlack(ids);

        uint256 loss = _slack(ids);
        uint256 impaired = meta.aycValue() - loss;
        Ledger memory was = _read(ids);
        assertLt(impaired, was.marked, "not vacuous: the venue really falls below the watermark");

        _repriceVenue(impaired);
        assertEq(meta.markYield(), 0, "the boundary loss books nothing either");

        _assertUnmoved(was, ids, "at the boundary");
        assertEq(_valueAum(), _mU(ids), "value(AUM) sits exactly on M_U");
        _assertBackingCoversBuckets(ids, "at the boundary");
    }

    /// @dev One unit past the boundary is where the waterfall stops, and it stops by name. The
    /// residual `M_U - value(AUM)` is one unit, and canon spends it on the Vault claim
    /// `A_U -> H_U -> Q_U -> C_U` -- stage 2, M6 Task 2, unbuilt. `YieldImpairment` still carries
    /// the pair it always carried; the error that names the residual arrives with the stage that
    /// has one.
    /// @dev THE CURRENCY IS FEE-BEARING, AND THIS IS THE TEST THAT MAKES THE BRANCH'S `M_U`
    /// FOUR-TERM RATHER THAN MERELY DOCUMENTED AS SUCH. An `M_U` that dropped `Q_U` and `B_U`
    /// would be too SMALL, so the slack would read too LARGE and this loss would be absorbed
    /// instead of refused -- a mis-book in the one direction that matters, backing counted that
    /// the protocol does not have. At the suite default of `gamma = 0` the two buckets are empty
    /// and the error is invisible, which is why every other absorption test below is not the one
    /// that catches it.
    function test_markYield_refusesOneUnitPastTheSlack() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = _createCurrency("vFEE", PROVISION, 0.003e18); // gamma = 30bps
        bytes32[] memory ids = _ids(id);
        _mint(id, MINT_IN);
        MetaVifi.Currency memory c = meta.currency(id);
        assertGt(c.qU + c.bU, 0, "not vacuous: M_U really carries fee buckets here");
        _fixtureWithSlack(ids);

        uint256 impaired = meta.aycValue() - (_slack(ids) + 1);
        uint256 marked = meta.aycMarked(address(adapter));
        _repriceVenue(impaired);

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.YieldImpairment.selector, marked, impaired));
        meta.markYield();
    }

    /// @dev The consequence of leaving the watermark where it was: the recovery is not income.
    /// Stage 1 booked nothing out, so nothing may be booked back in. The venue returning to its
    /// pre-loss price recognizes ZERO, and a further rise recognizes only the further rise --
    /// where a watermark marked down to the impaired value would have paid the whole absorbed
    /// loss out again as fresh yield, into `C_U`, on the way back up.
    function test_markYield_leavesTheWatermarkHighSoARecoveryIsNotIncome() public {
        bytes32 id = _createNgn();
        bytes32[] memory ids = _ids(id);
        _fixtureWithSlack(ids);

        uint256 marked = meta.aycMarked(address(adapter));
        uint256 preLoss = meta.aycValue();
        uint256 loss = _slack(ids);
        _repriceVenue(preLoss - loss);
        assertEq(meta.markYield(), 0, "absorbed, nothing booked");

        _repriceVenue(preLoss); // the venue recovers to exactly where it was
        assertEq(meta.aycMarked(address(adapter)), marked, "the watermark never went down");
        assertEq(meta.markYield(), 0, "so the round trip recognizes nothing at all");

        uint256 purseBefore = meta.cU(id);
        _repriceVenue(preLoss + 500e6); // and only value ABOVE the old mark is a gain again
        assertEq(meta.markYield(), 500e6, "the further rise is the whole recognition");
        assertEq(meta.cU(id) - purseBefore, 500e6, "and it is the only thing that reached the purse");
    }

    /*  why stage 1 needs unbooked backing at all  */

    /// @dev THE IDENTITY THAT MAKES STAGE 1 A NO-OP ON ITS OWN, asserted rather than asserted
    /// about. `M_U == idle USDC + aycMarked` holds across genesis, `deployIdle` and the mark
    /// itself -- the AYC generalisation of the pre-AYC equality documented at
    /// `src/MetaVifi.sol:269`, and it survives because every path that moves the asset side books
    /// the bucket that answers for it, `deployIdle`'s venue friction included.
    /// @dev SUBTRACT IT AND `slack == aycValue() - aycMarked`, which is what the middle of this
    /// test shows: with the books tight the slack is exactly the unrecognized gain, so it is
    /// negative precisely when the impairment branch is entered and stage 1 has nothing to spend.
    /// That is not a defect in the stage; it is why the stage is not the whole answer.
    function test_slack_isTheUnrecognizedGainWhileTheBooksAreTight() public {
        bytes32 id = _createNgn();
        bytes32[] memory ids = _ids(id);
        address venue = address(adapter);

        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight at genesis");
        meta.deployIdle(DEPLOYED);
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after the venue takes the dollars");
        assertEq(_slack(ids), 0, "and there is no slack at rest");

        _repriceVenue(meta.aycValue() + 400e6); // the venue's markets accrue
        assertEq(_slack(ids), meta.aycValue() - meta.aycMarked(venue), "so the slack IS the unrecognized gain");

        assertEq(meta.markYield(), 400e6, "the mark recognizes it");
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "and leaves the books tight, booking what it advanced");
        assertEq(_slack(ids), 0, "leaving no slack at all for an impairment to sit in");

        // Which is why one raw unit of loss, against tight books, is already stage 2's.
        uint256 marked = meta.aycMarked(venue);
        _repriceVenue(marked - 1);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.YieldImpairment.selector, marked, marked - 1));
        meta.markYield();
    }

    /// @dev The identity above is only worth anything if it holds on the paths that could break
    /// it, so this walks them rather than asserting it once at rest: `putFloat` and `drawFloat`
    /// (which pulls through `_fund`, a REAL `vault.withdraw`, and books the venue's exit rounding
    /// against `A_U`), a FEE-BEARING entry that splits its input three ways across `S_U`, `Q_U`
    /// and `B_U`, and the mark itself. Each moves the asset side and each books the bucket that
    /// answers for it, so `M_U == idle USDC + aycMarked` survives all of them -- and stage 1 is
    /// left with nothing to absorb into on any of them.
    /// @dev `gamma` IS NONZERO HERE ON PURPOSE. At the suite default of zero the fee buckets stay
    /// empty, and an identity that had dropped `Q_U` and `B_U` from `M_U` would hold anyway --
    /// the same blind spot the four-term escrow fix at `00e1ef7` closed.
    function test_theBooksStayTightAcrossEveryPathThatMovesMoney() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = _createCurrency("vFEE", PROVISION, 0.003e18); // gamma = 30bps
        bytes32[] memory ids = _ids(id);
        address venue = address(adapter);
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after a fee-bearing genesis");

        meta.deployIdle(_idle()); // every dollar, so the draw below has to reach into the venue
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight with nothing left idle");

        vm.prank(lp);
        meta.drawFloat(4_000e6); // pulls through `_fund` and books its friction against A_U
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after a venue withdrawal");

        _fillFloat(10_000e6);
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after the float is topped up");

        _mint(id, MINT_IN); // gross in, split across S_U, Q_U and B_U
        MetaVifi.Currency memory c = meta.currency(id);
        assertGt(c.qU + c.bU, 0, "not vacuous: the entry really charged a fee");
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after a fee-bearing entry");

        _repriceVenue(meta.aycValue() + 300e6);
        assertGt(meta.markYield(), 0, "the mark recognized something");
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "and the mark left it tight");
        assertEq(_slack(ids), meta.aycValue() - meta.aycMarked(venue), "slack is the unrecognized gain throughout");
    }
}
