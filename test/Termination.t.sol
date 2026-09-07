// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {BackingBound} from "./BackingBound.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {ERC4626Adapter} from "src/ERC4626Adapter.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Vm} from "@forge-std/Vm.sol";

/// @notice Canon's Theorem 2 (`core-maths.md:856`) through the third of its three doors, the
/// mandatory collateral-driven stage of the loss ladder (`:429`). `terminate` locks the rate at
/// `D`, unwinds the WHOLE vpAMM position balanced, exercises the protocol's own parked fiat, and
/// partitions the escrow into its three claims -- the Vault's share collapsing through the hub
/// to the float, `B_U` and the user claim held static (`:848`).
/// @dev THE MILESTONE'S REAL GATE IS THE CONSERVATION IDENTITY, and it holds EXACTLY here rather
/// than modulo flooring: `E_U` before equals `Delta A_U + B_U + S_R` after, to the raw unit. That
/// is Theorem 2's Step 1 (`:860`) -- "the buckets sum to exactly the claims" -- and the algebra
/// behind the exactness is that every 6-dp floor the exercise takes lands inside the headroom the
/// partition then sweeps, so nothing is discarded on the way.
/// @dev AND `navL()` DOES NOT MOVE ACROSS THE CALL, which is Step 2 (`:862`) measured rather than
/// quoted: "proportional pool removal preserves `k` and the price `rho`, so the in-pool legs
/// realize their marked value with zero price impact". The position mark leaves, the parked mark
/// and the float arrive, and the vault's reported share price is the same number on both sides.
/// @dev THE VENUE, THE IMPAIRMENT AND THE MOCK ARE `Impairment.t.sol`'s, DELIBERATELY. Reaching
/// canon's stage-3 door means driving `markYield` past its whole Vault claim, and that suite
/// already establishes the only honest way to do it on this fork: bind the Morpho ERC-4626 vault,
/// whose `previewRedeem` is a SHARE PRICE that genuinely falls when a market it supplies takes
/// bad debt, and mock the VAULT's side of it. Everything first-party stays live code. A second
/// way to impair would be a second thing to keep true.
/// @dev THE GENESIS RUNS AT `zeta = 0.5`, THE BUFFER EVERY OTHER SUITE USES, SO THE PURSE IS
/// NON-EMPTY AT THE DOOR. That is the realistic case and it is the one worth pinning: the vault
/// takes `C_U` along with `Q_U` and `H_U`, because `C_U` is a term of `NAV_LP` (`:853`) and
/// `:848` collapses the whole Vault share through the hub to the float.
/// `test_terminate_sweepsTheWholePurseIntoTheVaultsTake` is that assertion, and it can only fail
/// against an implementation that leaves the purse behind.
/// @dev `zeta = 0` IS KEPT AS A SECOND CASE RATHER THAN AS THE MAIN ONE. The partition is
/// headroom-agnostic -- it takes exactly `_headroom(c)` and leaves `sU == S_R` -- so both ends of
/// that range are worth one test each: with a purse, and with none. Definition 10 admits the
/// second, `S_R = (1-zeta)Delta^gen_U` at `zeta = 0` giving `RR = 1` and `C_U = 0` from birth.
contract TerminationTest is ForkFixture {
    /// @dev The venue's plausibility ceiling, 20% over the cost basis -- `Impairment.t.sol`'s and
    /// `Ayc.t.sol`'s. Only gains are clamped, so no impairment below is shaped by it.
    uint256 internal constant MAX_GAIN_BPS = 2_000;

    uint256 internal constant PROVISION = 100_000e6;

    /// @dev A fee rate that actually charges, so `Q_U` and `B_U` are REAL buckets at the
    /// partition rather than two zeroes every assertion agrees with. `Impairment.t.sol`'s, and
    /// the same reasoning: a stage the fixture leaves empty is a stage the suite cannot see move.
    uint256 internal constant GAMMA_30BPS = 0.003e18;

    /// @dev `alpha = 0.6`, so the fee SPLITS and `B_U` is non-empty. The fixture default is
    /// `alpha = 1`, which sends the whole fee to `Q_U` and leaves the rent at zero -- and
    /// "`B_U` held static" would then hold against an implementation that confiscated it,
    /// because there would be nothing there to confiscate. Canon's Vault -> Beta -> Fiat
    /// seniority (`:429`) is the thing that must be able to fail.
    uint256 internal constant ALPHA_60PCT = 6_000;

    /// @dev The fee-bearing entry, driven through `MetaVifiHarness.exposed_mint` --
    /// `Impairment.t.sol:585`'s pattern. It is `_mint`'s own value math, reached from a different
    /// caller than production's `expansion`, which would swap the minted R straight back into the
    /// pool and leave the parked books untouched.
    uint256 internal constant MINT_IN = 10_000e6;

    /// @dev Canon's float leg `A_U -> H_U` (`:419`), run once per genesis so the hub is non-empty
    /// on ENTRY. `registerCurrency` ends on the P6 row that moves the whole buffer to headroom
    /// (`core-maths.md:566`), so genesis publishes `H_U = 0` -- and "H_U collapsed" against a hub
    /// that was empty before the call would only be testing what the exercise credited, not what
    /// the partition swept.
    uint256 internal constant HUB_PUSH = 400e6;

    /// @dev Float ABOVE the provision, so `A_U` is non-empty after genesis. Two reasons, and
    /// neither is decoration. `deployIdle` books the venue's round-trip friction against the
    /// float (`MetaVifi._bookFriction`) and reverts `FrictionExceedsFloat` at `A_U = 0`; and
    /// `A_U` is the first stage of the Vault claim, so a guard tested against an empty float
    /// could not tell "the claim was exceeded" from "there was no claim".
    uint256 internal constant PAD = 1_000e6;

    /// @dev Canon's `zeta`. `HALF` is `Impairment.t.sol`'s and every other suite's, and the
    /// genesis this suite is built on -- a real currency carries a buffer, so the purse the
    /// partition sweeps is non-empty. `NONE` is the other end of the same range, kept as a
    /// second case so the partition is shown correct with no purse at all. See the file header.
    uint256 internal constant ZETA_HALF = 0.5e18;
    uint256 internal constant ZETA_NONE = 0;

    /// @dev I_R at the pinned block, derived off-chain from the feed's raw answer exactly as
    /// every other suite derives it: O_R = 1e26 / 75018, I_R = O_R / 20.
    uint256 internal constant PREMIUM = 66650670505745287797;

    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    /// @dev The `Terminated` topic, hashed from the signature rather than read off the contract:
    /// a test that asked the contract under test for the selector it is being checked against
    /// would agree with it however wrong it was.
    bytes32 internal constant TERMINATED_TOPIC = keccak256("Terminated(bytes32,uint256,uint256,uint256)");

    MetaVifiHarness internal meta;
    ERC4626Adapter internal adapter;
    ViFiFactory internal factory;
    ViFiRouter internal router;
    SSAMMHook internal hook;
    address internal rateSource;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED));
        meta = new MetaVifiHarness(Addresses.USDC, Addresses.POOL_MANAGER, Addresses.POSITION_MANAGER, RR_MAX);
        meta.setFloatStrategy(lp);
        adapter = new ERC4626Adapter(address(meta), MAX_GAIN_BPS, Addresses.MORPHO_PRIME_USDC);
        meta.setAdapter(address(adapter));
        factory = new ViFiFactory(meta);
        meta.setFactory(address(factory));
        router = new ViFiRouter(Addresses.POOL_MANAGER, address(meta));
        meta.setRouter(address(router));
    }

    /*  fixture  */

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    /// @dev One currency, then every idle dollar into the venue so `value(AUM)` is the venue
    /// alone and the books are TIGHT -- `M_U == aycMarked`, which is what makes an impairment's
    /// residual and its loss the same number. `Impairment.t.sol`'s `_fixtureWithEveryStageFunded`
    /// establishes the same posture for the same reason.
    function _genesis(uint256 buffer, string memory symbol) internal returns (bytes32 id) {
        id = _openCurrency(buffer, symbol);
        _seed(id); // S_G > 0, without which `_splitFee` folds beta into alpha
        _mintWithFee(id, MINT_IN); // and only now do Q_U and B_U carry anything
        meta.pushToHub(id, HUB_PUSH); // canon's float leg; genesis leaves H_U at zero
        meta.deployIdle(IERC20(Addresses.USDC).balanceOf(address(meta)));

        MetaVifi.Currency memory c = meta.currency(id);
        assertGt(c.qU, 0, "not vacuous: Q_U is a real bucket for the partition to collapse");
        assertGt(c.bU, 0, "not vacuous: B_U is a real bucket for the partition to leave alone");
        assertEq(c.hU, HUB_PUSH, "not vacuous: H_U is non-empty BEFORE the call, not just during it");
        assertEq(_idle(), 0, "nothing idle, so the books are tight and the loss IS the residual");
        assertEq(_mU(id), meta.aycMarked(address(adapter)), "M_U == the watermark with nothing idle");
        assertGt(meta.aU(), 0, "not vacuous: A_U is non-empty, so the first stage of the claim is real");
    }

    /// @dev Genesis alone -- no Guarantor seed, no fee-bearing entry, no hub push. Split out
    /// because one test below has to keep `W_F` with the Issuer so it can be exited through
    /// `contraction`, and `_seed` moves it into the ssAMM.
    function _openCurrency(uint256 buffer, string memory symbol) internal returns (bytes32 id) {
        _fillFloat(PROVISION + PAD);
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
                buffer: buffer,
                gamma: GAMMA_30BPS,
                alphaBps: ALPHA_60PCT,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev `Contraction.t.sol`'s `_contraction`: drives the exit as the bound router would,
    /// funding the router with the holder's fiat and approving the core exactly as production's
    /// `fiatToUsdc` leg does.
    function _contraction(bytes32 id, address holder, uint256 exitF, address to) internal returns (uint256 usdcOut) {
        MetaVifi.Currency memory c = meta.currency(id);
        vm.prank(holder);
        IERC20(address(c.ft)).transfer(address(router), exitF);
        vm.prank(address(router));
        IERC20(address(c.ft)).approve(address(meta), exitF);
        vm.prank(address(router));
        usdcOut = meta.contraction(id, exitF, to);
    }

    /// @dev `Impairment.t.sol`'s `_seed`: the Issuer hands its whole `W_F` back through the
    /// factory against matching rwaFiat, which mints the Guarantor's `S_G`. Needed here for one
    /// reason -- `_splitFee` folds `beta` into `alpha` while `totalShares() == 0`, canon's own
    /// domain guard (`:546`) -- so without it `B_U` stays empty whatever `alphaBps` says.
    /// @dev IT DOES NOT MOVE `W_F`. The fiat leaves the Issuer for the ssAMM pool, which is
    /// neither the vpAMM's `Y_F` nor the protocol's `Z_F`, so `W_F = S_F - Y_F - Z_F` (`:148`) is
    /// the same number afterwards and the senior reserve the exercise leaves is unchanged.
    function _seed(bytes32 id) internal {
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 wF = c.ft.balanceOf(issuer);
        fundCNGN(issuer, wF / 1e12);
        vm.startPrank(issuer);
        c.ft.approve(address(factory), wF);
        IERC20(Addresses.CNGN).approve(address(factory), wF / 1e12);
        factory.seedCurrency(id);
        vm.stopPrank();
    }

    /// @dev The VARQ mint leg with `gamma` charged, which is what books `Q_U` and `B_U`. The
    /// minted legs land in the PARKED books rather than the pool, so `X_R` and `rho` are
    /// untouched and only `Z_R`, `Z_F` and `S_U` move.
    function _mintWithFee(bytes32 id, uint256 usdcIn) internal {
        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
    }

    /// @dev The suite's genesis: canon's Definition 10 at `zeta = 0.5`, so the entry arrives with
    /// `C_U = zeta * Delta^gen_U` and `H_U = 0` -- the P6 row at the end of `registerCurrency`
    /// moves the whole buffer to headroom. The purse being non-empty is what gives every
    /// partition assertion below something that can fail.
    function _terminable() internal returns (bytes32 id) {
        id = _genesis(ZETA_HALF, "vNGN");
        assertEq(meta.cU(id), PROVISION / 2, "Definition 10: C_U = zeta * Delta^gen_U at genesis");
        assertGt(meta.currency(id).hU, 0, "and the hub carries the float leg the fixture pushed");
    }

    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta));
    }

    function _ids(bytes32 a) internal pure returns (bytes32[] memory ids) {
        ids = new bytes32[](1);
        ids[0] = a;
    }

    function _mU(bytes32 id) internal view returns (uint256) {
        return BackingBound.mU(meta, _ids(id));
    }

    function _valueAum() internal view returns (uint256) {
        return BackingBound.valueAum(meta);
    }

    /// @dev Everything canon's stage 2 can reach, `A_U + Sum (H_U + Q_U + C_U)` (`:429`) -- the
    /// number `markYield` reports as `vaultClaim` and the number `terminate`'s first guard half
    /// compares the residual against. `B_U` is NOT in it: Beta is stage 4 and cannot precede
    /// stage 3.
    function _vaultClaim(bytes32 id) internal view returns (uint256) {
        MetaVifi.Currency memory c = meta.currency(id);
        return meta.aU() + c.hU + c.qU + meta.cU(id);
    }

    /// @dev Canon's `z* + r*` gauge (`:429`) as `terminate` reads it: the removable pool depth
    /// plus the parked book, both at Definition 3's nominal par (`:67`), rounded UP into 6 dp
    /// because over-stating what the VFE could still raise is what refuses a marginal
    /// termination rather than authorizing one.
    function _capacity(bytes32 id) internal view returns (uint256) {
        return Math.ceilDiv(meta.residualDepth(id) + meta.currency(id).zR, 1e12);
    }

    /// @dev `Impairment.t.sol`'s `_repriceVenue`: moves the VAULT's share price, which is what a
    /// lending venue repricing actually is. The adapter's own arithmetic is untouched and still
    /// runs.
    function _repriceVenue(uint256 grossUsdc) internal {
        vm.mockCall(
            address(adapter.vault()), abi.encodeWithSelector(IERC4626.previewRedeem.selector), abi.encode(grossUsdc)
        );
    }

    /// @dev Drives an impairment whose residual `M_U - value(AUM)` is exactly `residual`. Valid
    /// only on the tight books `_genesis` asserts, where the loss and the residual coincide.
    function _impairByResidual(uint256 residual) internal {
        _repriceVenue(meta.aycValue() - residual);
    }

    /// @dev The one state every happy-path test below starts from: the residual is one raw unit
    /// past the point where BOTH guard halves are satisfied, so each is exercised at its own
    /// boundary rather than by a loss so large that either would have opened the door.
    function _atTheDoor() internal returns (bytes32 id) {
        id = _terminable();
        _impairByResidual(_vaultClaim(id) + _capacity(id) + 1);
    }

    /*  the guard, both halves, at their boundaries  */

    /// @dev Half one, at the exact boundary: a residual of precisely the whole Vault claim is one
    /// canon's stage 2 absorbs, so stage 3 is not reached and the door is shut. The SECOND
    /// assertion is what makes this a cross-check rather than a restatement -- `markYield` runs
    /// on the same state and SUCCEEDS, draining every stage to zero. If `terminate`'s residual or
    /// its `vaultClaim` disagreed with `markYield`'s by a single unit the two would land on
    /// opposite sides of this boundary and one of these assertions would fail.
    /// @dev The refusal runs FIRST because it changes nothing; `markYield` mutates.
    function test_terminate_refusesWhileTheVaultClaimStillCovers() public {
        bytes32 id = _terminable();
        uint256 claim = _vaultClaim(id);
        _impairByResidual(claim);

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.ForcedRealizationNotRequired.selector, claim, claim));
        meta.terminate(id);

        assertEq(meta.markYield(), 0, "and the ladder really does absorb it, which is why the door is shut");
        assertEq(_vaultClaim(id), 0, "every stage spent to zero: the boundary is exact on both sides");
        assertFalse(meta.currency(id).terminated, "the refusal left the flag alone");
    }

    /// @dev Half two, at ITS exact boundary, and the same cross-check in the opposite direction:
    /// at `residual = claim + capacity` the ladder is genuinely exhausted -- `markYield` refuses
    /// by name with both numbers in the payload -- but the VFE can still raise the whole unmet
    /// remainder through P8 without touching the `Delta^max_R` reserve, so it is still "a
    /// functioning venue" (`:429`) and termination is the wrong instrument.
    /// @dev THE TWO PAYLOADS ARE ARITHMETICALLY LINKED, which is the point of asserting both:
    /// `markYield` reports `(claim + capacity, claim)` and `terminate` reports
    /// `(capacity, capacity)` -- its `unmet` is exactly the difference of the other two.
    function test_terminate_refusesWhileTheLiquidCapacityCoversTheResidual() public {
        bytes32 id = _terminable();
        uint256 claim = _vaultClaim(id);
        uint256 capacity = _capacity(id);
        assertGt(capacity, 0, "not vacuous: there is removable depth for the guard to weigh");
        _impairByResidual(claim + capacity);

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.ForcedRealizationRequired.selector, claim + capacity, claim));
        meta.markYield();

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.LiquidCapacityCovers.selector, capacity, capacity));
        meta.terminate(id);
        assertFalse(meta.currency(id).terminated, "the refusal left the flag alone");
    }

    /// @dev One raw unit past that boundary and the door opens. Sized at exactly `+1` so the
    /// strict inequality in `capacity >= unmet` is pinned rather than a loss large enough to
    /// pass any reading of it.
    function test_terminate_opensOneUnitPastTheLiquidCapacity() public {
        bytes32 id = _atTheDoor();
        assertFalse(meta.currency(id).terminated, "not vacuous: the flag is unset before the call");

        uint256 take = meta.terminate(id);

        assertTrue(meta.currency(id).terminated, "the flag is set, and only here");
        assertGt(take, 0, "and the Vault's share really collapsed to the float");
    }

    /// @dev THE PURSE LEAVES WITH THE REST OF `NAV_LP`, AND THIS IS THE TEST THAT SAYS SO. `C_U`
    /// is a term of the Vault's junior claim -- `NAV_LP = Q_U + C_U + H_U + V_R(X_R) + V_F(Y_F) +
    /// V_F(Z_F) + V_R(Z_R)` (`:853`) -- and `:848` collapses that claim "through the hub to the
    /// float". An implementation that left the purse standing would strand 50,000 dollars of
    /// vault equity inside a closed venue, and the second assertion is what refuses it.
    /// @dev THE IDENTITY IS EXACT AND THE `usdcToHub` FLOOR CANCELS OUT OF IT. The take is
    /// `Q_U + H_U' + C_U'` where `H_U'` carries what the exercise raised and `C_U'` is the purse
    /// after it; substituting `S_U = C_U + S_R` on both sides of the exercise leaves
    /// `take = Q_U + H_U + C_U + (S_R before - S_R after)` with the floored dollar leg gone from
    /// the statement entirely. So this is asserted to the raw unit, not to a tolerance.
    function test_terminate_sweepsTheWholePurseIntoTheVaultsTake() public {
        bytes32 id = _atTheDoor();
        MetaVifi.Currency memory before = meta.currency(id);
        uint256 purse = meta.cU(id);
        uint256 sRBefore = before.rt.totalSupply() / 1e12;
        assertEq(purse, PROVISION / 2, "not vacuous: there is a real purse for the partition to sweep");

        uint256 take = meta.terminate(id);

        uint256 exercised = sRBefore - meta.currency(id).rt.totalSupply() / 1e12;
        assertGt(take, purse, "the take carries the exercise as well as the purse");
        assertEq(take, before.qU + before.hU + purse + exercised, "and it is exactly Q_U + H_U + C_U + the exercise");
        assertEq(meta.cU(id), 0, "the purse is spent, and cU(id) reads rather than reverting");
        assertEq(meta.currency(id).sU, meta.currency(id).rt.totalSupply() / 1e12, "because S_U was left holding S_R");
    }

    /// @dev The other end of the same range: a currency born with no buffer at all. The partition
    /// takes exactly `_headroom(c)`, which is zero here, so the take is the exercise alone and
    /// `C_U` lands on zero rather than below it. Together with the test above this is what makes
    /// "headroom-agnostic" a measured claim rather than a comment.
    function test_terminate_alsoClosesAVfeWhosePurseIsAlreadyEmpty() public {
        bytes32 id = _genesis(ZETA_NONE, "vKES");
        assertEq(meta.cU(id), 0, "a zeta = 0 genesis opens at RR = 1, so there is no purse");
        _impairByResidual(_vaultClaim(id) + _capacity(id) + 1);
        MetaVifi.Currency memory before = meta.currency(id);
        uint256 sRBefore = before.rt.totalSupply() / 1e12;

        uint256 take = meta.terminate(id);

        MetaVifi.Currency memory c = meta.currency(id);
        uint256 exercised = sRBefore - c.rt.totalSupply() / 1e12;
        assertEq(take, before.qU + before.hU + exercised, "with no purse the take is the exercise alone");
        assertEq(meta.cU(id), 0, "and the headroom lands on zero, not below it");
        assertEq(
            take + c.bU + c.sU,
            before.sU + before.qU + before.bU + before.hU,
            "E_U = Delta A_U + B_U + S_U at zeta = 0 as well"
        );
    }

    /// @dev The `: 0` arm of `residual`. On a healthy protocol `value(AUM)` covers every booked
    /// dollar, so there is no residual at all -- not a small one -- and the refusal reports zero
    /// rather than underflowing the subtraction that would otherwise form it. This is the state
    /// every other guard test drives an impairment to escape, so it is the one arm nothing else
    /// reaches.
    /// @dev The books are TIGHT here, `backing == booked` exactly, which is the boundary of the
    /// arm rather than a comfortable distance inside it: one unit less backing and the other
    /// branch is taken.
    function test_terminate_refusesOnAHealthyProtocol() public {
        bytes32 id = _terminable();
        assertEq(_mU(id), _valueAum(), "the books are tight: backing covers booked exactly");
        uint256 claim = _vaultClaim(id);
        assertGt(claim, 0, "not vacuous: there is a Vault claim to report in the payload");

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.ForcedRealizationNotRequired.selector, 0, claim));
        meta.terminate(id);
    }

    function test_terminate_revertsForAnUnknownCurrency() public {
        bytes32 ghost = keccak256("vZZZ");
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnknownCurrency.selector, ghost));
        meta.terminate(ghost);
    }

    /// @dev Idempotency is a refusal, not a no-op. A second pass would re-snapshot `lockedD`
    /// against a `D` the first pass moved, re-emit, and sweep whatever headroom had accrued --
    /// none of which canon has a row for. The flag is checked before every other requirement so
    /// the answer does not depend on what the ladder is doing at the time.
    function test_terminate_refusesASecondTermination() public {
        bytes32 id = _atTheDoor();
        meta.terminate(id);

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.AlreadyTerminated.selector, id));
        meta.terminate(id);
    }

    /*  the rate lock  */

    /// @dev The lock is `D = P_R + rho` (Definition 4, `:170`), not the oracle print. Canon's
    /// §10 prose says only "the last accepted rate" (`:848`), which reads like `O_R`; the
    /// quantity Step 2 settles the user claim at is `V_F(W_F) = W_F/D`, so `D` is what has to be
    /// captured. The third assertion is what makes this a real distinction rather than a naming
    /// preference: `O_R` and `D` are different numbers here, so an implementation that locked the
    /// print would fail it.
    function test_terminate_locksDAndNotTheOraclePrint() public {
        bytes32 id = _atTheDoor();
        uint256 d = meta.dMark(id);
        uint256 print = meta.oR(id);
        assertEq(d, meta.pR(id) + meta.rho(id), "not vacuous: D is the sum Definition 4 defines");
        assertTrue(d != print, "not vacuous: the print and the denominator really differ here");

        meta.terminate(id);

        assertEq(meta.currency(id).lockedD, d, "the lock is D, snapshotted before anything moved");
    }

    /// @dev THE LOCK IS EXACT BECAUSE THE CALL ITSELF IS RATE-PRESERVING, AND THAT IS MEASURED
    /// HERE RATHER THAN ASSUMED IN EITHER DIRECTION. Both legs preserve `D = P_R + rho`: the
    /// balanced pull does not touch `slot0`, so `rho` comes out bit-identical, and the exercise
    /// burns `r` R against exactly `r * P_R` F, so `(S_F - r P_R)/(S_R - r) = P_R` (Proposition
    /// 5). A live `dMark(id)` therefore still answers correctly the instant after termination.
    /// @dev WHICH IS WHY THE FIELD EXISTS FOR THE CLAIMS AND NOT FOR THE UNWIND. `pR(id)` divides
    /// by `rt.totalSupply()` and `V_F` divides by `D`; the payout rows that follow burn both
    /// supplies toward zero as holders collect, and the LAST claim would have no rate to settle
    /// at. Canon locks it for the stronger version of the same reason -- "the locked `V_F(W_F)`
    /// protects users even under total wrapper failure" (`:848`) -- so the rate a holder is paid
    /// at is fixed at termination and cannot be walked by anything that happens afterwards.
    function test_terminate_locksARateThatSurvivesTheCallUnchanged() public {
        bytes32 id = _atTheDoor();
        uint256 rhoBefore = meta.rho(id);
        uint256 dBefore = meta.dMark(id);

        meta.terminate(id);

        assertEq(meta.rho(id), rhoBefore, "the balanced pull preserved the price bit-identically");
        assertEq(meta.dMark(id), dBefore, "and the exercise preserved P_R, so D is unmoved");
        assertEq(meta.currency(id).lockedD, dBefore, "the lock is that same D, now fixed against every later burn");
    }

    /*  the unwind  */

    /// @dev Canon's Step 2 (`:862`) is a PROPORTIONAL removal, and `terminate` takes the whole
    /// position: the mark goes to zero and the two legs land in the parked books. The R-location
    /// invariant `S_R = X_R + Z_R` (`:150`) is asserted from outside the contract rather than
    /// trusting the P step inside it.
    /// @dev `pooled` IS DUST, NOT ZERO, AND THE MEASUREMENT IS THE POINT. v4 rounds a removal
    /// DOWN (`_pullVpamm`: "IT DELIVERS AT MOST `rWanted`, NEVER MORE"), so the last wei of each
    /// leg cannot be withdrawn. Measured at this fixture: 2 wei of R and 58 wei of F, against a
    /// 6-dp unit of 1e12 wei -- twelve orders below anything a bucket can represent, and still
    /// inside `Z_R`'s own term rather than a third R location.
    function test_terminate_emptiesThePositionAndKeepsTheRLocationInvariant() public {
        bytes32 id = _atTheDoor();
        assertGt(meta.navLP(id), 0, "not vacuous: there is a position to unwind");

        meta.terminate(id);

        MetaVifi.Currency memory c = meta.currency(id);
        uint256 pooled = c.rt.balanceOf(Addresses.POOL_MANAGER);
        assertEq(meta.navLP(id), 0, "the position mark is gone");
        assertEq(c.rt.totalSupply(), pooled + c.zR, "S_R = X_R + Z_R still, which the P step also asserts");
        assertLt(pooled, 1e12, "and what the pool kept is below one raw USDC unit of R");
        assertEq(meta.residualDepth(id), 0, "there is no removable depth left to take");
    }

    /// @dev The exercise leg, and the one quantity the arithmetic pins rather than chooses. After
    /// the pull `S_R = Z_R` and `Z_F = S_F - W_F` (`:148`), so a full exercise would need
    /// `Z_R * P_R = S_F` fiat against `Z_F = S_F - W_F` -- short by `W_F`. The exercisable R is
    /// `Z_F/P_R`, `requiredF` is `Z_F` to the wei, and the `W_F/P_R` of R left standing is the
    /// reserve against the senior claim.
    function test_terminate_exercisesOnlyTheProtocolsOwnParkedFiat() public {
        bytes32 id = _atTheDoor();
        MetaVifi.Currency memory before = meta.currency(id);
        uint256 pRBefore = meta.pR(id);
        uint256 sRBefore = before.rt.totalSupply();
        uint256 hubBefore = before.hU;
        uint256 sUBefore = before.sU;
        uint256 purseBefore = meta.cU(id);

        meta.terminate(id);

        MetaVifi.Currency memory c = meta.currency(id);
        assertLt(c.zF, 1e12, "Z_F is spent to under one raw unit: the fiat leg is what bound the exercise");
        // `W_F` is what the pool no longer holds and the protocol never parked -- the whole fiat
        // supply, post-exercise, less the dust.
        uint256 reserved = Math.mulDiv(c.ft.totalSupply(), 1e18, pRBefore);
        assertApproxEqAbs(c.zR, reserved, 1e6, "exactly W_F/P_R of R is reserved against the senior claim");
        assertLt(c.rt.totalSupply() - c.zR, 1e12, "and all of it is parked but the wei the pool could not pay out");
        assertLt(sRBefore - c.rt.totalSupply(), sRBefore, "not vacuous: R really was burned");
        // `S_U` is read as ONE movement, because the hub took the exercise and the partition
        // then swept both it and the purse. The identity is exact by `_headroom`'s own
        // definition: `S_U = C_U + S_R` before, `S_U = S_R` after, so the fall is the purse plus
        // the redemption supply that was exercised away. Both floors are taken separately --
        // floored together they read a unit lower, and that unit is `_headroom`'s documented
        // upward bias.
        assertEq(hubBefore, HUB_PUSH, "not vacuous: the hub already held the float leg before the exercise");
        assertEq(
            sUBefore - c.sU,
            purseBefore + sRBefore / 1e12 - c.rt.totalSupply() / 1e12,
            "S_U fell by the purse plus exactly the redemption supply that was exercised away"
        );
    }

    /// @dev Canon's no-naked-burn guard (`:407`): `Z_R` leaves only "by exercise-with-fiat
    /// (neutral) or termination cancellation". The exercise burns `r` R against exactly `r * P_R`
    /// F, so `(S_F - r P_R)/(S_R - r) = P_R` -- Proposition 5, and the reason a departing holder
    /// is not repriced on the way out.
    function test_terminate_doesNotRepriceTheRemainingHolders() public {
        bytes32 id = _atTheDoor();
        uint256 pRBefore = meta.pR(id);

        meta.terminate(id);

        assertApproxEqRel(meta.pR(id), pRBefore, 1e6, "P_R survives the exercise: the burn was not naked");
    }

    /*  the partition  */

    /// @dev THE MILESTONE'S GATE. Theorem 2's Step 1 (`:860`): "the buckets sum to exactly the
    /// claims". `E_U = S_U + Q_U + B_U + H_U` (`:147`) before the call equals what the three
    /// claims hold after it -- the Vault's share now in `A_U`, the rent still in `B_U`, and the
    /// escrow left standing at `S_R` against the user claim. Asserted EXACTLY: every 6-dp floor
    /// the exercise takes lands inside the headroom the partition then sweeps, so nothing is lost
    /// on the way.
    /// @dev THE SECOND ASSERTION IS WHAT MAKES THE FIRST A GATE RATHER THAN A TAUTOLOGY. Written
    /// with `S_R` read off `rt.totalSupply()` alone, the identity closes even against an
    /// implementation that wrote some OTHER number into `sU` -- the mutation
    /// `sU = V_F(W_F)` passes it, because the take is computed before the write. Reading the
    /// escrow the contract actually holds and THEN pinning it to `S_R` is what refuses that.
    function test_terminate_conservesTheEscrowIntoTheThreeClaims() public {
        bytes32 id = _atTheDoor();
        MetaVifi.Currency memory before = meta.currency(id);
        uint256 eBefore = before.sU + before.qU + before.bU + before.hU;
        uint256 floatBefore = meta.aU();

        uint256 take = meta.terminate(id);

        MetaVifi.Currency memory c = meta.currency(id);
        assertEq(meta.aU() - floatBefore, take, "the vault's take is what reached the float");
        assertEq(take + c.bU + c.sU, eBefore, "E_U = Delta A_U + B_U + S_U, exactly");
        assertEq(c.sU, c.rt.totalSupply() / 1e12, "and the escrow left standing IS S_R, which closes the identity");
    }

    /// @dev The partition's shape, term by term (`:848`): the Vault's share collapses through the
    /// hub to the float, and the rent and the user claim are held static. Every bucket named
    /// below is NON-EMPTY on entry -- the fixture charges a real `gamma`, splits it at
    /// `alpha = 0.6`, and pushes a float leg into the hub -- so each assertion can fail. `B_U` is
    /// the one that matters most: confiscating the rent into the vault's take inverts canon's
    /// Vault -> Beta -> Fiat seniority (`:429`), and it is the quietest thing this code could do.
    function test_terminate_collapsesTheVaultShareAndHoldsTheOthersStatic() public {
        bytes32 id = _atTheDoor();
        MetaVifi.Currency memory before = meta.currency(id);
        uint256 betaBefore = before.bU;
        assertGt(before.qU, 0, "not vacuous: there is alpha-share income to collapse");
        assertGt(before.hU, 0, "not vacuous: there is a hub to collapse");
        assertGt(betaBefore, 0, "not vacuous: there is rent that CAN be confiscated, so refusing it is a claim");

        meta.terminate(id);

        MetaVifi.Currency memory c = meta.currency(id);
        assertEq(c.qU, 0, "Q_U collapsed");
        assertEq(c.hU, 0, "H_U collapsed: the hub is the corridor, not a resting place");
        assertEq(c.bU, betaBefore, "B_U held static -- the rent awaits collection");
        assertEq(meta.cU(id), 0, "and the purse is empty, which is what S_U keeping S_R means");
    }

    /// @dev `sU` KEEPS `S_R` AND IS NOT SET TO `V_F(W_F)`, which is the quantity canon corrected
    /// in review (`:429`, "the senior `V_F(W_F)` and the spent `C_U` are never part of the
    /// absorbing quantity"). After the unwind Proposition 1's coverage gives `S_R = W_F/P_R`
    /// while `V_F(W_F) = W_F/D` with `D = P_R + rho > P_R` -- strictly smaller -- so writing it
    /// would leave `S_U < S_R`, i.e. `C_U < 0`, which `:72` does not admit.
    /// @dev THE SURPLUS IS NOT A LEAK, AND THIS IS WHERE THAT IS SHOWN RATHER THAN CLAIMED. The
    /// difference `S_R - V_F(W_F)` is exactly `V_R(Z_R)`, the mark canon says "cancels in the
    /// final partition" (`:862`) -- it releases as the user claims burn the R behind them. The
    /// last assertion is that identity, read off two independent computations.
    function test_terminate_leavesTheSurplusStandingAsTheParkedMark() public {
        bytes32 id = _atTheDoor();

        meta.terminate(id);

        MetaVifi.Currency memory c = meta.currency(id);
        uint256 sR = c.rt.totalSupply() / 1e12;
        assertEq(c.sU, sR, "S_U keeps exactly S_R, so C_U is zero and _headroom cannot revert");

        uint256 userClaim = Math.mulDiv(c.ft.totalSupply(), 1e18, c.lockedD) / 1e12; // V_F(W_F) at the lock
        assertLt(userClaim, sR, "V_F(W_F) < S_R because D > P_R: the obvious write would have gone negative");

        // V_R(Z_R) + V_F(Z_F), the parked mark, computed the way `_marks` computes it.
        uint256 d = meta.dMark(id);
        uint256 parked = (Math.mulDiv(c.zR, meta.rho(id), d) + Math.mulDiv(c.zF, 1e18, d)) / 1e12;
        assertApproxEqAbs(sR - userClaim, parked, 1, "the surplus IS V_R(Z_R), held for the claims to release");
    }

    /*  what termination must not move  */

    /// @dev Step 2 (`:862`) measured: "proportional pool removal preserves `k` and the price
    /// `rho`, so the in-pool legs realize their marked value with zero price impact". `navL()` is
    /// the vault's own share price, and across a call that moves 89,500 dollars of marks into
    /// the float it moves by ONE RAW UNIT -- nothing is invented or destroyed by the location
    /// change.
    /// @dev THAT UNIT IS THE EXERCISE'S 6-dp RESIDUE AND IT IS THE SAME ONE `removeDepth` AND
    /// `contraction` ALREADY BOOK. `S_R` falls by the full WAD `r` while `S_U` falls by `r`
    /// floored, so `C_U = S_U - S_R` rises by under one raw USDC unit -- `_headroom`'s documented
    /// upward bias, favour-the-protocol -- and the partition then sweeps it to the float where
    /// `navL()` counts it at par. Asserted as a bound WITH a direction rather than as an
    /// equality: a mark that FELL would be value realized below its mark, which is the failure
    /// Step 2 exists to rule out.
    function test_terminate_doesNotMoveTheVaultsSharePriceBeyondTheRounding() public {
        bytes32 id = _atTheDoor();
        uint256 navBefore = meta.navL();
        assertGt(navBefore, 0, "not vacuous: there is a share price to preserve");

        meta.terminate(id);

        assertGe(meta.navL(), navBefore, "navL never falls: the unwind realized AT mark, not below it");
        assertLe(meta.navL() - navBefore, 1, "and never rises past the one unit the 6-dp exercise floors");
    }

    /// @dev Canon's singleton bound `M_U <= value(AUM)` (`:154`), and the honest form of it at
    /// this door. The bound is VIOLATED before the call and stays violated after it, by exactly
    /// the same amount -- not because termination broke it, but because the impairment that
    /// opened the door has not been booked: `markYield` refuses, and a refusal unwinds. What
    /// termination owes is that it moves neither side, and that is what is asserted. The bound
    /// itself is asserted where it does hold, on the un-impaired state.
    function test_terminate_doesNotMoveEitherSideOfTheBackingBound() public {
        bytes32 id = _terminable();
        assertLe(_mU(id), _valueAum(), "M_U <= value(USDC) + value(AYC) before the impairment");

        _impairByResidual(_vaultClaim(id) + _capacity(id) + 1);
        uint256 mBefore = _mU(id);
        uint256 valueBefore = _valueAum();
        assertGt(mBefore, valueBefore, "not vacuous: the unbooked impairment really has opened a gap");

        meta.terminate(id);

        assertEq(_mU(id), mBefore, "M_U is unmoved: the float gained exactly what the escrows lost");
        assertEq(_valueAum(), valueBefore, "and value(AUM) is unmoved: nothing left the venue");
        assertEq(_mU(id) - _valueAum(), mBefore - valueBefore, "so the shortfall is neither widened nor closed");
    }

    /// @dev `_marks` and `navL()` read `rho(id)` and `dMark(id)` on EVERY registered currency, so
    /// a terminated VFE whose views reverted would brick the vault's share price protocol-wide.
    /// v4 keeps `sqrtPriceX96` in `slot0` after liquidity leaves -- `modifyLiquidity` does not
    /// touch it -- so the price survives the pool emptying. Pinned rather than assumed.
    function test_terminate_leavesEveryMarkReadableOnAnEmptiedPool() public {
        bytes32 id = _atTheDoor();
        uint256 rhoBefore = meta.rho(id);

        meta.terminate(id);

        assertEq(meta.rho(id), rhoBefore, "rho still reads, off slot0, unchanged by the removal");
        assertGt(meta.pR(id), 0, "P_R still reads: S_R did not go to zero");
        assertEq(meta.dMark(id), meta.pR(id) + meta.rho(id), "D still reads");
        assertEq(meta.cU(id), 0, "cU(id) does not revert: the headroom landed at zero, not below it");
        assertGt(meta.navL(), 0, "and navL() enumerates the terminated entry without reverting");
    }

    /*  the event  */

    /// @dev The event is read out of the logs rather than matched against a pre-built literal,
    /// because two of its four fields are quantities only the contract can compute: `W_F` needs
    /// `Y_F`, which no view exposes. So each field is checked against an independently derived
    /// value instead.
    /// @dev `wF` IS THE PRE-UNWIND SNAPSHOT AND IT IS WHAT CIRCULATES AFTERWARDS, to the wei the
    /// unwind's floor stranded in the pool -- measured at 57 here, against a 6-dp unit of 1e12.
    /// That is the property that makes it safe for a later task to read `W_F` off
    /// `ft.totalSupply()` rather than off a stored field.
    function test_terminate_emitsTheTerminationWithTheLockAndTheTake() public {
        bytes32 id = _atTheDoor();
        uint256 d = meta.dMark(id);

        vm.recordLogs();
        uint256 take = meta.terminate(id);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        bool seen;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(meta) || logs[i].topics[0] != TERMINATED_TOPIC) continue;
            seen = true;
            assertEq(logs[i].topics[1], id, "the id is indexed");
            (uint256 lockedD, uint256 wF, uint256 vaultTake) = abi.decode(logs[i].data, (uint256, uint256, uint256));
            assertEq(lockedD, d, "the event carries the lock");
            assertEq(vaultTake, take, "and the take the call returned");
            assertApproxEqAbs(wF, meta.currency(id).ft.totalSupply(), 1e6, "and W_F, which is what circulates after");
        }
        assertTrue(seen, "the termination was announced");
    }

    /// @dev HOW CLOSE THE EXERCISE'S SENIOR RESERVE ACTUALLY GETS TO ZERO, MEASURED. The reserve
    /// the fiat leg leaves is `(W_F + Y_F^dust)/P_R`, and the docblock's old claim that `W_F > 0`
    /// held structurally was FALSE: `contraction` burns the fiat a holder exits with, and canon
    /// says the fully-exited currency exists (`:406`). ONE ordinary full-`W_F` exit takes the
    /// circulating supply from `1.4e25` wei to `449,146` -- nine orders below the `2 * P_R` at
    /// which the pool's undrawn R would outweigh it -- and the reserve with it, from `1.05e22`
    /// wei of R at genesis to `336`. Twenty orders of magnitude, through the public surface, in
    /// one call.
    /// @dev IT DOES NOT CROSS, AND THAT IS REPORTED RATHER THAN ASSERTED AWAY. At 336 wei the
    /// fiat leg still binds, so the `min` in `terminate` is not exercised by any state reachable
    /// here. It is kept because what remains is not a reserve any more -- it is the residue of
    /// three separate floors (the pull's two legs and `P_R`'s own), and nothing in this contract
    /// establishes its sign. AGENTS.md section 11 admits a guard when "a call can plausibly
    /// succeed while violating it"; a margin of 336 wei out of `4e22` is that, not a fabricated
    /// state.
    /// @dev IT TAKES TWO CURRENCIES TO GET THIS FAR, and the reason is the guard rather than the
    /// arithmetic -- see `test_terminate_refusesADrainedVfeThatIsAloneInTheRegistry` for the
    /// other half of the same measurement.
    function test_terminate_closesACurrencyWhoseCirculatingFiatIsAllButGone() public {
        bytes32 drained = _openCurrency(ZETA_HALF, "vWFX");
        MetaVifi.Currency memory a = meta.currency(drained);
        uint256 reserveAtGenesis = Math.mulDiv(a.ft.balanceOf(issuer), 1e18, meta.pR(drained));
        assertGt(reserveAtGenesis, 1e22, "not vacuous: the senior reserve starts at W_F/P_R, ten thousand R");

        _contraction(drained, issuer, a.ft.balanceOf(issuer), issuer);
        uint256 wF = a.ft.balanceOf(issuer);
        assertLt(wF, 2 * meta.pR(drained), "one ordinary exit put W_F under the pool dust's own worth in fiat");
        assertGt(wF, 0, "and it is a real state, not a contrived zero");

        // The second VFE is what lets `unmet` outgrow a drained currency's whole capacity.
        bytes32 healthy = _openCurrency(ZETA_HALF, "vNGN");
        _seed(healthy);
        _mintWithFee(healthy, MINT_IN);
        meta.deployIdle(IERC20(Addresses.USDC).balanceOf(address(meta)));
        _repriceVenue(0); // the venue is a total loss, so backing is nothing at all

        meta.terminate(drained);

        MetaVifi.Currency memory c = meta.currency(drained);
        assertGt(c.zR, 0, "the fiat leg still binds -- the min branch is NOT reached even here");
        assertLt(c.zR, 1e6, "but the senior reserve is now wei, not the 1e22 it stood at before the exit");
        assertLt(c.zF, 1e6, "and the parked fiat is spent to wei, which is the fiat leg binding");
        assertGt(c.rt.totalSupply(), 0, "S_R is not zero, so pR(id) still reads rather than dividing by it");
        assertEq(c.sU, c.rt.totalSupply() / 1e12, "S_U keeps S_R, so cU(id) reads rather than reverting");
        assertEq(meta.cU(drained), 0, "and the purse landed on zero");
        assertGt(meta.navL(), 0, "navL() still enumerates the terminated entry");
        assertGt(meta.dMark(drained), 0, "and D still reads on both supplies");
    }

    /// @dev The one-currency half of the measurement above, asserted rather than asserted-about:
    /// a drained VFE alone in the registry is REFUSED, because `x(W_F) -> 0` makes its liquid
    /// capacity the whole redemption supply and nothing else is left to push `unmet` past it.
    /// That is canon's own boundary doing the right thing -- "P8 drains `X_R` flat" (`:406`), so
    /// `removeDepth` can raise everything termination would and the venue is not the instrument.
    function test_terminate_refusesADrainedVfeThatIsAloneInTheRegistry() public {
        bytes32 drained = _openCurrency(ZETA_HALF, "vWFX");
        MetaVifi.Currency memory a = meta.currency(drained);
        _contraction(drained, issuer, a.ft.balanceOf(issuer), issuer);
        meta.deployIdle(IERC20(Addresses.USDC).balanceOf(address(meta)));
        _repriceVenue(0);

        uint256 capacity = _capacity(drained);
        uint256 unmet = _mU(drained) - _valueAum() - _vaultClaim(drained);
        assertEq(unmet, meta.currency(drained).rt.totalSupply() / 1e12, "unmet is bounded by this VFE's own S_R");
        assertGe(capacity, unmet, "and its capacity covers that, because x(W_F) has collapsed to nothing");

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.LiquidCapacityCovers.selector, capacity, unmet));
        meta.terminate(drained);
    }
}
