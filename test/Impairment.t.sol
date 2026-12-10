// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {aycValueOf, deployableIdleOf, idleFloorOf} from "test/utils/AycViews.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {BackingBound} from "./BackingBound.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Canon's impairment waterfall (§5.5, the signed mark at `core-maths.md:429`), stages
/// one and two and nothing past them. STAGE 1: a loss that fits inside the slack
/// `value(AUM) - M_U` books NOTHING -- "nothing booked was destroyed, so nothing books".
/// STAGE 2: the residual is spent on the Vault claim in canon's order `A_U -> H_U -> Q_U -> C_U`
/// with `C_U` LAST, the three escrow stages spread per-VFE `∝ E_U`. Past that the mark refuses
/// `Core__ForcedRealizationRequired`, because stage 3 realizes vault POSITION equity through Theorem
/// 2's termination and this POC has no termination.
/// @dev THE ORDER IS WHAT THIS SUITE IS FOR, NOT THE TOTAL. A test that only checked how much
/// was absorbed would pass against an implementation that drained `C_U` first, which is the
/// precise defect canon warns about -- "a collateral event degrades repricing capacity only as a
/// final resort". So every stage test sizes the loss to stop MID-stage and asserts that the stages
/// BELOW it are untouched and the stages above it are empty. The mutation that swaps `Q_U` and
/// `C_U` in `markYield` is killed by `test_markYield_theFeesAreSpentBeforeThePurseIsTouched`.
/// @dev THE VENUE IS THE MORPHO ERC-4626 VAULT, NOT sUSDS, AND THE CHOICE IS ABOUT HONESTY
/// RATHER THAN CONVENIENCE. `SusdsAdapter._grossValueUSD` (`src/ayc/SusdsAdapter.sol:57`) prices the
/// position through `PSM.previewSwapExactIn` -- a Sky oracle rate, which does not fall, so a
/// falling sUSDS mark is close to an impossible state and reaching it would be the fabrication
/// `CLAUDE.md` section 11 forbids. `ERC4626Adapter._grossValueUSD` (`src/ayc/ERC4626Adapter.sol:82`)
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
/// is written up at `src/MetaVifi.sol:523`), so `slack == aycValue() - aycMarked` -- which is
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
    /// @dev Unequal to `MINT_IN` for the same reason `PROVISION_2` is unequal to `PROVISION`.
    uint256 internal constant MINT_IN_2 = 4_000e6;

    /// @dev A fee rate that actually charges, so `Q_U` and `B_U` are real stages rather than two
    /// empty buckets the waterfall steps over without anyone noticing.
    uint256 internal constant GAMMA_30BPS = 0.003e18;
    /// @dev `alpha = 0.6`, so the fee splits and `B_U` is NON-EMPTY. The fixture default is
    /// `alpha = 1`, which sends the whole fee to `Q_U` and leaves `B_U` at zero -- and an
    /// assertion that Beta was untouched would then hold against an implementation that spent it,
    /// because there would be nothing there to spend. Beta is canon's stage 4 and out of scope
    /// here, so the assertion has to be able to fail.
    uint256 internal constant ALPHA_60PCT = 6_000;
    /// @dev What each VFE's hub is funded with. EQUAL across the two currencies on purpose,
    /// while their escrows are deliberately unequal: a spread `∝ E_U` and a spread `∝ H_U` then
    /// give different answers, so the per-VFE proportionality test can tell them apart. Genesis
    /// leaves `H_U = 0` -- `registerCurrency` ends by deploying the whole buffer to headroom
    /// (`src/MetaVifi.sol:1820`, canon's P6) -- so without this push the `H_U` stage is vacuous.
    uint256 internal constant HUB_PUSH = 4_000e6;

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
    ssAMMHook internal hook;
    address internal rateSource;
    address internal donor = makeAddr("donor");

    /// @dev `Contraction.t.sol`'s and `Route.t.sol`'s bind, which is where the ERC-4626 venue is
    /// already exercised end to end. `meta` is a harness so the fee-bearing entry below can drive
    /// `_mint` directly without standing up a router this suite has no other use for.
    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedHarness(RR_MAX);
        meta.setVault(lp);
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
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
        return _createCurrency("NGN", PROVISION, GAMMA);
    }

    function _createCurrency(string memory currencyName, uint256 provision, uint256 gamma_) internal returns (bytes32) {
        return _createCurrency(currencyName, provision, gamma_, ALPHA_BPS);
    }

    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`, so a second
    /// currency cannot reuse the first's. `gamma` is a parameter because the four-term escrow is
    /// invisible at the fixture default of zero; `alphaBps` is one because `B_U` is empty at the
    /// fixture default of `alpha = 1`, and the Vault claim has to be shown stepping OVER a
    /// non-empty `B_U` rather than over an absent one.
    function _createCurrency(string memory currencyName, uint256 provision, uint256 gamma_, uint256 alphaBps_)
        internal
        returns (bytes32)
    {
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
                alphaBps: alphaBps_,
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
        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).transfer(address(meta), usdcIn);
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

    /// @dev What one mark may book for the venue after a wait of seven days: the larger of its watermark and its
    /// adapter's principal, at the listed gain rate. A mark made sooner books less
    function _weekAllowance() internal view returns (uint256) {
        uint256 base = Math.max(meta.aycMarked(address(adapter)), adapter.principal());
        return Math.mulDiv(base, TEST_GAIN_RATE_BPS * 7 days, 10_000 * 365 days);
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
    /// assert nothing. `registerCurrency` ends on `CoreLib.deployToHeadroom` (run by `AirlockLib.registerCurrency`),
    /// so canon's published genesis state is `S_U = E_U = Delta^gen_U` with **`H_U = 0`** (`:566`)
    /// -- and "H_U unmoved" against a hub that was empty to begin with is 0 == 0. Canon's `H_U`
    /// stage is the SECOND stage of the Vault claim, so a suite that could not tell an untouched
    /// hub from an absent one would pass with that stage firing here. The amounts are unequal per
    /// currency for the same reason the provisions are. `M_U` does not move: `A_U` and `H_U` are
    /// both inside it, so this shifts nothing across the bound and the slack is still the
    /// donation.
    function _fixtureWithSlack(bytes32[] memory ids) internal {
        for (uint256 i = 0; i < ids.length; i++) {
            meta.pushToHub(ids[i], 2_000e6 * (i + 1));
            assertGt(meta.currency(ids[i]).hU, 0, "the hub is funded, so an H_U assertion can fail");
        }
        meta.deployIdle(meta.adapters(0), DEPLOYED);
        _donate(DONATION);
        assertGt(_slack(ids), 1, "the fixture really has slack to absorb into");
    }

    /*  what a mark must not move  */

    /// @dev Every bucket stage 1 is forbidden to touch, plus the two numbers that would report it
    /// if one moved anyway: `navL()` and the watermark. `cU` is carried even though it is derived
    /// from `sU` -- canon's `C_U` stage is implemented as an `S_U` decrement, so a purse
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
            DataTypes.Currency memory c = meta.currency(ids[i]);
            l.sU[i] = c.sU;
            l.hU[i] = c.hU;
            l.qU[i] = c.qU;
            l.bU[i] = c.bU;
            l.cU[i] = _cU(meta, ids[i]);
        }
    }

    function _assertUnmoved(Ledger memory was, bytes32[] memory ids, string memory when) internal view {
        assertEq(meta.aU(), was.aU, string.concat("A_U unmoved ", when));
        assertEq(meta.navL(), was.navL, string.concat("navL unmoved ", when));
        assertEq(meta.aycMarked(address(adapter)), was.marked, string.concat("the watermark did not advance ", when));
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            assertEq(c.sU, was.sU[i], string.concat("S_U unmoved ", when));
            assertEq(c.hU, was.hU[i], string.concat("H_U unmoved ", when));
            assertEq(c.qU, was.qU[i], string.concat("Q_U unmoved ", when));
            assertEq(c.bU, was.bU[i], string.concat("B_U unmoved ", when));
            assertEq(_cU(meta, ids[i]), was.cU[i], string.concat("C_U unmoved ", when));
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
        bytes32 b = _createCurrency("GHS", PROVISION_2, GAMMA);
        bytes32[] memory ids = _ids(a, b);
        _fixtureWithSlack(ids);

        uint256 loss = _slack(ids) - 1; // strictly inside
        uint256 impaired = aycValueOf(meta) - loss;
        Ledger memory was = _read(ids);
        assertLt(impaired, was.marked, "not vacuous: the venue really falls below the watermark");

        _repriceVenue(impaired);
        assertEq(aycValueOf(meta), impaired, "the core reads the fall through the adapter's own valuation");
        assertEq(keeper.markYield(), 0, "a loss inside the slack recognizes nothing");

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
        uint256 impaired = aycValueOf(meta) - loss;
        Ledger memory was = _read(ids);
        assertLt(impaired, was.marked, "not vacuous: the venue really falls below the watermark");

        _repriceVenue(impaired);
        assertEq(keeper.markYield(), 0, "the boundary loss books nothing either");

        _assertUnmoved(was, ids, "at the boundary");
        assertEq(_valueAum(), _mU(ids), "value(AUM) sits exactly on M_U");
        _assertBackingCoversBuckets(ids, "at the boundary");
    }

    /// @dev One unit past the boundary is where stage 1 ends and the Vault claim begins, and the
    /// FIRST stage of that claim is `A_U`. So the unit lands on the float and on nothing else:
    /// canon's residual `M_U - value(AUM)` is exactly one, and canon's order spends it at the top
    /// of the ladder. This test used to assert that an impairment of ANY size refused --
    /// the pre-waterfall posture -- and it is rewritten rather than deleted because the
    /// STATE it drives is still the interesting one: the first unit the slack cannot hold.
    /// @dev THE CURRENCY IS FEE-BEARING, AND THIS IS THE TEST THAT MAKES THE BRANCH'S `M_U`
    /// FOUR-TERM RATHER THAN MERELY DOCUMENTED AS SUCH. An `M_U` that dropped `Q_U` and `B_U`
    /// would be too SMALL, so the slack would read too LARGE and this loss would be absorbed by
    /// stage 1 with no bucket entry at all -- a mis-book in the one direction that matters,
    /// backing counted that the protocol does not have. At the suite default of `gamma = 0` the
    /// two buckets are empty and the error is invisible, which is why the absorption tests below
    /// are not the ones that catch it.
    function test_markYield_sendsTheFirstUnitPastTheSlackToTheFloat() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = _createCurrency("FEE", PROVISION, GAMMA_30BPS);
        bytes32[] memory ids = _ids(id);
        _mint(id, MINT_IN);
        DataTypes.Currency memory c = meta.currency(id);
        assertGt(c.qU + c.bU, 0, "not vacuous: M_U really carries fee buckets here");
        _fixtureWithSlack(ids);

        uint256 impaired = aycValueOf(meta) - (_slack(ids) + 1);
        uint256 marked = meta.aycMarked(address(adapter));
        Ledger memory was = _read(ids);
        assertGt(was.aU, 0, "not vacuous: there is a float for the first stage to take it from");
        _repriceVenue(impaired);

        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");

        assertEq(meta.aU(), was.aU - 1, "the one unit past the slack came off A_U");
        assertEq(was.navL - meta.navL(), 1, "and navL fell by exactly it");
        assertEq(meta.currency(id).hU, was.hU[0], "H_U untouched while the float still covers");
        assertEq(meta.currency(id).qU, was.qU[0], "Q_U untouched");
        assertEq(meta.currency(id).bU, was.bU[0], "B_U untouched: Beta is canon's stage 4");
        assertEq(_cU(meta, id), was.cU[0], "C_U untouched -- the last resort is not the first");
        assertEq(meta.aycMarked(address(adapter)), marked - 1, "the watermark fell by the residual");
        _assertBackingCoversBuckets(ids, "after the float took the first unit");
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
        uint256 preLoss = aycValueOf(meta);
        uint256 loss = _slack(ids);
        _repriceVenue(preLoss - loss);
        assertEq(keeper.markYield(), 0, "absorbed, nothing booked");

        _repriceVenue(preLoss); // the venue recovers to exactly where it was
        assertEq(meta.aycMarked(address(adapter)), marked, "the watermark never went down");
        vm.warp(vm.getBlockTimestamp() + 7 days);
        assertEq(keeper.markYield(), 0, "so the round trip recognizes nothing at all");

        uint256 purseBefore = _cU(meta, id);
        uint256 rise = _weekAllowance() / 2; // inside one mark's allowance, so the rate bound is not what limits it
        _repriceVenue(preLoss + rise); // and only value ABOVE the old mark is a gain again
        vm.warp(vm.getBlockTimestamp() + 7 days);
        assertEq(keeper.markYield(), rise, "the further rise is the whole recognition");
        assertEq(_cU(meta, id) - purseBefore, rise, "and it is the only thing that reached the purse");
    }

    /*  why stage 1 needs unbooked backing at all  */

    /// @dev THE IDENTITY THAT MAKES STAGE 1 A NO-OP ON ITS OWN, asserted rather than asserted
    /// about. `M_U == idle USDC + aycMarked` holds across genesis, `deployIdle` and the mark
    /// itself -- the AYC generalisation of the pre-AYC equality documented at
    /// `src/MetaVifi.sol:523`, and it survives because every path that moves the asset side books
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
        meta.deployIdle(meta.adapters(0), DEPLOYED);
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after the venue takes the dollars");
        assertEq(_slack(ids), 0, "and there is no slack at rest");

        uint256 accrual = _weekAllowance() / 2; // inside one mark's allowance, so the rate bound is not what limits it
        _repriceVenue(aycValueOf(meta) + accrual); // the venue's markets accrue
        assertEq(_slack(ids), aycValueOf(meta) - meta.aycMarked(venue), "so the slack IS the unrecognized gain");

        vm.warp(vm.getBlockTimestamp() + 7 days);
        assertEq(keeper.markYield(), accrual, "the mark recognizes it");
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "and leaves the books tight, booking what it advanced");
        assertEq(_slack(ids), 0, "leaving no slack at all for an impairment to sit in");

        // Which is why one raw unit of loss, against tight books, is already stage 2's: there is
        // no slack for stage 1 to spend, so the Vault claim takes it off the top stage, `A_U`.
        // This tail asserted that an impairment of ANY size refused, while stage 2 was unbuilt
        // -- the pre-waterfall posture the stages replace. What it was really demonstrating is unchanged and is
        // why it is rewritten rather than dropped: with the books tight, stage 1 has NO capacity,
        // so the very first raw unit of loss is already the Vault claim's. Only the answer moved.
        uint256 marked = meta.aycMarked(venue);
        uint256 floatBefore = meta.aU();
        _repriceVenue(marked - 1);
        assertEq(keeper.markYield(), 0, "the loss recognizes no yield");
        assertEq(meta.aU(), floatBefore - 1, "and stage 2's first stage books it, because stage 1 had nothing");
        assertEq(meta.aycMarked(venue), marked - 1, "the watermark fell by exactly what was booked");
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
        bytes32 id = _createCurrency("FEE", PROVISION, 0.003e18); // gamma = 30bps
        bytes32[] memory ids = _ids(id);
        address venue = address(adapter);
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after a fee-bearing genesis");

        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta)); // every dollar, so the draw below has to reach into the venue
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight with nothing left idle");

        vm.prank(lp);
        meta.drawFloat(4_000e6); // pulls through `_fund` and books its friction against A_U
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after a venue withdrawal");

        _fillFloat(10_000e6);
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after the float is topped up");

        _mint(id, MINT_IN); // gross in, split across S_U, Q_U and B_U
        DataTypes.Currency memory c = meta.currency(id);
        assertGt(c.qU + c.bU, 0, "not vacuous: the entry really charged a fee");
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "tight after a fee-bearing entry");

        _repriceVenue(aycValueOf(meta) + 300e6);
        vm.warp(vm.getBlockTimestamp() + 7 days);
        assertGt(keeper.markYield(), 0, "the mark recognized something");
        assertEq(_mU(ids), _idle() + meta.aycMarked(venue), "and the mark left it tight");
        assertEq(_slack(ids), aycValueOf(meta) - meta.aycMarked(venue), "slack is the unrecognized gain throughout");
    }

    /*  stage 2: the Vault claim, A_U -> H_U -> Q_U -> C_U  */

    /// @dev The four stages of the Vault claim as one reading, so a test can say "this stage moved
    /// and the ones below it did not" in one line each. `beta` is carried even though it is not a
    /// stage -- that is the point of carrying it: canon's stage 4 is out of scope, so `B_U` must be
    /// stepped over at every depth including the bottom.
    struct Claim {
        uint256 float;
        uint256 hub;
        uint256 fees;
        uint256 purse;
        uint256 beta;
    }

    function _claim(bytes32[] memory ids) internal view returns (Claim memory k) {
        k.float = meta.aU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            k.hub += c.hU;
            k.fees += c.qU;
            k.beta += c.bU;
            k.purse += _cU(meta, ids[i]);
        }
    }

    /// @dev Everything stage 2 can reach, which is also what the exhaustion revert reports as
    /// `vaultClaim`. `B_U` is NOT in it: Beta is stage 4 and cannot precede stage 3.
    function _vaultClaim(Claim memory k) internal pure returns (uint256) {
        return k.float + k.hub + k.fees + k.purse;
    }

    /// @dev Canon's `E_U = S_U + Q_U + B_U + H_U` (`:147`) for one currency -- the weight the
    /// per-VFE stages spread by, read here rather than inferred from the provision.
    function _escrowOf(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return c.sU + c.qU + c.bU + c.hU;
    }

    /// @dev Every stage of the Vault claim funded, none of them equal to another, and the books
    /// left TIGHT with nothing idle -- which is what makes `_impairByResidual` exact.
    /// @dev THE HUBS ARE EQUAL AND THE ESCROWS ARE NOT, deliberately: `PROVISION` against
    /// `PROVISION_2` and `MINT_IN` against `MINT_IN_2` give the two VFEs different `E_U`, while
    /// `HUB_PUSH` gives them the same `H_U`. A spread `∝ E_U` and a spread `∝ H_U` therefore
    /// disagree, and the proportionality test can tell which one the contract implements.
    /// @dev THE GUARANTOR BOOK IS SEEDED BEFORE THE FEE-BEARING ENTRIES, BY `createCurrency` ITSELF
    /// (D116). `_splitFee` folds `beta` into `alpha` while no Guarantor share is live, which is
    /// canon's own domain guard, "defined only for `S_G > 0`" (`:548`), so an empty book would send
    /// the WHOLE fee to `Q_U` and leave `B_U` empty no matter what `alphaBps` says. The seed at
    /// birth is what gives the "B_U untouched" assertions something to be untouched.
    function _fixtureWithEveryStageFunded() internal returns (bytes32 a, bytes32 b) {
        _fillFloat(GENESIS_FLOAT);
        a = _createCurrency("NGN", PROVISION, GAMMA_30BPS, ALPHA_60PCT);
        b = _createCurrency("GHS", PROVISION_2, GAMMA_30BPS, ALPHA_60PCT);
        _mint(a, MINT_IN); // the fee legs: Q_U and B_U
        _mint(b, MINT_IN_2);
        meta.pushToHub(a, HUB_PUSH); // canon's float leg A_U -> H_U; genesis leaves H_U at zero
        meta.pushToHub(b, HUB_PUSH);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta)); // every dollar, so value(AUM) is the venue alone

        bytes32[] memory ids = _ids(a, b);
        Claim memory k = _claim(ids);
        assertGt(k.float, 0, "not vacuous: the A_U stage has something to take");
        assertGt(k.hub, 0, "not vacuous: the H_U stage has something to take");
        assertGt(k.fees, 0, "not vacuous: the Q_U stage has something to take");
        assertGt(k.purse, 0, "not vacuous: the C_U stage has something to take");
        assertGt(k.beta, 0, "not vacuous: B_U is non-empty, so stepping over it is a real claim");
        assertEq(_idle(), idleFloorOf(meta), "only the buffer floor is idle, so the loss IS the residual");
        assertEq(_mU(ids), meta.aycMarked(address(adapter)) + _idle(), "M_U == the watermark plus the idle floor");
        assertGt(meta.aycMarked(address(adapter)), _vaultClaim(k), "the venue can lose more than the claim holds");
    }

    /// @dev Drives an impairment whose residual `M_U - value(AUM)` is exactly `residual`. Only
    /// valid on the tight books `_fixtureWithEveryStageFunded` asserts: there `M_U == marked` and
    /// `value(AUM) == live`, so the loss and the residual are the same number and stage 1 has no
    /// capacity to take a bite out of it first.
    function _impairByResidual(uint256 residual) internal {
        _repriceVenue(aycValueOf(meta) - residual);
    }

    /// @dev Stage 1. Canon gives `A_U` no row because it is "a float write-down outside `E_U`" --
    /// the singleton float, which no VFE's escrow contains -- so it takes no per-VFE spread and
    /// is simply debited. While it covers, NOTHING else moves, and the three assertions that say
    /// so are the ones that would fail if the order were reversed.
    function test_markYield_theFloatIsSpentFirstAndAlone() public {
        (bytes32 a, bytes32 b) = _fixtureWithEveryStageFunded();
        bytes32[] memory ids = _ids(a, b);
        Claim memory was = _claim(ids);
        uint256 navBefore = meta.navL();
        uint256 marked = meta.aycMarked(address(adapter));

        uint256 residual = was.float / 2; // mid-stage: the float is not exhausted
        _impairByResidual(residual);
        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");

        Claim memory now_ = _claim(ids);
        assertEq(now_.float, was.float - residual, "A_U took the whole loss");
        assertEq(now_.hub, was.hub, "H_U untouched while the float still covers");
        assertEq(now_.fees, was.fees, "Q_U untouched");
        assertEq(now_.purse, was.purse, "C_U untouched -- a collateral event is the LAST resort");
        assertEq(now_.beta, was.beta, "B_U untouched: Beta is canon's stage 4");
        assertEq(navBefore - meta.navL(), residual, "navL fell by exactly what was absorbed");
        assertEq(meta.aycMarked(address(adapter)), marked - residual, "the watermark fell by the residual");
        assertEq(_mU(ids), _valueAum(), "and value(AUM) lands back ON canon's bound");
        _assertBackingCoversBuckets(ids, "after the float stage");
    }

    /// @dev Stage 2, and the first assertion of ORDER rather than of arithmetic: the hub is reached
    /// only once the float is at zero, and the two stages below it are still whole. Sized to stop
    /// MID-hub, so "the float drained fully first" and "the hub is partly spent" are both live
    /// facts rather than one boundary doing the work of two.
    function test_markYield_theHubIsUntouchedUntilTheFloatIsGone() public {
        (bytes32 a, bytes32 b) = _fixtureWithEveryStageFunded();
        bytes32[] memory ids = _ids(a, b);
        Claim memory was = _claim(ids);
        uint256 navBefore = meta.navL();

        uint256 fromHub = was.hub / 2;
        _impairByResidual(was.float + fromHub);
        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");

        Claim memory now_ = _claim(ids);
        assertEq(now_.float, 0, "the float drained to the unit before the hub was touched");
        assertEq(now_.hub, was.hub - fromHub, "and the hub took exactly the remainder");
        assertEq(now_.fees, was.fees, "Q_U untouched while the hub still covers");
        assertEq(now_.purse, was.purse, "C_U untouched");
        assertEq(now_.beta, was.beta, "B_U untouched");
        assertEq(navBefore - meta.navL(), was.float + fromHub, "navL fell by the whole absorption");
        _assertBackingCoversBuckets(ids, "after the hub stage");
    }

    /// @dev A fulfilled epoch's reservation is owed to shares that have
    /// already burned, so stage 1 takes only the UNRESERVED float and the loss walks on to the hub
    /// with the reservation whole. Ruled 2026-10-06: the reserved slice ranks as the Vault's LAST
    /// stage, past the forced realization and ahead of Beta -- which this build reaches only as
    /// `maxDraw`'s custody clamp, since stages 4 and 5 are unbuilt.
    function test_markYield_stageOneSparesTheReservedFloat() public {
        (bytes32 a, bytes32 b) = _fixtureWithEveryStageFunded();
        bytes32[] memory ids = _ids(a, b);
        Claim memory was = _claim(ids);
        uint256 held = was.float / 2;
        vm.prank(lp);
        assertEq(meta.reserveFloat(held), held, "fixture: half the float is reserved");

        uint256 fromHub = was.hub / 2;
        _impairByResidual((was.float - held) + fromHub);
        keeper.markYield();

        Claim memory now_ = _claim(ids);
        assertEq(meta.aResU(), held, "the reservation is untouched");
        assertEq(now_.float, held, "stage 1 took only the unreserved float");
        assertEq(now_.hub, was.hub - fromHub, "and the hub took the rest");
        assertGe(meta.aU(), meta.aResU(), "the reservation never exceeds the float");
        _assertBackingCoversBuckets(ids, "after a loss past the unreserved float");
    }

    /// @dev Stage 3, and THE MUTATION TEST'S TARGET. Swap `Q_U` and `C_U` in `markYield`'s stage
    /// order and this is the test that dies: the residual is sized to consume the fees exactly
    /// halfway, so a contract that reached the purse first would leave `Q_U` whole and take the
    /// difference out of `C_U` -- which the last two assertions refuse in both directions.
    function test_markYield_theFeesAreSpentBeforeThePurseIsTouched() public {
        (bytes32 a, bytes32 b) = _fixtureWithEveryStageFunded();
        bytes32[] memory ids = _ids(a, b);
        Claim memory was = _claim(ids);
        uint256 navBefore = meta.navL();

        uint256 fromFees = was.fees / 2;
        _impairByResidual(was.float + was.hub + fromFees);
        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");

        Claim memory now_ = _claim(ids);
        assertEq(now_.float, 0, "the float is gone");
        assertEq(now_.hub, 0, "the hub is gone");
        assertEq(now_.fees, was.fees - fromFees, "Q_U carried the remainder");
        assertEq(now_.purse, was.purse, "and C_U is untouched while ANY alpha-share is left");
        assertEq(now_.beta, was.beta, "B_U untouched");
        assertEq(navBefore - meta.navL(), was.float + was.hub + fromFees, "navL fell by the whole absorption");
        _assertBackingCoversBuckets(ids, "after the fee stage");
    }

    /// @dev Stage 4, the last resort, reached only with every stage above it at zero. This is the
    /// one stage that has no bucket of its own: canon's `C_U` row is `(-y,0,0,0,0 | -y,-y)` against
    /// Theorem 1's column order (`:594`), so it is an `S_U` DECREMENT with `S_R` untouched and
    /// `C_U = S_U - S_R` following. The `sU` assertion is what says the contract wrote the supply
    /// and not some fifth ledger; the `rt.totalSupply` assertion is what says it left `S_R` alone.
    function test_markYield_thePurseIsSpentLastAndAsAnSuDecrement() public {
        (bytes32 a, bytes32 b) = _fixtureWithEveryStageFunded();
        bytes32[] memory ids = _ids(a, b);
        Claim memory was = _claim(ids);
        uint256 navBefore = meta.navL();
        uint256 sUBefore = meta.currency(a).sU + meta.currency(b).sU;
        uint256 sRBefore = meta.currency(a).rt.totalSupply() + meta.currency(b).rt.totalSupply();

        uint256 fromPurse = was.purse / 2;
        _impairByResidual(was.float + was.hub + was.fees + fromPurse);
        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");

        Claim memory now_ = _claim(ids);
        assertEq(now_.float, 0, "the float is gone");
        assertEq(now_.hub, 0, "the hub is gone");
        assertEq(now_.fees, 0, "every alpha-share of fees is gone");
        assertEq(now_.purse, was.purse - fromPurse, "only then does the purse pay, and only the remainder");
        assertEq(now_.beta, was.beta, "B_U untouched even at the bottom of the claim");
        assertEq(meta.currency(a).sU + meta.currency(b).sU, sUBefore - fromPurse, "the purse was spent AS an S_U debit");
        assertEq(
            meta.currency(a).rt.totalSupply() + meta.currency(b).rt.totalSupply(),
            sRBefore,
            "and S_R did not move, which is what makes Delta C_U = -y follow from the identity"
        );
        assertEq(navBefore - meta.navL(), was.float + was.hub + was.fees + fromPurse, "navL fell by the absorption");
        _assertBackingCoversBuckets(ids, "after the purse stage");
    }

    /// @dev The per-VFE spread, `∝ E_U` (`:429`), asserted where it is DISTINGUISHABLE. The two
    /// hubs are equal and the two escrows are not, so a contract splitting by the bucket it is
    /// draining would take `fromHub / 2` from each; canon's rule takes the larger share from the
    /// larger escrow. Both are asserted, the second as the negative.
    /// @dev THE TOLERANCE IS ONE RAW UNIT AND IT IS THE FLOOR'S, NOT SLACK IN THE RULE. Each
    /// share floors, so the two can sum to a unit under the take; the contract sweeps that unit in
    /// registration order, which is why the sum is asserted EXACTLY and the parts to within one.
    function test_markYield_spreadsTheHubStageAcrossVfesInProportionToTheirEscrows() public {
        (bytes32 a, bytes32 b) = _fixtureWithEveryStageFunded();
        bytes32[] memory ids = _ids(a, b);
        Claim memory was = _claim(ids);
        uint256 hubA = meta.currency(a).hU;
        uint256 hubB = meta.currency(b).hU;
        uint256 eA = _escrowOf(a);
        uint256 eB = _escrowOf(b);
        assertEq(hubA, hubB, "the two hubs are equal, so a hub-weighted split would be a 50/50");
        assertGt(eA, eB, "and the two escrows are not, so an E_U-weighted split is not");

        uint256 fromHub = was.hub / 2;
        _impairByResidual(was.float + fromHub);
        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");

        uint256 tookA = hubA - meta.currency(a).hU;
        uint256 tookB = hubB - meta.currency(b).hU;
        assertEq(tookA + tookB, fromHub, "the stage absorbed exactly what it was handed");
        assertApproxEqAbs(tookA, Math.mulDiv(fromHub, eA, eA + eB), 1, "NGN paid its E_U share");
        assertApproxEqAbs(tookB, Math.mulDiv(fromHub, eB, eA + eB), 1, "GHS paid its E_U share");
        assertGt(tookA, tookB, "the larger escrow carried more of the loss");
        assertTrue(tookA != fromHub / 2, "and NOT a 50/50, which is what a hub-weighted split would be");
    }

    /// @dev The boundary: a residual of exactly the whole Vault claim. Every stage lands on zero,
    /// `M_U` lands exactly on `value(AUM)`, and canon's backing invariant holds as the equality
    /// its inequality is written to allow -- "maintained through BOTH directions of the mark".
    function test_markYield_absorbsExactlyTheWholeVaultClaim() public {
        (bytes32 a, bytes32 b) = _fixtureWithEveryStageFunded();
        bytes32[] memory ids = _ids(a, b);
        Claim memory was = _claim(ids);
        uint256 marked = meta.aycMarked(address(adapter));
        uint256 claim = _vaultClaim(was);

        _impairByResidual(claim);
        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");

        Claim memory now_ = _claim(ids);
        assertEq(now_.float, 0, "A_U spent to zero");
        assertEq(now_.hub, 0, "H_U spent to zero");
        assertEq(now_.fees, 0, "Q_U spent to zero");
        assertEq(now_.purse, 0, "C_U spent to zero, which is the bound that ends stage 2");
        assertEq(now_.beta, was.beta, "and B_U is exactly where it started");
        assertEq(meta.aycMarked(address(adapter)), marked - claim, "the watermark fell by the whole claim");
        assertEq(_mU(ids), _valueAum(), "M_U sits exactly on value(AUM)");
        _assertBackingCoversBuckets(ids, "at the bottom of the Vault claim");
    }

    /// @dev One raw unit past the claim and the waterfall no longer stops: it books what the ladder
    /// can take, reports the rest, and runs stage 3 itself.
    /// @dev THE STAGES KEEP WHAT THEY TOOK, AND THAT IS THE INVERSION. This test used to assert the
    /// opposite -- that a refused mark unwound every debit -- which was true and was the defect: the
    /// absorption was thrown away with the revert, and the loss sat unbooked while a caller went to
    /// find the handler. One call now leaves the Vault claim SPENT rather than intact, and the
    /// backing bound restored inside the same transaction.
    function test_markYield_escalatesOnePastTheVaultClaimRatherThanRefusing() public {
        (bytes32 a, bytes32 b) = _fixtureWithEveryStageFunded();
        bytes32[] memory ids = _ids(a, b);
        Claim memory was = _claim(ids);
        uint256 claim = _vaultClaim(was);

        _impairByResidual(claim + 1);
        keeper.markYield();

        Claim memory now_ = _claim(ids);
        assertEq(now_.float, 0, "A_U was spent, not unwound");
        assertEq(now_.hub, 0, "H_U spent");
        assertEq(now_.fees, 0, "Q_U spent");
        assertEq(now_.purse, 0, "C_U spent");
        assertLe(_mU(ids), _valueAum(), "and the bound is restored inside the one call");
    }

    /// @dev Stage 1 runs FIRST and stage 2 only gets what is left, which is the whole reason the
    /// residual is computed against the bound rather than off the fall. The loss here is the slack
    /// plus a bite, and the float must lose the bite and not the loss -- an implementation that
    /// handed stage 2 the raw fall would take `DONATION` more out of the vault's own books than
    /// canon allows, against backing that was really there.
    function test_markYield_slackAbsorbsFirstAndOnlyTheResidualReachesTheClaim() public {
        (bytes32 a, bytes32 b) = _fixtureWithEveryStageFunded();
        bytes32[] memory ids = _ids(a, b);
        _donate(DONATION);
        assertEq(_slack(ids), DONATION, "the donation is unbooked backing, and all of it is slack");

        Claim memory was = _claim(ids);
        uint256 bite = 500e6;
        _repriceVenue(aycValueOf(meta) - (DONATION + bite));
        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");

        Claim memory now_ = _claim(ids);
        assertEq(was.float - now_.float, bite, "the float paid the residual, not the loss");
        assertEq(now_.hub, was.hub, "and nothing below the first stage was reached");
        assertEq(_slack(ids), 0, "the slack was spent to exactly zero on the way past");
        _assertBackingCoversBuckets(ids, "after slack and the float shared the loss");
    }

    /// @dev The mirror of stage 1's watermark test, and the opposite answer for the same reason.
    /// Stage 2 BOOKED the loss out of the buckets, so the value must be bookable back IN when it
    /// returns -- otherwise a venue that fell and recovered would have destroyed vault equity
    /// permanently. The watermark therefore falls by exactly the residual, and the recovery
    /// recognizes exactly the residual: not the loss, and not zero.
    /// @dev ONE CURRENCY, so the recognition is EXACT. The positive branch floors each VFE's
    /// `∝ E_U` share, so with two currencies the recovery could come back a raw unit light and
    /// the equality below would have to become an approximation -- which would no longer
    /// distinguish "booked back exactly" from "booked back nearly".
    function test_markYield_marksTheWatermarkDownSoTheRecoveryIsIncomeAgain() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = _createCurrency("NGN", PROVISION, GAMMA_30BPS, ALPHA_60PCT);
        bytes32[] memory ids = _ids(id);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        assertEq(_mU(ids), meta.aycMarked(address(adapter)) + _idle(), "tight books, so the loss is the residual");

        uint256 preLoss = aycValueOf(meta);
        uint256 marked = meta.aycMarked(address(adapter));
        uint256 residual = 3 * _weekAllowance() + 1; // more than three marks' allowance, so the recovery spans four
        uint256 purseBefore = _cU(meta, id);

        _impairByResidual(residual);
        assertEq(keeper.markYield(), 0, "the fall books no yield");
        assertEq(meta.aycMarked(address(adapter)), marked - residual, "the watermark fell by what was booked out");

        _repriceVenue(preLoss); // the venue recovers to exactly where it was
        uint256 booked;
        for (uint256 week = 0; week < 4; week++) {
            vm.warp(vm.getBlockTimestamp() + 7 days);
            uint256 allowance = _weekAllowance();
            uint256 y = keeper.markYield();
            assertLe(y, allowance, "no mark books past its allowance");
            if (week == 0) assertEq(y, allowance, "the first mark books the allowance and the rest waits");
            booked += y;
        }
        assertEq(booked, residual, "so the recovery recognizes exactly the residual, over four marks");
        assertEq(_cU(meta, id) - purseBefore, residual, "and canon's P4 row lands the whole of it in the purse");
        assertEq(_mU(ids), meta.aycMarked(address(adapter)) + _idle(), "the books are tight again on the far side");
    }

    /*  differential oracle  */

    /// @notice Differential oracle for the GAIN branch's pro-rata split
    /// (`test/differential/waterfall_mark_gain.py`): an independent Python replica of
    /// `WaterfallLib._markGain`'s per-currency share, `floor(gain * E_U(i) / eTotal)`, on exact
    /// integer arithmetic. Drives a real gain through two currencies with DELIBERATELY UNEQUAL
    /// escrows and checks each one's `S_U` delta against the reference.
    /// @dev THE TWO-CURRENCY CASE IS THE ONE THE EXISTING SUITE NAMES AND SKIPS.
    /// `test_markYield_marksTheWatermarkDownSoTheRecoveryIsIncomeAgain`'s own docblock says why
    /// it stays at one currency: "the positive branch floors each VFE's `∝ E_U` share, so with
    /// two currencies the recovery could come back a raw unit light... which would no longer
    /// distinguish 'booked back exactly' from 'booked back nearly'." An exact per-currency
    /// equality needs the independent reference this file adds, not a wider tolerance.
    /// @dev Scoped to the gain branch's single-pass split only. `_absorbStage` (the loss
    /// branch's Vault claim) adds a SECOND pass that sweeps what the proportional pass's
    /// per-currency caps left behind, in registration order -- a materially different
    /// mechanic, modelled separately by `test_differential_vaultClaimMatchesTheReferenceAtTheWholeClaimBoundary`.
    function test_differential_markGainSplitsProRataAcrossCurrencies() public {
        bytes32 id1 = _createNgn();
        _fillFloat(GENESIS_FLOAT);
        bytes32 id2 = _createCurrency("GHS", PROVISION_2, GAMMA, ALPHA_BPS);
        bytes32[] memory ids = _ids(id1, id2);

        // Deliberately unequal mints, on top of the already-unequal provisions: two closer
        // escrows would still exercise the formula, but two sources of inequality are what
        // rules out an implementation that happened to agree only because the fixture's
        // defaults made the two currencies' escrows coincide.
        _mint(id1, MINT_IN);
        _mint(id2, MINT_IN_2);

        meta.deployIdle(address(adapter), DEPLOYED);
        uint256 preLoss = aycValueOf(meta);
        _repriceVenue(preLoss + _weekAllowance() * 3 / 4); // a real, unambiguous gain, inside one mark's allowance
        vm.warp(vm.getBlockTimestamp() + 7 days);

        uint256 gain = aycValueOf(meta) - meta.aycMarked(address(adapter));
        assertGt(gain, 0, "not vacuous: there is a real gain to split");
        uint256 e1 = _escrow(id1);
        uint256 e2 = _escrow(id2);
        assertTrue(e1 != e2, "not vacuous: the two escrows are really unequal");

        uint256[3] memory want = _referenceMarkGain(gain, e1, false, e2, false);

        uint256 sU1Before = meta.currency(id1).sU;
        uint256 sU2Before = meta.currency(id2).sU;
        uint256 y = keeper.markYield();

        assertEq(y, want[2], "the total recognized matches the reference");
        assertEq(meta.currency(id1).sU - sU1Before, want[0], "currency 1's share matches the reference");
        assertEq(meta.currency(id2).sU - sU2Before, want[1], "currency 2's share matches the reference");
        _assertBackingCoversBuckets(ids, "after the gain split across two unequal currencies");
    }

    /// @dev Canon's escrow for one currency, `E_U = S_U + H_U + Q_U + B_U` (`core-maths.md:147`).
    function _escrow(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return c.sU + c.hU + c.qU + c.bU;
    }

    /// @notice Differential oracle for the LOSS branch's Vault claim
    /// (`test/differential/waterfall_vault_claim.py`): an independent Python replica of
    /// `WaterfallLib._vaultClaim`'s whole chain -- the float absorbed first and alone, then
    /// `_absorbStage`'s two-pass spread (proportional, then a registration-order sweep of
    /// whatever the per-currency caps left behind) across the Hub, Fees and Purse stages in
    /// canon's order, with each currency's escrow carried forward and re-summed stage by
    /// stage rather than frozen at the start. Sized to the WHOLE Vault claim, the same
    /// boundary `test_markYield_absorbsExactlyTheWholeVaultClaim` uses: every stage drains
    /// every currency to exactly zero, which is exactly the shape that forces the sweep pass
    /// to run (the proportional pass alone generally over- or under-shoots a given currency's
    /// bucket against unequal escrows).
    /// @dev THE DELTAS ARE CHECKED PER CURRENCY, NOT JUST SUMMED. The existing suite already
    /// asserts the four COMBINED totals land on zero; what a combined check cannot tell apart
    /// is whether each stage's spread put the right unit in the right currency's bucket along
    /// the way, which is the one property an independent reference can verify exactly.
    function test_differential_vaultClaimMatchesTheReferenceAtTheWholeClaimBoundary() public {
        (bytes32 a, bytes32 b) = _fixtureWithEveryStageFunded();
        bytes32[] memory ids = _ids(a, b);
        Claim memory was = _claim(ids);
        uint256 claim = _vaultClaim(was);
        uint256 aUBefore = meta.aU();

        DataTypes.Currency memory ca = meta.currency(a);
        DataTypes.Currency memory cb = meta.currency(b);
        uint256 sRa = ca.rt.totalSupply() / 1e12;
        uint256 sRb = cb.rt.totalSupply() / 1e12;
        uint256[8] memory want =
            _referenceVaultClaim(claim, aUBefore, ca.sU, ca.hU, ca.qU, ca.bU, sRa, cb.sU, cb.hU, cb.qU, cb.bU, sRb);
        assertEq(want[1], 0, "not vacuous: the whole claim is sized to leave no shortfall");

        _impairByResidual(claim);
        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");

        DataTypes.Currency memory ca2 = meta.currency(a);
        DataTypes.Currency memory cb2 = meta.currency(b);
        assertEq(meta.aU(), want[0], "A_U matches the reference");
        assertEq(ca.hU - ca2.hU, want[2], "currency a's H_U delta matches the reference");
        assertEq(cb.hU - cb2.hU, want[3], "currency b's H_U delta matches the reference");
        assertEq(ca.qU - ca2.qU, want[4], "currency a's Q_U delta matches the reference");
        assertEq(cb.qU - cb2.qU, want[5], "currency b's Q_U delta matches the reference");
        assertEq(ca.sU - ca2.sU, want[6], "currency a's S_U delta (the purse) matches the reference");
        assertEq(cb.sU - cb2.sU, want[7], "currency b's S_U delta (the purse) matches the reference");
    }

    /// @dev The reference over FFI, ABI-decoded as the eight words it prints for two currencies.
    /// `sRa`/`sRb` are each currency's RT supply, 6dp: the Purse stage's cap is headroom
    /// (`S_U - S_R`), not raw `S_U`, so the reference needs `S_R` to compute it.
    function _referenceVaultClaim(
        uint256 residual,
        uint256 aU,
        uint256 sUa,
        uint256 hUa,
        uint256 qUa,
        uint256 bUa,
        uint256 sRa,
        uint256 sUb,
        uint256 hUb,
        uint256 qUb,
        uint256 bUb,
        uint256 sRb
    ) internal returns (uint256[8] memory out) {
        string[] memory inputs = new string[](14);
        inputs[0] = "python3";
        inputs[1] = "test/differential/waterfall_vault_claim.py";
        inputs[2] = vm.toString(residual);
        inputs[3] = vm.toString(aU);
        inputs[4] = vm.toString(sUa);
        inputs[5] = vm.toString(hUa);
        inputs[6] = vm.toString(qUa);
        inputs[7] = vm.toString(bUa);
        inputs[8] = vm.toString(sRa);
        inputs[9] = vm.toString(sUb);
        inputs[10] = vm.toString(hUb);
        inputs[11] = vm.toString(qUb);
        inputs[12] = vm.toString(bUb);
        inputs[13] = vm.toString(sRb);
        return abi.decode(vm.ffi(inputs), (uint256[8]));
    }

    /// @dev The reference over FFI, ABI-decoded as the three words it prints.
    function _referenceMarkGain(uint256 gain, uint256 e1, bool t1, uint256 e2, bool t2)
        internal
        returns (uint256[3] memory out)
    {
        string[] memory inputs = new string[](7);
        inputs[0] = "python3";
        inputs[1] = "test/differential/waterfall_mark_gain.py";
        inputs[2] = vm.toString(gain);
        inputs[3] = vm.toString(e1);
        inputs[4] = vm.toString(t1 ? uint256(1) : uint256(0));
        inputs[5] = vm.toString(e2);
        inputs[6] = vm.toString(t2 ? uint256(1) : uint256(0));
        return abi.decode(vm.ffi(inputs), (uint256[3]));
    }
}
