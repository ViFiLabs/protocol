// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {aycValueOf, deployableIdleOf, idleFloorOf} from "test/utils/AycViews.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {BackingBound} from "./BackingBound.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {AYC_GAIN_BPS, AYC_GAIN_ELAPSED_CAP, AYC_GAIN_YEAR} from "src/lib/AycLib.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Vm} from "@forge-std/Vm.sol";
import {BaseCustomAccounting} from "@uniswap-hooks/src/base/BaseCustomAccounting.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";
import {Position} from "v4-core/src/libraries/Position.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;
using CoreStateLib for MetaVifiHarness;

/// @notice Canon's Theorem 2 (`core-maths.md:856`) through the third of its three doors, the
/// mandatory collateral-driven stage of the loss ladder (`:429`). `terminate` locks the rate at
/// `D`, unwinds the WHOLE vpAMM position balanced, exercises the protocol's own parked fiat,
/// cancels what is left of the parked books, and partitions the escrow into its three claims --
/// the Vault's share collapsing through the hub to the float, `B_U` and the user claim held static
/// (`:848`). The user claim is `ceil(W_F / lockedD)`; the parked mark `V_R(Z_R)` leaves with the
/// Vault's share at the touch (ruling 2026-10-08), and a claim moves nothing of the vault's.
/// @dev THE REAL GATE IS THE CONSERVATION IDENTITY, and it holds EXACTLY here rather
/// than modulo flooring: `E_U` before equals `Delta A_U + B_U + S_U` after, to the raw unit. That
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
/// headroom-agnostic -- the escrow keeps the user claim and the Vault takes the rest -- so both ends of
/// that range are worth one test each: with a purse, and with none. Definition 10 admits the
/// second, `S_R = (1-zeta)Delta^gen_U` at `zeta = 0` giving `RR = 1` and `C_U = 0` from birth.
/// @notice The flash-read attack harness: one v4 lock, a large fiat sale through the VARQ pool, the rule door
/// (`VifiKeeper.enforceTermination`, permissionless) called from INSIDE that lock, and the unwind -
/// all before the lock closes. Holds no role and needs almost no capital, because flash accounting
/// means the notional is borrowed and returned inside the transaction; the attacker pays only the
/// round trip's spread.
/// @dev THE SALE GOES THROUGH THE VARQ POOL because the vpAMM door (D108) refuses a direct swap of
/// the vpAMM. A contraction is the core swapping the fiat into the vpAMM for the attacker, so the
/// same sale is still one swap away, and the unwind is the matching expansion.
/// @dev The momentary read was the whole attack while theta divided by the circulating fiat: the sale
/// lifted theta for the length of the transaction, and the door cleared a standing breach record. Theta
/// is now the ssAMM pool's invariant over its genesis value, which a VARQ sale cannot move, so the sale
/// lifts nothing. The keeper opens a fresh lock for the door, and `PoolManager.unlock` refuses to nest
/// (D114), which still refuses the door inside another lock.
contract ThetaLockProbe is IUnlockCallback {
    using SafeERC20 for IERC20;
    using TransientStateLibrary for IPoolManager;

    IPoolManager internal immutable poolManager;
    MetaVifi internal immutable meta;
    VifiKeeper internal immutable keeper;
    bytes32 internal immutable ccy;

    uint256 internal thetaUnderLock;
    bool internal doorRefused;
    bytes internal refusal;

    constructor(MetaVifi meta_, VifiKeeper keeper_, bytes32 ccy_) {
        meta = meta_;
        keeper = keeper_;
        ccy = ccy_;
        poolManager = IPoolManager(address(meta_.poolManager()));
    }

    /// @param notional Fiat sold in before the read. The unwind returns it, so this is size rather
    /// than capital.
    /// @return theta The theta the door would have read after the sale.
    /// @return refused True when the door refused the mid-lock call.
    /// @return reason The door's revert data.
    function run(uint256 notional) external returns (uint256 theta, bool refused, bytes memory reason) {
        poolManager.unlock(abi.encode(notional));
        return (thetaUnderLock, doorRefused, refusal);
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(poolManager));
        uint256 notional = abi.decode(data, (uint256));

        DataTypes.Currency memory c = meta.currency(ccy);
        PoolKey memory key = c.varqKey;
        bool ftIsCurrency0 = V4Currency.unwrap(key.currency0) == address(c.ft);
        V4Currency usdcLeg = ftIsCurrency0 ? key.currency1 : key.currency0;

        // 1. THE PUSH. Selling fiat in through the VARQ pool is a contraction: the core swaps it
        //    into the vpAMM and burns it. The vpAMM door (D108) admits only the core, so this is the
        //    attacker's way in.
        poolManager.swap(
            key,
            SwapParams({
                zeroForOne: ftIsCurrency0,
                amountSpecified: -int256(notional),
                sqrtPriceLimitX96: ftIsCurrency0 ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        uint256 redeemed = uint256(poolManager.currencyDelta(address(this), usdcLeg));

        // 2. THE READ AND THE DOOR, mid-lock, which is what the guard refuses.
        thetaUnderLock = meta.theta(ccy);
        try keeper.enforceTermination(ccy) returns (DataTypes.ThetaOutcome, uint256) {
            doorRefused = false;
        } catch (bytes memory reason) {
            doorRefused = true;
            refusal = reason;
        }

        // 3. THE UNWIND, before the lock closes: the dollars go back in as an expansion, and the
        //    fiat it mints repays most of the notional. The attacker pays the round trip's spread.
        poolManager.swap(
            key,
            SwapParams({
                zeroForOne: !ftIsCurrency0,
                amountSpecified: -int256(redeemed),
                sqrtPriceLimitX96: !ftIsCurrency0 ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );

        _settle(key.currency0);
        _settle(key.currency1);
        _take(key.currency0);
        _take(key.currency1);
        return "";
    }

    function _settle(V4Currency leg) internal {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed >= 0) return;
        // forge-lint: disable-next-line(unsafe-typecast) , the early return leaves owed strictly negative
        uint256 amt = uint256(-owed);
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), amt);
        poolManager.settle();
    }

    function _take(V4Currency leg) internal {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed <= 0) return;
        // forge-lint: disable-next-line(unsafe-typecast) , the early return leaves owed strictly positive
        poolManager.take(leg, address(this), uint256(owed));
    }
}

/// @dev THE CROSS-LOCK STRADDLE. The same push and unwind as `ThetaLockProbe`, but each leg runs in
/// its OWN lock and the door is called between them, outside any lock, so the keeper's fresh lock
/// opens cleanly and the nesting refusal never fires. One transaction, three locks.
/// @dev `varq` moves one currency and reads another, so a single harness also proves the breach
/// clock is per currency: a swap on one venue says nothing about another venue's theta.
contract ThetaStraddle is IUnlockCallback {
    using SafeERC20 for IERC20;

    IPoolManager internal immutable poolManager;
    MetaVifi internal immutable meta;
    VifiKeeper internal immutable keeper;
    TestSwapper internal immutable router;

    constructor(MetaVifi meta_, VifiKeeper keeper_, TestSwapper router_) {
        meta = meta_;
        keeper = keeper_;
        router = router_;
        poolManager = IPoolManager(address(meta_.poolManager()));
    }

    /// @notice Sells `ftIn` fiat into `moved`'s VARQ pool, calls the door on `read`, then buys the
    /// fiat back with every dollar the sale redeemed.
    /// @return thetaRead `read`'s theta as the door saw it, between the two swaps.
    /// @return outcome The door's answer.
    function varq(bytes32 moved, bytes32 read, uint256 ftIn)
        external
        returns (uint256 thetaRead, DataTypes.ThetaOutcome outcome)
    {
        IERC20(address(meta.currency(moved).ft)).safeTransfer(address(router), ftIn);
        uint256 usdcOut = router.contract_(moved, -int256(ftIn), address(this));

        thetaRead = meta.theta(read);
        (outcome,) = keeper.enforceTermination(read);

        meta.usdc().safeTransfer(address(router), usdcOut);
        router.expand(moved, -int256(usdcOut), address(this));
    }

    /// @notice Sells `amountIn` of rwaFiat (`rwaIn`) or of fiat into `id`'s ssAMM book in one lock.
    /// No VARQ door is touched, so only the hook can move the clock.
    /// @return out The other leg, paid to this contract.
    function ssamm(bytes32 id, bool rwaIn, uint256 amountIn) external returns (uint256 out) {
        out = abi.decode(poolManager.unlock(abi.encode(id, rwaIn, amountIn)), (uint256));
    }

    /// @notice A Guarantor deposit, then the door.
    function liquidity(bytes32 id, uint256 ftAmount, uint256 fiatAmount)
        external
        returns (DataTypes.ThetaOutcome outcome)
    {
        DataTypes.Currency memory c = meta.currency(id);
        IERC20(address(c.ft)).forceApprove(address(keeper), ftAmount);
        IERC20(c.rwaFiat).forceApprove(address(keeper), fiatAmount);
        keeper.addLiquidity(id, ftAmount, fiatAmount, 0);
        (outcome,) = keeper.enforceTermination(id);
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(poolManager));
        (bytes32 id, bool rwaIn, uint256 amountIn) = abi.decode(data, (bytes32, bool, uint256));
        DataTypes.Currency memory c = meta.currency(id);
        (address tokenIn, address tokenOut) = rwaIn ? (c.rwaFiat, address(c.ft)) : (address(c.ft), c.rwaFiat);
        bool zeroForOne = V4Currency.unwrap(c.ssammKey.currency0) == tokenIn;

        poolManager.sync(V4Currency.wrap(tokenIn));
        IERC20(tokenIn).safeTransfer(address(poolManager), amountIn);
        poolManager.settle();
        BalanceDelta d = poolManager.swap(
            c.ssammKey,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        int128 got = zeroForOne ? d.amount1() : d.amount0();
        // forge-lint: disable-next-line(unsafe-typecast) , an exact-in swap's output leg is positive
        uint256 out = uint256(uint128(got));
        poolManager.take(V4Currency.wrap(tokenOut), address(this), out);
        return abi.encode(out);
    }
}

/// @dev The audit report's flash-loan closer as only a Guarantor can run it now: a holder of most of the
/// book whose pending withdrawal has matured withdraws it and runs the rule door in one call, and can put
/// the same tokens back in that call. Each step opens its own lock, so no nesting refusal stops it.
contract GuarantorFlashDipper {
    using SafeERC20 for IERC20;

    MetaVifi internal immutable meta;
    VifiKeeper internal immutable keeper;

    constructor(MetaVifi meta_, VifiKeeper keeper_) {
        meta = meta_;
        keeper = keeper_;
    }

    /// @notice Deposits both legs and asks to withdraw every share, which starts the cooldown.
    function depositAndRequest(bytes32 id, uint256 ftAmount, uint256 fiatAmount) external {
        _deposit(id, ftAmount, fiatAmount);
        uint256 held = ssAMMHook(address(meta.currency(id).ssammKey.hooks)).shares(address(this));
        keeper.requestRemoveLiquidity(id, held);
    }

    /// @return thetaRead The theta the door read, after the withdrawal.
    /// @return outcome The door's answer.
    function dipAndEnforce(bytes32 id) external returns (uint256 thetaRead, DataTypes.ThetaOutcome outcome) {
        (thetaRead, outcome,,) = _dipAndEnforce(id);
    }

    /// @notice The same, with the tokens put back before the call ends
    function dipEnforceAndRestore(bytes32 id) external returns (uint256 thetaRead, DataTypes.ThetaOutcome outcome) {
        uint256 ftOut;
        uint256 fiatOut;
        (thetaRead, outcome, ftOut, fiatOut) = _dipAndEnforce(id);
        _deposit(id, ftOut, fiatOut);
    }

    function _dipAndEnforce(bytes32 id)
        internal
        returns (uint256 thetaRead, DataTypes.ThetaOutcome outcome, uint256 ftOut, uint256 fiatOut)
    {
        (ftOut, fiatOut) = keeper.removeLiquidity(id, 0, 0);
        thetaRead = meta.theta(id);
        (outcome,) = keeper.enforceTermination(id);
    }

    function _deposit(bytes32 id, uint256 ftAmount, uint256 fiatAmount) internal {
        DataTypes.Currency memory c = meta.currency(id);
        IERC20(address(c.ft)).forceApprove(address(keeper), ftAmount);
        IERC20(c.rwaFiat).forceApprove(address(keeper), fiatAmount);
        keeper.addLiquidity(id, ftAmount, fiatAmount, 0);
    }
}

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

    /// @dev Two more entry volumes, deliberately unequal to `MINT_IN` and to each other, for the
    /// multi-currency fixtures below. The `∝ E_U` spread (`:429`) is only DISTINGUISHABLE from an
    /// even split or a bucket-weighted one when the escrows it weights by actually differ, and
    /// the provisions are all `PROVISION` -- so the mint is what has to separate them.
    uint256 internal constant MINT_IN_2 = 4_000e6;
    uint256 internal constant MINT_IN_3 = 25_000e6;

    /// @dev Canon's float leg `A_U -> H_U` (`:417`), run once per genesis so the hub is non-empty
    /// on ENTRY. `registerCurrency` ends on the P6 row that moves the whole buffer to headroom
    /// (`core-maths.md:566`), so genesis publishes `H_U = 0` -- and "H_U collapsed" against a hub
    /// that was empty before the call would only be testing what the exercise credited, not what
    /// the partition swept.
    uint256 internal constant HUB_PUSH = 400e6;

    /// @dev Float ABOVE the provision, so `A_U` is non-empty after genesis. Two reasons, and
    /// neither is decoration. `deployIdle` books the venue's round-trip friction against the
    /// float (`MetaVifi._bookFriction`) and reverts `Core__FrictionExceedsFloat` at `A_U = 0`; and
    /// `A_U` is the first stage of the Vault claim, so a guard tested against an empty float
    /// could not tell "the claim was exceeded" from "there was no claim".
    /// @dev THE PAD ALSO HAS TO CLEAR THE BUFFER FLOOR. `deployableFloat()` holds back
    /// `navL() / 100`, and at genesis `navL()` is `PROVISION + PAD`, so a pad under
    /// `PROVISION / 99` leaves the genesis short of its own provision by a hair and it reverts
    /// `Core__DrawExceedsMax`. `PROVISION / 50` is twice the floor: comfortably clear, still small
    /// enough that `A_U` after genesis stays a rounding-scale number rather than a second float.
    uint256 internal constant PAD = PROVISION / 50;

    /// @dev Canon's `zeta`. `HALF` is `Impairment.t.sol`'s and every other suite's, and the
    /// genesis this suite is built on -- a real currency carries a buffer, so the purse the
    /// partition sweeps is non-empty. `NONE` is the other end of the same range, kept as a
    /// second case so the partition is shown correct with no purse at all. See the file header.
    uint256 internal constant ZETA_HALF = 0.5e18;
    uint256 internal constant ZETA_NONE = 0;

    /// @dev The margin past the WHOLE live registry's gauge that every multi-currency fixture
    /// below impairs to, and it is not decoration. Canon's stage-3b predicate compares each VFE's
    /// APPORTIONED share against its own capacity, and the apportionment is proportional to that
    /// same capacity -- so one unit past a single entry's gauge opens nothing once siblings share
    /// the registry, and the demand has to exceed what all of them together could raise. Sized to
    /// `Realization.t.sol`'s SHORTFALL, and CLEAR OF the margin `mulDiv`'s floor opens: a demand
    /// only just past `total` can leave a small entry's share floored back onto its own cap while
    /// a large sibling is past its, so the registry-wide reading holds in R but not in Z.
    uint256 internal constant SHORTFALL = 5_000e6;
    // Round trips through the VARQ pool that build a rent book larger than the cut a close makes at the
    // exit-value ceiling. A round trip pays the fee twice and leaves the circulating fiat where it was
    uint256 internal constant RENT_ACCRUALS = 10;

    /// @dev I_R at the pinned block, derived off-chain from the feed's raw answer exactly as
    /// every other suite derives it: O_R = 1e26 / 75018, I_R = O_R / 20.
    uint256 internal constant PREMIUM = 66650670505745287797;

    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    /// @dev The `Terminated` topic, hashed from the signature rather than read off the contract:
    /// a test that asked the contract under test for the selector it is being checked against
    /// would agree with it however wrong it was.
    bytes32 internal constant TERMINATED_TOPIC = keccak256("Terminated(bytes32,uint256,uint256,uint256)");

    /// @dev The `Claimed` topic, hashed from the signature for `TERMINATED_TOPIC`'s reason.
    bytes32 internal constant CLAIMED_TOPIC = keccak256("Claimed(bytes32,address,uint256,uint256,uint256)");

    /// @dev What a full collection leaves in a closed escrow, raw USDC units: the one unit the
    /// touch's ceiling on the user claim can add, plus one floor per claim (two claimants collect
    /// in every fixture that drives a currency to the end). The protocol's own fiat dust -- the
    /// wei the unwind stranded, the ssAMM's dead-share slice -- is worth far under one unit.
    uint256 internal constant CLAIM_DUST = 3;

    MetaVifiHarness internal meta;
    ViFiLens internal lens;
    ERC4626Adapter internal adapter;
    ViFiFactory internal factory;
    TestSwapper internal router;
    ssAMMHook internal hook;
    address internal rateSource;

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
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        // last, so the fixture deploys every other contract at the address it did before the lens existed
        lens = _deployLens(meta);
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
    function _genesis(uint256 buffer, string memory currencyName) internal returns (bytes32 id) {
        id = _fundedCurrency(buffer, currencyName, MINT_IN);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));

        DataTypes.Currency memory c = meta.currency(id);
        assertGt(c.qU, 0, "not vacuous: Q_U is a real bucket for the partition to collapse");
        assertGt(c.bU, 0, "not vacuous: B_U is a real bucket for the partition to leave alone");
        assertEq(c.hU, HUB_PUSH, "not vacuous: H_U is non-empty BEFORE the call, not just during it");
        // The venue deposit can lower the NAV by one USDC unit, and the floor is a hundredth of it, so the floor
        // read now can sit one unit under the idle dollars the deposit left. Idle never sits under the floor.
        assertGe(_idle(), idleFloorOf(meta), "the buffer floor is never deployed");
        assertLe(_idle(), idleFloorOf(meta) + 1, "only the buffer floor is idle, so the loss IS the residual");
        assertEq(_mU(id), meta.aycMarked(address(adapter)) + _idle(), "M_U == the watermark plus the idle floor");
        assertGt(meta.aU(), 0, "not vacuous: A_U is non-empty, so the first stage of the claim is real");
    }

    /// @dev ONE currency with every stage of the Vault claim funded, and NOTHING deployed to the
    /// venue -- `Impairment.t.sol`'s `_fixtureWithEveryStageFunded` broken out per currency, so a
    /// registry of two or three is assembled from the same four calls the one-currency fixture
    /// makes rather than from a second recipe. The deploy is the caller's because it is the step
    /// that has to happen ONCE, after the last currency, or the books are not tight.
    function _fundedCurrency(uint256 buffer, string memory currencyName, uint256 mintIn) internal returns (bytes32 id) {
        id = _openCurrency(buffer, currencyName);
        _mintWithFee(id, mintIn); // and only now do Q_U and B_U carry anything
        meta.pushToHub(id, HUB_PUSH); // canon's float leg; genesis leaves H_U at zero
    }

    /// @dev Genesis alone: no fee-bearing entry, no hub push. The Guarantor seed is part of
    /// genesis now (D116); the tests that need `W_F` in the Issuer's hands walk it out through
    /// `_exitGenesisBook`.
    function _openCurrency(uint256 buffer, string memory currencyName) internal returns (bytes32 id) {
        return _openCurrency(buffer, currencyName, THETA_MIN);
    }

    /// @dev The same, at a chosen theta floor. Parameterised because the floor is PER-VFE: two
    /// currencies in one registry may hold different promises, and a helper that hard-coded one
    /// could not express the thing this milestone moved out of the contract.
    function _openCurrency(uint256 buffer, string memory currencyName, uint256 thetaMin) internal returns (bytes32 id) {
        _fillFloat(PROVISION + PAD);
        hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: _rateSourceFor(currencyName, rateSource),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: buffer,
                gamma: GAMMA_30BPS,
                thetaMin: thetaMin,
                alphaBps: ALPHA_60PCT,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev A SECOND GUARANTOR, deposited the only way a real one can: through `VifiKeeper`, which
    /// moves both legs onto the core and deposits them inside its lock (D115). The Issuer is the
    /// first Guarantor by construction (`createCurrency` seeds it the whole genesis book, D116), so
    /// this is what makes a share SET rather than a single holder, which is the only shape a
    /// per-share accumulator can be wrong in.
    uint256 internal lastAddGas;

    function _addGuarantor(bytes32 id, address who, uint256 ftAmount) internal returns (uint256 minted) {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 fiatAmount = ftAmount / 1e12;

        deal(address(c.ft), who, ftAmount);
        fundCNGN(who, fiatAmount);
        uint256 held = ssAMMHook(address(c.ssammKey.hooks)).shares(who);

        vm.startPrank(who);
        IERC20(address(c.ft)).approve(address(keeper), ftAmount);
        IERC20(Addresses.CNGN).approve(address(keeper), fiatAmount);
        uint256 gasBefore = gasleft();
        keeper.addLiquidity(id, ftAmount, fiatAmount, 1);
        lastAddGas = gasBefore - gasleft();
        vm.stopPrank();

        minted = ssAMMHook(address(c.ssammKey.hooks)).shares(who) - held;
        assertGt(minted, 0, "the deposit minted no shares");
    }

    /// @dev Rent, accrued the only way the protocol accrues it: a fee-bearing mint, whose beta share
    /// books to `B_U` and to the accumulator in the same statement.
    function _accrueRent(bytes32 id, uint256 usdcIn) internal {
        _expansion(id, usdcIn, makeAddr("feePayer"));
    }

    /// @dev `Contraction.t.sol`'s `_expansion`: drives the mint through the swapper, so a
    /// HOLDER ends up with vFiat in their own hands. The claim tests need that and nothing else in
    /// this suite produces it. Genesis seeds the Issuer's whole `W_F` into the G-book, and
    /// `_mintWithFee` mints into the PARKED books, which are the protocol's own.
    function _expansion(bytes32 id, uint256 usdcIn, address to) internal returns (uint256 ftOut) {
        fundUSDC(address(router), usdcIn);
        ftOut = router.expansion(id, usdcIn, to);
    }

    /// @dev A CLOSED currency with a real holder standing outside it, which is the only state a
    /// senior claim means anything in. The mint happens while the venue is live -- that is the only
    /// door that issues fiat to anyone -- and the close follows, so the holder's position is exactly
    /// what canon leaves "static awaiting collection".
    function _terminatedWithHolder() internal returns (bytes32 id, address holder, uint256 fiat) {
        holder = makeAddr("holder");
        id = _terminable();
        fiat = _expansion(id, MINT_IN, holder);
        assertGt(fiat, 0, "not vacuous: the holder really is owed something");

        _declare(id);
        assertTrue(meta.currency(id).terminated, "and the venue it is owed by is closed");
    }

    /// @dev `Contraction.t.sol`'s `_contraction`: moves the holder's fiat onto the swapper, which
    /// pays it through the callback inside its lock.
    function _contraction(bytes32 id, address holder, uint256 exitF, address to) internal returns (uint256 usdcOut) {
        DataTypes.Currency memory c = meta.currency(id);
        vm.prank(holder);
        IERC20(address(c.ft)).transfer(address(router), exitF);
        usdcOut = router.contraction(id, exitF, to);
    }

    /// @dev The VARQ mint leg with `gamma` charged, which is what books `Q_U` and `B_U`. The
    /// minted legs land in the PARKED books rather than the pool, so `X_R` and `rho` are
    /// untouched and only `Z_R`, `Z_F` and `S_U` move.
    function _mintWithFee(bytes32 id, uint256 usdcIn) internal {
        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).transfer(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
    }

    /// @dev The suite's genesis: canon's Definition 10 at `zeta = 0.5`, so the entry arrives with
    /// `C_U = zeta * Delta^gen_U` and `H_U = 0` -- the P6 row at the end of `registerCurrency`
    /// moves the whole buffer to headroom. The purse being non-empty is what gives every
    /// partition assertion below something that can fail.
    function _terminable() internal returns (bytes32 id) {
        id = _genesis(ZETA_HALF, "NGN");
        assertEq(_cU(meta, id), PROVISION / 2, "Definition 10: C_U = zeta * Delta^gen_U at genesis");
        assertGt(meta.currency(id).hU, 0, "and the hub carries the float leg the fixture pushed");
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

    function _ids(bytes32 a, bytes32 b, bytes32 c) internal pure returns (bytes32[] memory ids) {
        ids = new bytes32[](3);
        ids[0] = a;
        ids[1] = b;
        ids[2] = c;
    }

    /// @dev Canon's `E_U = S_U + Q_U + B_U + H_U` (`:147`) for one entry -- the weight the
    /// `∝ E_U` spread divides by, and `Impairment.t.sol`'s `_escrowOf` verbatim. Read off the
    /// four fields rather than off any contract helper: a test that asked the contract for the
    /// sum it is checking would agree with it however wrong it was.
    function _escrowOf(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return c.sU + c.qU + c.bU + c.hU;
    }

    function _mU(bytes32 id) internal view returns (uint256) {
        return _mU(_ids(id));
    }

    /// @dev The bound's left side over a registry of several, and the terminated entry is IN it:
    /// `BackingBound.mU` sums the four-term escrow of every id it is handed, which is exactly
    /// what `M_U` asks (`:154`) -- whether custody holds the dollars behind every booked claim,
    /// closed venues included.
    function _mU(bytes32[] memory ids) internal view returns (uint256) {
        return BackingBound.mU(meta, ids);
    }

    function _valueAum() internal view returns (uint256) {
        return BackingBound.valueAum(meta);
    }

    /// @dev Everything canon's stage 2 can reach, `A_U + Sum (H_U + Q_U + C_U)` (`:429`) -- the
    /// number `markYield` reports as `vaultClaim` and the number `terminate`'s first guard half
    /// compares the residual against. `B_U` is NOT in it: Beta is stage 4 and cannot precede
    /// stage 3.
    function _vaultClaim(bytes32 id) internal view returns (uint256) {
        return _vaultClaim(_ids(id));
    }

    /// @dev The same claim over a registry of several, which is what `terminate`'s guard and
    /// `markYield`'s refusal both actually read: `_vaultClaimTotal` enumerates every LIVE entry. A
    /// closed one contributes nothing: its Vault share left for the float at the touch, and what its
    /// escrow holds is the user claim, which the purse identity would misread as headroom.
    function _vaultClaim(bytes32[] memory ids) internal view returns (uint256 total) {
        total = meta.aU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (c.terminated) continue;
            total += c.hU + c.qU + _cU(meta, ids[i]);
        }
    }

    /// @dev Canon's effective gauge `z* + r*` (`:774`) as `terminate` now reads it -- the view
    /// the contract publishes, not a second copy of its arithmetic. `Realization.t.sol` proves
    /// the formula term by term against a hand-derived literal; here it is the number that sizes
    /// an impairment, and asking the contract for it is what stops this suite's door and that
    /// suite's gauge drifting apart.
    function _capacity(bytes32 id) internal view returns (uint256) {
        return lens.liquidCapacity(id);
    }

    /// @dev The SAME gauge over the whole live registry, which is what the pro-rata predicate
    /// actually turns on: while `unmet` stays under this total no entry is asked past its own
    /// capacity, so a residual one unit past a SINGLE entry's gauge opens no door once that entry
    /// has live siblings. That is why the multi-currency fixtures below size their impairment off
    /// this and the one-currency ones off `_capacity`.
    function _capacityTotal() internal view returns (uint256) {
        return lens.liquidCapacityTotal();
    }

    /// @dev The superseded capacity, `ceil((S^res_R + Z_R)/1e12)`, kept for the ONE test that pins
    /// boundary this door used to refuse at. It over-states canon's gauge on two counts -- `r*`
    /// is the parked-fiat budget and not Definition 8's `S^res_R`, and this division ceils where
    /// the gauge floors -- so it is the figure a termination canon requires was refused at.
    function _supersededGauge(bytes32 id) internal view returns (uint256) {
        return Math.ceilDiv(meta.residualDepth(id) + meta.currency(id).zR, 1e12);
    }

    /// @dev The vault draws the idle buffer floor back, so the venue is the only backing left. The floor binds
    /// a deployment, not a draw.
    function _drawIdle() internal {
        uint256 idle = _idle();
        vm.prank(lp);
        meta.drawFloat(idle);
        assertEq(_idle(), 0, "nothing is idle");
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
        _repriceVenue(aycValueOf(meta) - residual);
    }

    /// @dev THE SAME REPRICE, SIZED AGAINST `M_U` DIRECTLY, because `_impairByResidual` above
    /// cannot be used once the registry holds more than the one currency it was written for: it
    /// leans on `M_U == aycValue()`, which the tight single-currency books give it and a second
    /// entry (or a first impairment already standing) does not. `residual` is canon's own
    /// `M_U - value(AUM)` (`:429`) either way, and the mechanism is one `previewRedeem` mock in
    /// both -- a second way to impair would be a second thing to keep true.
    function _impairTo(uint256 residual, bytes32[] memory ids) internal {
        _repriceVenue(BackingBound.mU(meta, ids) - _idle() - residual);
    }

    /// @dev The loss past which the core closes a currency: the unreserved float plus the live
    /// currencies' equity at exit value, read off `nav()`. A loss the Vault claim and the liquid
    /// capacity cover sits inside it, and so does one that only the equity covers, which the raise
    /// raises what it can of and leaves pending.
    function _closeCeiling() internal view returns (uint256) {
        return meta.nav() / 1e12 - meta.aResU();
    }

    /// @dev The one state every happy-path test below starts from: the residual is one raw unit
    /// past the loss the exit-value equity covers, so the door is exercised at its own boundary
    /// rather than by a loss so large that any reading of it would have opened it.
    function _atTheDoor() internal returns (bytes32 id) {
        id = _terminable();
        _impairByResidual(_closeCeiling() + 1);
    }

    /// @notice The fiat-location P step at the termination door: the unwind credits the
    /// pulled fiat to `zF` and burns the exercise out of it, so it refuses to close the currency
    /// while the core holds less fiat than `Z_F` books.
    /// @dev Production change this catches: `terminate` writing `zF` without the shared P step.
    /// @dev Driven through `declareTermination`, which reaches the unwind with no depth removal
    /// ahead of it; `realizeForLoss` would trip `_removeDepth`'s copy of the check first.
    function test_terminate_revertsWhenTheCoreHoldsLessFiatThanZF() public {
        bytes32 id = _terminable();
        _cosign(id);
        address curator = _appointCurator();
        DataTypes.Currency memory c = meta.currency(id);
        uint256 leak = c.ft.balanceOf(address(meta)) - c.zF + 1;
        vm.prank(address(meta));
        c.ft.transfer(makeAddr("sink"), leak);

        vm.prank(curator);
        vm.expectPartialRevert(Errors.Core__FLocationInvariantViolated.selector);
        keeper.declareTermination(id);
    }

    /// @dev The state everything below starts from: a REAL termination, driven
    /// through `terminate` at the same one-unit-past-the-boundary door every test above uses.
    /// There is deliberately no second way to set the flag -- `terminate` is its only writer, and
    /// a fixture that reached the state by any other route would be testing a state the contract
    /// cannot be in.
    function _terminated() internal returns (bytes32 id) {
        id = _atTheDoor();
        _close(id);
    }

    /// @dev A registry with one CLOSED entry and one live one. The live sibling is what makes the
    /// refusals a statement about the entry rather than about the registry: an implementation
    /// that refused whenever ANY currency was terminated would pass all eight refusal tests.
    function _terminatedAndOneLive() internal returns (bytes32 dead, bytes32 live) {
        dead = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        live = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        // THE DECLARED DOOR, AND THE ORDER IS WHY. The collateral door is internal now and fires
        // from the raise across the WHOLE registry (D93), so an impairment big enough to open it
        // here would close the siblings this fixture exists to keep live. Declaring first, on a
        // solvent protocol, reaches the same terminal state: the doors differ only in their guards.
        _declare(dead);
        bytes32[] memory ids = _ids(dead, live);
        _impairTo(_vaultClaim(ids) + _capacityTotal() + SHORTFALL, ids);
    }

    /// @dev One closed entry and TWO live ones, which is the smallest registry in which the skip
    /// is OBSERVABLE at all. With a single live VFE the denominator makes no difference: pass 1
    /// hands it a smaller share, pass 2 sweeps the rest back onto the same entry, and the final
    /// state is identical. It takes a second live VFE for the shares to be distinguishable from
    /// what a registration-order sweep produces.
    function _terminatedAmongTwoLive() internal returns (bytes32 dead, bytes32 liveA, bytes32 liveB) {
        dead = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        liveA = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        liveB = _fundedCurrency(ZETA_HALF, "KES", MINT_IN_3);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        // THE DECLARED DOOR, AND THE ORDER IS WHY. The collateral door is internal now and fires
        // from the raise across the WHOLE registry (D93), so an impairment big enough to open it
        // here would close the siblings this fixture exists to keep live. Declaring first, on a
        // solvent protocol, reaches the same terminal state: the doors differ only in their guards.
        _declare(dead);
        bytes32[] memory ids = _ids(dead, liveA, liveB);
        _impairTo(_vaultClaim(ids) + _capacityTotal() + SHORTFALL, ids);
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

        // THE REFUSAL IS THE RAISE'S NOW: the collateral door fires from inside it (D93), so a
        // residual the Vault claim still covers is answered one step earlier, with the same payload.
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__ForcedRealizationNotRequired.selector, claim, claim));
        keeper.realizeForLoss();

        assertEq(keeper.markYield(), 0, "and the ladder really does absorb it, which is why the door is shut");
        assertEq(_vaultClaim(id), 0, "every stage spent to zero: the boundary is exact on both sides");
        assertFalse(meta.currency(id).terminated, "the refusal left the flag alone");
    }

    /// @dev Half two, at ITS exact boundary, and the same cross-check in the opposite direction:
    /// at `residual = claim + capacity` the ladder is genuinely exhausted -- `markYield` refuses
    /// by name with both numbers in the payload -- but stage 3a asks this VFE for exactly what
    /// canon's gauge says it can raise, so it never dips into the `Delta^max_R` reserve, is still
    /// "a functioning venue" (`:429`), and `realizeForLoss` is the instrument.
    /// @dev ALONE IN THE REGISTRY THE SHARE IS THE WHOLE DEMAND: `liquidCapacityTotal()` is this
    /// entry's own gauge, so `mulDiv(unmet, capacity, total)` is `unmet` to the unit. The middle
    /// assertion measures that rather than assuming it.
    function test_terminate_refusesWhileTheLiquidCapacityCoversTheResidual() public {
        bytes32 id = _terminable();
        uint256 claim = _vaultClaim(id);
        uint256 capacity = _capacity(id);
        assertGt(capacity, 0, "not vacuous: there is removable depth for the guard to weigh");
        _impairByResidual(claim + capacity);

        // The mark used to refuse here and name both numbers; it escalates instead, so the
        // boundary is read off the views the door itself reads, one line down. The impairment is
        // restated afterwards because the escalation books it.
        assertEq(lens.realizationShare(id), capacity, "alone in the registry, the share IS the whole demand");
        // THE REFUSAL IS A SKIP NOW, AND THE BOUNDARY IS ASSERTED THROUGH THE VIEWS THE DOOR READS.
        // `LiquidCapacityCovers` had one thrower, the old external door, and an internal door that
        // must never revert inside a registry sweep cannot carry it. What the error said --
        // `share <= capacity`, so this VFE is still a functioning venue -- is the line above, and
        // what it protected is the line below.
        keeper.realizeForLoss();
        assertFalse(meta.currency(id).terminated, "the raise left a venue that covers its share open");
    }

    /// @dev A loss past the liquid capacity but inside the exit-value equity is pending, not a close.
    /// The room the equity leaves above the Vault claim is the superseded gauge
    /// `ceil((S^res_R + Z_R)/1e12)`, up to rounding: that figure over-states what the pool can raise,
    /// and it is what the raise no longer closes on.
    function test_terminate_aLossPastTheCapacityButInsideTheEquityStaysPending() public {
        bytes32 id = _terminable();
        uint256 claim = _vaultClaim(id);
        uint256 capacity = _capacity(id);
        uint256 room = _closeCeiling() - claim;
        assertGt(room, capacity, "the equity leaves more room above the claim than the pool can raise");
        assertApproxEqAbs(room, _supersededGauge(id), 2, "and the room is the superseded gauge, up to rounding");
        _impairByResidual(claim + capacity + 1);

        (uint256 realized, uint256 unmet) = keeper.realizeForLoss();

        assertFalse(meta.currency(id).terminated, "a loss one unit past the capacity closes nothing");
        assertApproxEqAbs(realized, capacity, 1, "the pool raised what it could");
        assertGt(unmet, 0, "and the unit it could not raise is pending");
    }

    /// @dev One raw unit past the loss the exit-value equity covers and the door opens. Sized at
    /// exactly `+1` so the strict inequality against the equity is pinned rather than a loss large
    /// enough to pass any reading of it.
    function test_terminate_opensOneUnitPastTheExitEquity() public {
        bytes32 id = _atTheDoor();
        assertFalse(meta.currency(id).terminated, "not vacuous: the flag is unset before the call");

        uint256 take = _close(id);

        assertTrue(meta.currency(id).terminated, "the flag is set, and only here");
        assertGt(take, 0, "and the Vault's share really collapsed to the float");
    }

    /// @dev At exactly the loss the equity covers the door stays shut, which is the other side of the
    /// boundary above: the raise places what the pool can give up and the rest stays pending.
    function test_terminate_refusesAtTheExitEquity() public {
        bytes32 id = _terminable();
        _impairByResidual(_closeCeiling());

        (uint256 realized, uint256 unmet) = keeper.realizeForLoss();

        assertFalse(meta.currency(id).terminated, "a loss the equity covers closes nothing");
        assertGt(realized, 0, "the pool raised what it could");
        assertGt(unmet, 0, "and the rest is pending");
    }

    /// @dev THE PURSE LEAVES WITH THE REST OF `NAV_LP`, AND THIS IS THE TEST THAT SAYS SO. `C_U`
    /// is a term of the Vault's junior claim -- `NAV_LP = Q_U + C_U + H_U + V_R(X_R) + V_F(Y_F) +
    /// V_F(Z_F) + V_R(Z_R)` (`:853`) -- and `:848` collapses that claim "through the hub to the
    /// float". An implementation that left the purse standing would strand 50,000 dollars of
    /// vault equity inside a closed venue, and the second assertion is what refuses it.
    /// @dev THE IDENTITY IS EXACT AND THE `usdcToHub` FLOOR CANCELS OUT OF IT. The exercise moves
    /// its dollars from `S_U` to `H_U`, and the take sweeps both, so whatever that floor did lands
    /// inside the take: `take = Q_U + H_U + (S_U before - S_U after)` to the raw unit, where the
    /// escrow left standing is the ceiled user claim (ruling 2026-10-08).
    function test_terminate_sweepsTheWholePurseIntoTheVaultsTake() public {
        bytes32 id = _terminable();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 purse = _cU(meta, id);
        uint256 lockedD = _dMark(meta, id);
        assertEq(purse, PROVISION / 2, "not vacuous: there is a real purse for the partition to sweep");

        (uint256 take, uint256 wF) = _declareReadingWF(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertGt(take, before.qU + before.hU + purse, "the take carries the exercise and the parked mark as well");
        assertEq(
            take, before.qU + before.hU + before.sU - c.sU, "and it is exactly Q_U + H_U + all of S_U above the claim"
        );
        assertEq(c.sU, _userClaim(wF, lockedD), "because S_U was left holding the user claim and nothing else");
    }

    /// @dev The other end of the same range: a currency born with no buffer at all. With no purse
    /// the take is the exercise and the parked mark alone, and the escrow still lands on exactly
    /// the user claim. Together with the test above this is what makes "headroom-agnostic" a
    /// measured claim rather than a comment.
    function test_terminate_alsoClosesAVfeWhosePurseIsAlreadyEmpty() public {
        bytes32 id = _genesis(ZETA_NONE, "KES");
        assertEq(_cU(meta, id), 0, "a zeta = 0 genesis opens at RR = 1, so there is no purse");
        DataTypes.Currency memory before = meta.currency(id);
        uint256 lockedD = _dMark(meta, id);

        (uint256 take, uint256 wF) = _declareReadingWF(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(take, before.qU + before.hU + before.sU - c.sU, "with no purse the take is the escrow above the claim");
        assertEq(c.sU, _userClaim(wF, lockedD), "and the escrow lands on the user claim, not below it");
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

        // THE REFUSAL MOVED TO THE RAISE, WHICH IS THE DOOR'S ONLY CALLER NOW (D93). The payload is
        // unchanged -- `Core__ForcedRealizationNotRequired` carries the same two numbers, from the same
        // `_impairmentResidual` -- so what is asserted is still that a solvent protocol cannot
        // reach the collateral door, only one step earlier in the call chain.
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__ForcedRealizationNotRequired.selector, 0, claim));
        keeper.realizeForLoss();
    }

    /// @dev AN UNKNOWN ID IS REFUSED AT THE PAIR OF DOORS THAT STILL TAKE ONE. The collateral door
    /// takes no id from any caller now -- it iterates the registry -- so the unknown-currency case
    /// moved to the governance door and its arming call. The co-sign resolves the entry and answers
    /// by name; the door itself never gets that far, because an un-armed door is the first refusal.
    function test_declareTermination_refusesAnUnknownCurrency() public {
        bytes32 ghost = keccak256("ZZZ");

        address guardian = _appointGuardian();
        address curator = _appointCurator();

        vm.prank(guardian);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, ghost));
        meta.cosignTermination(ghost);

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotCosigned.selector, ghost));
        keeper.declareTermination(ghost);
    }

    /// @dev Idempotency is a refusal, not a no-op. A second pass would re-snapshot `lockedD`
    /// against a `D` the first pass moved, re-emit, and sweep whatever headroom had accrued --
    /// none of which canon has a row for. The flag is checked before every other requirement so
    /// the answer does not depend on what the ladder is doing at the time.
    /// @dev THE ERROR IS NOW `Core__CurrencyTerminated`, FROM THE `notTerminated` MODIFIER the operating
    /// surface already carries, which is what retired the separate `AlreadyTerminated`: with the
    /// collateral door internal and skipping, the only door left to answer is a gated external, and
    /// it answers the same way `expansion` does. The raise's own skip is pinned in
    /// `Realization.t.sol`.
    function test_declareTermination_refusesASecondTermination() public {
        bytes32 id = _atTheDoor();
        _close(id);

        _cosign(id);
        address curator = _appointCurator();

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        keeper.declareTermination(id);
    }

    /// @dev PLAN TASK 2: THE RAISE FINISHES ITS OWN JOB. Canon gives the collateral door no entry
    /// point -- it IS the forced-realization stage of the mark's negative branch (`vificore:1546`) --
    /// so a VFE the raise cannot cover is closed inside the same call rather than left open for an
    /// operator to notice and close by hand, per currency, from a permissionless external.
    function test_realizeForLoss_closesWhatItCannotCover() public {
        bytes32 id = _atTheDoor();
        assertFalse(meta.currency(id).terminated, "live before the raise");

        keeper.realizeForLoss();

        assertTrue(meta.currency(id).terminated, "raise left a currency it could not cover open");
    }

    /// @dev AND THE DOOR INSIDE IT NEVER REVERTS, WHICH IS WHAT MAKES A REGISTRY SWEEP SAFE (D93).
    /// A loss past both currencies' equity makes every live entry due, and the sweep closes each in registry
    /// order in one call; a door that refused by name for an entry already closed would unwind the raise for
    /// the rest. The refusal `realizeForLoss` itself still carries -- nothing is due anywhere -- is unchanged
    /// and pinned by `test_terminate_refusesOnAHealthyProtocol`: that one belongs to the RAISE, not to the door.
    function test_forceTermination_closesEveryLiveEntryInOneCallWithoutReverting() public {
        bytes32 first = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        bytes32 second = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(first, second);
        _impairTo(_vaultClaim(ids) + _capacityTotal() + SHORTFALL, ids);

        keeper.realizeForLoss();

        assertTrue(meta.currency(first).terminated, "the first entry closed");
        assertTrue(meta.currency(second).terminated, "and the second closed in the same call");
    }

    /// @dev A FORCED CLOSE LANDS PAST THE EXIT-VALUE EQUITY, SO THE VAULT IS SPENT AND A REMAINDER IS LEFT. The
    /// raise books what it raises, the close marks ahead of the lock and the take lands in the float, but the
    /// loss stands one raw unit past the equity, and the lock pays the circulating fiat at the spot rate, which
    /// is above its exit value. The close was due, so the Guarantors' rent is cut by the loss past the Vault and
    /// the positions. The float holds what the take left, the custody bound refuses it while the unbooked loss
    /// is larger, and the next mark spends it and leaves the gap between the spot value and the exit value of
    /// the circulating fiat, plus the exercise's own unit, less that rent, for the holders.
    /// @dev THE FLOAT AND `navL` AGREE AFTER THE CLOSE: the closed entry's parked mark is released to the float
    /// at the touch, so both read 1,052.63 -- one raw unit under the old `navL`, which is what the user claim's
    /// ceiling costs the Vault.
    uint256 internal constant AU_AFTER_FORCED_CLOSE = 1_052_631_579;
    uint256 internal constant NAVL_AFTER_FORCED_CLOSE = 1_052_631_579;
    // The loss left unbooked at the close before the rent is cut: the part of the loss past the pool's capacity
    // that no stage had booked, USDC (6 decimals)
    uint256 internal constant GAP_AFTER_FORCED_CLOSE = 1_168_597_901;

    function test_realizeForLoss_aForcedCloseSpendsTheVaultAndLeavesTheSpotGap() public {
        bytes32 id = _atTheDoor();
        assertEq(
            _mU(id) - _valueAum(), 112103966321, "the gap the fixture opens, 10,000 wider: the Issuer's tenth is float"
        );
        // What the lock gives the circulating fiat above its exit value: the spot NAV falls short of the exit NAV
        // by it
        uint256 spotGap = meta.nav() / 1e12 - meta.navL();
        uint256 rent = meta.currency(id).bU;
        assertGt(rent, 0, "not vacuous: the Guarantors have rent to stand in front of the holders");

        keeper.realizeForLoss();

        assertTrue(meta.currency(id).terminated, "the raise closed what the equity could not cover");
        assertEq(meta.currency(id).bU, 0, "and the loss past the Vault and the positions cut the rent, whole");
        assertEq(
            meta.currency(id).sLossU,
            GAP_AFTER_FORCED_CLOSE - rent - AU_AFTER_FORCED_CLOSE,
            "and wrote the rest of the loss past the pool's capacity off the holders"
        );
        assertEq(meta.aU(), AU_AFTER_FORCED_CLOSE, "the float holds what the take left");
        assertEq(meta.navL(), NAVL_AFTER_FORCED_CLOSE, "and the spot NAV is that float");
        assertEq(_mU(id) - _valueAum(), meta.aU(), "what stands unbooked is that float: the Vault's own take");
        assertEq(meta.maxDraw(), 0, "the custody bound refuses the float while the take stands unbooked");

        // The next mark spends the float against the take, and nothing stands unbooked: the spot gap, one unit over
        // (the exercise's own 6-dp residue), was already written off the rent and the holders.
        assertEq(keeper.markYield(), 0, "and a follow-up mark finds no gain to recognize");
        assertEq(meta.aU(), 0, "the float paid what it could");
        assertApproxEqAbs(_mU(id), _valueAum(), 2, "and the books are backed to within the rounding");
        assertApproxEqAbs(
            meta.currency(id).sLossU + rent, spotGap, 2, "the rent and the holders' cut together are the spot gap"
        );
    }

    /// @dev AND IT IS THE MARK'S OWN ARITHMETIC, NOT A BLANKET CAP. The ceiling is the float less
    /// the unbooked residual -- exactly what `markYield`'s stage 2 would take off `aU` if it ran in
    /// this block -- so a solvent protocol is unaffected and an impaired one is clamped by the
    /// shortfall rather than by some safety margin.
    function test_maxDraw_isTheFloatLessTheUnbookedResidual() public {
        _terminable();
        assertEq(meta.maxDraw(), meta.aU(), "a solvent protocol draws its whole float, as before");

        uint256 float = meta.aU();
        assertGt(float, 0, "not vacuous: there is a float to clamp");
        uint256 residual = float / 2;
        _impairByResidual(residual);

        assertEq(meta.maxDraw(), float - residual, "and an impaired one is clamped by the shortfall");
    }

    /// @dev THE HOLE THE SPLIT WOULD OTHERWISE HAVE LEFT, ACROSS TWO CALLS. Stage 3a exhausts every
    /// live gauge without closing anything -- the residual it leaves is one the Vault claim still
    /// covers -- and THEN the impairment deepens. The collateral door has no external entry any
    /// more, so if the raise refused `Core__NoLiquidCapacity` at its first statement there would be no
    /// door at all: the declared door needs a co-sign and a mark that refuses in this very state.
    /// The raise skips the sweep it cannot run and fires the door regardless.
    /// @dev Killed by: restoring `_realizationNeed`'s zero-total revert in `realizeForLoss`, which
    /// reverts this call and strands the VFE open forever.
    function test_realizeForLoss_closesAVfeImpairedAfterTheGaugesWereDrainedFlat() public {
        bytes32 a = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        bytes32 b = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(a, b);

        // Exactly the registry's whole capacity past the claim: the sweep drains every gauge and
        // leaves nothing due, so the door skips both entries.
        _impairTo(_vaultClaim(ids) + _capacityTotal(), ids);
        keeper.realizeForLoss();
        assertEq(_capacityTotal(), 0, "every live gauge is flat");
        assertFalse(meta.currency(a).terminated, "and nothing closed: the claim still covered what was left");
        assertFalse(meta.currency(b).terminated, "on either entry");

        // Now the loss deepens, with nothing left anywhere to raise against it.
        _impairTo(_vaultClaim(ids) + SHORTFALL, ids);

        keeper.realizeForLoss();
        assertTrue(meta.currency(a).terminated, "the second raise closed what nothing could cover");
        assertTrue(meta.currency(b).terminated, "and its sibling, at the same flat denominator");
    }

    /// @dev CASE B, INVERTED BY STAGES 4 AND 5. The same impairment past the whole Vault claim that
    /// used to stay unbooked now books in the mark itself: the escalation's raise ends by writing every
    /// rent book down by what the float, the escrow stages and every position could not cover, and then
    /// the holders' claims by the rest. What stands after the raise is the Vault's own take in the float,
    /// which the next mark spends, and `unmet` reports zero because the holders' claims cover the loss.
    /// @dev THE FIGURES ARE THE ONES THE LIMITATION PINNED. The escalation and the floor did not move;
    /// the rent and the holders' share now come off both of them.
    uint256 internal constant GAP_AFTER_ESCALATION = 3_947_368_421;
    uint256 internal constant GAP_PAST_THE_VAULT_CLAIM = 2_894_736_843;

    // The raw units the raise takes out of the pools beyond the old figures: the vpAMM pays a withdrawal exactly,
    // where the v4 position it replaced rounded the removal down, so the loss left to the holders is that much less.
    uint256 internal constant EXACT_POOL_RAISE_GAIN = 1;

    function test_markYield_booksPastTheVaultClaimThroughTheRentThenTheHolders() public {
        bytes32 a = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        bytes32 b = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(a, b);
        uint256 rentA = meta.currency(a).bU;
        uint256 rentB = meta.currency(b).bU;
        assertLt(rentA + rentB, GAP_PAST_THE_VAULT_CLAIM, "not vacuous: the gap outruns the rent");
        _impairTo(_vaultClaim(ids) + _capacityTotal() + SHORTFALL, ids);

        vm.expectEmit(true, false, false, true, address(meta));
        emit IRealizer.RentWrittenDown(a, rentA);
        vm.expectEmit(true, false, false, true, address(meta));
        emit IRealizer.RentWrittenDown(b, rentB);
        keeper.markYield();

        assertTrue(meta.currency(a).terminated, "the escalation closed what it could not cover");
        assertTrue(meta.currency(b).terminated, "on both entries");
        assertEq(meta.currency(a).bU + meta.currency(b).bU, 0, "and the rent went behind the Vault, whole");
        uint256 holders = GAP_PAST_THE_VAULT_CLAIM - rentA - rentB - EXACT_POOL_RAISE_GAIN;
        assertEq(_sLoss(ids), holders, "and the holders' claims took the rest, in the same mark");
        assertLt(holders, meta.currency(a).sU + meta.currency(b).sU + _sLoss(ids), "which their claims cover");
        assertEq(
            _mU(ids) - _valueAum(),
            GAP_AFTER_ESCALATION - rentA - rentB - holders,
            "what stands unbooked is the Vault's own take in the float"
        );
        assertEq(_mU(ids) - _valueAum(), meta.aU(), "the float");

        keeper.markYield();
        assertEq(meta.aU(), 0, "the float is spent to the unit");
        assertApproxEqAbs(_mU(ids), _valueAum(), 2, "and nothing stands unbooked");
        assertEq(_sLoss(ids), holders, "the second mark leaves the holders' cut where it was");

        // A third mark is a no-op, and reports nothing unmet.
        vm.recordLogs();
        keeper.markYield();
        assertApproxEqAbs(_mU(ids), _valueAum(), 2, "the mark leaves the books backed");
        assertEq(_realizedUnmet(), 0, "and nothing is past the claims");
    }

    /// @dev THE REGRESSION, AND SINCE THE 2026-10-08 RULING A SENIORITY GUARD. `_absorbStage`'s
    /// debit loop drained every registered currency with no `terminated` skip, safe only while a
    /// closed entry's stage buckets were provably empty. They are not: the touch cancels the parked
    /// R and leaves the escrow at the user claim over a dust `S_R`, so the bare identity
    /// `S_U - S_R` -- the Purse stage's `have` -- reads the WHOLE user claim as headroom, and a
    /// part-claimed holder's remaining claim sits in the registry while `markYield` runs stage 2.
    /// Without the skip the vault's loss would be paid out of that claim.
    /// @dev SIZED INSIDE THE LIVE SIBLING'S OWN CAPACITY, DELIBERATELY. A residual past what
    /// `live` alone can cover escalates past this function entirely (`keeper.markYield`'s own
    /// forced-realization path, unrelated to this), which would make the shortfall this test
    /// could observe depend on that escalation rather than on `_absorbStage`'s skip. Staying
    /// inside `live`'s capacity keeps the Purse debit, and only the Purse debit, as the thing
    /// that decides whether `dead`'s buckets move.
    /// @dev Killed by: dropping `_absorbStage`'s `if (c.terminated) continue;`. Without it,
    /// `dead`'s escrow still enters the Purse stage's numerator while `_escrowTotal({liveOnly:
    /// true})` excludes it from the denominator, and the sweep takes `min(want, have)` from its
    /// user claim instead of leaving it exactly where it started.
    function test_markYield_stepsOverATerminatedEntrysUserClaim() public {
        (bytes32 dead, address holder, uint256 fiat) = _terminatedWithHolder();
        bytes32 live = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(address(adapter), deployableIdleOf(meta));

        vm.prank(holder);
        meta.claimFiat(dead, fiat / 2);
        assertGt(_cU(meta, dead), 0, "not vacuous: the closed escrow reads as headroom to the bare identity");

        DataTypes.Currency memory deadBefore = meta.currency(dead);
        DataTypes.Currency memory liveBefore = meta.currency(live);
        uint256 headroomLiveBefore = _cU(meta, live);
        assertGt(headroomLiveBefore, 0, "not vacuous: the live sibling has a real purse to spend");

        // Mid-Purse for `live` alone, strictly inside what it alone can cover: the float, then
        // its hub and fees, then half its headroom.
        uint256 fromPurse = headroomLiveBefore / 2;
        _impairTo(meta.aU() + liveBefore.hU + liveBefore.qU + fromPurse, _ids(dead, live));

        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");

        DataTypes.Currency memory deadAfter = meta.currency(dead);
        assertEq(deadAfter.sU, deadBefore.sU, "the closed entry's purse did not move");
        assertEq(deadAfter.hU, deadBefore.hU, "nor its hub");
        assertEq(deadAfter.qU, deadBefore.qU, "nor its fees");
        assertEq(
            deadAfter.rt.totalSupply(),
            deadBefore.rt.totalSupply(),
            "and S_R, which the seniority ordering rests on, did not move either"
        );

        DataTypes.Currency memory liveAfter = meta.currency(live);
        assertEq(liveAfter.hU, 0, "the live sibling's hub is gone");
        assertEq(liveAfter.qU, 0, "and its fees");
        assertEq(
            _cU(meta, live), headroomLiveBefore - fromPurse, "only then does its purse pay, and only the remainder"
        );
        assertEq(_mU(_ids(dead, live)), _valueAum(), "the whole residual was absorbed, by the live sibling alone");
    }

    /// @dev THE RIPPLE. `_vaultClaimTotal`'s own skip is independently load-bearing: without
    /// it, a terminated entry's user claim -- which the bare identity reads as headroom over a dust
    /// `S_R` -- inflates `vaultClaim`, and `_raise`'s shared
    /// guard (`residual <= vaultClaim`) can then read "covered" when it is not -- answering
    /// `Core__ForcedRealizationNotRequired` to a loss `_absorbStage` can never actually reach, which
    /// permanently blocks the mandatory collateral-driven door (Theorem 2's third door, `:429`)
    /// on an affected VFE. Sizes the residual strictly between the real (post-skip) `vaultClaim`
    /// and what the pre-fix total would have reported, so the guard must NOT fire here.
    /// @dev Killed by: dropping `_vaultClaimTotal`'s `if (c.terminated) continue;` alone
    /// (`_absorbStage`'s own skip left intact). MEASURED: with only that skip reverted,
    /// `realizeForLoss` on this exact state reverts `Core__ForcedRealizationNotRequired` instead of
    /// proceeding.
    function test_realizeForLoss_isNotBlockedByATerminatedEntrysUserClaim() public {
        (bytes32 dead, address holder, uint256 fiat) = _terminatedWithHolder();
        bytes32 live = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(address(adapter), deployableIdleOf(meta));

        vm.prank(holder);
        meta.claimFiat(dead, fiat / 2);
        uint256 headroomDead = _cU(meta, dead);
        assertGt(headroomDead, 0, "not vacuous: the closed escrow reads as headroom to the bare identity");

        bytes32[] memory liveIds = _ids(live);
        uint256 vaultClaimReal = _vaultClaim(liveIds);
        uint256 liveCapacity = _capacity(live);
        assertGt(liveCapacity, 0, "not vacuous: the live sibling has real removable depth for stage 3a to raise");

        DataTypes.Currency memory deadBefore = meta.currency(dead);

        // Strictly between the real vaultClaim (excludes dead) and what the pre-fix total would
        // have reported (real + dead's whole surfaced headroom) -- the exact window the skip
        // decides between "covered" and "not".
        uint256 residual = vaultClaimReal + headroomDead / 2;
        _impairTo(residual, _ids(dead, live));

        (uint256 realized,) = keeper.realizeForLoss();

        assertGt(realized, 0, "stage 3a actually raised something, rather than the guard wrongly refusing it");

        DataTypes.Currency memory deadAfter = meta.currency(dead);
        assertEq(deadAfter.sU, deadBefore.sU, "the closed entry's purse did not move");
        assertEq(deadAfter.hU, deadBefore.hU, "nor its hub");
        assertEq(deadAfter.qU, deadBefore.qU, "nor its fees");
        assertEq(deadAfter.rt.totalSupply(), deadBefore.rt.totalSupply(), "nor its redemption supply, S_R");
    }

    /*  the rent claim  */

    /// @dev Canon's `claimable_i = g_i * a_B - d_i` (`core-maths.md:545`), pro-rata over a share SET
    /// rather than a single holder: the Issuer's genesis book and a second Guarantor who deposited
    /// the same again, so the split is one to one and an implementation that paid the whole bucket
    /// to whoever asked first would fail it.
    function test_claimRent_paysProRataOfAccruedRent() public {
        bytes32 id = _terminable();
        ssAMMHook hookOf = ssAMMHook(address(meta.currency(id).ssammKey.hooks));
        address second = makeAddr("guarantor2");
        uint256 secondShares = _addGuarantor(id, second, 1e24);
        uint256 issuerShares = hookOf.shares(issuer);

        // BOTH ARE DRAINED FIRST, and the fixture is why: `_fundedCurrency` accrues a fee before the
        // second Guarantor exists, so the Issuer is already owed rent that is correctly NOT shared.
        // Claiming both to zero makes what follows a statement about ONE accrual over a known share
        // set, rather than about the fixture's history.
        meta.claimRent(id, issuer);
        meta.claimRent(id, second);

        _accrueRent(id, MINT_IN);

        uint256 toIssuer = meta.claimRent(id, issuer);
        uint256 toSecond = meta.claimRent(id, second);

        assertGt(toIssuer, 0, "not vacuous: rent accrued");
        assertGt(toSecond, 0, "and the second Guarantor earned some of it");
        // The two rents stand in the ratio of the two share rows, to the rounding of one `mulDiv`
        // over 6-dp dollars.
        assertApproxEqRel(
            Math.mulDiv(toIssuer, secondShares, issuerShares), toSecond, 1e15, "rent is not pro-rata on shares"
        );
    }

    /// @dev THE ACCUMULATOR'S WHOLE REASON: a Guarantor who joins AFTER rent accrued collects none of
    /// it. Without the debt checkpoint at the share change, `g_i * a_B` would hand the late joiner a
    /// pro-rata slice of rent that accrued while they held nothing -- which is the Issuer's money.
    /// @dev Killed by: dropping the `rentDebtOf` re-base in `ssAMMHook._mint`, which is the shape a
    /// reader reaching for fewer storage writes will try.
    function test_claimRent_paysALateJoinerNothingForRentAccruedBeforeThem() public {
        bytes32 id = _terminable();
        _accrueRent(id, MINT_IN);

        address late = makeAddr("lateGuarantor");
        _addGuarantor(id, late, 1e24);

        assertEq(meta.claimRent(id, late), 0, "a late joiner was paid rent that accrued before them");
        assertGt(meta.claimRent(id, issuer), 0, "and the Guarantor who was there still has it");
    }

    /// @dev AND RENT SURVIVES THE POSITION (D96). A Guarantor who takes their whole book position
    /// out, through canon's cooldown and release, before claiming keeps every dollar already earned: the checkpoint CREDITS pending rather than
    /// merely re-basing the debt, so `g_i * a_B - d_i` going to zero shares does not take the rent
    /// with it. Canon makes rent status-invariant, and this is the state that tests it -- the
    /// position is gone and the claim is not.
    /// @dev Killed by: re-basing the debt without crediting pending, which is the cheaper checkpoint
    /// and silently destroys the rent of everyone who exits before they collect.
    function test_claimRent_survivesTheGuarantorBurningOutFirst() public {
        bytes32 id = _terminable();
        address g = makeAddr("exitingGuarantor");
        uint256 minted = _addGuarantor(id, g, 1e24);
        _accrueRent(id, MINT_IN);

        ssAMMHook hookOf = ssAMMHook(address(meta.currency(id).ssammKey.hooks));
        uint256 owed = hookOf.claimableRent(g);
        assertGt(owed, 0, "not vacuous: the exiting Guarantor had earned rent");

        vm.prank(g);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, minted);
        vm.warp(unlockAt);
        vm.prank(g);
        keeper.removeLiquidity(id, 0, 0);
        assertEq(hookOf.shares(g) + hookOf.pendingShares(g), 0, "the position is gone");

        assertEq(meta.claimRent(id, g), owed, "the rent went with the position");
    }

    /// @dev Permissionless, and it pays the HOLDER rather than the caller: a keeper can collect on a
    /// Guarantor's behalf without being able to redirect a cent.
    function test_claimRent_isPermissionlessAndCreditsTheHolder() public {
        bytes32 id = _terminable();
        _accrueRent(id, MINT_IN);
        uint256 before = IERC20(Addresses.USDC).balanceOf(issuer);

        vm.prank(address(0xBEEF));
        uint256 out = meta.claimRent(id, issuer);

        assertGt(out, 0, "nothing was paid");
        assertEq(IERC20(Addresses.USDC).balanceOf(issuer) - before, out, "the payout was redirected");
    }

    /// @dev It does not pay twice: the settlement zeroes the pending balance and re-bases the debt,
    /// so a second call in the same state owes nothing.
    function test_claimRent_doesNotPayTwice() public {
        bytes32 id = _terminable();
        _accrueRent(id, MINT_IN);

        assertGt(meta.claimRent(id, issuer), 0, "not vacuous: the first claim paid");
        assertEq(meta.claimRent(id, issuer), 0, "double paid");
    }

    /// @dev STAGE 4 WRITES THE RENT BOOK DOWN, AND THE GUARANTORS SHARE THE CUT RATHER THAN RACE FOR WHAT
    /// IS LEFT. Two Guarantors, a loss that takes about half the book, and the claims run in both
    /// orders from the same state: each is paid the same, and that is its rent times the share of the
    /// book that survived. `B_U`'s decrement alone would pay the first claimant in full and leave the
    /// second the remainder -- canon's Fiat ruling, first come first served, one stage up.
    /// @dev Killed by: capping the payout at `B_U` alone (the first claimant takes 100%); by
    /// retiring only the payout from the book (the cut never leaves and the second claimant pays for
    /// the first).
    function test_claimRent_paysEveryGuarantorTheSameShareAfterAWriteDown() public {
        bytes32 id = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        address second = makeAddr("secondGuarantor");
        _addGuarantor(id, second, 1_000e18);
        {
            address trader = makeAddr("roundTripTrader");
            for (uint256 i = 0; i < RENT_ACCRUALS; i++) {
                _contraction(id, trader, _expansion(id, MINT_IN, trader), trader);
            }
        }
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(id);
        uint256 rent = meta.currency(id).bU;
        {
            uint256 front = _frontOfTheRent(ids);
            // A close is due only past the exit-value ceiling, so the loss cuts the rent from there: the smallest
            // cut a close makes is what that ceiling is past the front
            uint256 smallestCut = _closeCeiling() + 1 - front;
            assertLt(smallestCut, rent, "not vacuous: the book outlasts the smallest cut a close makes");
            _loseVenueShares(front + smallestCut + (rent - smallestCut) / 2, ids);
        }
        keeper.markYield();
        keeper.markYield();

        DataTypes.Currency memory c = meta.currency(id);
        assertTrue(c.terminated, "not vacuous: the loss reached past every position");
        assertGt(c.bU, 0, "and the book kept part of the rent");
        assertGt(c.bLossU, 0, "and lost part of it");
        assertEq(c.bU + c.bLossU, rent, "and the two halves are the whole book");

        uint256 owedIssuer = ssAMMHook(address(c.ssammKey.hooks)).claimableRent(issuer);
        uint256 owedSecond = ssAMMHook(address(c.ssammKey.hooks)).claimableRent(second);
        assertGt(owedSecond, 0, "not vacuous: the second Guarantor earned rent");

        uint256 snap = vm.snapshotState();
        uint256 issuerFirst = meta.claimRent(id, issuer);
        uint256 secondAfter = meta.claimRent(id, second);
        vm.revertToState(snap);
        uint256 secondFirst = meta.claimRent(id, second);
        uint256 issuerAfter = meta.claimRent(id, issuer);

        assertApproxEqAbs(issuerFirst, issuerAfter, 1, "the issuer is paid the same in either order");
        assertApproxEqAbs(secondFirst, secondAfter, 1, "and so is the second Guarantor");
        assertEq(issuerFirst, Math.mulDiv(owedIssuer, c.bU, rent), "the rent times the share the book kept");
        assertEq(secondFirst, Math.mulDiv(owedSecond, c.bU, rent), "for each of them");
    }

    /// @dev AND IT WORKS AFTER TERMINATION, which is D96's own statement: the accrual freezes at the
    /// touch and `B_U` survives the unwind -- the partition leaves it out of the Vault's take -- so
    /// residual rent is collectable on a closed venue with no lifecycle gate in the way.
    function test_claimRent_worksAfterTermination() public {
        bytes32 id = _terminable();
        _accrueRent(id, MINT_IN);
        _declare(id);

        assertTrue(meta.currency(id).terminated, "not vacuous: the venue is closed");
        assertGt(meta.claimRent(id, issuer), 0, "residual rent unreachable");
    }

    /*  the rent claim waits for the raise that books a loss  */

    bytes4 internal constant RENT_WAITS = bytes4(keccak256("Core__RentWaitsForWriteDown(uint256)"));
    // The rounding the gate allows: two raw units for each registered currency, and one is registered here.
    uint256 internal constant ONE_CURRENCY_TOLERANCE = 2;

    /// @dev The issuer claims the rent of `id` and the rent gate refuses it. `expected` is the whole revert, or empty
    /// to check the gate's selector alone. Nothing is left armed when the claim is paid instead
    function _rentClaimWaits(bytes32 id, bytes memory expected) internal {
        (bool ok, bytes memory ret) = address(meta).call(abi.encodeCall(meta.claimRent, (id, issuer)));
        assertFalse(ok, "the rent claim waits");
        if (expected.length == 0) assertEq(bytes4(ret), RENT_WAITS, "with the rent gate's error");
        else assertEq(ret, expected, "with the rent gate's error and the loss it waits for");
    }

    /// @dev THE GATE'S EDGE, ON BOTH SIDES. A loss exactly at the Vault claim, and one up to the rounding tolerance
    /// past it, leave the rent claim open. One unit more refuses it, and the refusal names the loss past the Vault
    /// claim. The residual is set exactly, so the argument of the refusal is the loss itself.
    /// @dev Killed by: gating on any loss past the Vault claim (the tolerance case is refused); dropping the
    /// tolerance (the same); gating on a loss past the rent (the unit past the tolerance is paid).
    function test_claimRent_waitsExactlyOneUnitPastTheRoundingToleranceBeyondTheVaultClaim() public {
        (bytes32 id,,) = _terminatedWithHolder();
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(id);
        uint256 front = _vaultClaim(ids);
        uint256 claimable = ssAMMHook(address(meta.currency(id).ssammKey.hooks)).claimableRent(issuer);
        assertGt(claimable, ONE_CURRENCY_TOLERANCE + 1, "not vacuous: the Guarantor is owed rent");
        assertGt(_rent(ids), 0, "and rent stands");

        uint256 snap = vm.snapshotState();
        _impairTo(front, ids);
        assertEq(meta.claimRent(id, issuer), claimable, "a loss exactly at the Vault claim leaves the claim open");

        vm.revertToState(snap);
        _impairTo(front + ONE_CURRENCY_TOLERANCE, ids);
        assertEq(meta.claimRent(id, issuer), claimable, "so does a loss at the rounding tolerance past it");

        vm.revertToState(snap);
        _impairTo(front + ONE_CURRENCY_TOLERANCE + 1, ids);
        _rentClaimWaits(id, abi.encodeWithSelector(RENT_WAITS, ONE_CURRENCY_TOLERANCE + 1));
    }

    /// @dev A LOSS INSIDE THE RENT WAITS FOR THE RAISE, AND THE CLAIM IS THEN PAID THE SHARE THE CUT LEFT. The loss is
    /// half the rent book, past the Vault claim, with every currency closed: a claim paid now would leave the other
    /// Guarantors to bear the cut. The raise cuts that half off the book, and the claim is paid its rent times the
    /// share the book kept.
    /// @dev Killed by: a rent claim that reads no loss (paid in full, the cut then moves to the others); gating on
    /// a loss past the whole rent (the claim is paid ahead of the cut).
    function test_claimRent_aLossInsideTheRentWaitsForTheRaiseAndIsThenPaidTheShareTheCutLeft() public {
        (bytes32 id,,) = _terminatedWithHolder();
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(id);
        uint256 loss = _rent(ids) / 2;
        assertGt(loss, ONE_CURRENCY_TOLERANCE, "not vacuous: the loss is past the rounding tolerance");
        _impairTo(_vaultClaim(ids) + loss, ids);

        _rentClaimWaits(id, abi.encodeWithSelector(RENT_WAITS, loss));

        keeper.realizeForLoss();
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.bLossU, loss, "the raise cut the loss off the rent book");
        assertEq(c.sLossU, 0, "and nothing off the holders");
        uint256 owed = ssAMMHook(address(c.ssammKey.hooks)).claimableRent(issuer);
        assertGt(owed, 0, "not vacuous: the Guarantor is owed rent");
        uint256 paid = meta.claimRent(id, issuer);
        assertEq(paid, Math.mulDiv(owed, c.bU, c.bU + c.bLossU), "the claim is paid the share the book kept");
        assertLt(paid, owed, "which is less than the Guarantor earned");
        assertGt(paid, 0, "and more than nothing");
    }

    /// @dev NO RENT, NO REFUSAL. After a cut that took the whole rent a second loss stands unbooked, and a holder's
    /// claim is refused for it, but there is no rent for a raise to cut, so the rent claim is paid its share, which
    /// is nothing, and retires what is owed from the cut.
    /// @dev Killed by: gating on the loss alone (the rent claim is refused with no rent to protect).
    function test_claimRent_isNotRefusedWithNoRentLeftToCut() public {
        (bytes32 id,,, address second, uint256 fiatSecond) = _twoHoldersPastTheRent();
        bytes32[] memory ids = _ids(id);
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.bU, 0, "not vacuous: the rent book is empty");
        assertGt(c.bLossU, 0, "and the cut stands");

        _loseVenueShares(5e6, ids);
        vm.prank(second);
        vm.expectPartialRevert(Errors.Core__ForcedRealizationRequired.selector);
        meta.claimFiat(id, fiatSecond);

        uint256 owed = ssAMMHook(address(c.ssammKey.hooks)).claimableRent(issuer);
        assertGt(owed, 0, "not vacuous: the Guarantor is owed rent");
        assertEq(meta.claimRent(id, issuer), 0, "a loss stands unbooked, and the rent claim is paid the share, nothing");
        assertEq(meta.currency(id).bLossU, c.bLossU - Math.min(owed, c.bLossU), "and retires what it was owed");
    }

    /// @dev A LOSS THE LIVE POSITIONS CAN RAISE WAITS FOR THE RAISE, AND THE RAISE CUTS NO RENT. A loss past the Vault
    /// claim that a live sibling's pools raise at once leaves the rent whole, so after the raise the refusal is gone and
    /// the claim is paid in full.
    /// @dev Killed by: cutting the rent while a live position still stands in front of it (the claim is paid less);
    /// lifting the refusal only when the rent is cut (the claim stays refused after the raise).
    function test_claimRent_aLossTheLivePositionsCanRaiseWaitsForTheRaiseAndCutsNoRent() public {
        (bytes32 dead,,) = _terminatedWithHolder();
        bytes32 live = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(dead, live);
        uint256 rent = _rent(ids);
        uint256 claimable = ssAMMHook(address(meta.currency(dead).ssammKey.hooks)).claimableRent(issuer);
        assertGt(claimable, 0, "not vacuous: the Guarantor is owed rent");
        assertGt(_capacityTotal(), 0, "and the live sibling has depth to realize");
        _loseVenueShares(_vaultClaim(ids) + rent + SHORTFALL, ids);

        _rentClaimWaits(dead, "");
        keeper.realizeForLoss();
        assertFalse(meta.currency(live).terminated, "the positions covered the loss: nothing closes");
        assertEq(_rent(ids), rent, "and no rent is cut");
        assertEq(meta.claimRent(dead, issuer), claimable, "the claim is paid in full");
    }

    /// @dev A LOSS THE LIVE CURRENCIES' EQUITY COVERS IS PENDING: the raise closes nothing and cuts nothing, so the
    /// rent claim stays refused. A deeper loss that makes the close due is booked by the next marks, and the claim
    /// then goes through. So does a venue recovery, with the rent paid in full since nothing was cut.
    /// @dev Killed by: cutting the rent while the close is not due (the refusal clears with the loss unbooked);
    /// lifting the refusal on the raise alone (the claim is paid with the loss pending).
    function test_claimRent_staysRefusedWhileALossInsideTheEquityIsPendingUntilADeeperLossOrARecovery() public {
        (bytes32 dead,,) = _terminatedWithHolder();
        bytes32 live = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(dead, live);
        uint256 claimable = ssAMMHook(address(meta.currency(dead).ssammKey.hooks)).claimableRent(issuer);
        assertGt(claimable, 0, "not vacuous: the Guarantor is owed rent");
        _loseVenueShares(_closeCeiling() - 1e6, ids);

        keeper.realizeForLoss();
        assertFalse(meta.currency(live).terminated, "the loss is inside the equity: nothing closes");
        assertGt(_rent(ids), 0, "and rent stands");
        _rentClaimWaits(dead, "");

        uint256 snap = vm.snapshotState();
        _loseVenueShares(_vaultClaim(ids) + _rent(ids) + SHORTFALL, ids);
        keeper.markYield();
        keeper.markYield();
        assertTrue(meta.currency(live).terminated, "the deeper loss closed the sibling");
        assertEq(_rent(ids), 0, "and cut the rent whole");
        assertEq(meta.claimRent(dead, issuer), 0, "the claim goes through, and the cut left it no share");

        vm.revertToState(snap);
        _loseVenueShares(0, ids);
        assertEq(meta.claimRent(dead, issuer), claimable, "after a recovery the claim is paid in full");
    }

    /*  the tolerance edge of both claim gates  */

    /// @dev THE RENT GATE'S TOLERANCE GROWS WITH THE REGISTRY: two raw units for each registered currency, so with a
    /// live sibling beside the closed currency a loss of exactly four raw units past the Vault claim leaves the claim
    /// open, and five refuses it with the loss in the error.
    /// @dev Killed by: a flat tolerance of two (the loss of four is refused).
    function test_claimRent_theToleranceIsTwoRawUnitsForEachRegisteredCurrency() public {
        (bytes32 dead,,) = _terminatedWithHolder();
        bytes32 live = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(dead, live);
        uint256 tolerance = ONE_CURRENCY_TOLERANCE * ids.length;
        uint256 front = _vaultClaim(ids);
        uint256 claimable = ssAMMHook(address(meta.currency(dead).ssammKey.hooks)).claimableRent(issuer);
        assertGt(claimable, 0, "not vacuous: the Guarantor is owed rent");

        uint256 snap = vm.snapshotState();
        _impairTo(front + tolerance, ids);
        assertEq(
            meta.claimRent(dead, issuer), claimable, "a loss at the tolerance of two currencies leaves the claim open"
        );

        vm.revertToState(snap);
        _impairTo(front + tolerance + 1, ids);
        _rentClaimWaits(dead, abi.encodeWithSelector(RENT_WAITS, tolerance + 1));
    }

    /// @dev THE HOLDERS' GATE HAS THE SAME EDGE ON THE LOSS PAST THE RENT: with every currency closed, a loss that
    /// passes the rent by exactly two raw units is paid in full, and by three is refused with the loss and the rent in
    /// the error.
    /// @dev Killed by: a tolerance of one more than the gate allows (the loss that passes the rent by three is paid);
    /// one of one less (the loss that passes it by two is refused).
    function test_claimFiat_theToleranceEdgeIsTwoRawUnitsPastTheRent() public {
        (bytes32 id, address holder, uint256 fiat) = _terminatedWithHolder();
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(id);
        uint256 rent = _rent(ids);
        uint256 front = _vaultClaim(ids);
        uint256 claim = Math.mulDiv(fiat, 1e18, meta.currency(id).lockedD) / USDC_TO_WAD;
        assertGt(rent, 0, "not vacuous: rent stands in front of the holders");

        uint256 snap = vm.snapshotState();
        _impairTo(front + rent + ONE_CURRENCY_TOLERANCE, ids);
        vm.prank(holder);
        assertEq(meta.claimFiat(id, fiat), claim, "a loss two units past the rent leaves the claim open");

        vm.revertToState(snap);
        _impairTo(front + rent + ONE_CURRENCY_TOLERANCE + 1, ids);
        vm.prank(holder);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Core__ForcedRealizationRequired.selector, rent + ONE_CURRENCY_TOLERANCE + 1, rent
            )
        );
        meta.claimFiat(id, fiat);
    }

    /*  the levers that end a pending loss  */

    struct Pending {
        bytes32 dead;
        bytes32 live;
        address holder;
        uint256 fiat;
        bytes32[] ids;
    }

    /// @dev A closed currency with a holder and a live sibling, with every idle dollar at the venue
    function _pendingFixture() internal returns (Pending memory p) {
        (p.dead, p.holder, p.fiat) = _terminatedWithHolder();
        p.live = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        p.ids = _ids(p.dead, p.live);
    }

    /// @dev The venue loses until `residual` stands unbooked, and the raise runs: the sibling's equity covers the loss
    /// and its pools cannot raise it, so nothing closes and nobody is cut
    function _makePending(Pending memory p, uint256 residual) internal {
        _loseVenueShares(residual, p.ids);
        keeper.realizeForLoss();
        assertFalse(meta.currency(p.live).terminated, "the loss is inside the equity: nothing closes");
        assertEq(_rent(p.ids), meta.currency(p.dead).bU + meta.currency(p.live).bU, "the rent book is whole");
        assertEq(_sLoss(p.ids), 0, "and so are the holders' claims");
    }

    /// @dev The smallest pending loss the fixture reaches that still passes the rent: one USDC past the capacity and the
    /// rent. Both claims wait, with the loss past the Vault claim returned
    function _smallPendingLoss() internal returns (Pending memory p, uint256 past) {
        p = _pendingFixture();
        _makePending(p, _vaultClaim(p.ids) + _capacityTotal() + _rent(p.ids) + 1e6);
        past = _pastTheVaultClaim(p.ids);
        assertGt(past, _rent(p.ids) + ONE_CURRENCY_TOLERANCE * p.ids.length, "not vacuous: the loss is past the rent");
        vm.prank(p.holder);
        vm.expectPartialRevert(Errors.Core__ForcedRealizationRequired.selector);
        meta.claimFiat(p.dead, p.fiat);
        _rentClaimWaits(p.dead, "");
    }

    /// @dev What the unbooked loss stands at past the Vault claim, from the books and the venue
    function _pastTheVaultClaim(bytes32[] memory ids) internal view returns (uint256) {
        uint256 unbooked = _mU(ids) > _valueAum() ? _mU(ids) - _valueAum() : 0;
        uint256 front = _vaultClaim(ids);
        return unbooked > front ? unbooked - front : 0;
    }

    /// @dev Every book a transfer of USDC must leave alone
    function _books(Pending memory p) internal view returns (bytes32) {
        DataTypes.Currency memory d = meta.currency(p.dead);
        DataTypes.Currency memory l = meta.currency(p.live);
        return keccak256(
            abi.encode(
                meta.aU(),
                meta.aResU(),
                meta.tU(),
                [d.bU, d.bLossU, d.sU, d.sLossU, d.hU, d.qU],
                [l.bU, l.bLossU, l.sU, l.sLossU, l.hU, l.qU],
                d.terminated,
                l.terminated
            )
        );
    }

    function _topUp(uint256 amount) internal {
        fundUSDC(address(this), amount);
        IERC20(Addresses.USDC).transfer(address(meta), amount);
    }

    /// @dev Both claims of the closed currency are paid in full: the holder's claim at the locked rate, and the rent the
    /// Guarantor is owed
    function _bothClaimsPayInFull(Pending memory p) internal {
        uint256 claim = Math.mulDiv(p.fiat, 1e18, meta.currency(p.dead).lockedD) / USDC_TO_WAD;
        uint256 owed = ssAMMHook(address(meta.currency(p.dead).ssammKey.hooks)).claimableRent(issuer);
        assertGt(owed, 0, "not vacuous: the Guarantor is owed rent");
        assertEq(_claimAll(p.dead, p.holder, p.fiat), claim, "the holder is paid the whole claim");
        assertEq(meta.claimRent(p.dead, issuer), owed, "and the Guarantor the whole rent");
    }

    /// @dev LEVER ONE, A TOP-UP. Plain USDC sent to the core counts as backing, with no call and no book written. A
    /// transfer of the loss past the Vault claim ends the wait, and so does one that leaves the rent gate's tolerance.
    /// One unit more leaves the rent claim waiting. The next mark books no yield: the Vault's float and the live
    /// currency's hub, fee book and headroom absorb the rest of the loss, nobody is cut, and the books end tight, so the
    /// top-up backs the claims the cut would have taken. The sender is not paid back.
    /// @dev Killed by: the gate off (the claims are paid while the loss is pending); a flat tolerance (the top-up that
    /// leaves four units is refused).
    function test_topUp_plainUsdcEndsAPendingLossAndBooksNoYield() public {
        (Pending memory p, uint256 past) = _smallPendingLoss();
        bytes32 books = _books(p);
        uint256 deadEscrow = meta.currency(p.dead).sU;
        uint256 tolerance = ONE_CURRENCY_TOLERANCE * p.ids.length;
        uint256 snap = vm.snapshotState();

        // The whole loss past the Vault claim: both claims are paid, before and after a mark.
        _topUp(past);
        assertEq(_books(p), books, "the transfer wrote no book");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(this)), 0, "and the sender holds nothing of it");
        assertEq(_pastTheVaultClaim(p.ids), 0, "nothing is past the Vault claim now");
        uint256 snapPaid = vm.snapshotState();
        _bothClaimsPayInFull(p);

        vm.revertToState(snapPaid);
        uint256 yield_ = keeper.markYield();
        assertEq(yield_, 0, "the mark books no yield");
        assertFalse(meta.currency(p.live).terminated, "and closes nothing");
        assertEq(meta.aU(), 0, "the Vault's float took its part of the loss");
        assertEq(meta.currency(p.live).hU + meta.currency(p.live).qU, 0, "and so did the live hub and fee book");
        assertEq(_sLoss(p.ids), 0, "nobody is cut");
        assertEq(meta.currency(p.dead).sU, deadEscrow, "the closed currency's escrow is untouched");
        assertLe(
            _valueAum() > _mU(p.ids) ? _valueAum() - _mU(p.ids) : 0,
            ONE_CURRENCY_TOLERANCE,
            "no slack is left: the top-up backs the claims"
        );
        assertLe(
            _mU(p.ids) > _valueAum() ? _mU(p.ids) - _valueAum() : 0, ONE_CURRENCY_TOLERANCE, "and nothing is unbooked"
        );
        _bothClaimsPayInFull(p);

        // Leaving exactly the tolerance: both claims are paid.
        vm.revertToState(snap);
        _topUp(past - tolerance);
        assertEq(_pastTheVaultClaim(p.ids), tolerance, "the loss left is the tolerance");
        _bothClaimsPayInFull(p);

        // One unit more: the rent claim waits with that loss in the error, and the holder's claim is paid, since the
        // loss is within the rent.
        vm.revertToState(snap);
        _topUp(past - tolerance - 1);
        _rentClaimWaits(p.dead, abi.encodeWithSelector(RENT_WAITS, tolerance + 1));
        uint256 claim = Math.mulDiv(p.fiat, 1e18, meta.currency(p.dead).lockedD) / USDC_TO_WAD;
        assertEq(_claimAll(p.dead, p.holder, p.fiat), claim, "the holder is paid: the loss is inside the rent");
    }

    /// @dev LEVER TWO, A GOVERNANCE CLOSE, FOR A LOSS THE REALIZED EQUITY COVERS. The Guardian co-signs and a Curator
    /// declares the live currency closed. The close marks the ledger, takes the Vault's share of the live currency and
    /// leaves nothing past the Vault claim. Both claims then pay in full at once, with no raise run, and a later mark
    /// cuts nobody: the loss is spent from the float.
    /// @dev Killed by: the gate off (the claims are paid while the loss is pending).
    function test_governanceClose_aLossTheTakeCoversCutsNobodyAndBothClaimsPayAtOnce() public {
        (Pending memory p, uint256 past) = _smallPendingLoss();
        _declare(p.live);
        assertTrue(meta.currency(p.live).terminated, "the close closed the live currency");
        assertLe(
            _pastTheVaultClaim(p.ids), ONE_CURRENCY_TOLERANCE * p.ids.length, "nothing is left past the Vault claim"
        );
        assertEq(_sLoss(p.ids), 0, "nobody is cut");
        uint256 snap = vm.snapshotState();

        _bothClaimsPayInFull(p);

        vm.revertToState(snap);
        uint256 floatBefore = meta.aU();
        keeper.markYield();
        assertEq(_sLoss(p.ids), 0, "a later mark cuts no holder");
        assertEq(meta.currency(p.dead).bLossU + meta.currency(p.live).bLossU, 0, "and no Guarantor");
        assertApproxEqAbs(floatBefore - meta.aU(), past, CLAIM_DUST, "the float spent the loss");
        _bothClaimsPayInFull(p);
    }

    /// @dev LEVER TWO, FOR A LOSS THE REALIZED EQUITY DOES NOT COVER. The close leaves a loss past the rent, and both
    /// claims still wait. The next `markYield` or `realizeForLoss` cuts the rent whole and then the holders, and after
    /// it the holder is paid `claim * sU / (sU + sLossU)` and the Guarantor its rent times the share the book kept.
    /// @dev Killed by: the gate off (the claims are paid before the raise).
    function test_governanceClose_aLossTheTakeDoesNotCoverKeepsTheClaimsWaitingUntilTheNextRaiseCutsThem() public {
        Pending memory p = _pendingFixture();
        _makePending(p, _closeCeiling() - 1e6);
        _declare(p.live);
        assertTrue(meta.currency(p.live).terminated, "the close closed the live currency");
        uint256 left = _pastTheVaultClaim(p.ids);
        uint256 rent = _rent(p.ids);
        assertGt(
            left, rent + ONE_CURRENCY_TOLERANCE * p.ids.length, "not vacuous: the close leaves a loss past the rent"
        );
        assertEq(_sLoss(p.ids), 0, "and cuts nobody");

        vm.prank(p.holder);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__ForcedRealizationRequired.selector, left, rent));
        meta.claimFiat(p.dead, p.fiat);
        _rentClaimWaits(p.dead, abi.encodeWithSelector(RENT_WAITS, left));
        uint256 snap = vm.snapshotState();

        keeper.markYield();
        uint256 cut = _sLoss(p.ids);
        _afterTheRaiseTheClaimsPayTheShareTheCutLeft(p, left, rent);

        vm.revertToState(snap);
        keeper.realizeForLoss();
        assertEq(_sLoss(p.ids), cut, "realizeForLoss books the same cut");
        _afterTheRaiseTheClaimsPayTheShareTheCutLeft(p, left, rent);
    }

    function _afterTheRaiseTheClaimsPayTheShareTheCutLeft(Pending memory p, uint256 left, uint256 rent) internal {
        assertEq(_rent(p.ids), 0, "the rent is cut whole");
        assertApproxEqAbs(_sLoss(p.ids), left - rent, CLAIM_DUST, "and the holders are cut what is left past it");
        DataTypes.Currency memory c = meta.currency(p.dead);
        uint256 owed = ssAMMHook(address(c.ssammKey.hooks)).claimableRent(issuer);
        uint256 expected = _expectedPay(p.dead, p.fiat);
        assertEq(_claimAndCheckTheEscrow(p.dead, p.holder, p.fiat), expected, "the holder's share");
        assertEq(meta.claimRent(p.dead, issuer), Math.mulDiv(owed, c.bU, c.bU + c.bLossU), "and the rent share");
    }

    /// @dev THE RENT CHECKPOINT'S COST ON THE LIQUIDITY PATH, MEASURED RATHER THAN ESTIMATED. Every
    /// share change now staticcalls the core for `a_B` and writes the holder's debt, which is the
    /// one write no correct accumulator can avoid -- the cheaper shapes are the ones that
    /// misattribute. This is a user-facing path, so the number is pinned here and a regression in it
    /// fails a test rather than being discovered in a gas report nobody reads.
    /// @dev THE BOUND IS DELIBERATELY LOOSE AND ONE-SIDED. It is not asserting today's figure to the
    /// gas -- that would fail on any v4 or fork change and teach nothing -- it is asserting that the
    /// checkpoint stays a fraction of the deposit it rides on.
    /// @dev THE A/B IS NOT IN THIS TEST AND CANNOT BE, because the counterfactual is a DIFFERENT
    /// BUILD -- one with `_checkpointRent` and the debt write removed from `ssAMMHook._mint` and
    /// `_burn`. Run in a scratch worktree against this same fork, `--isolate`, on a currency whose
    /// accumulator has already moved:
    ///
    ///                         with the seam   without it     the seam costs
    ///   add, holder's first     224,356         194,601        +29,755  (13.3%)
    ///   add, same holder again  190,166         177,509        +12,657  ( 6.7%)
    ///   remove                  211,954         198,911        +13,043  ( 6.2%)
    ///
    /// The cold add is dominated by ONE term, the 20k zero-to-non-zero SSTORE of the holder's debt
    /// row, which is paid once per holder per pool and is the write no correct accumulator can
    /// avoid. The steady-state figures are the two below it. The remaining ~7k on the cold path is
    /// the two binder slots, the cold account access to the core and its `rentPerShare` read.
    function test_addLiquidity_theRentCheckpointStaysAFractionOfTheDeposit() public {
        bytes32 id = _terminable();

        // A deposit while the accumulator is still at zero: the checkpoint runs in full -- staticcall,
        // read, and a debt write of zero over zero -- but banks nothing.
        _addGuarantor(id, makeAddr("beforeRent"), 1e24);
        uint256 quiet = lastAddGas;

        // And one after rent has accrued, where the debt write lands on a cold slot with a real
        // value in it. The difference is what the accumulator costs a depositor.
        _accrueRent(id, MINT_IN);
        _addGuarantor(id, makeAddr("afterRent"), 1e24);
        uint256 loaded = lastAddGas;

        // And the same holder depositing a second time, where the debt slot and the core's account
        // are both warm: the difference from their first deposit is the checkpoint's COLD premium,
        // which is the part a depositor pays once.
        _addGuarantor(id, makeAddr("afterRent"), 1e24);
        uint256 warm = lastAddGas;

        emit log_named_uint("addLiquidity, quiet accumulator (gas) ", quiet);
        emit log_named_uint("addLiquidity, accrued accumulator (gas)", loaded);
        emit log_named_uint("addLiquidity, same holder again (gas)  ", warm);
        emit log_named_uint("the accumulator's marginal cost (gas)  ", loaded - quiet);
        emit log_named_uint("the checkpoint's cold premium (gas)    ", loaded - warm);

        // A bound rather than a fixture: what must hold is that the checkpoint stays a small
        // fraction of the v4 deposit it rides on, not that today's figure never moves.
        assertLt(loaded - quiet, 30_000, "the accumulator's cost on the deposit path has grown");
    }

    /*  the Guarantor's in-kind claim  */

    /// @notice D97 and D117 together, against a REAL core rather than the hook suite's stand-in: once
    /// the currency is closed, the in-kind claim pays a Guarantor's whole book at once, with no
    /// `tau`. The core admits it only on a terminated currency, where skipping `tau` is the point;
    /// on a live one it would be a way round the commitment lock.
    /// @dev WHAT COMES BACK IS THE CORPSE, and deliberately. The fiat leg of a terminated currency
    /// is a token whose venue is shut; the Guarantor receives it as it stands, and its worth is
    /// whatever `claimFiat` settles it at, not something this path converts or makes whole.
    function test_claimBook_paysTheWholeBookAfterTheClose() public {
        bytes32 id = _terminable();
        address g = makeAddr("bookClaimant");
        _addGuarantor(id, g, 1e24);
        _declare(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertTrue(c.terminated, "not vacuous: the venue really is closed");
        ssAMMHook hookOf = ssAMMHook(address(c.ssammKey.hooks));
        uint256 ftBefore = IERC20(address(c.ft)).balanceOf(g);
        uint256 fiatBefore = IERC20(Addresses.CNGN).balanceOf(g);

        vm.prank(g);
        (uint256 ftOut, uint256 fiatOut) = keeper.claimBook(id);

        assertGt(ftOut, 0, "the fiat leg came back in kind");
        assertGt(fiatOut, 0, "and so did the stable leg");
        assertEq(IERC20(address(c.ft)).balanceOf(g) - ftBefore, ftOut, "the vFiat reached the Guarantor");
        assertEq(IERC20(Addresses.CNGN).balanceOf(g) - fiatBefore, fiatOut, "and the cNGN with it");
        assertEq(hookOf.shares(g), 0, "the whole position is gone");
    }

    /// @notice THE D96 CASE THE PENDING BALANCE EXISTS FOR, driven through the named door: a
    /// Guarantor who claims their WHOLE book and only then claims rent is paid the rent their
    /// shares earned before the burn. `claimBook` runs `_checkpointRent` first, so it banks what
    /// those shares earned before the row moves.
    /// @dev Killed by: re-basing the debt without crediting pending. At zero shares
    /// `g_i * a_B - d_i` is zero at best, so the cheaper checkpoint would silently destroy the rent
    /// of everyone who takes their book before collecting -- and this is the door that makes that
    /// ORDER the natural one, since a Guarantor leaving the protocol reaches for the book first.
    function test_claimBook_leavesTheRentStandingForTheGuarantorToCollect() public {
        bytes32 id = _terminable();
        address g = makeAddr("bookThenRent");
        _addGuarantor(id, g, 1e24);
        _accrueRent(id, MINT_IN);

        ssAMMHook hookOf = ssAMMHook(address(meta.currency(id).ssammKey.hooks));
        _declare(id);
        uint256 owed = hookOf.claimableRent(g);
        assertGt(owed, 0, "not vacuous: the shares had earned rent before the claim");

        vm.prank(g);
        keeper.claimBook(id);
        assertEq(hookOf.shares(g), 0, "the book is gone");

        assertEq(hookOf.claimableRent(g), owed, "and the rent did not go with it");
        assertEq(meta.claimRent(id, g), owed, "it is still collectable, to the unit");
        assertEq(IERC20(Addresses.USDC).balanceOf(g), owed, "and the dollars reached the Guarantor");
    }

    /*  the senior claim  */

    /// @dev Canon's senior claim at the rate the touch locked: `d_U = d_F / lockedD`, floored to 6
    /// dp with the residue protocol-side. The expectation is computed from the LOCK rather than from
    /// anything live, which is what makes this a statement about the lock rather than about the pool.
    function test_claimFiat_paysAtTheLockedRate() public {
        (bytes32 id, address holder, uint256 fiat) = _terminatedWithHolder();
        uint256 lockedD = meta.currency(id).lockedD;
        uint256 expected = Math.mulDiv(fiat, 1e18, lockedD) / 1e12;
        assertGt(expected, 0, "not vacuous: there are dollars to collect");

        vm.prank(holder);
        uint256 out = meta.claimFiat(id, fiat);

        assertEq(out, expected, "not the locked rate");
        assertEq(IERC20(Addresses.USDC).balanceOf(holder), out, "and the holder is who received it");
        assertEq(meta.currency(id).ft.balanceOf(holder), 0, "the fiat burnt");
    }

    /// @dev A live currency has no lock to settle against, so the claim is refused by name. Its
    /// holder's door is `contraction`, at the live price and through the pool.
    function test_claimFiat_refusesWhileActive() public {
        bytes32 id = _terminable();

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotTerminated.selector, id));
        meta.claimFiat(id, 1e18);
    }

    /// @dev A pause refuses the claim: the holder waits for the pause to end and is paid the same after it.
    /// Driven under a GLOBAL pause, the widest scope there is.
    function test_claimFiat_isPauseGatedAndPaysAfterThePause() public {
        (bytes32 id, address holder, uint256 fiat) = _terminatedWithHolder();

        vm.prank(_appointGuardian());
        meta.pause(true, bytes32(0), 7 days);
        assertTrue(_isPausedGlobal(meta), "not vacuous: the protocol really is stopped");

        vm.prank(holder);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__ProtocolPaused.selector, block.timestamp + 7 days));
        meta.claimFiat(id, fiat);

        vm.warp(block.timestamp + 7 days);
        vm.prank(holder);
        assertGt(meta.claimFiat(id, fiat), 0, "the claim is paid once the pause ends");
    }

    /// @dev STAGE 5 IS BOOKED AT THE RAISE, AND ITS WHOLE POINT IS THAT ORDER DOES NOT MATTER. Two holders
    /// of one closed currency, a loss past the Vault claim, every position and the rent, and the claims run
    /// in both orders from the same state. Each holder is paid the same in both, and that payment is the
    /// share of their locked-rate claim that the cut left: the escrow still standing over the escrow and
    /// the cut together.
    /// @dev Killed by: paying the claim in full while escrow remains (first come, first served, the
    /// first holder takes 100%); by reading the share after the escrow falls (the second holder is
    /// paid against a smaller denominator); by decrementing the escrow by the payout instead of the
    /// claim (the loss never leaves the books and the second holder absorbs the first one's share).
    function test_claimFiat_paysEveryHolderTheSameShareWhateverTheOrder() public {
        (bytes32 a, address first, uint256 fiatFirst, address second, uint256 fiatSecond) = _twoHoldersPastTheRent();

        uint256 uncovered = meta.currency(a).sLossU;
        uint256 standing = meta.currency(a).sU + uncovered;
        assertGt(uncovered, 0, "not vacuous: the holders carry a loss, booked at the raise");
        assertLt(uncovered, standing, "and custody still covers part of their claims");
        assertApproxEqAbs(_mU(_ids(a)), _valueAum(), 2, "and nothing stands unbooked");

        uint256 snap = vm.snapshotState();
        uint256 paidFirst = _claimAll(a, first, fiatFirst);
        uint256 paidSecond = _claimAll(a, second, fiatSecond);
        vm.revertToState(snap);
        uint256 paidSecondFirst = _claimAll(a, second, fiatSecond);
        uint256 paidFirstSecond = _claimAll(a, first, fiatFirst);

        assertApproxEqAbs(paidFirst, paidFirstSecond, 1, "the first holder is paid the same in either order");
        assertApproxEqAbs(paidSecond, paidSecondFirst, 1, "and so is the second");

        uint256 lockedD = meta.currency(a).lockedD;
        uint256 claimFirst = Math.mulDiv(fiatFirst, 1e18, lockedD) / 1e12;
        uint256 claimSecond = Math.mulDiv(fiatSecond, 1e18, lockedD) / 1e12;
        assertEq(paidSecondFirst, Math.mulDiv(claimSecond, standing - uncovered, standing), "canon's share, first");
        assertApproxEqAbs(
            paidFirstSecond,
            Math.mulDiv(claimFirst, standing - uncovered, standing),
            1,
            "and the same share second, to the rounding of one floor"
        );
    }

    /// @dev A LIVE POSITION'S DEPTH NEVER SIZES A HOLDER'S PAYOUT. Between a loss and the raise, a live
    /// sibling's liquid capacity still stands in front of the holders, and that capacity reads the
    /// vpAMM spot price -- which a claimant can swap in the same transaction, since `claimFiat` is not
    /// the keeper's fresh lock. So a claim that the capacity would decide is refused, and the
    /// permissionless raise unblocks it: after `realizeForLoss` the capacity is zero and the claim pays.
    /// @dev Killed by: subtracting the capacity from the loss inside `claimFiat`, which pays this claim
    /// in full off a figure a swap can move.
    function test_claimFiat_refusesWhileALivePositionStandsInFront() public {
        (bytes32 dead, address holder, uint256 fiat) = _terminatedWithHolder();
        bytes32 live = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(dead, live);
        assertGt(_capacityTotal(), 0, "not vacuous: the live sibling has depth to realize");
        _loseVenueShares(_vaultClaim(ids) + _rent(ids) + SHORTFALL, ids);

        vm.prank(holder);
        vm.expectPartialRevert(Errors.Core__ForcedRealizationRequired.selector);
        meta.claimFiat(dead, fiat);

        // The raise realizes only what the loss needs, so the sibling keeps depth -- and the claim must
        // not stay refused on that: once the positions have covered the loss, it is paid in full.
        keeper.realizeForLoss();
        assertGt(_capacityTotal(), 0, "not vacuous: the sibling still has depth after the raise");
        uint256 claim = Math.mulDiv(fiat, 1e18, meta.currency(dead).lockedD) / 1e12;
        assertEq(_claimAll(dead, holder, fiat), claim, "and the claim goes through, in full");
    }

    /// @dev A LIVE CURRENCY WITH NO LIQUID CAPACITY STILL STANDS IN FRONT OF THE HOLDERS. Its position
    /// equity past the liquid gauge is realized only when the raise closes it, so until then a claim
    /// may not be cut. A first loss the positions cover exactly drains the sibling's gauge and leaves it
    /// live; a second loss past the rent then refuses the claim, and the raise closes the sibling.
    /// @dev Killed by: gating on the liquid capacity (it reads zero, so the claim is cut before the
    /// sibling's equity absorbs anything); by counting a live currency's holders among the fiat claims
    /// (the share is spread over holders who are never cut, and the loss stays unabsorbed).
    function test_claimFiat_refusesWhileALiveCurrencyWithNoCapacityStandsInFront() public {
        (bytes32 dead, address holder, uint256 fiat) = _terminatedWithHolder();
        bytes32 live = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(dead, live);
        _loseVenueShares(_vaultClaim(ids) + _capacityTotal(), ids);
        keeper.realizeForLoss();
        assertFalse(meta.currency(live).terminated, "not vacuous: the positions covered the first loss");
        assertEq(_capacityTotal(), 0, "and the sibling has no liquid capacity left");

        _loseVenueShares(_vaultClaim(ids) + _rent(ids) + SHORTFALL, ids);
        vm.prank(holder);
        vm.expectPartialRevert(Errors.Core__ForcedRealizationRequired.selector);
        meta.claimFiat(dead, fiat);

        keeper.markYield();
        keeper.markYield();
        assertTrue(meta.currency(live).terminated, "the raise closed the sibling");
        assertEq(_rent(ids), 0, "and the loss reached past the rent");

        // Every holder now stands in a closed currency, and each claim is paid the share of their
        // escrow that the cut left.
        DataTypes.Currency memory closed = meta.currency(dead);
        assertGt(_sLoss(ids), 0, "not vacuous: the holders carry a loss, booked at the raise");
        assertGt(closed.sLossU, 0, "and the first closed currency bears its part");
        assertApproxEqAbs(_mU(ids), _valueAum(), 2, "and nothing stands unbooked");
        uint256 claim = Math.mulDiv(fiat, 1e18, closed.lockedD) / 1e12;
        assertEq(
            _claimAll(dead, holder, fiat),
            Math.mulDiv(claim, closed.sU, closed.sU + closed.sLossU),
            "the closed holders' share"
        );
    }

    /// @dev A LOSS THE LIVE CURRENCIES' EQUITY COVERS STAYS PENDING, AND SO DOES THE REFUSAL. The raise pulls what
    /// the pools give, closes nothing and cuts nobody, so the sibling stays live and a closed currency's claim past
    /// the rent stays refused until a later mark places the loss or the venue recovers.
    /// @dev Killed by: cutting the rent while the close is not due (the rent falls with the loss still pending).
    function test_claimFiat_staysRefusedWhileALossInsideTheEquityIsPending() public {
        (bytes32 dead, address holder, uint256 fiat) = _terminatedWithHolder();
        bytes32 live = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(dead, live);
        uint256 rent = _rent(ids);
        assertGt(rent, 0, "not vacuous: there is rent to cut");
        _loseVenueShares(_closeCeiling() - 1e6, ids);

        keeper.realizeForLoss();
        assertFalse(meta.currency(live).terminated, "the loss is inside the equity: nothing closes");
        assertEq(_rent(ids), rent, "and nobody is cut");
        assertEq(meta.currency(dead).sLossU, 0, "not the closed holders either");

        vm.prank(holder);
        vm.expectPartialRevert(Errors.Core__ForcedRealizationRequired.selector);
        meta.claimFiat(dead, fiat);
    }

    /// @dev Stage 5 never fires while something senior to the holders can still absorb the loss: with
    /// the loss past the Vault claim and every position but inside the rent, a claim is paid in full
    /// even before any mark books the rent down.
    /// @dev Killed by: leaving the rent out of the share (the claim is cut by a loss Beta stands in
    /// front of).
    function test_claimFiat_paysInFullWhileTheRentCoversTheLoss() public {
        (bytes32 id, address holder, uint256 fiat) = _terminatedWithHolder();
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        uint256 rent = meta.currency(id).bU;
        assertGt(rent, 1, "not vacuous: there is rent to stand in front");
        _impairTo(_vaultClaim(_ids(id)) + rent / 2, _ids(id));

        uint256 claim = Math.mulDiv(fiat, 1e18, meta.currency(id).lockedD) / 1e12;
        vm.prank(holder);
        assertEq(meta.claimFiat(id, fiat), claim, "the holder is paid the whole claim");
    }

    /*  the holders' cut, booked at the raise  */

    bytes32 internal constant CLAIMS_WRITTEN_DOWN_TOPIC = keccak256("ClaimsWrittenDown(bytes32,uint256)");
    bytes32 internal constant RENT_WRITTEN_DOWN_TOPIC = keccak256("RentWrittenDown(bytes32,uint256)");
    bytes32 internal constant REALIZED_TOPIC = keccak256("Realized(uint256,uint256,uint256)");
    bytes4 internal constant PURSE_WAITS = bytes4(keccak256("Core__ManagerFeeWaitsForReservation(uint256,uint256)"));

    function test_registerCurrency_startsWithNoHoldersCut() public {
        bytes32 id = _terminable();
        assertEq(meta.currency(id).sLossU, 0, "no claim has been written off at registration");
    }

    function _sLoss(bytes32[] memory ids) internal view returns (uint256 total) {
        for (uint256 i = 0; i < ids.length; i++) {
            total += meta.currency(ids[i]).sLossU;
        }
    }

    /// @dev The log index and the amount of the first event of `topic0` on `ccy`, or `type(uint256).max` when none
    function _firstEvent(Vm.Log[] memory logs, bytes32 topic0, bytes32 ccy)
        internal
        view
        returns (uint256 at, uint256 amount)
    {
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(meta) || logs[i].topics[0] != topic0) continue;
            if (logs[i].topics[1] != ccy) continue;
            return (i, abi.decode(logs[i].data, (uint256)));
        }
        return (type(uint256).max, 0);
    }

    function _lastIndexOf(Vm.Log[] memory logs, bytes32 topic0) internal view returns (uint256 at) {
        at = type(uint256).max;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(meta) && logs[i].topics[0] == topic0) at = i;
        }
    }

    /// @dev A loss past the Vault claim, every position and the rent of two currencies is booked by the raise
    /// itself: the rent first, then the holders' claims, in proportion to each closed currency's escrow, with one
    /// event for each cut after the closes. Once the float is spent nothing is left unbooked.
    /// @dev Killed by: not booking the holders' cut (sLossU stays 0); booking it by the wrong weight (the
    /// shares do not follow the escrows); booking it before the closes or not saying so (the event order).
    function test_markYield_booksTheHoldersCutAtTheRaiseInProportionToEachClosedEscrow() public {
        bytes32 a = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        bytes32 b = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(a, b);
        uint256 rentA = meta.currency(a).bU;
        uint256 rentB = meta.currency(b).bU;
        _impairTo(_vaultClaim(ids) + _capacityTotal() + SHORTFALL, ids);

        vm.recordLogs();
        keeper.markYield();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        DataTypes.Currency memory ca = meta.currency(a);
        DataTypes.Currency memory cb = meta.currency(b);
        assertTrue(ca.terminated && cb.terminated, "the raise closed both");
        assertEq(
            ca.sLossU + cb.sLossU,
            GAP_PAST_THE_VAULT_CLAIM - rentA - rentB - EXACT_POOL_RAISE_GAIN,
            "the cut is the loss past the rent"
        );
        {
            uint256 escrowA = ca.sU + ca.sLossU;
            uint256 escrowB = cb.sU + cb.sLossU;
            assertApproxEqAbs(
                ca.sLossU * escrowB,
                cb.sLossU * escrowA,
                escrowA + escrowB,
                "each currency bears its share of the escrow"
            );
        }
        (uint256 atA, uint256 amountA) = _firstEvent(logs, CLAIMS_WRITTEN_DOWN_TOPIC, a);
        (uint256 atB, uint256 amountB) = _firstEvent(logs, CLAIMS_WRITTEN_DOWN_TOPIC, b);
        assertEq(amountA, ca.sLossU, "the event reports the cut of the first currency");
        assertEq(amountB, cb.sLossU, "and of the second");
        (uint256 atRent,) = _firstEvent(logs, RENT_WRITTEN_DOWN_TOPIC, a);
        assertLt(_lastIndexOf(logs, TERMINATED_TOPIC), atRent, "the rent is cut after the closes");
        assertLt(atRent, atA, "and the holders after the rent");
        assertLt(atA, atB, "in registration order");
        assertLt(atB, _lastIndexOf(logs, REALIZED_TOPIC), "before the raise reports");

        keeper.markYield();
        assertEq(meta.aU(), 0, "the float is spent to the unit");
        assertApproxEqAbs(_mU(ids), _valueAum(), 2, "and nothing is left unbooked");
    }

    /// @dev A first cut takes the last unit a closed currency's escrow kept after its holders left. The next cut finds
    /// that currency with nothing to give and moves on to the next one.
    /// @dev Killed by: announcing a write-down of zero for the empty escrow.
    function test_markYield_cutsNoClaimFromAClosedCurrencyThatHoldsNothing() public {
        hookTau = 1 days; // the Issuer walks out of its genesis book first, inside the gate's `tauStale`
        bytes32 emptied = _openCurrency(ZETA_HALF, "WFX");
        _exitGenesisBook(meta, emptied);
        _contraction(emptied, issuer, meta.currency(emptied).ft.balanceOf(issuer), issuer);
        bytes32 held = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(emptied, held);
        _impairTo(_vaultClaim(ids) + _capacityTotal() + SHORTFALL, ids);
        keeper.markYield();

        DataTypes.Currency memory e1 = meta.currency(emptied);
        DataTypes.Currency memory h1 = meta.currency(held);
        assertTrue(e1.terminated && h1.terminated, "not vacuous: both are closed");
        assertEq(e1.sU, 0, "not vacuous: the first cut left the emptied escrow with nothing");
        assertEq(e1.sLossU, 1, "the one unit it kept");

        uint256 second = h1.sU / 4;
        _repriceVenue(aycValueOf(meta) - second);
        vm.recordLogs();
        keeper.markYield();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        DataTypes.Currency memory e2 = meta.currency(emptied);
        DataTypes.Currency memory h2 = meta.currency(held);
        (uint256 atEmptied,) = _firstEvent(logs, CLAIMS_WRITTEN_DOWN_TOPIC, emptied);
        assertEq(atEmptied, type(uint256).max, "no write-down is announced for the empty escrow");
        assertEq(e2.sLossU, e1.sLossU, "and nothing more is booked against it");
        assertGt(h2.sLossU, h1.sLossU, "the holders of the other currency bear the second cut");
        (, uint256 amount) = _firstEvent(logs, CLAIMS_WRITTEN_DOWN_TOPIC, held);
        assertEq(amount, h2.sLossU - h1.sLossU, "all of it, in one event");
    }

    /// @dev A second loss after a cut is cut over the closed currencies in proportion to what each still holds, `sU`,
    /// and not to `sU + sLossU`. The weights are over the sum of the standing escrows, so a weight that counts the cut
    /// as well asks the first currency for more than its share and leaves the second less.
    /// @dev Killed by: weighting the second cut by `sU + sLossU` (the first currency takes about 2,500 of a second cut
    /// of 4,280 and the second 1,780, against 2,140 each).
    function test_markYield_aSecondCutFollowsTheStandingEscrowOfEachClosedCurrency() public {
        bytes32 a = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        bytes32 b = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(a, b);
        _impairTo(_vaultClaim(ids) + _capacityTotal() + SHORTFALL, ids);
        keeper.markYield();
        keeper.markYield();
        DataTypes.Currency memory a1 = meta.currency(a);
        DataTypes.Currency memory b1 = meta.currency(b);
        assertTrue(a1.terminated && b1.terminated, "not vacuous: both are closed");
        assertGt(a1.sLossU, 0, "and the first cut reached the first");
        assertGt(b1.sLossU, 0, "and the second");

        uint256 second = (a1.sU + b1.sU) / 4;
        _repriceVenue(aycValueOf(meta) - second);
        keeper.markYield();

        DataTypes.Currency memory a2 = meta.currency(a);
        DataTypes.Currency memory b2 = meta.currency(b);
        uint256 cutA = a2.sLossU - a1.sLossU;
        uint256 cutB = b2.sLossU - b1.sLossU;
        assertApproxEqAbs(cutA + cutB, second, 3, "the second cut is the second loss");
        assertApproxEqAbs(
            cutA * b1.sU, cutB * a1.sU, a1.sU + b1.sU, "each currency bears its share of the standing escrow"
        );
    }

    /// @dev A loss the live currencies' equity covers is pending: no rent and no holder is cut. When it deepens
    /// until the close is due, the raise closes the sibling and cuts the rent and then the holders, and the
    /// closed holder's claim is paid the share the cut left.
    /// @dev Killed by: booking while the close is not due (the holders are cut with a position still standing in
    /// front of them); not booking at the due raise.
    function test_realizeForLoss_aPendingLossCutsNobodyAndTheDeeperLossThatMakesTheCloseDueCutsTheHolders() public {
        (bytes32 dead, address holder, uint256 fiat) = _terminatedWithHolder();
        bytes32 live = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(dead, live);
        uint256 rent = _rent(ids);
        _loseVenueShares(_closeCeiling() - 1e6, ids);

        keeper.realizeForLoss();
        assertFalse(meta.currency(live).terminated, "the loss is inside the equity: nothing closes");
        assertEq(_rent(ids), rent, "no Guarantor is cut");
        assertEq(_sLoss(ids), 0, "and no holder is cut");
        vm.prank(holder);
        vm.expectPartialRevert(Errors.Core__ForcedRealizationRequired.selector);
        meta.claimFiat(dead, fiat);

        _loseVenueShares(_vaultClaim(ids) + _rent(ids) + SHORTFALL, ids);
        keeper.markYield();
        keeper.markYield();
        assertTrue(meta.currency(live).terminated, "the deeper loss closed the sibling");
        assertEq(_rent(ids), 0, "the rent is cut whole");
        assertGt(_sLoss(ids), 0, "and the holders are cut");
        assertApproxEqAbs(_mU(ids), _valueAum(), 2, "nothing is left unbooked");
        uint256 expected = _expectedPay(dead, fiat);
        assertEq(_claimAndCheckTheEscrow(dead, holder, fiat), expected, "the holder is paid the share");
    }

    /// @dev What a claim is paid on the ledger: the claim times the share of the escrow the cut left
    function _expectedPay(bytes32 id, uint256 fiat) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 claim = Math.mulDiv(fiat, 1e18, c.lockedD) / 1e12;
        return Math.mulDiv(claim, c.sU, c.sU + c.sLossU);
    }

    /// @dev Claims `fiat` and checks that the whole claim leaves the escrow: the payout out of the escrow, the
    /// rest out of the cut
    function _claimAndCheckTheEscrow(bytes32 id, address holder, uint256 fiat) internal returns (uint256 paid) {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 claim = Math.mulDiv(fiat, 1e18, c.lockedD) / 1e12;
        paid = _claimAll(id, holder, fiat);
        DataTypes.Currency memory d = meta.currency(id);
        assertEq(d.sU, c.sU - paid, "the escrow falls by what is paid");
        assertEq(d.sLossU, c.sLossU - (claim - paid), "and the cut by the rest of the claim");
    }

    /// @dev Two holders of one closed currency are paid the share the cut left, one claim after the other, and the
    /// whole claim leaves the escrow each time. A claim past the escrow and the cut together is refused by name,
    /// and a claim of exactly all of it is paid.
    /// @dev Killed by: retiring only the payout from the escrow (the cut never leaves and the second holder pays
    /// for the first); reading the share after the escrow falls; refusing against the escrow alone (the last
    /// claim is refused).
    function test_claimFiat_retiresTheWholeClaimAndRefusesPastTheEscrowAndTheCut() public {
        (bytes32 a, address first, uint256 fiatFirst, address second, uint256 fiatSecond) = _twoHoldersPastTheRent();
        DataTypes.Currency memory c = meta.currency(a);
        assertGt(c.sLossU, 0, "not vacuous: the raise booked a cut");
        uint256 owed = c.sU + c.sLossU;

        {
            uint256 fiatOver = Math.mulDiv((owed + 1) * USDC_TO_WAD, c.lockedD, 1e18, Math.Rounding.Ceil);
            uint256 claimOver = Math.mulDiv(fiatOver, 1e18, c.lockedD) / USDC_TO_WAD;
            assertEq(claimOver, owed + 1, "not vacuous: the claim is one unit past the escrow and the cut");
            deal(address(c.ft), first, fiatOver);
            vm.prank(first);
            vm.expectRevert(abi.encodeWithSelector(Errors.Core__ClaimExceedsEscrow.selector, claimOver, owed));
            meta.claimFiat(a, fiatOver);
            deal(address(c.ft), first, fiatFirst);
        }

        {
            uint256 paidFirst = _claimAndCheckTheEscrow(a, first, fiatFirst);
            uint256 paidSecond = _claimAndCheckTheEscrow(a, second, fiatSecond);
            assertLt(paidFirst, Math.mulDiv(fiatFirst, 1e18, c.lockedD) / USDC_TO_WAD, "the first holder bears the cut");
            assertLt(paidSecond, Math.mulDiv(fiatSecond, 1e18, c.lockedD) / USDC_TO_WAD, "and the second");
        }

        // The rest of the escrow and the cut go to a claim of exactly all of it.
        {
            DataTypes.Currency memory left = meta.currency(a);
            uint256 all = left.sU + left.sLossU;
            uint256 fiatAll = Math.mulDiv(all * USDC_TO_WAD, c.lockedD, 1e18, Math.Rounding.Ceil);
            assertEq(
                Math.mulDiv(fiatAll, 1e18, c.lockedD) / USDC_TO_WAD, all, "not vacuous: the claim is exactly all of it"
            );
            deal(address(c.ft), second, fiatAll);
            assertEq(
                _claimAndCheckTheEscrow(a, second, fiatAll), left.sU, "the last claim is paid what the escrow holds"
            );
        }
        assertEq(meta.currency(a).sU + meta.currency(a).sLossU, 0, "and nothing is left in either");
    }

    /// @dev Every currency is closed and the first cut is booked, then the venue loses more before any mark. A
    /// holder's claim is refused until a raise books the second cut: paying it in full now would pay it ahead of a
    /// loss that the raise then books to the holders who claim later. After the raise the claim is paid the share
    /// both cuts left.
    /// @dev Killed by: gating the refusal on a live currency alone (the claim is paid in full ahead of the cut).
    function test_claimFiat_refusesWhileAClosedLossIsUnbookedAndIsPaidTheShareOnceARaiseBooksIt() public {
        (bytes32 id, address first,, address second, uint256 fiatSecond) = _twoHoldersPastTheRent();
        bytes32[] memory ids = _ids(id);
        uint256 firstCut = meta.currency(id).sLossU;
        assertGt(firstCut, 0, "not vacuous: the first cut is booked");

        uint256 secondLoss = 5e6;
        _loseVenueShares(secondLoss, ids);
        assertEq(meta.currency(id).sLossU, firstCut, "the second loss is not booked yet");
        vm.prank(second);
        vm.expectPartialRevert(Errors.Core__ForcedRealizationRequired.selector);
        meta.claimFiat(id, fiatSecond);

        keeper.markYield();
        assertApproxEqAbs(
            meta.currency(id).sLossU, firstCut + secondLoss, CLAIM_DUST, "the raise booked the second cut"
        );
        uint256 expectSecond = _expectedPay(id, fiatSecond);
        assertEq(_claimAndCheckTheEscrow(id, second, fiatSecond), expectSecond, "the claim is paid");
        uint256 fiatFirst = meta.currency(id).ft.balanceOf(first);
        uint256 expectFirst = _expectedPay(id, fiatFirst);
        assertEq(_claimAndCheckTheEscrow(id, first, fiatFirst), expectFirst, "and so is the other holder's");
    }

    /// @dev The manager purse waits with the reservation: while the float cannot cover the reservation
    /// (`maxDraw()` below `aResU()`), `collectManagerFee` refuses by name, and one unit of residual is enough. With
    /// the float covering it, the purse is paid.
    /// @dev Killed by: dropping the gate (the purse is paid at a residual of one); gating on the float alone.
    function test_collectManagerFee_revertsExactlyWhenTheFloatCannotCoverTheReservation() public {
        _terminable();
        _reserveTheWholeFloatAndAccrue(100e6);
        uint256 purse = meta.tU();
        assertEq(meta.aU(), meta.aResU(), "the reservation holds the whole float");
        assertEq(meta.maxDraw(), meta.aResU(), "and with no loss the float covers it");

        uint256 snap = vm.snapshotState();
        meta.collectManagerFee(makeAddr("feeTo"), purse);
        assertEq(meta.tU(), 0, "the purse is paid while the float covers the reservation");

        vm.revertToState(snap);
        _impairByResidual(1);
        assertEq(meta.maxDraw(), meta.aResU() - 1, "one unit of residual and the float is short");
        vm.expectRevert(abi.encodeWithSelector(PURSE_WAITS, meta.maxDraw(), meta.aResU()));
        meta.collectManagerFee(makeAddr("feeTo"), purse);
        assertEq(meta.tU(), purse, "the purse is untouched");
        assertEq(meta.aResU(), meta.aU(), "and so is the reservation");
    }

    /// @dev The gate is exactly `maxDraw() < aResU()`, over a free float of any size and a residual of any size.
    /// @dev Run count capped per profile; see test_fuzz_claimFiat_preservesUnmarkedYield.
    /// @dev Unoptimized, 1,000 runs took 46.8 seconds, so the default profile is capped at 32.
    /// forge-config: default.fuzz.runs = 32
    /// forge-config: pr.fuzz.runs = 200
    /// forge-config: ci.fuzz.runs = 500
    function test_fuzz_collectManagerFee_followsMaxDrawAgainstTheReservation(uint256 reserveSeed, uint256 residualSeed)
        public
    {
        _terminable();
        vm.prank(lp);
        meta.accrueManagerFee(100e6);
        uint256 toReserve = bound(reserveSeed, 0, meta.aU());
        vm.prank(lp);
        meta.reserveFloat(toReserve);
        uint256 purse = meta.tU();
        uint256 residual = bound(residualSeed, 0, meta.aU() + 1_000e6);
        if (residual != 0) _impairByResidual(residual);

        bool refused = meta.maxDraw() < meta.aResU();
        if (refused) vm.expectRevert(abi.encodeWithSelector(PURSE_WAITS, meta.maxDraw(), meta.aResU()));
        meta.collectManagerFee(makeAddr("feeTo"), purse);
        assertEq(meta.tU(), refused ? purse : 0, "the purse is paid exactly when the float covers the reservation");
    }

    function _reserveTheWholeFloatAndAccrue(uint256 fee) internal {
        vm.startPrank(lp);
        meta.accrueManagerFee(fee);
        meta.reserveFloat(type(uint256).max);
        vm.stopPrank();
    }

    /// @dev THE SENIORITY ORDER AS A PROPERTY, OVER THE WHOLE RANGE OF LOSSES: a stage-4 write-down
    /// that fires while the Vault's claim or any position can still absorb the loss is what costs
    /// junior holders their subordination. Marked to rest, the rent falls only past the float, the
    /// escrow stages and every position, and by no more than what is past them.
    /// @dev Run count capped per profile; see test_fuzz_claimFiat_preservesUnmarkedYield.
    /// @dev Unoptimized, 1,000 runs took 34.1 seconds, so the default profile is capped at 32.
    /// forge-config: default.fuzz.runs = 32
    /// forge-config: pr.fuzz.runs = 1000
    /// forge-config: ci.fuzz.runs = 2500
    function test_fuzz_markYield_writesTheRentDownOnlyPastTheVaultClaimAndEveryPosition(uint256 lossSeed) public {
        bytes32 a = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        bytes32 b = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(a, b);
        uint256 front = _vaultClaim(ids) + _capacityTotal();
        uint256 rent = _rent(ids);
        uint256 loss = bound(lossSeed, 1, front + rent + SHORTFALL);
        _impairTo(loss, ids);

        for (uint256 i = 0; i < 3; i++) {
            keeper.markYield();
        }

        uint256 cut = rent - _rent(ids);
        if (loss <= front) assertEq(cut, 0, "the rent is untouched while the Vault and the positions cover");
        else assertLe(cut, loss - front, "and falls by no more than what is past them");
        if (cut != 0) {
            assertEq(_vaultClaim(ids), 0, "a cut rent means the Vault's claim is spent");
            assertEq(_capacityTotal(), 0, "and every position with it");
        }
    }

    function _rent(bytes32[] memory ids) internal view returns (uint256 total) {
        for (uint256 i = 0; i < ids.length; i++) {
            total += meta.currency(ids[i]).bU;
        }
    }

    /// @dev Everything that absorbs a loss before the rent, MEASURED rather than summed: the float, the
    /// escrow stages and the liquid capacity, plus what the closes themselves release to the float --
    /// cancelling a closed currency's parked R moves its dollars there. A throwaway loss past all of it
    /// is marked to rest, and what it wrote off the holders is read back off the books.
    function _frontOfTheRent(bytes32[] memory ids) internal returns (uint256 front) {
        uint256 snap = vm.snapshotState();
        uint256 loss = _vaultClaim(ids) + _capacityTotal() + _rent(ids) + SHORTFALL;
        uint256 rent = _rent(ids);
        _loseVenueShares(loss, ids);
        keeper.markYield();
        keeper.markYield();
        assertEq(_rent(ids), 0, "the throwaway loss reached past the rent");
        assertGt(_sLoss(ids), 0, "and wrote the rest off the holders");
        front = loss - rent - _sLoss(ids);
        vm.revertToState(snap);
    }

    function _claimAll(bytes32 id, address holder, uint256 fiat) internal returns (uint256 paid) {
        uint256 before = IERC20(Addresses.USDC).balanceOf(holder);
        vm.prank(holder);
        paid = meta.claimFiat(id, fiat);
        assertEq(IERC20(Addresses.USDC).balanceOf(holder) - before, paid, "the payout reached the holder");
    }

    /// @dev A REAL LOSS, NOT A REPRICE: the adapter loses vault shares, so the venue's value, its
    /// withdrawals and the marks all run through the venue's own arithmetic. `_impairTo`'s mock pins
    /// the value to a constant, which a claim's withdrawal would then read as a recovery worth the
    /// payout -- right for a mark, wrong for a sequence of claims, where each payout must leave.
    function _loseVenueShares(uint256 residual, bytes32[] memory ids) internal {
        IERC4626 vault = adapter.vault();
        uint256 shares = vault.balanceOf(address(adapter));
        uint256 target = BackingBound.mU(meta, ids) - _idle() - residual;
        deal(address(vault), address(adapter), Math.mulDiv(shares, target, vault.previewRedeem(shares)));
    }

    /// @dev One currency with two outside holders, then a loss past the Vault claim, every position and
    /// the rent, marked to rest: the closes are done, the float and the rent are spent, and what stands
    /// is the holders' share alone.
    function _twoHoldersPastTheRent()
        internal
        returns (bytes32 id, address first, uint256 fiatFirst, address second, uint256 fiatSecond)
    {
        first = makeAddr("first");
        second = makeAddr("second");
        id = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        fiatFirst = _expansion(id, MINT_IN, first);
        fiatSecond = _expansion(id, MINT_IN_2, second);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(id);
        _loseVenueShares(_vaultClaim(ids) + _capacityTotal() + meta.currency(id).bU + SHORTFALL, ids);
        keeper.markYield();
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the escalation closed the currency");
        assertEq(meta.aU(), 0, "the float is spent");
        assertEq(meta.currency(id).bU, 0, "and so is the rent");
    }

    /*  a write-down shared over several currencies  */

    /// @dev The holders' cut the claims stage takes in the test below, in raw USDC units: an amount that no
    /// currency's share of the escrow divides
    uint256 internal constant UNEVEN_HOLDERS_CUT = 1_234_567_891;

    /// @dev Three live currencies whose rent and escrow books differ, each carrying rent built by round trips, and
    /// every idle dollar in the venue, so that a venue loss is the residual
    function _threeUnevenCurrencies() internal returns (bytes32[] memory ids) {
        ids = _ids(
            _fundedCurrency(ZETA_HALF, "NGN", MINT_IN),
            _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2),
            _fundedCurrency(ZETA_HALF, "KES", MINT_IN_3)
        );
        address trader = makeAddr("roundTripTrader");
        for (uint256 i = 0; i < ids.length; i++) {
            for (uint256 k = 0; k < RENT_ACCRUALS; k++) {
                _contraction(ids[i], trader, _expansion(ids[i], MINT_IN, trader), trader);
            }
        }
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
    }

    /// @dev What each currency's `topic` event announced in `logs`, in the order of `ids`
    function _announced(Vm.Log[] memory logs, bytes32 topic, bytes32[] memory ids)
        internal
        view
        returns (uint256[] memory takes)
    {
        takes = new uint256[](ids.length);
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(meta) || logs[i].topics[0] != topic) continue;
            for (uint256 k = 0; k < ids.length; k++) {
                if (logs[i].topics[1] == ids[k]) takes[k] += abi.decode(logs[i].data, (uint256));
            }
        }
    }

    function _sum(uint256[] memory values) internal pure returns (uint256 total) {
        for (uint256 i = 0; i < values.length; i++) {
            total += values[i];
        }
    }

    /// @dev Each currency's take is its pro-rata share of the cut rounded up, or the whole of what is left of it,
    /// and the takes sum to the cut. `books` are the shares before the cut, in the order of `ids`
    function _assertSharedToTheUnit(uint256[] memory takes, uint256[] memory books, uint256 cut) internal pure {
        uint256 total = _sum(books);
        assertEq(_sum(takes), cut, "the takes sum to the cut");
        uint256 left = cut;
        bool uneven;
        for (uint256 i = 0; i < takes.length; i++) {
            uint256 floored = Math.mulDiv(cut, books[i], total);
            if (floored * total != cut * books[i]) uneven = true;
            assertLe(takes[i], Math.min(floored + 1, left), "a take is never past its share rounded up");
            assertGe(takes[i], Math.min(floored, left), "and never under its share rounded down");
            left -= takes[i];
        }
        assertTrue(uneven, "not vacuous: some share of the cut does not divide");
    }

    /// @dev A loss that reaches into the rent but not the holders: the rent books of three currencies of unequal size
    /// are written down by exactly the cut, each by its share rounded up, and the books stay backed to the unit
    /// @dev Killed by: rounding the rent shares down in `_cutRent`, which books less than the cut and leaves the
    /// difference unbooked next to the float
    function test_markYield_aRentCutIsSharedOverThreeCurrenciesAndBooksTheWholeCut() public {
        bytes32[] memory ids = _threeUnevenCurrencies();
        uint256 rent = _rent(ids);
        uint256 front = _frontOfTheRent(ids);
        uint256 smallestCut = _closeCeiling() + 1 - front;
        assertLt(smallestCut, rent, "not vacuous: the rent outlasts the smallest cut a close makes");
        uint256 cut = smallestCut + (rent - smallestCut) / 2;
        _loseVenueShares(front + cut, ids);

        vm.recordLogs();
        keeper.markYield();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        uint256[] memory takes = _announced(logs, RENT_WRITTEN_DOWN_TOPIC, ids);
        assertEq(_sLoss(ids), 0, "the holders are not reached");
        assertEq(rent - _rent(ids), _sum(takes), "the rent falls by what was announced");
        assertEq(_sum(takes), cut, "and that is the whole cut");
        // The rent book each currency held when the cut ran: what stands plus what the cut took
        uint256[] memory books = new uint256[](ids.length);
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            assertEq(c.bLossU, takes[i], "each currency's lost side holds its take");
            books[i] = c.bU + c.bLossU;
        }
        _assertSharedToTheUnit(takes, books, _sum(takes));
        assertEq(_mU(ids) - _valueAum(), meta.aU(), "what stands unbooked is the Vault's take in the float, no more");
    }

    /// @dev A loss that reaches the holders: with every currency closed and the rent gone, the claims of three
    /// currencies of unequal escrow are cut by exactly the cut, each by its share rounded up
    /// @dev Killed by: rounding the claims shares down in `_cutClaims`
    function test_markYield_aClaimsCutIsSharedOverThreeCurrenciesAndBooksTheWholeCut() public {
        bytes32[] memory ids = _threeUnevenCurrencies();
        uint256 rent = _rent(ids);
        uint256 front = _frontOfTheRent(ids);
        _loseVenueShares(front + rent + UNEVEN_HOLDERS_CUT, ids);

        vm.recordLogs();
        keeper.markYield();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        uint256[] memory books = new uint256[](ids.length);
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            assertTrue(c.terminated, "every currency is closed");
            books[i] = c.sU + c.sLossU;
        }
        assertEq(_rent(ids), 0, "the rent is gone");
        uint256[] memory takes = _announced(logs, CLAIMS_WRITTEN_DOWN_TOPIC, ids);
        assertEq(_sLoss(ids), _sum(takes), "the holders' cut is what was announced");
        assertEq(_sum(takes), UNEVEN_HOLDERS_CUT, "and it is the whole cut");
        for (uint256 i = 0; i < ids.length; i++) {
            assertEq(meta.currency(ids[i]).sLossU, takes[i], "each currency's lost side holds its take");
        }
        assertEq(_mU(ids) - _valueAum(), meta.aU(), "what stands unbooked is the Vault's take in the float, no more");
        _assertSharedToTheUnit(takes, books, _sum(takes));
    }

    function _realizedUnmet() internal returns (uint256 unmet) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 topic = keccak256("Realized(uint256,uint256,uint256)");
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == topic) (,, unmet) = abi.decode(logs[i].data, (uint256, uint256, uint256));
        }
    }

    /// @dev It cannot drain past what the holder holds, which is the first bound a token gives it,
    /// and `Core__ClaimExceedsEscrow` stands behind that for a state where the two disagree.
    function test_claimFiat_cannotDrainPastTheEscrow() public {
        (bytes32 id, address holder,) = _terminatedWithHolder();

        DataTypes.Currency memory c = meta.currency(id);
        uint256 claim = Math.mulDiv(type(uint256).max, 1e18, c.lockedD) / USDC_TO_WAD;
        vm.prank(holder);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__ClaimExceedsEscrow.selector, claim, c.sU + c.sLossU));
        meta.claimFiat(id, type(uint256).max);
    }

    /// @notice Differential oracle for the senior claim's arithmetic
    /// (`test/differential/termination_claim.py`): an independent Python replica of
    /// `TerminationLib.claimFiat`'s payout, on exact integer arithmetic. Drives the holder's
    /// claim, then the Issuer's claim of everything left claimable, and checks each claim's
    /// `usdcOut` against the reference -- and that no R moved, because the touch already
    /// cancelled it all (ruling of 2026-10-08).
    /// @dev THE LAST CLAIM IS STILL THE EDGE WORTH DRIVING, FOR A NEW REASON. It used to be where
    /// the R burn met the end of the parked book; now it is where the escrow meets the end of the
    /// claims. The escrow is `ceil(W_F / lockedD)` and each claim floors, so the claims between
    /// them can never ask for more than it holds -- and this is the claim that would find out if
    /// they could. Reaching it needs the Issuer to take its own book first (D117's `claimBook`, no
    /// `tau`), so the holder and the Issuer between them hold everything claimable.
    function test_differential_claimFiatMatchesTheReferenceThroughTheLastClaim() public {
        bytes32 id = _openCurrency(ZETA_HALF, "NGN");
        address holder = makeAddr("differentialHolder");
        uint256 fiat = _expansion(id, MINT_IN, holder);
        _declare(id);

        vm.prank(issuer);
        keeper.claimBook(id);
        uint256 issuerFiat = meta.currency(id).ft.balanceOf(issuer);
        assertGt(issuerFiat, 0, "not vacuous: the Issuer holds a real book to claim");

        _assertClaimFiatMatchesReference(id, holder, fiat);
        _assertClaimFiatMatchesReference(id, issuer, issuerFiat);

        assertLe(meta.currency(id).sU, CLAIM_DUST, "the last claim left only the rounding dust in the escrow");
    }

    /// @dev One claim: reads the CURRENT state, asks the reference what it expects, drives the
    /// real claim, and checks `usdcOut`, and that neither the R supply nor the parked book moved.
    function _assertClaimFiatMatchesReference(bytes32 id, address holder, uint256 fiatAmount) internal {
        DataTypes.Currency memory c = meta.currency(id);
        uint256[3] memory want = _referenceClaimFiat(c.lockedD, c.sU, fiatAmount);
        assertEq(want[2], 0, "not vacuous: the reference admits this claim");

        uint256 supplyBefore = c.rt.totalSupply();
        vm.prank(holder);
        uint256 usdcOut = meta.claimFiat(id, fiatAmount);

        assertEq(usdcOut, want[0], "usdcOut matches the reference");
        DataTypes.Currency memory c2 = meta.currency(id);
        assertEq(c2.rt.totalSupply(), supplyBefore - want[1], "the R supply moved by exactly what the reference burns");
        assertEq(c2.zR, 0, "and the parked R book stays empty, as the touch left it");
    }

    /// @dev The reference over FFI, ABI-decoded as the three words it prints.
    function _referenceClaimFiat(uint256 lockedD, uint256 sU, uint256 fiatAmount)
        internal
        returns (uint256[3] memory out)
    {
        string[] memory inputs = new string[](5);
        inputs[0] = "python3";
        inputs[1] = "test/differential/termination_claim.py";
        inputs[2] = vm.toString(lockedD);
        inputs[3] = vm.toString(sU);
        inputs[4] = vm.toString(fiatAmount);
        return abi.decode(vm.ffi(inputs), (uint256[3]));
    }

    /// @notice Differential oracle for the collateral-driven close
    /// (`test/differential/termination_terminate.py`): an independent Python replica of
    /// `TerminationLib.terminate`'s whole effect -- the balanced vpAMM pull that unwinds the
    /// full-range position, the exercise of the protocol's own parked fiat against the parked
    /// R book, and the three-claim partition. The hand-reasoned conservation-identity tests
    /// above (`test_terminate_sweepsTheWholePurseIntoTheVaultsTake` and its sibling) already
    /// check the partition's TOTAL against an algebraic identity; this checks every
    /// intermediate that feeds it -- the pull's own rounding (`rGot`/`fGot`, `v4`'s removal-side
    /// floor) and the exercise's own floors (`rExercised`/`requiredF`/`usdcToHub`) -- against an
    /// independent reference, not just the sum they add up to. `_terminable()`'s `zeta = 0.5`
    /// genesis: a real purse for the partition to sweep, headroom non-zero, the same corner
    /// `test_terminate_sweepsTheWholePurseIntoTheVaultsTake` checks by hand.
    function test_differential_terminateMatchesTheReference() public {
        _assertTerminateMatchesReference(_terminable());
    }

    /// @notice The same oracle, the other corner: a `ZETA_NONE` genesis with no buffer at all,
    /// so headroom is zero and the take is the exercise alone -- the same corner
    /// `test_terminate_alsoClosesAVfeWhosePurseIsAlreadyEmpty` checks by hand. A separate test,
    /// not a second call in the one above: `_genesis`'s own registry-wide watermark check is
    /// written for a pristine registry and does not expect a second registration after an
    /// earlier currency in the same test has already terminated.
    function test_differential_terminateMatchesTheReferenceAtTheZeroBufferCorner() public {
        _assertTerminateMatchesReference(_genesis(ZETA_NONE, "KES"));
    }

    /// @dev One close: reads the CURRENT state, asks the reference what it expects, drives the
    /// real close, and checks the vault's take, the float, and every ledger field the partition
    /// touches against it.
    function _assertTerminateMatchesReference(bytes32 id) internal {
        DataTypes.Currency memory c = meta.currency(id);
        (uint256 reserve0, uint256 reserve1, uint256 priceReserve0, uint256 priceReserve1) =
            _vpammLedgerState(c.vpammKey);

        uint256[11] memory want = _referenceTerminate(
            TerminateReferenceParams({
                reserve0: reserve0,
                reserve1: reserve1,
                priceReserve0: priceReserve0,
                priceReserve1: priceReserve1,
                ftIsCurrency0: c.ftIsCurrency0,
                ftSupply: c.ft.totalSupply(),
                rtSupply: c.rt.totalSupply(),
                zF: c.zF,
                zR: c.zR,
                sU: c.sU,
                hU: c.hU,
                qU: c.qU,
                aU: meta.aU(),
                lockedD: _dMark(meta, id)
            })
        );

        uint256 take = _declare(id);

        DataTypes.Currency memory c2 = meta.currency(id);
        assertEq(take, want[0], "vaultTake matches the reference");
        assertEq(meta.aU(), want[1], "the float landed exactly where the reference predicted");
        assertEq(c2.zR, want[7], "Z_R after matches the reference, through the pull and the exercise");
        assertEq(c2.zF, want[8], "Z_F after matches the reference, through the pull and the exercise");
        assertEq(c2.sU, want[9], "S_U after matches the reference, through the exercise and the partition");
        assertEq(c2.hU, 0, "H_U is swept to zero, as the partition always leaves it");
        assertEq(c2.qU, 0, "Q_U is swept to zero, as the partition always leaves it");
    }

    /// @dev The vpAMM's live reserves and the pair its price is read from, both in the key's currency order,
    /// as the hook's ledger holds them
    function _vpammLedgerState(PoolKey memory vpammKey)
        internal
        view
        returns (uint256 reserve0, uint256 reserve1, uint256 priceReserve0, uint256 priceReserve1)
    {
        IvpAMMHook hook = IvpAMMHook(address(vpammKey.hooks));
        (reserve0, reserve1) = hook.reserves(PoolIdLibrary.toId(vpammKey));
        (priceReserve0, priceReserve1) = hook.priceReserves(PoolIdLibrary.toId(vpammKey));
    }

    /// @dev `_referenceTerminate`'s FFI arguments, passed by reference (one memory pointer)
    /// rather than 13 scalar parameters: a flat parameter list this size pushed `forge build`'s
    /// own `viaIR` optimizer past its stack budget ("too deep in the stack by 1 slots"), the same
    /// class of failure `Otc.t.sol`'s `OtcReferenceParams` struct exists to avoid.
    struct TerminateReferenceParams {
        uint256 reserve0;
        uint256 reserve1;
        uint256 priceReserve0;
        uint256 priceReserve1;
        bool ftIsCurrency0;
        uint256 ftSupply;
        uint256 rtSupply;
        uint256 zF;
        uint256 zR;
        uint256 sU;
        uint256 hU;
        uint256 qU;
        uint256 aU;
        uint256 lockedD;
    }

    /// @dev The reference over FFI, ABI-decoded as the eleven words it prints.
    function _referenceTerminate(TerminateReferenceParams memory p) internal returns (uint256[11] memory out) {
        string[] memory inputs = new string[](16);
        inputs[0] = "python3";
        inputs[1] = "test/differential/termination_terminate.py";
        inputs[2] = vm.toString(p.reserve0);
        inputs[3] = vm.toString(p.reserve1);
        inputs[4] = vm.toString(p.priceReserve0);
        inputs[5] = vm.toString(p.priceReserve1);
        inputs[6] = p.ftIsCurrency0 ? "true" : "false";
        inputs[7] = vm.toString(p.ftSupply);
        inputs[8] = vm.toString(p.rtSupply);
        inputs[9] = vm.toString(p.zF);
        inputs[10] = vm.toString(p.zR);
        inputs[11] = vm.toString(p.sU);
        inputs[12] = vm.toString(p.hU);
        inputs[13] = vm.toString(p.qU);
        inputs[14] = vm.toString(p.aU);
        inputs[15] = vm.toString(p.lockedD);
        return abi.decode(vm.ffi(inputs), (uint256[11]));
    }

    /// @notice Differential oracle for the registry-wide NAV read
    /// (`test/differential/waterfall_navl.py`): an independent Python replica of
    /// `WaterfallLib.navL`/`_marks`'s whole effect over a registry with both a terminated and
    /// a live entry -- `navWad`'s skip of the closed entry, whose `NAV_LP` collapsed to the float at
    /// the touch, and `_marks`'s ordinary branch on the live one, summed by the same loop `navL`
    /// runs. This gap was filed next to `terminate` as
    /// "depends on live AMM reserves"; reading it closely (section 7.24's sibling finding)
    /// shows it needs no ssAMM/Newton solver at all -- `rho` is a live price read, `pR` a
    /// plain ratio, and the position maths are the SAME closed-form vpAMM formulas
    /// `terminate`'s own reference already verified against real on-chain data.
    function test_differential_navLMatchesTheReference() public {
        (bytes32 dead, bytes32 live) = _terminatedAndOneLive();

        uint256 want = _referenceNavL(_ids(dead, live));

        assertEq(meta.navL(), want, "navL matches the reference, across a terminated and a live entry");
    }

    /// @dev The same replica over a registry whose entries are all live, one of them fiat first. That is
    /// the order whose `rho` is a reciprocal of the sqrt price, so this is the case that checks the
    /// model's reciprocal against the core's. The other entry is fiat second, so both orders are marked.
    function test_differential_navLMatchesTheReference_liveFiatFirst() public {
        _pinNextTokenOrder(true);
        bytes32 first = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        assertTrue(meta.currency(first).ftIsCurrency0, "not vacuous: a live currency has its fiat token first");
        assertFalse(meta.currency(first).terminated, "the fiat-first entry is live, so its mark is summed");
        assertEq(meta.navL(), _referenceNavL(_ids(first)), "navL matches the reference over one fiat-first entry");

        _pinNextTokenOrder(false);
        bytes32 second = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        assertFalse(meta.currency(second).ftIsCurrency0, "and a live sibling has it second");
        assertEq(meta.navL(), _referenceNavL(_ids(first, second)), "and over both orders in one registry");

        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        assertEq(meta.navL(), _referenceNavL(_ids(first, second)), "and after the idle dollars are deployed");
    }

    /// @dev Advances the factory's nonce until its next two deployments, the vFiat then the reserve token,
    /// sort as asked. Their addresses follow from the factory's address, which no test should depend on.
    function _pinNextTokenOrder(bool fiatFirst) internal {
        uint64 nonce = vm.getNonce(address(factory));
        while (
            (vm.computeCreateAddress(address(factory), nonce) < vm.computeCreateAddress(address(factory), nonce + 1))
                != fiatFirst
        ) {
            nonce++;
        }
        if (nonce != vm.getNonce(address(factory))) vm.setNonce(address(factory), nonce);
    }

    /// @dev One registered currency's reference input, read the same way
    /// `_assertTerminateMatchesReference` does for its own differential model. `aU` is
    /// registry-level, not per-currency, so the field here is unused and left zero; it is
    /// passed to the script separately, once, by `_referenceNavL`.
    function _currencyMarkParams(bytes32 id) internal view returns (TerminateReferenceParams memory p) {
        DataTypes.Currency memory c = meta.currency(id);
        (uint256 reserve0, uint256 reserve1, uint256 priceReserve0, uint256 priceReserve1) =
            _vpammLedgerState(c.vpammKey);
        p = TerminateReferenceParams({
            reserve0: reserve0,
            reserve1: reserve1,
            priceReserve0: priceReserve0,
            priceReserve1: priceReserve1,
            ftIsCurrency0: c.ftIsCurrency0,
            ftSupply: c.ft.totalSupply(),
            rtSupply: c.rt.totalSupply(),
            zF: c.zF,
            zR: c.zR,
            sU: c.sU,
            hU: c.hU,
            qU: c.qU,
            aU: 0,
            lockedD: c.lockedD
        });
    }

    /// @dev The reference over FFI, ABI-decoded as the one word it prints: `aU`, the registry
    /// size, then each currency's thirteen fields in turn, the last its `terminated` flag.
    function _referenceNavL(bytes32[] memory ids) internal returns (uint256) {
        string[] memory inputs = new string[](4 + ids.length * 13);
        inputs[0] = "python3";
        inputs[1] = "test/differential/waterfall_navl.py";
        inputs[2] = vm.toString(meta.aU());
        inputs[3] = vm.toString(ids.length);
        for (uint256 i = 0; i < ids.length; i++) {
            TerminateReferenceParams memory p = _currencyMarkParams(ids[i]);
            uint256 base = 4 + i * 13;
            inputs[base] = vm.toString(p.reserve0);
            inputs[base + 1] = vm.toString(p.reserve1);
            inputs[base + 2] = vm.toString(p.priceReserve0);
            inputs[base + 3] = vm.toString(p.priceReserve1);
            inputs[base + 4] = p.ftIsCurrency0 ? "true" : "false";
            inputs[base + 5] = vm.toString(p.ftSupply);
            inputs[base + 6] = vm.toString(p.rtSupply);
            inputs[base + 7] = vm.toString(p.zF);
            inputs[base + 8] = vm.toString(p.zR);
            inputs[base + 9] = vm.toString(p.sU);
            inputs[base + 10] = vm.toString(p.hU);
            inputs[base + 11] = vm.toString(p.qU);
            inputs[base + 12] = meta.currency(ids[i]).terminated ? "true" : "false";
        }
        return abi.decode(vm.ffi(inputs), (uint256));
    }

    /// @dev END TO END: a currency collected all the way down still answers `navL()`, and the
    /// registry around it still marks. `pR` divides by `S_R`, which the touch now cancels to the
    /// pool's stranded wei (ruling 2026-10-08), so this is a closed entry's NORMAL state from the
    /// moment it closes rather than the end of a collection -- and `navL()` is the sum vifiUSDC
    /// prices every share against, for every currency at once.
    /// @dev THE EMPTIED ENTRY CONTRIBUTES NOTHING, AND THAT IS NOW CANON RATHER THAN A FALLBACK. Its
    /// Vault share left for the float at the touch, so after the last claim its escrow is only the
    /// rounding (`CLAIM_DUST`), and `navWad` steps over it either way.
    /// @dev A LIVE SIBLING IS IN THE REGISTRY THROUGHOUT, which is what makes this a statement about
    /// the registry rather than about one entry: an implementation that answered by returning zero
    /// for everything would pass a single-currency version of this test.
    function test_claimFiat_leavesNavLAnsweringOnceTheLastHolderHasCollected() public {
        // THE ISSUER TAKES ITS BOOK FIRST, which is what makes the end state reachable at all. The
        // seeded genesis puts the Issuer's whole `W_F` inside the ssAMM (D116), where only the
        // Guarantor can reach it; after the close `claimBook` hands it back in kind with no `tau`
        // (D117), and then the holder and the Issuer between them hold all the claimable fiat.
        bytes32 id = _openCurrency(ZETA_HALF, "NGN");
        address holder = makeAddr("holder");
        uint256 fiat = _expansion(id, MINT_IN, holder);
        _declare(id);
        vm.prank(issuer);
        keeper.claimBook(id);

        bytes32 live = _openCurrency(ZETA_HALF, "GHS");
        uint256 navBefore = meta.navL();
        assertGt(navBefore, 0, "not vacuous: there is a share price before the collection");

        DataTypes.Currency memory entry = meta.currency(id);
        uint256 issuerFiat = entry.ft.balanceOf(issuer);
        // What the two of them hold is everything CLAIMABLE. The remainder is the protocol's own
        // dust: the wei the unwind left in the pool and in the core's own balance, and the ssAMM
        // slice owned by the hook's `SSAMM_MINIMUM_LIQUIDITY` row at `address(0)`. Nobody has a
        // door onto any of it, so the collection ends there.
        assertGt(entry.ft.totalSupply(), fiat + issuerFiat, "not vacuous: the protocol holds dust of its own");
        assertLt(entry.ft.totalSupply() - (fiat + issuerFiat), 1e3, "and it really is dust, not a holder");

        vm.prank(holder);
        meta.claimFiat(id, fiat);
        vm.prank(issuer);
        meta.claimFiat(id, issuerFiat);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.ft.balanceOf(holder), 0, "the holder collected all of it");
        assertEq(c.ft.balanceOf(issuer), 0, "and so did the issuer");
        assertEq(c.zR, 0, "the parked R book has been empty since the touch");
        assertLt(c.rt.totalSupply(), 1e12, "and S_R is the pool's wei, under one raw unit");
        assertLe(c.sU, CLAIM_DUST, "the escrow ran out with the claims, to the rounding");

        assertEq(meta.navL(), navBefore, "navL still answers for the registry, unmoved by the claims");
        assertGt(meta.navLP(live), 0, "and the live sibling still marks");
    }

    /*  the rule door: a measured breach through its grace window  */

    /// @dev Theta is the ssAMM pool's invariant over its genesis value. The seed reads exactly 1, and a
    /// book a fifth as deep reads a fifth: the invariant is linear in a pro-rata scaling of both legs.
    function test_theta_isTheInvariantOverItsGenesis() public {
        bytes32 id = _terminable();
        assertEq(meta.theta(id), 1e18, "the genesis seed reads exactly one");

        _thinTheBook(id, 0.2e18);

        assertApproxEqRel(meta.theta(id), 0.2e18, 1e12, "a book a fifth as deep is a promise a fifth as good");
    }

    /// @dev THE DOOR STILL TURNS ON A RECORDED BREACH, NEVER ON A LIVE READ (R4, 2026-07-28) -- it
    /// just records it itself now. The venue is plainly broken here and the door does NOT close it:
    /// the cure window runs from a measurement, so the first call writes one down and returns
    /// `Checkpointed`. What changed with the fold is that the measuring call commits instead of
    /// reverting; what did not change is that closing takes a breach that has already stood.
    function test_enforceTermination_checkpointsRatherThanClosingOnTheFirstCall() public {
        bytes32 id = _terminable();
        _thinTheBook(id, THETA_MIN / 2);
        assertLt(meta.theta(id), THETA_MIN, "not vacuous: the promise really is broken");

        (DataTypes.ThetaOutcome outcome, uint256 take) = keeper.enforceTermination(id);

        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Checkpointed), "the clock started");
        assertEq(take, 0, "and nothing closed");
        assertEq(meta.thetaBreachedAtOf(id), block.timestamp, "the record is the measurement's own block");
        assertFalse(meta.currency(id).terminated, "the venue is live, with its cure period ahead of it");
    }

    /// @dev And inside the window it answers `Curing` rather than reverting, so a caller can still
    /// tell "nobody has measured this" from "the issuer has time left" -- from the return value now,
    /// not from which error came back. The window is the ISSUER's, so refusing the caller was never
    /// the honest shape: nothing about the call is wrong.
    function test_enforceTermination_reportsCuringInsideTheGraceWindow() public {
        bytes32 id = _belowTheta();
        uint256 breachedAt = meta.thetaBreachedAtOf(id);

        vm.warp(block.timestamp + GRACE_WINDOW - 1);
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);

        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "still inside the cure period");
        assertFalse(meta.currency(id).terminated, "so nothing closed");
        assertEq(meta.thetaBreachedAtOf(id), breachedAt, "and polling did not restart the clock");
    }

    /// @dev PERMISSIONLESS ONCE DUE, and canon's reason is that enforcing a rule that has already
    /// come due needs no identity -- the keeper principle. Driven from an address holding no role
    /// at all, which is what would fail if anyone quietly gated it.
    function test_enforceTermination_isPermissionlessOnceDue() public {
        bytes32 id = _belowTheta();

        vm.warp(block.timestamp + GRACE_WINDOW + 1);

        vm.prank(address(0xBEEF));
        keeper.enforceTermination(id);

        assertTrue(meta.currency(id).terminated, "the rule door closed it");
    }

    /// @dev Once a backfill lifts theta, a recovery of five seconds exhausts a three-second breach.
    function test_enforceTermination_backfillCancelsIt() public {
        bytes32 id = _belowTheta();
        vm.warp(vm.getBlockTimestamp() + 3);

        vm.clearMockedCalls();
        assertGt(meta.theta(id), THETA_MIN, "the backfill lifted theta");

        (DataTypes.ThetaOutcome cured,) = keeper.enforceTermination(id);
        assertEq(uint256(cured), uint256(DataTypes.ThetaOutcome.Curing), "the recovery just started");

        vm.warp(vm.getBlockTimestamp() + 4);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one breach second remains");

        vm.warp(vm.getBlockTimestamp() + 1);
        (DataTypes.ThetaOutcome held,) = keeper.enforceTermination(id);
        assertEq(uint256(held), uint256(DataTypes.ThetaOutcome.Sound), "recovery exhausted the breach");
        assertEq(meta.thetaBreachedAtOf(id), 0);

        vm.warp(vm.getBlockTimestamp() + 30 days);
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Sound));
        assertFalse(meta.currency(id).terminated);
    }

    /// @dev PAUSED TIME TOLLS THE WINDOW: canon's pause "delays but never consumes the cure period".
    /// Five of the seven days are spent stopped, so at seven days and one second the issuer still
    /// has two days of cure left and the door is shut.
    function test_enforceTermination_pausedTimeTollsTheWindow() public {
        bytes32 id = _belowTheta();

        vm.prank(_appointGuardian());
        meta.pause(false, id, 5 days);
        vm.warp(block.timestamp + GRACE_WINDOW + 1);

        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "two days of cure are still owed");
        assertFalse(meta.currency(id).terminated, "so the venue is still open");
    }

    /// @dev AND THE TOLLED WINDOW DOES RUN OUT, which is the half that stops the toll becoming an
    /// indefinite stay: the same breach, the same pause, five days further on, and the door opens.
    function test_enforceTermination_opensOnceTheTolledWindowHasRun() public {
        bytes32 id = _belowTheta();

        vm.prank(_appointGuardian());
        meta.pause(false, id, 5 days);
        vm.warp(block.timestamp + GRACE_WINDOW + 5 days + 1);

        keeper.enforceTermination(id);

        assertTrue(meta.currency(id).terminated, "the cure period was delayed, not extended forever");
    }

    /// @dev A GLOBAL PAUSE TOLLS THE WINDOW TOO. Five of the seven days are spent under
    /// a global stop, so at seven days and one second the issuer still has two days of cure left.
    /// Before the fix only a currency pause tolled, and this call closed the currency.
    function test_enforceTermination_globalPauseTollsTheWindow() public {
        bytes32 id = _belowTheta();

        vm.prank(_appointGuardian());
        meta.pause(true, bytes32(0), 5 days);
        vm.warp(block.timestamp + GRACE_WINDOW + 1);

        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "two days of cure are still owed");
        assertFalse(meta.currency(id).terminated, "so the venue is still open");
    }

    /// @dev AND THE TOLLED WINDOW RUNS OUT: the same breach and the same global pause, five days
    /// further on, and the door opens. An expired global pause keeps the time it tolled.
    function test_enforceTermination_opensOnceTheGlobalTolledWindowHasRun() public {
        bytes32 id = _belowTheta();

        vm.prank(_appointGuardian());
        meta.pause(true, bytes32(0), 5 days);
        vm.warp(block.timestamp + GRACE_WINDOW + 5 days + 1);

        keeper.enforceTermination(id);

        assertTrue(meta.currency(id).terminated, "the cure period was delayed, not extended forever");
    }

    /// @dev A global pause and a currency pause over the same five days toll five days, not ten.
    function test_enforceTermination_overlappingPausesTollOnce() public {
        bytes32 id = _belowTheta();

        vm.startPrank(_appointGuardian());
        meta.pause(true, bytes32(0), 5 days);
        meta.pause(false, id, 5 days);
        vm.stopPrank();
        vm.warp(block.timestamp + GRACE_WINDOW + 5 days + 1);

        keeper.enforceTermination(id);

        assertTrue(meta.currency(id).terminated, "ten days would have counted twice and left the cure open");
    }

    /// @dev A global pause released early tolls only the day it ran.
    function test_enforceTermination_anEarlyReleasedGlobalPauseTollsOnlyWhatRan() public {
        bytes32 id = _belowTheta();

        vm.startPrank(_appointGuardian());
        meta.pause(true, bytes32(0), 5 days);
        vm.warp(block.timestamp + 1 days);
        meta.pause(true, bytes32(0), 0);
        vm.stopPrank();

        vm.warp(block.timestamp + GRACE_WINDOW - 1 days - 1);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second of the toll is left");

        vm.warp(block.timestamp + 1 days + 1);
        keeper.enforceTermination(id);
        assertTrue(meta.currency(id).terminated, "the four unspent days did not toll");
    }

    /// @dev A renewed global pause counts the time of both windows once: 3 days, then 2 more days
    /// into it a window of 3 days, so 5 days stopped in all.
    function test_enforceTermination_aRenewedGlobalPauseKeepsTheTimeAlreadyTolled() public {
        bytes32 id = _belowTheta();

        vm.startPrank(_appointGuardian());
        meta.pause(true, bytes32(0), 3 days);
        vm.warp(block.timestamp + 2 days);
        meta.pause(true, bytes32(0), 3 days);
        vm.stopPrank();

        vm.warp(block.timestamp + GRACE_WINDOW + 3 days - 1);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "five days tolled, one second short");

        vm.warp(block.timestamp + 1);
        keeper.enforceTermination(id);
        assertTrue(meta.currency(id).terminated, "and due on the second the toll ends");
    }

    /// @dev IT MARKS FIRST AND THE MARK NO LONGER REFUSES (D98 as amended). The door used to
    /// inherit the mark's revert, so a protocol carrying an unbookable loss could not close a venue
    /// whose promise was already broken -- the two facts are unrelated, and tying them meant the
    /// rule door depended on the solvency of the whole registry. The mark books what the ladder can
    /// take, escalates into the raise, and the door then locks a rate over booked losses.
    function test_enforceTermination_booksTheLossItMarksAndStillCloses() public {
        bytes32 id = _belowTheta();
        _impairByResidual(_vaultClaim(id) + _capacity(id) + 1);

        vm.warp(block.timestamp + GRACE_WINDOW + 1);

        keeper.enforceTermination(id);

        assertTrue(meta.currency(id).terminated, "the rule door closed it");
        assertLe(meta.maxDraw(), _valueAum(), "and it locked a rate over books the mark had already squared");
    }

    /// @dev THE DOOR IS IDEMPOTENT, WHICH IS WHAT MAKES IT SAFE TO POLL. It keeps the FIRST
    /// timestamp rather than refreshing it -- a breach that has stood for six days must not be reset
    /// to zero by a passer-by opening the door again -- and it is permissionless, so the passer-by
    /// here holds no role at all. Without this the fold would be a denial of service: anyone could
    /// hold the cure window open forever by calling once a day.
    function test_enforceTermination_keepsTheFirstBreachRatherThanRefreshingIt() public {
        bytes32 id = _terminable();
        _thinTheBook(id, THETA_MIN / 2);

        vm.prank(address(0xBEEF));
        keeper.enforceTermination(id);
        uint256 first = meta.thetaBreachedAtOf(id);
        assertEq(first, block.timestamp, "the clock starts at the measurement");

        vm.warp(block.timestamp + 6 days);
        vm.prank(address(0xBEEF));
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);

        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "the second call is a poll, not a restart");
        assertEq(meta.thetaBreachedAtOf(id), first, "and the record is the first measurement's");
    }

    /// @dev THE FLASH READ. The Issuer has withdrawn most of its book, so the breach is already on
    /// record; an unappointed attacker then sells fiat through the VARQ pool inside one v4 lock and
    /// calls the door from inside the lock. A sale can no longer lift theta -- the read inside the lock
    /// is exactly the read outside it -- and the door still refuses the call, because a cure has to
    /// outlive the call that saw it.
    /// @dev THE REFUSAL IS v4's OWN (D114): the keeper opens a fresh lock for the door, and
    /// `PoolManager.unlock` reverts `AlreadyUnlocked` inside the attacker's.
    function test_enforceTermination_refusesTheFlashReadInsideAnotherLock() public {
        hookTau = 1 days; // the Issuer's withdrawal below runs through one day's cooldown
        bytes32 id = _terminable();
        // A holder's entry leaves dollars idle in the core, which the attacker's contraction is
        // paid from before it would draw the venue (D110).
        _expansion(id, 1_000e6, makeAddr("holder"));
        _withdrawIssuerShare(meta, id, 9_500);
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        assertEq(breachedAt, vm.getBlockTimestamp(), "the withdrawal opened the breach record");
        uint256 thetaBefore = meta.theta(id);
        assertLt(thetaBefore, THETA_MIN, "not vacuous: the book is thin before the attack");

        ThetaLockProbe probe = new ThetaLockProbe(meta, keeper, id);
        // The attacker's capital is only the round trip's spread: the notional itself is borrowed
        // and returned inside the lock. The contraction and expansion round trip costs about 0.6% of
        // the notional here, so ten thousand fiat units (a few dollars) covers it.
        deal(address(meta.currency(id).ft), address(probe), 10_000e18);

        (uint256 thetaUnderLock, bool refused, bytes memory reason) = probe.run(3 * PROVISION * 1e12);

        assertEq(thetaUnderLock, thetaBefore, "a flash sale lifts theta by nothing");
        assertTrue(refused, "the door refuses a read taken inside the lock");
        assertEq(
            reason, abi.encodeWithSelector(IPoolManager.AlreadyUnlocked.selector), "because v4 refuses the nested lock"
        );
        assertEq(meta.thetaBreachedAtOf(id), breachedAt, "and the breach record survives the attempt");
        assertFalse(meta.currency(id).terminated, "nothing closed either");
        assertLt(meta.theta(id), THETA_MIN, "and the book is still thin once the lock is gone");
    }

    /// @dev A SALE IN AN EARLIER LOCK CLEARS NOTHING. The flash read above is refused because v4
    /// will not nest a lock, but one transaction can open several in a row: a sale in the first,
    /// the door in the keeper's own fresh second lock, the buy-back in a third. The sale cannot lift
    /// theta, so the door reads the breach exactly as it stood and the record survives.
    function test_enforceTermination_aSwapInAnEarlierLockCannotClearTheBreach() public {
        hookTau = 1 days; // the Issuer's withdrawal below runs through one day's cooldown
        bytes32 id = _terminable();
        _expansion(id, 1_000e6, makeAddr("holder"));
        _withdrawIssuerShare(meta, id, 9_500);
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        assertEq(breachedAt, vm.getBlockTimestamp(), "the withdrawal opened the breach record");
        uint256 thetaBefore = meta.theta(id);
        assertLt(thetaBefore, THETA_MIN, "not vacuous: the book is thin before the sale");
        vm.warp(breachedAt + 1);

        ThetaStraddle straddle = new ThetaStraddle(meta, keeper, router);
        uint256 notional = 3 * PROVISION * 1e12;
        deal(address(meta.currency(id).ft), address(straddle), notional);

        (uint256 thetaRead, DataTypes.ThetaOutcome outcome) = straddle.varq(id, id, notional);

        assertEq(thetaRead, thetaBefore, "the door's read is the read before the sale");
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "a sale that lifts nothing cures nothing");
        assertEq(meta.thetaBreachedAtOf(id), breachedAt, "and the breach record survives it");
        assertLt(meta.theta(id), THETA_MIN, "the book is still thin once the transaction is over");
    }

    /// @dev A two-second recovery stops accrual and subtracts one second from the breach. The book comes
    /// back, then goes again, as a Guarantor deposit and a withdrawal would move it, with the door as the
    /// reading at each step.
    function test_enforceTermination_aTwoSecondLiftDelaysTheCloseByThreeSeconds() public {
        bytes32 id = _terminable();
        _thinTheBook(id, THETA_MIN - THETA_MIN / 200);
        keeper.enforceTermination(id);
        uint256 breachedAt = meta.thetaBreachedAtOf(id);

        vm.warp(breachedAt + GRACE_WINDOW - 2);
        _lift(id);
        assertGe(meta.theta(id), THETA_MIN, "not vacuous: the book is back");

        vm.warp(block.timestamp + 2);
        _dip(id, THETA_MIN - THETA_MIN / 200);
        assertLt(meta.theta(id), THETA_MIN, "and it is gone again");

        vm.warp(breachedAt + GRACE_WINDOW + 2);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one recovered second still remains");
        assertEq(meta.thetaBreachedAtOf(id), breachedAt, "and cleared nothing");

        vm.warp(breachedAt + GRACE_WINDOW + 3);
        (DataTypes.ThetaOutcome late,) = keeper.enforceTermination(id);
        assertEq(uint256(late), uint256(DataTypes.ThetaOutcome.Closed), "three seconds late");
    }

    /// @dev One second above the floor takes one second off a full window, so a dip read at its own
    /// timestamp cannot close the currency. Held for one more second, it does.
    function test_enforceTermination_aFreshDipAfterRecoveryDoesNotClose() public {
        bytes32 id = _terminable();
        _thinTheBook(id, THETA_MIN - THETA_MIN / 200);
        keeper.enforceTermination(id);
        uint256 breachedAt = meta.thetaBreachedAtOf(id);

        vm.warp(breachedAt + GRACE_WINDOW);
        _lift(id);
        assertGe(meta.theta(id), THETA_MIN, "the book came back");

        vm.warp(vm.getBlockTimestamp() + 1);
        DataTypes.ThetaOutcome outcome = _dip(id, THETA_MIN - THETA_MIN / 200);
        assertLt(meta.theta(id), THETA_MIN, "and went again");
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "a zero-second dip does not close it");
        assertFalse(meta.currency(id).terminated);

        vm.warp(vm.getBlockTimestamp() + 1);
        (DataTypes.ThetaOutcome held,) = keeper.enforceTermination(id);
        assertEq(uint256(held), uint256(DataTypes.ThetaOutcome.Closed), "a dip held one second does");
    }

    /// @dev THE FLASH-DIP CLOSE FROM THE AUDIT REPORT, AS A REGRESSION, RUN BY THE ONLY ACTOR THAT CAN
    /// RUN IT NOW. The Issuer takes 95% of its book out and the currency stands below its floor for a full
    /// window plus a day with nobody closing it. A second Guarantor's backfill lifts theta and asks to
    /// withdraw. A day later, with that withdrawal matured, it withdraws, runs the door and deposits again in
    /// one call. The saved window has run down by half a day, so the dip that lasts no time cannot close
    /// it. The dip held for that half day does.
    function test_enforceTermination_aFlashDipAfterADayOfRecoveryCannotClose() public {
        hookTau = 1 days; // the backfill's own cooldown is the day of recovery
        bytes32 id = _terminable();
        (uint256 ftOut, uint256 fiatOut) = _withdrawIssuerShare(meta, id, 9_500);
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        assertEq(breachedAt, vm.getBlockTimestamp(), "the withdrawal opened the breach record");
        assertLt(meta.theta(id), THETA_MIN, "not vacuous: the book is mostly gone");

        vm.warp(breachedAt + GRACE_WINDOW + 1 days);
        GuarantorFlashDipper dipper = new GuarantorFlashDipper(meta, keeper);
        vm.startPrank(issuer);
        IERC20(address(meta.currency(id).ft)).transfer(address(dipper), ftOut);
        IERC20(Addresses.CNGN).transfer(address(dipper), fiatOut);
        vm.stopPrank();
        dipper.depositAndRequest(id, ftOut, fiatOut);
        assertGe(meta.theta(id), THETA_MIN, "not vacuous: the backfill lifted theta");

        vm.warp(vm.getBlockTimestamp() + 1 days);
        (uint256 thetaRead, DataTypes.ThetaOutcome outcome) = dipper.dipAndEnforce(id);

        assertLt(thetaRead, THETA_MIN, "not vacuous: the door read theta under the floor");
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "the zero-second dip closes nothing");
        assertFalse(meta.currency(id).terminated, "the currency is live");
        assertEq(meta.thetaBreachedAtOf(id), breachedAt, "and the record still stands");

        vm.warp(vm.getBlockTimestamp() + 12 hours - 1);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second short of the half day");

        vm.warp(vm.getBlockTimestamp() + 1);
        (DataTypes.ThetaOutcome late,) = keeper.enforceTermination(id);
        assertEq(uint256(late), uint256(DataTypes.ThetaOutcome.Closed), "held for half the recovery, it closes");
        assertTrue(meta.currency(id).terminated);
    }

    /// @dev THE SAME ACTOR, THE DIP UNWOUND IN THE SAME CALL. The breach clock must treat the withdraw, the door
    /// and the re-add at one timestamp as nothing at all: the zero-length dip neither closes the currency nor
    /// resets or extends the record, which keeps running down from the lift as if the call never happened.
    /// THE SETUP IS THE ONE OF THE TEST BEFORE. The Issuer takes 95% of its book out and the currency stands below its floor for a full
    /// window plus a day with nobody closing it. A second Guarantor's backfill lifts theta and asks to
    /// withdraw. A day later, with that withdrawal matured, it withdraws, runs the door and deposits again in
    /// one call. The saved window has run down by half a day, so the dip that lasts no time cannot close
    /// it. The dip held for that half day does.
    function test_enforceTermination_aGuarantorWithdrawEnforceAndReAddInOneTransactionClearsNothing() public {
        hookTau = 1 days; // the backfill's own cooldown is the day of recovery
        bytes32 id = _terminable();
        (uint256 ftOut, uint256 fiatOut) = _withdrawIssuerShare(meta, id, 9_500);
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        assertEq(breachedAt, vm.getBlockTimestamp(), "the withdrawal opened the breach record");
        assertLt(meta.theta(id), THETA_MIN, "not vacuous: the book is mostly gone");

        vm.warp(breachedAt + GRACE_WINDOW + 1 days);
        GuarantorFlashDipper dipper = new GuarantorFlashDipper(meta, keeper);
        vm.startPrank(issuer);
        IERC20(address(meta.currency(id).ft)).transfer(address(dipper), ftOut);
        IERC20(Addresses.CNGN).transfer(address(dipper), fiatOut);
        vm.stopPrank();
        dipper.depositAndRequest(id, ftOut, fiatOut);
        assertGe(meta.theta(id), THETA_MIN, "not vacuous: the backfill lifted theta");

        vm.warp(vm.getBlockTimestamp() + 1 days);
        uint256 restoredFrom = vm.getBlockTimestamp();
        (uint256 thetaRead, DataTypes.ThetaOutcome outcome) = dipper.dipEnforceAndRestore(id);

        assertLt(thetaRead, THETA_MIN, "not vacuous: the door read theta under the floor");
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "the zero-second dip closes nothing");
        assertGe(meta.theta(id), THETA_MIN, "and the tokens are back");
        assertEq(meta.thetaBreachedAtOf(id), breachedAt, "the record stands");

        // The saved window was 6.5 days after the day of recovery, and the round trip ran nothing off and
        // nothing on: the record runs out fourteen days after the lift, thirteen after the call, to the
        // second the half-rate run-down rounds up to.
        vm.warp(restoredFrom + 13 days - 2);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second short of the run-down");
        assertGt(meta.thetaBreachedAtOf(id), 0);

        vm.warp(restoredFrom + 13 days - 1);
        (DataTypes.ThetaOutcome clear,) = keeper.enforceTermination(id);
        assertEq(uint256(clear), uint256(DataTypes.ThetaOutcome.Sound), "the record runs out on the unchanged date");
        assertEq(meta.thetaBreachedAtOf(id), 0);
        assertFalse(meta.currency(id).terminated);
    }

    /// @dev A BREACH THAT NEVER LIFTS IS DUE ON THE WINDOW'S LAST SECOND, as before the run-down.
    function test_enforceTermination_aContinuousBreachIsDueExactlyAtTheGraceWindow() public {
        bytes32 id = _belowTheta();
        uint256 breachedAt = meta.thetaBreachedAtOf(id);

        vm.warp(breachedAt + GRACE_WINDOW - 1);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second short");
        assertFalse(meta.currency(id).terminated);

        vm.warp(breachedAt + GRACE_WINDOW);
        (DataTypes.ThetaOutcome due,) = keeper.enforceTermination(id);
        assertEq(uint256(due), uint256(DataTypes.ThetaOutcome.Closed), "due at the grace window");
        assertTrue(meta.currency(id).terminated);
    }

    /// @dev A LIFT AND A DIP IN ONE TIMESTAMP RUN NOTHING DOWN. At the window's end the book comes
    /// back and the door reads it above, then it goes again. The return lasted no time, so the next
    /// read at the same timestamp still closes the currency.
    function test_enforceTermination_aReturnInOneTimestampDoesNotDelayTheClose() public {
        bytes32 id = _terminable();
        _thinTheBook(id, THETA_MIN - THETA_MIN / 200);
        keeper.enforceTermination(id);
        uint256 breachedAt = meta.thetaBreachedAtOf(id);

        vm.warp(breachedAt + GRACE_WINDOW);
        DataTypes.ThetaOutcome lifted = _lift(id);

        assertGe(meta.theta(id), THETA_MIN, "not vacuous: the door read theta above the floor");
        assertEq(uint256(lifted), uint256(DataTypes.ThetaOutcome.Curing), "above the floor nothing is due");

        DataTypes.ThetaOutcome outcome = _dip(id, THETA_MIN - THETA_MIN / 200);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Closed), "the return ran nothing off");
        assertTrue(meta.currency(id).terminated);
    }

    /// @dev A three-second recovery exhausts the two-second breach before a fresh dip.
    function test_enforceTermination_aDipThatIsUnwoundCannotCloseAHealthyCurrency() public {
        bytes32 id = _terminable();
        assertGe(meta.theta(id), THETA_MIN, "the currency starts healthy");

        _dip(id, THETA_MIN / 2);
        assertLt(meta.theta(id), THETA_MIN, "not vacuous: the dip took theta under the floor");
        assertEq(meta.thetaBreachedAtOf(id), block.timestamp, "the dip opened the record");

        vm.warp(block.timestamp + 2);
        _lift(id);
        assertGe(meta.theta(id), THETA_MIN, "the book came back");

        vm.warp(vm.getBlockTimestamp() + 3);
        DataTypes.ThetaOutcome outcome = _dip(id, THETA_MIN / 2);
        assertLt(meta.theta(id), THETA_MIN, "the second dip");
        assertEq(meta.thetaBreachedAtOf(id), vm.getBlockTimestamp(), "the new breach starts at the dip");
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Checkpointed), "the dip opens a fresh record");
        (DataTypes.ThetaOutcome again,) = keeper.enforceTermination(id);
        assertEq(uint256(again), uint256(DataTypes.ThetaOutcome.Curing), "the new breach has accrued no time");
        assertFalse(meta.currency(id).terminated, "nothing closed");
    }

    /// @dev A dip that unwinds immediately preserves the ongoing recovery's rounding.
    function test_enforceTermination_aRoundTripInOneTimestampPreservesRecovery() public {
        bytes32 id = _terminable();

        _dip(id, THETA_MIN / 2);
        vm.warp(vm.getBlockTimestamp() + 4);
        _lift(id);
        uint256 liftedAt = vm.getBlockTimestamp();
        assertGe(meta.theta(id), THETA_MIN, "recovery starts");

        vm.warp(liftedAt + 1);
        _dip(id, THETA_MIN / 2);
        assertLt(meta.theta(id), THETA_MIN, "the second dip took theta under the floor");
        _lift(id);
        assertGe(meta.theta(id), THETA_MIN, "the same-timestamp return restored theta");

        vm.warp(liftedAt + 6);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one breach second remains");

        vm.warp(liftedAt + 7);
        (DataTypes.ThetaOutcome recovered,) = keeper.enforceTermination(id);
        assertEq(uint256(recovered), uint256(DataTypes.ThetaOutcome.Sound), "the recovery kept its start");
        assertEq(meta.thetaBreachedAtOf(id), 0);
    }

    /// @dev The recovery starts at the first write that reads theta back over the floor. A swap moves no
    /// theta, but it is a write, so it brings the clock to the real book as the door would.
    function test_enforceTermination_datesRecoveryFromTheFirstWriteThatSeesTheBookBack() public {
        bytes32 id = _belowTheta();
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        vm.warp(breachedAt + 4);
        vm.clearMockedCalls();
        ThetaStraddle straddle = new ThetaStraddle(meta, keeper, router);
        fundCNGN(address(straddle), 1e6);

        straddle.ssamm(id, true, 1e6);
        uint256 liftedAt = vm.getBlockTimestamp();
        assertGt(meta.theta(id), THETA_MIN, "theta is above the floor");

        vm.warp(liftedAt + 6);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one breach second remains");
        assertEq(meta.thetaBreachedAtOf(id), breachedAt);

        vm.warp(liftedAt + 7);
        (DataTypes.ThetaOutcome recovered,) = keeper.enforceTermination(id);
        assertEq(uint256(recovered), uint256(DataTypes.ThetaOutcome.Sound));
        assertEq(meta.thetaBreachedAtOf(id), 0);
    }

    /// @dev A Guarantor deposit that lifts theta also starts the recovery.
    function test_enforceTermination_datesRecoveryFromTheLiftingDeposit() public {
        bytes32 id = _belowTheta();
        vm.warp(vm.getBlockTimestamp() + 4);
        vm.clearMockedCalls();
        ThetaStraddle straddle = new ThetaStraddle(meta, keeper, router);
        deal(address(meta.currency(id).ft), address(straddle), 1e18);
        fundCNGN(address(straddle), 1e6);

        DataTypes.ThetaOutcome outcome = straddle.liquidity(id, 1e18, 1e6);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Curing), "the recovery just started");

        vm.warp(vm.getBlockTimestamp() + 7);
        (DataTypes.ThetaOutcome recovered,) = keeper.enforceTermination(id);
        assertEq(uint256(recovered), uint256(DataTypes.ThetaOutcome.Sound));
    }

    /// @dev ONLY THE CURRENCY'S OWN HOOK MAY MOVE ITS CLOCK FROM OUTSIDE A WRITE.
    function test_syncTheta_refusesAnyCallerButTheCurrencysHook() public {
        bytes32 id = _terminable();
        address stranger = makeAddr("stranger");

        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, stranger, MetaVifi.syncTheta.selector)
        );
        meta.syncTheta(id);
    }

    /// @dev THE CLOCK IS PER CURRENCY. A swap on one venue cannot move another venue's theta, so it
    /// must not move that venue's clock.
    function test_enforceTermination_aSwapOnAnotherCurrencyDoesNotMoveItsClock() public {
        bytes32 moved = _openCurrency(ZETA_HALF, "GHS");
        bytes32 read = _openCurrency(ZETA_HALF, "NGN");
        _thinTheBook(read, THETA_MIN / 2);

        ThetaStraddle straddle = new ThetaStraddle(meta, keeper, router);
        _expansion(moved, 1_000e6, address(straddle));
        uint256 ftIn = IERC20(address(meta.currency(moved).ft)).balanceOf(address(straddle)) / 2;

        (, DataTypes.ThetaOutcome outcome) = straddle.varq(moved, read, ftIn);

        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Checkpointed), "the unmoved venue is read");
        assertEq(meta.thetaBreachedAtOf(read), block.timestamp, "and its clock starts");
    }

    /// @dev THE FLOOR IS PER CURRENCY, because the Curator moves it for one currency at a time. Two
    /// currencies in one registry, two floors, and the SAME book depth breaches one while the other is
    /// sound -- which a registry-wide immutable could not express.
    function test_theta_theFloorIsPerCurrencyAndNotPerRegistry() public {
        bytes32 strict = _openCurrency(ZETA_HALF, "NGN", 0.08e18);
        bytes32 lax = _openCurrency(ZETA_HALF, "GHS", 0.02e18);
        assertEq(meta.thetaMinOf(strict), 0.08e18, "each currency carries its own floor");
        assertEq(meta.thetaMinOf(lax), 0.02e18, "and they are different numbers");

        // One depth, read against two promises: 5% is under the strict floor and over the lax one.
        _thinTheBook(strict, 0.05e18);
        _thinTheBook(lax, 0.05e18);

        (DataTypes.ThetaOutcome strictOutcome,) = keeper.enforceTermination(strict);
        (DataTypes.ThetaOutcome laxOutcome,) = keeper.enforceTermination(lax);

        assertEq(uint256(strictOutcome), uint256(DataTypes.ThetaOutcome.Checkpointed), "the strict promise broke");
        assertEq(uint256(laxOutcome), uint256(DataTypes.ThetaOutcome.Sound), "the lax one held, on the same depth");
    }

    /// @dev AND THE BAND IS CONFIG, SO THE REFUSAL IS THE CONTRACT'S LAST WORD ON IT. A currency admitted
    /// above the ceiling would sit in breach as soon as any Guarantor withdrew, and one below the floor
    /// would hold a promise nothing can break. The payload names the bounds as well as the value, because
    /// both are operator settings and a caller reading only the rejected number cannot tell which end it
    /// missed.
    function test_registerCurrency_refusesAThetaFloorOutsideTheBand() public {
        // The float and the hook are prepared first, so the armed revert belongs to the admission
        // itself rather than to whatever the fixture does on its way there.
        _fillFloat(PROVISION + PAD);
        hook = _deployHookFor(SSAMM_A);

        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Core__ThetaMinOutOfRange.selector, THETA_MIN_CEILING + 1, THETA_MIN_FLOOR, THETA_MIN_CEILING
            )
        );
        _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: ZETA_HALF,
                gamma: GAMMA_30BPS,
                thetaMin: THETA_MIN_CEILING + 1,
                alphaBps: ALPHA_60PCT,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev The bounds themselves are checked for being a RANGE, which is all the contract can still
    /// say once the numbers are the operator's. A zero floor is what a missing or misspelled key
    /// parses to, and it would admit a theta floor of zero: a promise nothing can break, on a door
    /// that then never opens.
    function test_constructor_refusesThetaBoundsThatAreNotARange() public {
        address gov = address(_deployGovernance(address(this)));

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__ThetaMinBoundsOutOfRange.selector, uint256(0), THETA_MIN));
        _implementationWithThetaBounds(gov, 0, THETA_MIN);

        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__ThetaMinBoundsOutOfRange.selector, THETA_MIN, THETA_MIN_FLOOR)
        );
        _implementationWithThetaBounds(gov, THETA_MIN, THETA_MIN_FLOOR);
    }

    /// @notice A deployer who drops the grace floor from the config, or swaps the two bounds, gets no core: a zero
    /// floor would let the window be zero, and swapped bounds admit no window at all
    function test_constructor_refusesGraceBoundsThatAreNotARange() public {
        address gov = address(_deployGovernance(address(this)));

        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__GraceWindowBoundsOutOfRange.selector, uint256(0), GRACE_WINDOW_CEILING)
        );
        _implementationWithGraceWindow(gov, GRACE_WINDOW, 0, GRACE_WINDOW_CEILING);

        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Core__GraceWindowBoundsOutOfRange.selector, GRACE_WINDOW_CEILING, GRACE_WINDOW_FLOOR
            )
        );
        _implementationWithGraceWindow(gov, GRACE_WINDOW, GRACE_WINDOW_CEILING, GRACE_WINDOW_FLOOR);
    }

    /// @notice A deployer whose grace window is outside the bounds deployed with it gets no core, one second past
    /// either end
    function test_constructor_refusesAGraceWindowOutsideItsBounds() public {
        address gov = address(_deployGovernance(address(this)));

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__GraceWindowOutOfRange.selector, GRACE_WINDOW_FLOOR - 1));
        _implementationWithGraceWindow(gov, GRACE_WINDOW_FLOOR - 1, GRACE_WINDOW_FLOOR, GRACE_WINDOW_CEILING);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__GraceWindowOutOfRange.selector, GRACE_WINDOW_CEILING + 1));
        _implementationWithGraceWindow(gov, GRACE_WINDOW_CEILING + 1, GRACE_WINDOW_FLOOR, GRACE_WINDOW_CEILING);
    }

    /// @notice Both ends of the range deploy, and a range of one value admits that value
    function test_constructor_admitsAGraceWindowOnEitherBound() public {
        address gov = address(_deployGovernance(address(this)));

        _implementationWithGraceWindow(gov, GRACE_WINDOW_FLOOR, GRACE_WINDOW_FLOOR, GRACE_WINDOW_CEILING);
        _implementationWithGraceWindow(gov, GRACE_WINDOW_CEILING, GRACE_WINDOW_FLOOR, GRACE_WINDOW_CEILING);
        MetaVifi pinned = _implementationWithGraceWindow(gov, GRACE_WINDOW, GRACE_WINDOW, GRACE_WINDOW);
        assertGt(address(pinned).code.length, 0, "a floor equal to the ceiling is a range");
    }

    /*  the rate lock  */

    /// @dev The lock is `D = P_R + rho` (Definition 4, `:170`), not the oracle print. Canon's
    /// §10 prose says only "the last accepted rate" (`:848`), which reads like `O_R`; the
    /// quantity Step 2 settles the user claim at is `V_F(W_F) = W_F/D`, so `D` is what has to be
    /// captured. The third assertion is what makes this a real distinction rather than a naming
    /// preference: `O_R` and `D` are different numbers here, so an implementation that locked the
    /// print would fail it.
    function test_terminate_locksDAndNotTheOraclePrint() public {
        bytes32 id = _terminable();
        uint256 d = _dMark(meta, id);
        uint256 print = _oR(meta, id);
        assertEq(d, _pR(meta, id) + _rho(meta, id), "not vacuous: D is the sum Definition 4 defines");
        assertTrue(d != print, "not vacuous: the print and the denominator really differ here");

        _declare(id);

        assertEq(meta.currency(id).lockedD, d, "the lock is D, snapshotted before anything moved");
    }

    /// @dev THE LOCK IS THE `D` THAT STOOD BEFORE ANYTHING MOVED, AND THE FIELD IS NOW THE ONLY `D`
    /// LEFT. The balanced pull leaves the price pair in place, so `rho` comes out bit-identical; but the
    /// cancellation that follows burns the whole parked R book (ruling 2026-10-08), so `S_R` falls to
    /// what the pool kept and the live `P_R = S_F/S_R`, and with it a live `D`, stops meaning
    /// anything the instant the touch returns. That is why the field exists: every claim settles at
    /// it, and canon wants exactly that -- "the locked `V_F(W_F)` protects users even under total
    /// wrapper failure" (`:848`) -- so the rate a holder is paid at is fixed at termination and
    /// cannot be walked by anything that happens afterwards.
    function test_terminate_locksARateThatSurvivesTheCallUnchanged() public {
        bytes32 id = _terminable();
        uint256 rhoBefore = _rho(meta, id);
        uint256 dBefore = _dMark(meta, id);

        _declare(id);

        assertEq(_rho(meta, id), rhoBefore, "the balanced pull preserved the price bit-identically");
        assertEq(meta.currency(id).lockedD, dBefore, "the lock is the D that stood before the touch");
    }

    /*  the unwind  */

    /// @dev Canon's Step 2 (`:862`) is a PROPORTIONAL removal, and `terminate` takes the whole
    /// position: the mark goes to zero and the two legs land in the parked books. The R-location
    /// invariant `S_R = X_R + Z_R` (`:150`) is asserted from outside the contract rather than
    /// trusting the P step inside it.
    /// @dev `pooled` IS ZERO. The whole-pool pull takes the hook's ledger down to nothing, the redemption
    /// leg exact and the fiat leg with it, so no wei of R stays in the pool.
    function test_terminate_emptiesThePositionAndKeepsTheRLocationInvariant() public {
        bytes32 id = _terminable();
        assertGt(meta.navLP(id), 0, "not vacuous: there is a position to unwind");

        _declare(id);

        DataTypes.Currency memory c = meta.currency(id);
        uint256 pooled = c.rt.balanceOf(Addresses.POOL_MANAGER);
        assertEq(meta.navLP(id), 0, "the position mark is gone");
        assertEq(c.rt.totalSupply(), pooled + c.zR, "S_R = X_R + Z_R still, which the P step also asserts");
        assertEq(c.xR, pooled, "the pull: the X_R ledger is the pool's real holding");
        assertEq(pooled, 0, "and the pool kept no R: the whole-pool pull is exact");
        assertEq(meta.residualDepth(id), 0, "there is no removable depth left to take");
    }

    /// @dev The exercise and the cancellation burn ONLY THE PROTOCOL'S OWN FIAT. After the pull the
    /// core's fiat is `Z_F`, the parked book plus the pool's leg; the exercise spends what `P_R`
    /// prices and the cancellation burns the floored residue, and neither reaches a holder. So the
    /// fiat supply left standing is the circulating claim `W_F` the touch snapshotted and nothing
    /// beside it, because the pool empties exactly -- and no R is left. The exercise's
    /// own intermediates (`rExercised`, `requiredF`, `usdcToHub`) are pinned to the wei by the
    /// differential reference, `test_differential_terminateMatchesTheReference`.
    function test_terminate_burnsOnlyTheProtocolsOwnFiat() public {
        bytes32 id = _terminable();
        uint256 sFBefore = meta.currency(id).ft.totalSupply();

        (, uint256 wF) = _declareReadingWF(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertLt(c.ft.totalSupply(), sFBefore, "not vacuous: fiat really was burned");
        assertGe(c.ft.totalSupply(), wF, "no holder's fiat was: the circulating claim stands whole");
        assertEq(c.ft.totalSupply(), wF, "and nothing stands beside it: the pool emptied exactly");
        assertEq(c.rt.totalSupply(), c.rt.balanceOf(Addresses.POOL_MANAGER), "the R left is the pool's alone");
        assertEq(c.rt.totalSupply(), 0, "and the pool kept none");
    }

    /*  the partition  */

    /// @dev THE GATE. Theorem 2's Step 1 (`:860`): "the buckets sum to exactly the
    /// claims". `E_U = S_U + Q_U + B_U + H_U` (`:147`) before the call equals what the three
    /// claims hold after it -- the Vault's share now in `A_U`, the rent still in `B_U`, and the
    /// escrow left standing at the user claim. Asserted EXACTLY: every 6-dp floor the exercise
    /// takes lands inside the escrow the partition then splits, so nothing is lost on the way.
    /// @dev THE THIRD ASSERTION IS WHAT MAKES THE SECOND A GATE RATHER THAN A TAUTOLOGY. The
    /// identity closes against an implementation that wrote any number into `sU` and took the
    /// rest, because the take is computed from the same escrow. Pinning the escrow to
    /// `ceil(W_F / lockedD)` is what refuses a partition that kept too much or too little.
    function test_terminate_conservesTheEscrowIntoTheThreeClaims() public {
        bytes32 id = _terminable();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 eBefore = before.sU + before.qU + before.bU + before.hU;
        uint256 floatBefore = meta.aU();
        uint256 lockedD = _dMark(meta, id);

        (uint256 take, uint256 wF) = _declareReadingWF(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(meta.aU() - floatBefore, take, "the vault's take is what reached the float");
        assertEq(take + c.bU + c.sU, eBefore, "E_U = Delta A_U + B_U + S_U, exactly");
        assertEq(c.sU, _userClaim(wF, lockedD), "and the escrow left standing IS the user claim");
    }

    /// @dev The same partition, closed through the harness's own lock with `navL()` read on both sides inside
    /// the one call. No on-chain assertion in `terminate` sees the dollar ledgers move, so this pins the
    /// escrow identity and the unmoved spot NAV together, where an assertion on the dead path would be dead code.
    /// `navL()` rises by at most the one unit the 6-dp exercise floors and never falls
    function test_terminate_closesThePartitionAndHoldsNavInOneCall() public {
        bytes32 id = _terminable();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 eBefore = before.sU + before.qU + before.bU + before.hU;
        uint256 floatBefore = meta.aU();
        uint256 lockedD = _dMark(meta, id);
        uint256 navOutside = meta.navL();

        vm.recordLogs();
        (uint256 navBefore, uint256 navAfter, uint256 take) = meta.exposed_terminateReadingNav(id);
        uint256 wF = _recordedWF(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertGt(navBefore, 0, "not vacuous: there is a spot mark to hold");
        assertEq(navBefore, navOutside, "the read inside the call is the read before it");
        assertGe(navAfter, navBefore, "navL never falls across the close");
        assertLe(navAfter - navBefore, 1, "and rises by no more than the exercise's one unit");
        assertEq(navAfter, meta.navL(), "the read inside the call is the read after it");
        assertEq(meta.aU() - floatBefore, take, "the vault's take is what reached the float");
        assertEq(take + c.bU + c.sU, eBefore, "the escrow before is the take, the rent and the escrow left, exactly");
        assertEq(c.sU, _userClaim(wF, lockedD), "and the escrow left standing is the user claim");
        assertEq(c.qU + c.hU, 0, "the vault's fee book and the hub left through the take");
    }

    /// @dev With a live sibling in the registry the same close leaves the sibling's ledgers and mark exactly as
    /// they were, and `navL()`, which sweeps the whole registry, still moves by no more than one unit
    function test_terminate_holdsNavAndLeavesALiveSiblingUntouched() public {
        bytes32 dead = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        bytes32 live = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        DataTypes.Currency memory sibling = meta.currency(live);
        uint256 siblingMark = meta.navLP(live);
        uint256 navOutside = meta.navL();
        assertGt(sibling.bU + sibling.qU + sibling.hU, 0, "not vacuous: the sibling holds fee books and a hub");

        (uint256 navBefore, uint256 navAfter,) = meta.exposed_terminateReadingNav(dead);

        assertTrue(meta.currency(dead).terminated, "the entry closed");
        assertEq(navBefore, navOutside, "the read inside the call is the read before it");
        assertGe(navAfter, navBefore, "navL never falls across the close");
        assertLe(navAfter - navBefore, 1, "and rises by no more than the exercise's one unit");
        DataTypes.Currency memory after_ = meta.currency(live);
        assertEq(abi.encode(after_), abi.encode(sibling), "the live sibling's entry is untouched");
        assertEq(meta.navLP(live), siblingMark, "and so is its mark");
    }

    /// @dev The partition's shape, term by term (`:848`): the Vault's share collapses through the
    /// hub to the float, and the rent and the user claim are held static. Every bucket named
    /// below is NON-EMPTY on entry -- the fixture charges a real `gamma`, splits it at
    /// `alpha = 0.6`, and pushes a float leg into the hub -- so each assertion can fail. `B_U` is
    /// the one that matters most: confiscating the rent into the vault's take inverts canon's
    /// Vault -> Beta -> Fiat seniority (`:429`), and it is the quietest thing this code could do.
    function test_terminate_collapsesTheVaultShareAndHoldsTheOthersStatic() public {
        bytes32 id = _terminable();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 betaBefore = before.bU;
        assertGt(before.qU, 0, "not vacuous: there is alpha-share income to collapse");
        assertGt(before.hU, 0, "not vacuous: there is a hub to collapse");
        assertGt(betaBefore, 0, "not vacuous: there is rent that CAN be confiscated, so refusing it is a claim");

        _declare(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.qU, 0, "Q_U collapsed");
        assertEq(c.hU, 0, "H_U collapsed: the hub is the corridor, not a resting place");
        assertEq(c.bU, betaBefore, "B_U held static -- the rent awaits collection");
        assertEq(c.zR, 0, "Z_R cancelled: its mark went with the Vault's share");
        assertLt(c.sU, before.sU, "and the escrow kept only the user claim, the purse gone to the float");
    }

    /*  the cancellation: the Vault's share is released at the touch (ruling 2026-10-08)  */

    /// @dev `_declare`, reading `W_F` back off the `Terminated` event: it is the snapshot the user
    /// claim is sized from, and no view exposes `Y_F` to rebuild it from outside.
    function _declareReadingWF(bytes32 id) internal returns (uint256 take, uint256 wF) {
        vm.recordLogs();
        take = _declare(id);
        wF = _recordedWF(id);
    }

    /// @dev The `W_F` of id's `Terminated` event among the logs recorded since the last `vm.recordLogs`
    function _recordedWF(bytes32 id) internal returns (uint256 wF) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(meta) || logs[i].topics[0] != TERMINATED_TOPIC) continue;
            if (logs[i].topics[1] != id) continue;
            (, wF,) = abi.decode(logs[i].data, (uint256, uint256, uint256));
        }
        assertGt(wF, 0, "not vacuous: there is a circulating claim to escrow");
    }

    /// @dev Canon's user claim `V_F(W_F) = W_F / lockedD` in raw USDC units, CEILED -- the one
    /// rounding in the partition that does not favour the protocol, because it is the senior claim
    /// and its holders must never be a unit short. Restated here rather than read off the contract.
    function _userClaim(uint256 wF, uint256 lockedD) internal pure returns (uint256) {
        return Math.mulDiv(wF, 1e6, lockedD, Math.Rounding.Ceil);
    }

    /// @dev Canon's "termination cancellation" (`core-maths.md:407`) and Step 2's "the parked `Z_R`
    /// is protocol-held and cancels in the final partition" (`:862`), measured. After the pull every
    /// R the core owns is parked, so cancelling the parked book leaves `S_R` as only the wei the
    /// pool's rounding stranded -- the R-location invariant still closes, `0 + X_R^dust`.
    function test_terminate_cancelsBothParkedBooks() public {
        bytes32 id = _terminable();
        assertGt(meta.currency(id).zR, 0, "not vacuous: there is parked R to cancel");

        _declare(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.zR, 0, "Z_R is cancelled");
        assertEq(c.zF, 0, "and so is the parked fiat dust the exercise floored");
        uint256 pooled = c.rt.balanceOf(Addresses.POOL_MANAGER);
        assertEq(c.rt.totalSupply(), pooled, "S_R = X_R + Z_R with Z_R = 0: nothing is left but the pool's own wei");
        assertLt(c.rt.totalSupply(), 1e12, "and that is under one raw unit, so S_R reads zero in dollars");
    }

    /// @dev THE ESCROW KEEPS THE USER CLAIM AND NOTHING ELSE. `:848` partitions the escrow into the
    /// Vault's share, the rent, and the user claim; with the parked R cancelled the Vault's share
    /// is everything above `V_F(W_F)`, and it is gone to the float.
    /// @dev Killed by: the old partition, which left `S_U` at `S_R = W_F / P_R`, strictly above
    /// the claim by `V_R(Z_R)` -- the second assertion is that gap, so it cannot pass against it.
    function test_terminate_leavesTheEscrowHoldingExactlyTheUserClaim() public {
        bytes32 id = _terminable();
        uint256 lockedD = _dMark(meta, id);
        uint256 rhoAtTouch = _rho(meta, id);

        (, uint256 wF) = _declareReadingWF(id);

        uint256 claim = _userClaim(wF, lockedD);
        assertEq(meta.currency(id).sU, claim, "S_U is exactly ceil(W_F / lockedD)");
        uint256 oldEscrow = Math.mulDiv(wF, 1e18, lockedD - rhoAtTouch) / 1e12; // W_F / P_R, the old S_R
        assertLt(meta.currency(id).sU, oldEscrow, "strictly below W_F / P_R: the parked mark did not stay behind");
    }

    /// @dev THE RELEASE IS `V_R(Z_R)`, AND IT LANDS IN THE FLOAT AT THE TOUCH. What the old partition
    /// left standing above the claim was `W_F/P_R - W_F/D = V_R(W_F/P_R)`, the parked mark; this is
    /// that same quantity, now in `A_U`, read off two independent computations. Conservation is still
    /// exact to the unit -- `E_U` before is the take plus what the rent and the claim keep -- and the
    /// backing bound does not move, because a relocation of buckets moves no dollars.
    function test_terminate_releasesTheParkedMarkToTheFloat() public {
        bytes32 id = _terminable();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 eBefore = before.sU + before.qU + before.bU + before.hU;
        uint256 floatBefore = meta.aU();
        uint256 mBefore = _mU(id);
        uint256 lockedD = _dMark(meta, id);
        uint256 rhoAtTouch = _rho(meta, id);

        (uint256 take, uint256 wF) = _declareReadingWF(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(meta.aU() - floatBefore, take, "the take reached the float");
        assertEq(take + c.bU + c.sU, eBefore, "E_U = Delta A_U + B_U + S_U, exactly");

        uint256 zRAtTouch = Math.mulDiv(wF, 1e18, lockedD - rhoAtTouch); // W_F / P_R, the parked reserve
        uint256 parkedMark = Math.mulDiv(zRAtTouch, rhoAtTouch, lockedD) / 1e12; // V_R(Z_R)
        uint256 oldEscrow = zRAtTouch / 1e12;
        assertGt(parkedMark, 0, "not vacuous: the parked mark is real money");
        assertApproxEqAbs(oldEscrow - c.sU, parkedMark, 2, "the escrow released exactly V_R(Z_R)");

        assertEq(_mU(id), mBefore, "M_U is unmoved: the float gained what the escrow released");
        assertLe(_mU(id), _valueAum(), "and canon's singleton bound holds across the touch");
    }

    /// @dev A termination pays circulating fiat at the spot lock, above its prior exit-value mark.
    /// With one currency in the registry, the remaining NAV is the float; the closed entry contributes zero.
    /// @dev Killed by: leaving the parked mark behind (`nav()` would still count `V_R(Z_R)` off the
    /// closed entry, so `N != A_U`), or by `navWad` counting the closed escrow as headroom (which
    /// would put the user claim, a liability, into the vault's share price).
    function test_terminate_dropsExitValueNavAndLeavesTheClosedEntryOutOfIt() public {
        bytes32 id = _terminable();
        uint256 navBefore = meta.nav();
        assertGt(navBefore, 0, "not vacuous: there is value that can fall");

        _declare(id);

        assertLt(meta.nav(), navBefore, "the spot termination pays above the prior exit-value mark");
        assertEq(meta.nav(), meta.aU() * 1e12, "the closed entry contributes nothing: its NAV_LP is in the float");
        assertEq(meta.navLP(id), 0, "and its position mark reads zero");
    }

    /// @dev A CLAIM IS A LIABILITY SETTLING, NOT A VAULT EVENT. The escrow and the claim fall
    /// together and neither is the vault's, so `nav()` and the float do not move.
    /// @dev Killed by: anything that books a claim against the Vault -- the old rule surfaced
    /// `V_R(d_R)` as headroom on each claim and `nav()` moved by its rounding.
    function test_claimFiat_movesNeitherNavNorTheFloat() public {
        (bytes32 id, address holder, uint256 fiat) = _terminatedWithHolder();
        uint256 navBefore = meta.nav();
        uint256 floatBefore = meta.aU();
        uint256 escrowBefore = meta.currency(id).sU;

        vm.prank(holder);
        uint256 out = meta.claimFiat(id, fiat / 2);

        assertGt(out, 0, "not vacuous: the claim paid");
        assertEq(meta.currency(id).sU, escrowBefore - out, "the escrow fell by exactly the payout");
        assertEq(meta.nav(), navBefore, "nav() did not move");
        assertEq(meta.aU(), floatBefore, "and neither did the float");
    }

    /// @dev NO R MOVES ON A CLAIM, because none is left to move: the touch cancelled it. The event
    /// keeps its R field for the ABI, and it reads zero.
    /// @dev Killed by: the old rule, which cancelled `d_F / P_R` of parked R on every claim.
    function test_claimFiat_burnsNoR() public {
        (bytes32 id, address holder, uint256 fiat) = _terminatedWithHolder();
        DataTypes.Currency memory c = meta.currency(id);
        uint256 supplyBefore = c.rt.totalSupply();

        vm.recordLogs();
        vm.prank(holder);
        uint256 out = meta.claimFiat(id, fiat / 2);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(c.rt.totalSupply(), supplyBefore, "the R supply did not move");
        assertEq(meta.currency(id).zR, 0, "and the parked book stays empty");
        bool seen;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(meta) || logs[i].topics[0] != CLAIMED_TOPIC) continue;
            seen = true;
            (uint256 fiatBurnt, uint256 rBurnt, uint256 usdcOut) = abi.decode(logs[i].data, (uint256, uint256, uint256));
            assertEq(fiatBurnt, fiat / 2, "the event carries the fiat burnt");
            assertEq(rBurnt, 0, "and an R leg of zero");
            assertEq(usdcOut, out, "and the payout");
        }
        assertTrue(seen, "the claim was announced");
    }

    /// @dev THE COLLECTION RUNS TO THE END AND THE ESCROW RUNS OUT WITH IT. Every holder collects in
    /// full at the lock, and what stands in the escrow afterwards is the rounding and nothing else:
    /// the Vault's share left at the touch, so there is no residual to surface at the end.
    /// @dev Killed by: the old rule, where the last claim left the whole Vault residual standing in
    /// the closed `S_U` -- `V_R` of every R the claims had cancelled.
    function test_claimFiat_theLastHolderLeavesOnlyRoundingInTheEscrow() public {
        bytes32 id = _openCurrency(ZETA_HALF, "NGN");
        address holder = makeAddr("holder");
        uint256 fiat = _expansion(id, MINT_IN, holder);
        _declare(id);
        vm.prank(issuer);
        keeper.claimBook(id);
        uint256 issuerFiat = meta.currency(id).ft.balanceOf(issuer);
        uint256 lockedD = meta.currency(id).lockedD;
        uint256 floatBefore = meta.aU();

        vm.prank(holder);
        uint256 outHolder = meta.claimFiat(id, fiat);
        vm.prank(issuer);
        uint256 outIssuer = meta.claimFiat(id, issuerFiat);

        assertEq(outHolder, Math.mulDiv(fiat, 1e18, lockedD) / 1e12, "the holder collected in full, at the lock");
        assertEq(outIssuer, Math.mulDiv(issuerFiat, 1e18, lockedD) / 1e12, "and so did the last one");
        assertLe(meta.currency(id).sU, CLAIM_DUST, "the escrow holds only the rounding");
        assertEq(meta.aU(), floatBefore, "and the float did not move on either claim");
    }

    /// @dev THE REGRESSION THE RULING EXISTS FOR (audit finding 8): fiat nobody ever claims must not
    /// strand the Vault's share. Here the holder never comes back. Under the old rule `V_R` of the R
    /// standing behind their fiat sat in the closed `S_U` forever -- no door moved it to `A_U` and
    /// `navWad` counted it as if the vault could draw it. Now the escrow is exactly the claims still
    /// outstanding, and the Vault's share has been in the float since the touch.
    function test_claimFiat_aNeverClaimedSliceStrandsNothing() public {
        bytes32 id = _openCurrency(ZETA_HALF, "NGN");
        address holder = makeAddr("holder");
        uint256 fiat = _expansion(id, MINT_IN, holder);
        _declare(id);
        vm.prank(issuer);
        keeper.claimBook(id);
        uint256 issuerFiat = meta.currency(id).ft.balanceOf(issuer);
        uint256 floatBefore = meta.aU();

        vm.prank(issuer);
        meta.claimFiat(id, issuerFiat);

        uint256 owedToHolder = Math.mulDiv(fiat, 1e18, meta.currency(id).lockedD) / 1e12;
        assertGt(owedToHolder, 0, "not vacuous: the holder is owed real money");
        assertGe(meta.currency(id).sU, owedToHolder, "the escrow still covers the holder in full");
        assertLe(meta.currency(id).sU - owedToHolder, CLAIM_DUST, "and holds nothing for anyone else");
        assertEq(meta.aU(), floatBefore, "the Vault's share was already in the float");
    }

    /// @dev EVERY PUBLIC VIEW ON THE CORE ANSWERS FOR A CLOSED CURRENCY, and the Vault-side ones
    /// answer zero. `S_R` is the pool's stranded wei after the cancellation -- zero or nearly -- so
    /// any view that divided by it would panic or report a ratio of dust.
    function test_terminate_leavesEveryCoreViewAnsweringOnAClosedCurrency() public {
        bytes32 id = _terminable();
        _declare(id);

        assertEq(meta.navLP(id), 0, "navLP: the position collapsed to the float");
        assertEq(meta.residualDepth(id), 0, "residualDepth: no pool depth is left to remove");
        assertEq(lens.liquidCapacity(id), 0, "liquidCapacity: a closed venue raises nothing");
        assertGt(meta.theta(id), 0, "theta still reads the G-book against its genesis value");
        assertEq(meta.navL(), meta.aU(), "navL answers, the closed entry contributing nothing");
    }

    /*  the shared entry  */

    /// @dev THE ONE HAZARD THE SHARED ENTRY CARRIES, pinned before the entry exists so the
    /// extraction cannot lose it. `TerminationLib.terminate` returns the new float rather than
    /// writing it, because Solidity takes a storage pointer only to a reference type -- so the
    /// library's header names the failure mode: "a dropped return compiles, type-checks, and
    /// silently strands the whole vault take." Nothing reverts; the take simply never lands.
    /// @dev IT ASSERTS THE WRITE-BACK AND NOT AN ORDERING. The take is read off the return value
    /// and the float off the getter, so the two can only agree if the assignment ran. MEASURED as
    /// a regression: deleting the `aU =` half of the assignment fails this and nothing else in the
    /// suite catches it at this door.
    function test_runTermination_writesBackTheVaultTake() public {
        bytes32 id = _terminable();
        uint256 floatBefore = meta.aU();

        uint256 take = _declare(id);

        assertGt(take, 0, "no take reported");
        assertEq(meta.aU(), floatBefore + take, "the take was dropped");
    }

    /*  what termination must not move  */

    /// @dev Step 2 (`:862`) measured: "proportional pool removal preserves `k` and the price
    /// `rho`, so the in-pool legs realize their marked value with zero price impact". `navL()` is
    /// the spot mark, and across a call that moves 89,500 dollars of marks into
    /// the float it moves by ONE RAW UNIT -- nothing is invented or destroyed by the location
    /// change.
    /// @dev THAT UNIT IS THE EXERCISE'S 6-dp RESIDUE AND IT IS THE SAME ONE `removeDepth` AND
    /// `contraction` ALREADY BOOK. `S_R` falls by the full WAD `r` while `S_U` falls by `r`
    /// floored, so `C_U = S_U - S_R` rises by under one raw USDC unit -- `_headroom`'s documented
    /// upward bias, favour-the-protocol -- and the partition then sweeps it to the float where
    /// `navL()` counts it at par. Asserted as a bound WITH a direction rather than as an
    /// equality: a mark that FELL would be value realized below its mark, which is the failure
    /// Step 2 exists to rule out.
    function test_terminate_doesNotMoveSpotNavBeyondTheRounding() public {
        bytes32 id = _terminable();
        uint256 navBefore = meta.navL();
        assertGt(navBefore, 0, "not vacuous: there is a spot mark to preserve");

        _declare(id);

        assertGe(meta.navL(), navBefore, "navL never falls: the unwind realized AT mark, not below it");
        assertLe(meta.navL() - navBefore, 1, "and never rises past the one unit the 6-dp exercise floors");
    }

    /// @dev Canon's singleton bound `M_U <= value(AUM)` (`:154`), and the honest form of it at
    /// this door. The bound is VIOLATED before the call and stays violated after it, by exactly
    /// the same amount -- not because termination broke it, but because the impairment that
    /// opened the door has not been booked: `markYield` refuses, and a refusal unwinds. What
    /// termination owes is that it moves neither side, and that is what is asserted. The bound
    /// itself is asserted where it does hold, on the un-impaired state.
    /// @dev IT IS DRIVEN ON A SOLVENT PROTOCOL NOW, AND THE REASON IS THE MARK. The old form
    /// reached the touch with an impairment standing, because the collateral door needed one and
    /// nothing on that path marked. The declared door marks first, so an unbooked impairment is a
    /// refusal rather than a starting state -- and the collateral path books what it raises before
    /// it closes anything. What the property was always about survives unchanged: the touch itself
    /// moves neither side of the bound, because it relocates buckets and moves no dollars.
    function test_terminate_doesNotMoveEitherSideOfTheBackingBound() public {
        bytes32 id = _terminable();
        uint256 mBefore = _mU(id);
        uint256 valueBefore = _valueAum();
        assertEq(mBefore, valueBefore, "the books are tight: backing covers booked exactly");
        assertGt(mBefore, 0, "not vacuous: there is a bound with something in it");

        _declare(id);

        assertEq(_mU(id), mBefore, "M_U is unmoved: the float gained exactly what the escrows lost");
        assertEq(_valueAum(), valueBefore, "and value(AUM) is unmoved: nothing left the venue");
        assertLe(_mU(id), _valueAum(), "so canon's singleton bound still holds across the touch");
    }

    /// @dev A terminated VFE whose views reverted would brick the vault's share price
    /// protocol-wide, so the closed entry must answer through every read `navL()` and `navLP(id)`
    /// take. The hook keeps the pair the price was read from when a withdrawal empties the pool, so
    /// `rho` survives the pool emptying. `P_R` does not survive the
    /// cancellation, and nothing asks it to: `_marks` answers zero for a closed entry before it
    /// divides, and `navWad` skips the entry outright. Pinned rather than assumed.
    function test_terminate_leavesEveryMarkReadableOnAnEmptiedPool() public {
        bytes32 id = _terminable();
        uint256 rhoBefore = _rho(meta, id);

        _declare(id);

        assertEq(_rho(meta, id), rhoBefore, "rho still reads, off the stored price pair, unchanged by the removal");
        assertEq(meta.navLP(id), 0, "navLP answers zero rather than dividing by a cancelled S_R");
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
        bytes32 id = _terminable();
        uint256 d = _dMark(meta, id);

        vm.recordLogs();
        uint256 take = _declare(id);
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
    /// @dev The wei a drained holder keeps back from the full exit: the `Delta^ref_F` the exit
    /// refunded before D111 swept it to `Z_F`, measured at 449,146 on this fixture.
    uint256 internal constant DRAINED_KEEP = 449_146;

    function test_terminate_closesACurrencyWhoseCirculatingFiatIsAllButGone() public {
        hookTau = 1 days; // the Issuer walks out of its genesis book first, inside the gate's `tauStale`
        bytes32 drained = _openCurrency(ZETA_HALF, "WFX");
        _exitGenesisBook(meta, drained);
        DataTypes.Currency memory a = meta.currency(drained);
        uint256 reserveAtGenesis = Math.mulDiv(a.ft.balanceOf(issuer), 1e18, _pR(meta, drained));
        assertGt(reserveAtGenesis, 1e22, "not vacuous: the senior reserve starts at W_F/P_R, ten thousand R");

        // The holder keeps back the residue the exit used to refund. Since D111 the exit's own
        // leftover sweeps to `Z_F`, so a full exit would leave the holder exactly zero.
        _contraction(drained, issuer, a.ft.balanceOf(issuer) - DRAINED_KEEP, issuer);
        uint256 wF = a.ft.balanceOf(issuer);
        assertLt(wF, 2 * _pR(meta, drained), "one ordinary exit put W_F under the pool dust's own worth in fiat");
        assertGt(wF, 0, "and it is a real state, not a contrived zero");

        // The second VFE is what lets `unmet` outgrow a drained currency's whole capacity.
        bytes32 healthy = _openCurrency(ZETA_HALF, "NGN");
        _mintWithFee(healthy, MINT_IN);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        _repriceVenue(0); // the venue is a total loss, so backing is nothing at all

        _close(drained);

        DataTypes.Currency memory c = meta.currency(drained);
        assertEq(c.zR, 0, "the parked R is cancelled, whichever leg bound the exercise");
        assertEq(c.zF, 0, "and so is the parked fiat");
        assertLt(c.rt.totalSupply(), 1e12, "S_R is the pool's wei, under one raw unit");
        // The mark ahead of the lock spent the purse on the impairment and the exercise floored the
        // rest to nothing, and the ceiling turns a claim worth a fraction of a unit into one whole
        // unit. The whole-dollar exit left the escrow one raw unit, so the ceiled claim now equals
        // the escrow instead of passing it. The partition releases nothing and keeps what it has,
        // and no holder is short: the claim itself floors to zero.
        assertEq(_userClaim(wF, c.lockedD), 1, "the dust claim ceils to one raw unit");
        assertEq(c.sU + c.sLossU, 1, "against the one raw unit the exit left in escrow, so nothing was released");
        assertEq(c.sLossU, 1, "and the total loss of the venue wrote that unit off the holder");
        vm.prank(issuer);
        assertEq(meta.claimFiat(drained, wF), 0, "and the holder's claim is worth zero units, so it still clears");
        assertGe(meta.navL(), meta.aU(), "navL() still answers, stepping over the closed entry");
        assertEq(meta.navLP(drained), 0, "and the closed entry's mark reads zero rather than dividing");
    }

    /// @dev The one-currency half of the measurement above, asserted rather than asserted-about:
    /// a drained VFE alone in the registry is REFUSED, because `x(W_F) -> 0` makes its liquid
    /// capacity the whole redemption supply and nothing else is left to push `unmet` past it.
    /// That is canon's own boundary doing the right thing -- "P8 drains `X_R` flat" (`:406`), so
    /// `removeDepth` can raise everything termination would and the venue is not the instrument.
    /// @dev THE EXIT'S WHOLE-DOLLAR BUY-BACK MOVES THIS BY ONE RAW UNIT. It leaves `S_R` on a dollar
    /// boundary, and the gauge floors the pool's R apart from the parked R while
    /// `unmet` floors all of `S_R`, so a venue that lost everything leaves the gauge one raw unit
    /// short of `unmet` (40,115.966321 against 40,115.966322 USDC). A venue that still returns one
    /// raw unit brings `unmet` back onto the gauge, and the raise spares the VFE here. After a total
    /// loss the raise spares it as well, because the close is decided on equity, and it leaves a
    /// remainder pending: see the sibling below.
    function test_terminate_refusesADrainedVfeThatIsAloneInTheRegistry() public {
        hookTau = 1 days; // the Issuer walks out of its genesis book first, inside the gate's `tauStale`
        bytes32 drained = _openCurrency(ZETA_HALF, "WFX");
        _exitGenesisBook(meta, drained);
        DataTypes.Currency memory a = meta.currency(drained);
        _contraction(drained, issuer, a.ft.balanceOf(issuer), issuer);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        _drawIdle();
        _repriceVenue(1); // the venue still returns one raw unit

        uint256 capacity = _capacity(drained);
        uint256 unmet = _mU(drained) - _valueAum() - _vaultClaim(drained);
        assertEq(
            unmet,
            meta.currency(drained).rt.totalSupply() / 1e12 - 1,
            "unmet is this VFE's own S_R less the one unit the venue returns"
        );
        assertGe(capacity, unmet, "and its capacity covers that, because x(W_F) has collapsed to nothing");
        assertEq(lens.realizationShare(drained), unmet, "alone in the registry, the split asks it for all of it");

        keeper.realizeForLoss();
        assertFalse(meta.currency(drained).terminated, "the raise spared a VFE whose own gauge covers it");
    }

    /// @dev The same drained VFE after a total venue loss. The gauge is one raw unit under `unmet`, as
    /// the dev note above explains, but the close is decided on exit-value equity. The circulating fiat
    /// of a drained VFE has no exit value, so its equity is its whole escrow, hub and vault fee book,
    /// and with the float it covers the loss to the raw unit: nothing closes. The first mark raises
    /// all but the one whole unit a raise always keeps, and leaves one raw unit unbooked: inside the rounding dust, so
    /// the vault already reopens. The next mark leaves the same one raw unit.
    function test_markYield_leavesADrainedLoneVfeLiveWithAPendingRemainderAfterATotalVenueLoss() public {
        hookTau = 1 days; // the Issuer walks out of its genesis book first, inside the gate's `tauStale`
        bytes32 drained = _openCurrency(ZETA_HALF, "WFX");
        _exitGenesisBook(meta, drained);
        DataTypes.Currency memory a = meta.currency(drained);
        _contraction(drained, issuer, a.ft.balanceOf(issuer), issuer);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        _drawIdle();
        _repriceVenue(0);

        uint256 capacity = _capacity(drained);
        uint256 unmet = _mU(drained) - _valueAum() - _vaultClaim(drained);
        assertEq(unmet, meta.currency(drained).rt.totalSupply() / 1e12, "unmet is bounded by this VFE's own S_R");
        assertEq(capacity + 1, unmet, "and the gauge is one raw unit short of it");
        assertEq(lens.realizationShare(drained), unmet, "alone in the registry, the split asks it for all of it");
        DataTypes.Currency memory c = meta.currency(drained);
        assertEq(
            _mU(drained) - _valueAum(),
            meta.aU() + c.sU + c.hU + c.qU,
            "the loss is the float plus the VFE's escrow, hub and vault fee book, which is all its equity"
        );

        keeper.markYield();
        assertFalse(meta.currency(drained).terminated, "the equity covers the loss, so nothing closes");
        assertEq(_mU(drained) - _valueAum(), 1, "one raw unit stays unbooked");
        assertEq(_capacity(drained), 0, "the pool has nothing more to raise");
        (,, bool lossMarked) = meta.vaultLiquidity();
        assertTrue(lossMarked, "inside the rounding dust, so the vault reopens");

        keeper.markYield();
        assertFalse(meta.currency(drained).terminated, "the next mark closes nothing either");
        assertEq(_mU(drained) - _valueAum(), 1, "and leaves one raw unit unbooked");
        (,, lossMarked) = meta.vaultLiquidity();
        assertTrue(lossMarked, "inside the rounding dust, so the vault reopens");
    }

    /// @dev THE PREDICATE IS PER-VFE THOUGH ITS CONDITION IS ALL BUT REGISTRY-WIDE, and this is
    /// one of the two shapes that separate them. Over the reals `share_i > capacity_i` iff
    /// `unmet > liquidCapacityTotal()` for every funded entry at once; in integers `mulDiv`'s floor
    /// can pull a SMALL entry's share back onto its own cap while a large sibling is past its --
    /// caps `[100, 1]` at `unmet = 152` give shares `[150, 1]`. This fixture is not that margin,
    /// which `SHORTFALL` is sized clear of. It is the OTHER shape: an entry already at its
    /// `Delta^max_R` floor, which stage 3a apportions nothing, and nothing is not past a zero
    /// capacity. One short registry, two verdicts.
    /// @dev IT IS THE CASE THE OLD GUARD COULD NOT EXPRESS AT ALL. `residualDepth + Z_R` stays
    /// positive on a drained entry -- measured at 2,471.44 R where canon's gauge reads zero
    /// -- so the old form weighed a registry-wide `unmet` against a capacity `removeDepth` would
    /// answer `Core__ParkedFiatShortfall` to, and the verdict it reached there was an accident of how
    /// big the loss happened to be.
    /// @dev Killed by, MEASURED, in both directions: `share = unmet` with the gauge left alone
    /// closes `NGN` too and the refusal never comes (2 kills); `min(share, capacity)` spares
    /// `GHS` instead and the second `terminate` reverts (37 kills). It is the ONLY test the
    /// first of those two reaches besides `readsTheSameBookedTotal`.
    function test_terminate_closesEvenTheEntryStage3aAsksNothingOf() public {
        bytes32 drained = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        bytes32 funded = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        meta.exposed_forcedRemoveDepth(drained, _capacity(drained) * 1e12);
        bytes32[] memory ids = _ids(drained, funded);
        _impairTo(_vaultClaim(ids) + _capacityTotal() + SHORTFALL, ids);

        assertEq(_capacity(drained), 0, "NGN is at its floor, so the split apportions it nothing");
        assertGt(meta.residualDepth(drained), 0, "not vacuous: the old form still reports depth on it");
        assertEq(lens.realizationShare(drained), 0, "and its share really is zero, not merely small");
        assertGt(lens.realizationShare(funded), _capacity(funded), "while GHS is asked past its own gauge");
        assertGt(_capacityTotal(), 0, "and a denominator exists, which is what makes the split meaningful");

        // AND THE RAISE CLOSES BOTH, WHICH IS A BEHAVIOUR CHANGE D93 CARRIES RATHER THAN A BUG.
        // IT IS NOT OVER-TERMINATION, AND THE FIXTURE IS WHAT PROVES IT: the denominator only goes
        // flat when the sweep needed EVERY live gauge, and the impairment here is sized past
        // `vaultClaim + capacityTotal` -- so by the time the predicate runs the registry really is
        // exhausted everywhere, which is the state canon's zero-capacity arm was written for. An
        // entry spared in that state would be a venue with no capacity left, carrying a residual
        // nothing can raise: not a functioning venue by any reading.
        // The verdicts above are the state BEFORE the sweep: `drained` is asked for nothing, so the
        // old external door refused it by name. The door now runs after the sweep, and the sweep
        // drains `funded`'s gauge flat -- so by the time the predicate is evaluated the denominator
        // is zero, which is canon's "none anywhere means every live VFE does" (the zero-capacity arm
        // the old door carried too). A VFE the split asked nothing of therefore closes alongside the
        // one that was asked past its gauge, in the same transaction.
        keeper.realizeForLoss();
        assertEq(_capacityTotal(), 0, "the sweep flattened every live gauge, denominator included");
        assertTrue(meta.currency(funded).terminated, "the venue that must dip past its capacity closes");
        assertTrue(meta.currency(drained).terminated, "and so does the one the split asked nothing of");
    }

    /// @dev THE STATE STAGE 3a LEAVES BEHIND, AND THE DOOR THAT WOULD OTHERWISE SHUT ON IT.
    /// Past `liquidCapacityTotal()` the driver drains every live gauge flat, so afterwards the
    /// apportionment has a ZERO denominator and `realizationShare` answers `Core__NoLiquidCapacity`
    /// rather than a share. Canon's sequence is exactly this one -- `realizeForLoss()`, then
    /// `terminate(id)` for what 3a left capped (`:429`) -- so forwarding that revert would strand
    /// every VFE the stage had just exhausted: `markYield` refuses, `realizeForLoss` refuses, and
    /// there is no other door onto the residual.
    /// @dev THE SECOND TERMINATION RESTATES THE IMPAIRMENT rather than inheriting it. Closing
    /// `NGN` collapses its Vault share through the hub to the float, which GROWS `A_U` and with
    /// it the claim the FIRST guard half measures against -- so the sibling's door is re-opened
    /// deliberately instead of assumed to have survived.
    /// @dev Killed by: dropping the `capacity == 0` arm, which forwards `Core__NoLiquidCapacity` and
    /// reverts both terminations; by reading the demand there as zero, which refuses both with
    /// `LiquidCapacityCovers(0, 0)`.
    function test_terminate_closesTheVfesStage3aDrainedFlat() public {
        bytes32 a = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        bytes32 b = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = _ids(a, b);
        _impairTo(_vaultClaim(ids) + _capacityTotal() + SHORTFALL, ids);

        // ONE CALL DOES BOTH HALVES NOW: the raise drains every live gauge flat and then closes
        // what it could not cover, in the same transaction. That is the whole of D93 -- the state
        // where `realizationShare` can no longer publish a share is reached and left in one pass,
        // where before it needed an operator to notice and call a separate external per VFE.
        keeper.realizeForLoss();
        assertGt(
            _sLoss(ids), 0, "not vacuous: 3a left a residual past the Vault claim the whole registry could not carry"
        );
        assertEq(
            _mU(ids) - _valueAum(), _vaultClaim(ids), "and what is left unbooked is the Vault's own take in the float"
        );

        assertTrue(meta.currency(a).terminated, "the entry 3a's own answer would have shut the door on");
        assertTrue(meta.currency(b).terminated, "and the sibling drained alongside it");
    }

    /*  the refusals: a terminated VFE is not a venue  */

    /// @dev CANON CLOSES THE VENUE, NOT JUST THE POSITION. A VFE that reached this door "is no
    /// longer a functioning venue and terminates" (`core-maths.md:429`), and Theorem 2 leaves the
    /// rent and the user claim "held static awaiting collection" (`:848`) -- so there is no row
    /// left for an issuance, an exit, a hub move, a depth change or an airlock pass to book
    /// against. Eight external doors, one error, one gate: the `notTerminated(id)` modifier, at
    /// FRE-PI's F step so closure is answered before any door considers its own arguments.
    /// @dev THE ONE THAT MATTERS MOST IS `pushToHub`, AND IT IS NOT A REVERT AT ALL. Drop the
    /// modifier and that call SUCCEEDS: the float pays dollars into a closed venue's `H_U`, a
    /// book with no door left to pay them back out of, and says nothing. A wrong revert is a bug
    /// a caller can see; this one is money accepted into a dead book in silence.
    /// @dev WHAT KILLS EACH TEST BELOW. `Core__CurrencyTerminated` is thrown from exactly one place, so
    /// pinning it selector-and-payload proves the gate fired rather than that the call happened
    /// to fail. MEASURED, by dropping the modifier and re-running these eight: besides
    /// `pushToHub` above, `expansion` and `contraction` revert on a token allowance;
    /// `pullFromHub`, `addDepth` and `deployHubToHeadroom` answer `Core__PullExceedsHub(_, 0)`;
    /// `removeDepth` answers `Core__ParkedFiatShortfall`; `convertExcessHeadroom` answers
    /// `Core__HeadroomWithinCap`. Seven true statements about the wrong question and one silent
    /// success, and `vm.expectRevert` on the exact bytes fails on every one of them.
    /// @dev `markYield` IS NOT IN THIS SECTION AND MUST NOT BE. It takes no `id` and marks the
    /// whole AYC position, so refusing it would let one closed venue stop every live VFE from
    /// being marked. It is made terminated-AWARE instead -- see the mark section below.
    function test_expansion_refusesATerminatedVfe() public {
        bytes32 id = _terminated();
        fundUSDC(address(router), MINT_IN);

        vm.expectRevert(_viaVARQ(meta, id, abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id)));
        router.expansion(id, MINT_IN, address(this));
    }

    /// @dev The exit door, and the one refusal with a consequence worth stating: a holder's money
    /// sits in `S_U` with no way out, because canon settles it at
    /// stage 5 pro-rata from remaining custody (`:429`) and stage 5 is not built. Refusing is what stops
    /// a first-come-first-served drain in the meantime -- §10 opens by rejecting exactly that,
    /// "the exit must pay the ledger, not whoever grabbed first" (`:848`).
    function test_contraction_refusesATerminatedVfe() public {
        bytes32 id = _terminated();
        deal(address(meta.currency(id).ft), address(router), 1e18);

        vm.expectRevert(_viaVARQ(meta, id, abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id)));
        router.contraction(id, 1e18, address(this));
    }

    /// @dev Canon's float leg `A_U -> H_U` (`:417`; `:419` is P5, which the constant above
    /// mis-cites). This is the one door of the eight that would
    /// SUCCEED without the guard -- the float is non-empty and a closed VFE's hub takes a credit
    /// as readily as a live one's -- so it is the refusal that is provably not its arguments.
    /// @dev Closed through the declared door: a forced close at the exit-value equity spends the whole
    /// float, so only a declared one leaves a float for the push to draw.
    function test_pushToHub_refusesATerminatedVfe() public {
        bytes32 id = _terminable();
        _declare(id);
        assertGt(meta.maxDraw(), 1e6, "not vacuous: the float really could fund this push");

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        meta.pushToHub(id, 1e6);
    }

    function test_pullFromHub_refusesATerminatedVfe() public {
        bytes32 id = _terminated();

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        meta.pullFromHub(id, HUB_PUSH);
    }

    function test_addDepth_refusesATerminatedVfe() public {
        bytes32 id = _terminated();

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        keeper.addDepth(id, 1e6, 1, type(uint160).max);
    }

    /// @dev P8. It is refused even though `terminate` composes the same row internally, and that
    /// is the point of the composition being internal: canon calls the stage "mandatory and
    /// unvetoable" (`:429`) and gives it `_pullVpamm`/`_burn`, never the caller-facing door, so
    /// shutting the door does not shut the stage.
    function test_removeDepth_refusesATerminatedVfe() public {
        bytes32 id = _terminated();

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        keeper.removeDepth(id, 1e18);
    }

    function test_deployHubToHeadroom_refusesATerminatedVfe() public {
        bytes32 id = _terminated();

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        meta.deployHubToHeadroom(id, 1e6);
    }

    function test_convertExcessHeadroom_refusesATerminatedVfe() public {
        bytes32 id = _terminated();

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        meta.convertExcessHeadroom(id);
    }

    /// @dev CLOSURE IS ANSWERED BEFORE AUTHORISATION, AND THE ORDER IS THE WHOLE ASSERTION. Five
    /// of the doors above carry the authorisation gate `onlyGovernance` as well, and these checks
    /// used to be written inline at the top of the body -- one function, two `if`s, authored
    /// together, with no order to get wrong. Collapsing them into modifiers CREATED one: modifiers
    /// run left to right, so `notTerminated(id) whenNotPaused(id) onlyGovernance` answers closure
    /// first, and any order putting `onlyGovernance` ahead would answer `Core__NotAuthorized` to a
    /// stranger at a CLOSED venue's door, hiding the older and more important fact behind the
    /// newer one. The pause gate sits between them and termination outranks it too: a closed
    /// venue is closed for good, a paused one only for now.
    /// @dev NO OTHER TEST CAN SEE THE SWAP, which is why this one is here. Every refusal test
    /// above calls with every role held, so `onlyGovernance` never fires for them; every
    /// authorisation test in `Airlock` calls on a LIVE currency, so `notTerminated` never fires
    /// for those.
    /// Only a stranger at a terminated door has both gates armed at once, and the two orderings
    /// disagree on exactly that intersection. Pinned selector-and-payload for the reason the
    /// section head gives: a bare `expectRevert` cannot tell the two errors apart.
    function test_terminationIsAnsweredBeforeTheGovernanceGate() public {
        bytes32 id = _terminated();
        bytes memory closed = abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id);

        vm.startPrank(lp);
        vm.expectRevert(closed);
        meta.pushToHub(id, 1e6);

        vm.expectRevert(closed);
        meta.pullFromHub(id, HUB_PUSH);

        // The depth pair is asked on the core, whose own order is still closure first. At
        // `VifiKeeper` the Allocator gate is the entry's first statement, so a stranger there hears
        // `Keeper__NotAuthorized` before the lock opens (D112).
        vm.expectRevert(closed);
        meta.addDepth(id, 1e6);

        vm.expectRevert(closed);
        meta.removeDepth(id, 1e18);

        vm.expectRevert(closed);
        meta.deployHubToHeadroom(id, 1e6);
        vm.stopPrank();
    }

    /// @dev THE REFUSAL IS ADDRESSED TO THE ENTRY, NOT TO THE REGISTRY, and the eight tests above
    /// cannot tell the difference on their own: a gate that refused whenever ANY
    /// currency was terminated would pass every one of them -- the modifier takes the `id`, and
    /// this is what says so. Here a live sibling shares the
    /// registry with a closed one and its own airlock still turns -- the float leg in, the buffer
    /// deployed to headroom, the excess harvested back, the hub returned to the float.
    /// @dev FOUR DOORS AND NOT ALL EIGHT, deliberately. These four move only USD buckets, so they
    /// compose into one deterministic sequence with no pool interaction to make the assertion
    /// about anything else; the four that touch the vpAMM or the router have their happy paths
    /// pinned in their own suites. What is being distinguished here is per-entry from
    /// registry-wide, and one door would do it -- four is the cheap margin.
    function test_theRefusalsAreAddressedToTheClosedEntryAndNotTheRegistry() public {
        (bytes32 dead, bytes32 live) = _terminatedAndOneLive();
        assertTrue(meta.currency(dead).terminated, "not vacuous: there really is a closed entry present");
        assertFalse(meta.currency(live).terminated, "and the sibling really is live");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DrawExceedsMax.selector, 1e6, 0));
        meta.pushToHub(live, 1e6);
        // The fixture leaves an unbooked venue loss. Restore its backing before testing
        // the live entry's operations; a closed sibling must not stop those operations.
        _repriceVenue(meta.aycMarked(address(adapter)));
        assertGe(meta.deployableFloat(), 1e6);
        uint256 hubBefore = meta.currency(live).hU;
        uint256 purseBefore = _cU(meta, live);

        meta.pushToHub(live, 1e6); // A_U -> H_U
        meta.deployHubToHeadroom(live, 1e6); // P6, H_U -> C_U
        uint256 harvested = meta.convertExcessHeadroom(live); // P5, C_U -> H_U
        meta.pullFromHub(live, harvested); // H_U -> A_U

        assertGt(harvested, 0, "not vacuous: P5 really had excess to harvest, so the call did work");
        assertEq(
            _cU(meta, live), purseBefore + 1e6 - harvested, "the purse took P6's deploy and gave back P5's harvest"
        );
        assertEq(meta.currency(live).hU, hubBefore, "and the hub closed where it opened, all four legs having run");
        assertEq(meta.currency(dead).hU, 0, "the closed entry was never touched by any of it");
    }

    /*  the mark: terminated books are static in BOTH directions  */

    /// @dev `markYield` DOES NOT REFUSE, and this is the test that says so rather than the
    /// absence of one. It is protocol-wide -- no `id`, one AYC position -- so a refusal would let
    /// a single closed venue brick the mark for every live VFE in the registry.
    /// @dev AND THE CLOSED ENTRY TAKES NO SHARE OF THE GAIN. Canon's P4 lands recognized yield
    /// "in the VFE *as headroom*: `E_U' = E_U + y`, `S_U' = S_U + y`, hence `C_U' = C_U + y`"
    /// (`:427`) -- a credit to the convergence purse, which pays for repricing. A closed venue
    /// has no repricing left to fund and its Vault share has already collapsed through the hub to
    /// the float (`:848`), so the credit would land on a purse no door can reach: every one of
    /// the eight above refuses, and the `C_U` stage of an impairment could not spend it back out
    /// either. Its escrow sits where `A_U` already sits -- custody behind a claim, with no purse
    /// of its own -- and canon gives `A_U` no P4 row for the same reason.
    /// @dev WHAT KILLS IT, BOTH HALVES SEPARATELY. Put the denominator back on `_escrowTotal` and
    /// the live VFE takes `gain * E_live/(E_live + E_dead)` instead of the whole gain, so the
    /// third assertion fails; drop the `continue` and the closed entry's `S_U` grows by its own
    /// share, so the second fails. The first pins that a single live VFE takes the mark whole,
    /// which is what makes the other two exact rather than approximate.
    function test_markYield_givesATerminatedVfeNoShareOfTheGain() public {
        (bytes32 dead, bytes32 live) = _terminatedAndOneLive();
        uint256 marked = meta.aycMarked(address(adapter));
        uint256 gain = 500e6;
        vm.warp(vm.getBlockTimestamp() + 7 days);
        _repriceVenue(marked + gain);
        DataTypes.Currency memory deadBefore = meta.currency(dead);
        uint256 liveBefore = meta.currency(live).sU;
        assertGt(_escrowOf(dead), 0, "not vacuous: the closed entry carries escrow a split could credit");
        assertEq(deadBefore.zR, 0, "and its parked R is cancelled: what it holds is the user claim and the rent");

        uint256 y = keeper.markYield();

        assertEq(y, gain, "the mark ran at all: one live VFE takes the whole recognition");
        assertEq(meta.currency(dead).sU, deadBefore.sU, "the closed entry took none of it -- held static (`:848`)");
        assertEq(meta.currency(live).sU - liveBefore, gain, "and the live one took all of it, not a fraction");
    }

    /// @dev THE IMPAIRMENT SPREAD READS THE LIVE SET ALONE (`:429` spreads the per-VFE stages
    /// `∝ E_U`; `:848` holds a terminated entry's claims static). Two live VFEs are what make
    /// that OBSERVABLE: with one, a denominator that wrongly counted the closed entry would hand
    /// it a smaller pass-1 share and pass 2 would sweep the difference straight back onto the same
    /// entry, landing on an identical state. With two, the sweep runs in REGISTRATION order
    /// instead of `∝ E_U`, so the second live VFE pays too little and the first pays its
    /// shortfall -- which is what the two share assertions catch.
    /// @dev IT ASSERTS NOTHING ABOUT THE CLOSED ENTRY'S OWN BUCKETS, AND THAT IS A CORRECTION.
    /// This test's residual is exhausted at the `H_U` stage, so the `Q_U` and `C_U` stages never
    /// run -- which made "the closed entry paid nothing" a claim about stages that did not
    /// execute. `dead.hU == 0` was literally `0 == 0`, and `dead.sU` unmoved survived even the
    /// Purse-cap seniority inversion its own comment named as its killer. Those assertions moved
    /// to `test_markYield_leavesTheClosedEscrowAloneWhenThePurseStageRuns`, which drives the
    /// residual far enough that the `C_U` stage actually iterates over the closed entry.
    /// @dev `navL()` FALLS BY EXACTLY THE RESIDUAL, which is the third thing this pins: the view
    /// enumerates a terminated entry in a three-currency registry without reverting, and the
    /// closed entry's own contribution to it is unchanged across the absorption.
    function test_markYield_spreadsAnImpairmentAcrossTheLiveVfesAlone() public {
        (bytes32 dead, bytes32 liveA, bytes32 liveB) = _terminatedAmongTwoLive();
        uint256 hubA = meta.currency(liveA).hU;
        uint256 hubB = meta.currency(liveB).hU;
        uint256 eA = _escrowOf(liveA);
        uint256 eB = _escrowOf(liveB);
        uint256 eDead = _escrowOf(dead);
        assertEq(hubA, hubB, "the two live hubs are equal, so a hub-weighted split would be a 50/50");
        assertTrue(eA != eB, "and the two live escrows are not, so an E_U-weighted split is not");
        assertGt(eDead, 0, "not vacuous: the closed entry carries escrow a denominator could wrongly count");
        assertTrue(
            Math.mulDiv(HUB_PUSH, eA, eA + eB) != Math.mulDiv(HUB_PUSH, eA, eA + eB + eDead),
            "and the two denominators disagree, or this test proves nothing"
        );

        uint256 residual = meta.aU() + HUB_PUSH; // the float, then exactly HUB_PUSH of the hub stage
        uint256 navBefore = meta.navL();
        _impairTo(residual, _ids(dead, liveA, liveB));

        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");

        uint256 tookA = hubA - meta.currency(liveA).hU;
        uint256 tookB = hubB - meta.currency(liveB).hU;
        assertEq(tookA + tookB, HUB_PUSH, "the stage absorbed exactly what the float left it");
        assertApproxEqAbs(tookA, Math.mulDiv(HUB_PUSH, eA, eA + eB), 1, "GHS paid its share of the LIVE escrow");
        assertApproxEqAbs(tookB, Math.mulDiv(HUB_PUSH, eB, eA + eB), 1, "KES paid its own, against the same total");
        assertEq(navBefore - meta.navL(), residual, "navL reads across the closed entry and fell by the absorption");
    }

    /// @dev THE `C_U` STAGE RUNS HERE, WHICH IS THE WHOLE POINT OF THE TEST. The spread test
    /// above stops at the `H_U` stage, so its "the closed entry paid nothing" assertions were
    /// about stages that never executed. This one sizes the residual to drain the float, BOTH
    /// live hubs and BOTH live fee buckets to zero and then take a real bite out of the live
    /// purses -- so `_absorbStage(need, VaultStage.Purse)` genuinely runs with a terminated entry
    /// in the registry whose escrow is real money.
    /// @dev WHAT KILLS IT, NAMED. `dead.sU` unmoved dies to `_absorbStage`'s terminated skip being
    /// dropped: the touch leaves the closed escrow at the user claim over a dust `S_R`, so
    /// `_headroom(c)` there reads the WHOLE senior claim as purse, and the stage would take the
    /// user claim's backing at stage 2 -- the Vault -> Beta -> Fiat inversion Step 3 (`:864`)
    /// exists to forbid, and the worst bug termination could hide. The live `B_U` assertions die to the
    /// Purse arm debiting `c.bU` instead of `c.sU`, a wiring slip that would pay the vault's
    /// stage out of the Guarantor's rent. Both are checked against a bucket that is NON-EMPTY
    /// before the call, which the first three assertions establish.
    /// @dev `dead.bU` IS NOT ASSERTED, DELIBERATELY. `VaultStage` has no Beta rung, so no residual
    /// this contract can absorb reaches a terminated entry's rent, and no mutation of the code as
    /// it stands moves it -- an assertion here would be decoration. `B_U` held static is pinned
    /// where it can fail: across `terminate` itself, in
    /// `test_terminate_collapsesTheVaultShareAndHoldsTheOthersStatic`.
    function test_markYield_leavesTheClosedEscrowAloneWhenThePurseStageRuns() public {
        (bytes32 dead, bytes32 liveA, bytes32 liveB) = _terminatedAmongTwoLive();
        bytes32[] memory ids = _ids(dead, liveA, liveB);
        DataTypes.Currency memory deadBefore = meta.currency(dead);
        uint256 betaA = meta.currency(liveA).bU;
        uint256 betaB = meta.currency(liveB).bU;
        uint256 purseA = _cU(meta, liveA);
        uint256 purseB = _cU(meta, liveB);
        assertGt(deadBefore.sU, 0, "not vacuous: the closed entry holds real escrow a bad cap could take");
        assertGt(betaA + betaB, 0, "not vacuous: there is live rent a mis-wired Purse arm could take");
        assertGt(purseA, 0, "not vacuous: the live purses can actually pay the stage");
        assertGt(purseB, 0, "and both of them, so the C_U stage has a real spread to make");
        assertGt(
            _cU(meta, dead), 0, "and the closed escrow reads as purse to the bare identity, so the skip is what holds"
        );

        // Everything ahead of the `C_U` stage, drained to the unit, plus a bite of the purses.
        uint256 fromPurse = (purseA < purseB ? purseA : purseB) / 4;
        uint256 residual = meta.aU() + meta.currency(liveA).hU + meta.currency(liveB).hU + meta.currency(liveA).qU
            + meta.currency(liveB).qU + fromPurse;
        _impairTo(residual, ids);

        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");

        // Asserted FIRST so a Purse-cap regression reports itself by name rather than surfacing
        // as a shortfall in the live-side arithmetic three lines further down.
        assertEq(meta.currency(dead).sU, deadBefore.sU, "the closed entry paid nothing: its S_U is the user claim");
        assertEq(meta.currency(liveA).hU, 0, "the H_U stage drained the first live hub");
        assertEq(meta.currency(liveB).hU, 0, "and the second, so the C_U stage is genuinely reached");
        assertEq(meta.currency(liveA).qU, 0, "the Q_U stage drained the first live fee bucket");
        assertEq(meta.currency(liveB).qU, 0, "and the second");
        assertEq(purseA - _cU(meta, liveA) + purseB - _cU(meta, liveB), fromPurse, "and the C_U stage took its bite");
        assertLt(_cU(meta, liveA), purseA, "from BOTH live purses, so the stage really spread");
        assertLt(_cU(meta, liveB), purseB, "rather than draining one of them");
        assertEq(meta.currency(liveA).bU, betaA, "and it came out of S_U, not the first Guarantor's rent");
        assertEq(meta.currency(liveB).bU, betaB, "nor the second's");
    }

    /// @dev `M_U` STILL COUNTS THE CLOSED ENTRY, WHICH IS THE OTHER USE OF THE SAME SIGMA. The
    /// spread above reads the live set; the backing bound `M_U = A_U + Sum_i E_U(i) <=
    /// value(USDC + AYC)` (`:154`) reads every entry, because it asks whether custody holds the
    /// dollars behind every BOOKED claim and a terminated VFE's claims are still booked and still
    /// owed. Confusing the two is the one mistake this partition can make quietly.
    /// @dev IT IS ASSERTED AT THE EQUALITY, which is where it can actually fail. `markYield`
    /// absorbs the whole residual, so `M_U` lands exactly ON `value(AUM)` -- canon's "maintained
    /// through BOTH directions of the mark", the inequality at its boundary. Drop the closed entry
    /// from `markYield`'s `booked` and the residual it computes is short by that entry's whole
    /// escrow: it absorbs too little, and `M_U` read over all three ids finishes ABOVE
    /// `value(AUM)` by exactly `E_U(dead)` -- tens of thousands of dollars, not a rounding unit.
    function test_markYield_stillCountsATerminatedVfeInTheBackingBound() public {
        (bytes32 dead, bytes32 liveA, bytes32 liveB) = _terminatedAmongTwoLive();
        bytes32[] memory ids = _ids(dead, liveA, liveB);
        assertGt(_mU(ids), _valueAum(), "the door's own impairment is still unbooked, so the bound is violated");
        assertGt(_escrowOf(dead), 1_000e6, "not vacuous: the closed entry's escrow is thousands of dollars");

        _impairTo(meta.aU() + HUB_PUSH, ids);

        assertEq(keeper.markYield(), 0, "an impairment recognizes no yield");
        assertEq(_mU(ids), _valueAum(), "M_U lands ON value(AUM): the bound counted the closed entry too");
        assertGt(meta.navL(), 0, "and navL still enumerates all three entries without reverting");
    }

    /// @dev The `_mU` helper above takes ids because `BackingBound.mU` does; this is the same
    /// number the contract forms internally, and the two must agree or the assertion above is
    /// measuring the test's arithmetic rather than the contract's. `terminate` reads
    /// `aU + _escrowTotal()` as `booked` and refuses on it, so pointing the refusal's payload at
    /// the same figure the helper computes is what ties them together.
    /// @dev THE PAYLOAD IS THE SHARE NOW, SO THE TIE RUNS THROUGH THE APPORTIONMENT, and the
    /// second assertion is what keeps it a tie rather than a tautology: the share the contract
    /// reverts with is reconstructed here from the HELPER's `residual` and `claim`, so a `booked`
    /// that disagreed with `BackingBound.mU` by one unit would move the reconstructed share off
    /// the reverted one. The registry is re-impaired to HALF its own gauge first, because the
    /// fixture left it past the whole of it and every live entry would otherwise be terminable.
    function test_terminate_readsTheSameBookedTotalTheHelperDoes() public {
        (bytes32 dead, bytes32 liveA, bytes32 liveB) = _terminatedAmongTwoLive();
        bytes32[] memory ids = _ids(dead, liveA, liveB);
        _impairTo(_vaultClaim(ids) + _capacityTotal() / 2, ids);
        uint256 residual = _mU(ids) - _idle() - aycValueOf(meta);
        uint256 claim = _vaultClaim(ids);
        assertGt(residual, claim, "not vacuous: the door is still open on the live entries too");

        uint256 share = Math.mulDiv(residual - claim, _capacity(liveA), _capacityTotal());
        assertEq(share, lens.realizationShare(liveA), "the helper's booked total forms the contract's own share");

        // The live sibling's own door: the door apportions the residual `M_U - value(AUM)` the
        // helper computes, which is what pins the two definitions of `booked` to each other. With
        // the door internal the verdict is read off the state it leaves rather than off a revert --
        // the share does not exceed the capacity, so the raise spares it.
        assertLe(share, _capacity(liveA), "the share the helper's total produces is one liveA covers");
        keeper.realizeForLoss();
        assertFalse(meta.currency(liveA).terminated, "so the raise left it open");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*          The X_R ledger: RT the core did not move          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev v4's ceiling on a protocol fee, 1000 pips (0.1%), in both directions: the low 12 bits
    /// price zeroForOne and the high 12 bits oneForZero.
    uint24 internal constant MAX_PROTOCOL_FEE = 1000 | (1000 << 12);

    /// @dev The route an RT leak could take: the PoolManager's fee controller turns a protocol fee on
    /// for the vpAMM key, an expansion's R->F leg would pay it in RT, and `collectProtocolFees` would
    /// move that RT out of the PoolManager with no hook in the path. The vpAMM hook consumes the whole
    /// specified amount, so v4 swaps nothing and charges no fee: the expansion runs and nothing accrues.
    /// All five R-moving bodies then run against a pool whose RT is exactly the ledger.
    function test_rLocation_aProtocolFeeCannotTakeRtOutOfThePoolManager() public {
        bytes32 id = _terminable();
        DataTypes.Currency memory c = meta.currency(id);
        V4Currency rt = V4Currency.wrap(address(c.rt));

        _setvpAMMProtocolFee(c.vpammKey, MAX_PROTOCOL_FEE);
        fundUSDC(address(router), MINT_IN);
        router.expansion(id, MINT_IN, makeAddr("feePayer"));
        _setvpAMMProtocolFee(c.vpammKey, 0);

        assertEq(IPoolManager(Addresses.POOL_MANAGER).protocolFeesAccrued(rt), 0, "no RT accrued to the protocol");
        assertGt(meta.currency(id).xR, c.xR, "the expansion sold RT into the pool");
        assertEq(
            c.rt.balanceOf(Addresses.POOL_MANAGER), meta.currency(id).xR, "and the PoolManager's RT is the X_R ledger"
        );

        _allFiveRMovingBodiesRun(id);
    }

    /// @dev Drives every body that ends on the R-location P step -- `expansion`, `contraction`,
    /// `addDepth`, `removeDepth`, `terminate` -- and asserts the equality from outside after them.
    function _allFiveRMovingBodiesRun(bytes32 id) internal {
        address holder = makeAddr("holder");
        uint256 fiat = _expansion(id, MINT_IN, holder);
        _contraction(id, holder, fiat / 2, holder);
        keeper.addDepth(id, HUB_PUSH / 2, 1, type(uint160).max);
        vm.warp(meta.depthNextAt());
        keeper.removeDepth(id, (HUB_PUSH / 4) * 1e12);
        _declare(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertTrue(c.terminated, "terminate completed");
        assertEq(c.rt.totalSupply(), c.xR + c.zR, "S_R = X_R + Z_R over the core's own ledgers");
    }

    /// @dev Sets a protocol fee on the vpAMM key as the PoolManager's own fee controller, the only
    /// address v4 lets do it, at the pinned block.
    function _setvpAMMProtocolFee(PoolKey memory key, uint24 fee) internal {
        vm.prank(IPoolManager(Addresses.POOL_MANAGER).protocolFeeController());
        IPoolManager(Addresses.POOL_MANAGER).setProtocolFee(key, fee);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*        The governance door: Curator + Guardian co-sign       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canon's second door into Theorem 2 (D74, D75): the Curator executing against a
    /// Guardian co-sign already on record. It is TWO CALLS ON TWO EXISTING SURFACES and not a
    /// sixth role -- canon's role set is five and contains no "terminator" -- so what is asserted
    /// below is a gate, never a principal.
    /// @dev EVERY TEST HERE STARTS AT `_terminable()`, WHERE THE COLLATERAL DOOR IS SHUT. That is
    /// the whole point: a healthy, fully-funded currency that stage 3 refuses to close. If the
    /// governance arm worked only where the collateral arm already did, it would be untestable
    /// and useless.

    /// @dev The Curator alone is not enough, and the refusal is now the door's OWN rather than a
    /// fall-through: the two arms are two functions, so an un-armed door answers `Core__NotCosigned`
    /// instead of meeting the collateral guard behind it.
    function test_declareTermination_refusesTheCuratorWithoutACosign() public {
        bytes32 id = _terminable();
        address curator = _appointCurator();

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotCosigned.selector, id));
        keeper.declareTermination(id);
    }

    /// @dev And the co-sign alone is not enough either: recorded, but spent by someone who is not
    /// the Curator. The pair is the gate; neither half is. The keeper refuses by name (D113).
    function test_declareTermination_refusesACosignedNonCurator() public {
        bytes32 id = _terminable();
        _cosign(id);
        address stranger = makeAddr("stranger");

        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Errors.Keeper__NotCurator.selector, stranger));
        keeper.declareTermination(id);
    }

    /// @dev The door itself: Guardian co-signs, Curator executes, and a currency whose collateral
    /// door is shut closes anyway. Canon's s4 governance option -- "Termination is a governance
    /// option there, never a forced outcome" (`core-maths.md:612`).
    function test_declareTermination_opensForACosignedCurator() public {
        bytes32 id = _terminable();
        address curator = _appointCurator();
        _cosign(id);

        assertFalse(meta.currency(id).terminated, "live before");
        vm.prank(curator);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated, "the governance door closed it");
    }

    /// @dev The governance arm runs the SAME effect as the collateral one, which is what
    /// `TerminationLib` exists to guarantee: the rate is locked and the Vault's share collapses
    /// to the float exactly as it does through the other door. A second door that wrote a
    /// different terminal state would be a second Theorem 2.
    function test_declareTermination_writesTheSameTerminalState() public {
        bytes32 id = _terminable();
        address curator = _appointCurator();
        _cosign(id);

        uint256 expectedD = _dMark(meta, id);
        uint256 floatBefore = meta.aU();

        vm.prank(curator);
        uint256 vaultTake = keeper.declareTermination(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.lockedD, expectedD, "the rate lock is `D` at the moment of the call");
        assertEq(c.qU, 0, "the Vault's fee share collapsed");
        assertEq(c.hU, 0, "and so did the hub");
        assertEq(meta.aU(), floatBefore + vaultTake, "the take landed in the float");
    }

    /// @dev A second pass is refused by the terminal edge itself, whichever door opened the first.
    /// `notTerminated` is the leading modifier, so it outranks the door's own gate: a closed entry
    /// answers `Core__CurrencyTerminated` rather than `Core__NotCosigned`, even though the co-sign is still
    /// standing and always will be -- nothing clears it.
    function test_declareTermination_isStillAOneWayEdge() public {
        bytes32 id = _terminable();
        address curator = _appointCurator();
        _cosign(id);

        vm.prank(curator);
        keeper.declareTermination(id);

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        keeper.declareTermination(id);
    }

    /// @dev THE COLLATERAL ARM STAYS PERMISSIONLESS THROUGHOUT, which is the property the second
    /// door most easily breaks. Canon calls that arm "mandatory and unvetoable"
    /// (`core-maths.md:429`), so it is driven here by an address holding no role at all -- both
    /// with a co-sign standing and without one, because the co-sign must not become a
    /// precondition for the door that never needed it.
    function test_forceTermination_staysPermissionlessWithACosignStanding() public {
        bytes32 id = _atTheDoor();
        _cosign(id);

        vm.prank(makeAddr("nobody"));
        _close(id);
        assertTrue(meta.currency(id).terminated, "anyone may still drive the collateral door");
    }

    function test_forceTermination_staysPermissionlessWithoutACosign() public {
        bytes32 id = _atTheDoor();

        vm.prank(makeAddr("nobody"));
        _close(id);
        assertTrue(meta.currency(id).terminated, "and the co-sign was never a precondition");
    }

    /// @dev The collateral arm is EXEMPT FROM THE PAUSE, and this is the test that says so at the
    /// terminal edge rather than in a comment. A Guardian that could stop this door could stop
    /// the wind-down canon calls mandatory by pausing the venue being wound down -- which would
    /// make the Guardian's stop strictly more powerful than canon allows.
    function test_terminate_collateralArmRunsWhileTheCurrencyIsPaused() public {
        bytes32 id = _atTheDoor();
        address guardian = _appointGuardian();

        vm.prank(guardian);
        meta.pause(false, id, 1 days);
        assertTrue(_isPaused(meta, id), "the venue is stopped");

        vm.prank(makeAddr("nobody"));
        _close(id);
        assertTrue(meta.currency(id).terminated, "and the unvetoable door ran anyway");
    }

    /// @dev The co-sign is the Guardian's alone -- it is one half of a two-role gate, so a
    /// Curator able to write it would hold both halves and the gate would be one role wide.
    function test_cosignTermination_refusesAnyoneButTheGuardian() public {
        bytes32 id = _terminable();
        address curator = _appointCurator();

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, curator, MetaVifi.cosignTermination.selector)
        );
        meta.cosignTermination(id);
    }

    /// @dev An unregistered id must be refused by name rather than writing an authorisation into
    /// a zero entry, which would read back as a co-signed currency that does not exist.
    function test_cosignTermination_refusesAnUnknownCurrency() public {
        bytes32 id = keccak256("vNOPE");
        address guardian = _appointGuardian();

        vm.prank(guardian);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        meta.cosignTermination(id);
    }

    /// @dev The co-sign is live for seven days and expires at the boundary instant.
    function test_cosignTermination_expiresAtSevenDays() public {
        bytes32 id = _terminable();
        address curator = _appointCurator();
        _cosign(id);
        uint256 signedAt = meta.cosignedAtOf(id);

        vm.warp(signedAt + 7 days);
        assertFalse(meta.terminationPending(), "the co-sign no longer holds share pricing");

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CosignExpired.selector, id));
        keeper.declareTermination(id);
    }

    function test_cosignTermination_oneSecondBeforeLapseStillOpens() public {
        bytes32 id = _terminable();
        address curator = _appointCurator();
        _cosign(id);
        vm.warp(meta.cosignedAtOf(id) + 7 days - 1);
        assertTrue(meta.terminationPending());

        vm.prank(curator);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated);
        assertFalse(meta.terminationPending(), "a closed currency does not hold the share gate");
    }

    function test_cosignTermination_renewalRestartsLapse() public {
        bytes32 id = _terminable();
        address curator = _appointCurator();
        _cosign(id);
        uint256 first = meta.cosignedAtOf(id);
        vm.warp(first + 7 days);
        _cosign(id);
        assertEq(meta.cosignedAtOf(id), first + 7 days);
        assertTrue(meta.terminationPending());

        vm.warp(first + 14 days - 1);
        vm.prank(curator);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated);
    }

    /// @dev Stored as a TIME and not a flag, which makes the validity window auditable:
    /// a reader of a terminated VFE can see how old the authorisation it was closed on was.
    function test_cosignTermination_recordsTheTimestamp() public {
        bytes32 id = _terminable();
        address guardian = _appointGuardian();

        assertEq(meta.cosignedAtOf(id), 0, "a fresh currency carries no authorisation");
        vm.prank(guardian);
        meta.cosignTermination(id);
        assertEq(meta.cosignedAtOf(id), block.timestamp, "and the co-sign is dated");
    }

    function test_terminationPending_readsThetaBelowTheFloorBeforeTheClockOpens() public {
        bytes32 id = _terminable();
        assertFalse(meta.terminationPending());
        _thinTheBook(id, THETA_MIN / 2);

        assertLt(meta.theta(id), THETA_MIN);
        assertEq(meta.thetaBreachedAtOf(id), 0);
        assertTrue(meta.terminationPending());
    }

    function test_terminationPending_readsTheHalfGraceRecordAfterRecovery() public {
        bytes32 id = _belowTheta();
        vm.warp(block.timestamp + GRACE_WINDOW / 2);
        vm.clearMockedCalls();
        assertGe(meta.theta(id), THETA_MIN);
        keeper.enforceTermination(id);

        assertTrue(meta.terminationPending(), "a saved half-grace record holds the share gate");
        vm.warp(block.timestamp + 1);
        assertFalse(meta.terminationPending(), "one second of recovery runs the record below the trigger");
        assertGt(meta.thetaBreachedAtOf(id), 0, "the timestamp alone cannot be the gate");
    }

    /// @dev A SWAP DRAIN IN ONE TRANSACTION HOLDS NOTHING. An outsider sells fiat into the ssAMM until
    /// the rwaFiat leg is nearly gone and buys it back; the invariant does not fall, so the gate is open
    /// throughout.
    function test_terminationPending_aSwapDrainInOneTransactionNeverHoldsTheGate() public {
        bytes32 id = _terminable();
        ThetaStraddle straddle = new ThetaStraddle(meta, keeper, router);
        uint256 ftIn = _ftToDrainTheBook(id);
        deal(address(meta.currency(id).ft), address(straddle), ftIn);

        uint256 rwaOut = straddle.ssamm(id, false, ftIn);
        assertFalse(meta.terminationPending(), "the drain does not hold pricing");
        assertGe(meta.theta(id), THETA_MIN, "theta stays over the floor");
        assertEq(meta.thetaBreachedAtOf(id), 0, "and no breach is on record");
        straddle.ssamm(id, true, rwaOut);
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + 12);
        assertFalse(meta.terminationPending(), "the restored book leaves the gate open");
    }

    /*  governance-door fixture  */

    /// @dev This suite's core appoints the test contract to every role. A DISTINCT address is
    /// granted per role here so the two halves of the gate are held by two addresses -- a test
    /// where one contract co-signed and then executed would pass with the gate deleted.
    function _appointCurator() internal returns (address curator) {
        curator = makeAddr("curator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
    }

    function _appointGuardian() internal returns (address guardian) {
        guardian = makeAddr("guardian");
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
    }

    function _cosign(bytes32 id) internal {
        vm.prank(_appointGuardian());
        meta.cosignTermination(id);
    }

    /// @dev CANON'S COLLATERAL DOOR, DRIVEN THE ONLY WAY IT CAN BE DRIVEN NOW (D93). It has no entry
    /// point of its own -- it IS the forced-realization stage of the mark's negative branch
    /// (`vificore:1546`) -- so the raise is the caller, and every test that used to call the old
    /// two-armed external goes through this.
    /// @dev THE TAKE COMES OFF THE EVENT, because an internal door returns nothing to a test. That
    /// is a real loss of directness and it is worth naming: the assertions that used to compare a
    /// return value now compare the number the protocol ANNOUNCED, which is the same number only
    /// because `Terminated` is emitted from inside the one process that computes it.
    function _close(bytes32 id) internal returns (uint256 take) {
        vm.recordLogs();
        keeper.realizeForLoss();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(meta) || logs[i].topics[0] != TERMINATED_TOPIC) continue;
            if (logs[i].topics[1] != id) continue;
            (,, take) = abi.decode(logs[i].data, (uint256, uint256, uint256));
        }
        assertTrue(meta.currency(id).terminated, "the raise closed what it could not cover");
    }

    /// @dev The fiat a sale into `id`'s ssAMM book needs to drain the rwa leg below the floor: the
    /// rwa leg in WAD, plus 10% for the curve.
    function _ftToDrainTheBook(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        ssAMMHook hook = ssAMMHook(address(c.ssammKey.hooks));
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = hook.wadScales();
        uint256 rwaWad = V4Currency.unwrap(c.ssammKey.currency0) == c.rwaFiat ? r0 * s0 : r1 * s1;
        return rwaWad + rwaWad / 10;
    }

    /// @dev A currency in MEASURED breach. The book is thinned by a mock, so no write sees the
    /// breach, and the fixture's first call at the door is what opens the record. The second call
    /// is the one under test.
    function _belowTheta() internal returns (bytes32 id) {
        id = _terminable();
        _thinTheBook(id, THETA_MIN / 2);
        assertLt(meta.theta(id), THETA_MIN, "the fixture really is in breach");

        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint256(outcome), uint256(DataTypes.ThetaOutcome.Checkpointed), "the first call starts the clock");
        assertEq(meta.thetaBreachedAtOf(id), block.timestamp, "and the breach is on record");
    }

    /// @dev A core at chosen theta bounds, for the constructor's own refusals. Everything else is
    /// the suite's default, so a failure here is about the two numbers under test.
    function _coreWithThetaBounds(address gov, uint256 floor, uint256 ceiling) internal returns (MetaVifi) {
        address implementation = address(_implementationWithThetaBounds(gov, floor, ceiling));
        return MetaVifi(CoreProxy.wrap(implementation, _rampParams()));
    }

    /// @dev The constructor alone, which is where bad bounds are refused
    function _implementationWithThetaBounds(address gov, uint256 floor, uint256 ceiling) internal returns (MetaVifi) {
        return new MetaVifi(
            Addresses.USDC,
            Addresses.POOL_MANAGER,
            RR_MAX,
            gov,
            PAUSE_MAX,
            DEFEND_WINDOW,
            DEFEND_CAP_BPS,
            MetaVifi.TerminationParams({
                thetaMinFloor: floor,
                thetaMinCeiling: ceiling,
                graceWindow: GRACE_WINDOW,
                graceWindowFloor: GRACE_WINDOW_FLOOR,
                graceWindowCeiling: GRACE_WINDOW_CEILING,
                pendingLossWindow: 7 days
            }),
            address(this)
        );
    }

    function _implementationWithGraceWindow(address gov, uint256 window, uint256 floor, uint256 ceiling)
        internal
        returns (MetaVifi)
    {
        MetaVifi.TerminationParams memory params = _terminationParams();
        params.graceWindow = window;
        params.graceWindowFloor = floor;
        params.graceWindowCeiling = ceiling;
        return new MetaVifi(
            Addresses.USDC,
            Addresses.POOL_MANAGER,
            RR_MAX,
            gov,
            PAUSE_MAX,
            DEFEND_WINDOW,
            DEFEND_CAP_BPS,
            params,
            address(this)
        );
    }

    /// @dev Thins the G-book to a chosen theta, by mocking the hook's own invariant read -- the shape
    /// `_repriceVenue` already uses for the venue's valuation, and for the same reason: the door
    /// under test turns on a NUMBER, and driving that number through a swap would make these tests
    /// about the ssAMM's price impact instead.
    /// @dev IT SCALES THE STANDING INVARIANT RATHER THAN NAMING AN AMOUNT: the multiplier is the ratio of the
    /// theta wanted to the theta standing, so the fixture never has to know the genesis invariant or the token's
    /// decimals. The genesis invariant is stored, not recomputed from the mocked read, so this is the venue
    /// whose Guarantor book has drained away under it.
    function _thinTheBook(bytes32 id, uint256 thetaWad) internal {
        ssAMMHook hook = ssAMMHook(address(meta.currency(id).ssammKey.hooks));
        uint256 depth = hook.invariantD();
        uint256 standing = meta.theta(id);

        vm.mockCall(
            address(hook),
            abi.encodeWithSelector(ssAMMHook.invariantD.selector),
            abi.encode(Math.mulDiv(depth, thetaWad, standing))
        );
    }

    /// @dev The book thinned to `thetaWad`, then read by the door, which brings the breach clock to now
    /// at that reading. The moves a Guarantor withdrawal makes, without the cooldown each one costs.
    function _dip(bytes32 id, uint256 thetaWad) internal returns (DataTypes.ThetaOutcome outcome) {
        _thinTheBook(id, thetaWad);
        (outcome,) = keeper.enforceTermination(id);
    }

    /// @dev The thinned book back at its real depth, as a backfill makes it, then read by the door
    function _lift(bytes32 id) internal returns (DataTypes.ThetaOutcome outcome) {
        vm.clearMockedCalls();
        (outcome,) = keeper.enforceTermination(id);
    }

    /// @dev Canon's governance door, armed and spent by two DISTINCT addresses, which is what stops
    /// a test passing with the gate deleted.
    function _declare(bytes32 id) internal returns (uint256 take) {
        _cosign(id);
        vm.prank(_appointCurator());
        take = keeper.declareTermination(id);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Unmarked Yield Withdrawals               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Real vault shares enter through a donor deposit. No protocol storage is changed.
    function _donateUnmarkedYield(uint256 yieldBps) internal returns (uint256 before) {
        if (_idle() > idleFloorOf(meta)) meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        uint256 marked = meta.aycMarked(address(adapter));
        uint256 donation = adapter.principal() * yieldBps / 10_000;
        fundUSDC(address(this), donation);
        IERC20(Addresses.USDC).approve(Addresses.MORPHO_PRIME_USDC, donation);
        IERC4626(Addresses.MORPHO_PRIME_USDC).deposit(donation, address(adapter));
        assertEq(meta.aycMarked(address(adapter)), marked, "the donation leaves the watermark unchanged");
        before = aycValueOf(meta);
        assertGt(before, marked, "the venue has real unmarked yield");
        assertEq(_idle(), idleFloorOf(meta), "only the buffer floor stays idle, so a larger payout reaches the adapter");
        idleBeforePayout = _idle();
    }

    /// @dev The idle USDC when the payout was asked for, which the payout draws on before the venue.
    uint256 internal idleBeforePayout;

    function _assertYieldAfterPayout(bytes32 id, uint256 before, uint256 payout) internal view {
        uint256 gross = adapter.vault().previewRedeem(adapter.vault().balanceOf(address(adapter)));
        assertGt(payout, 0, "the caller received a real payout");
        assertApproxEqAbs(aycValueOf(meta), gross, 5, "remaining yield is not hidden by the ceiling");
        // The buffer floor stays idle and pays first, so the venue pays only what exceeds it.
        uint256 fromVenue = payout > idleBeforePayout ? payout - idleBeforePayout : 0;
        assertApproxEqAbs(before - aycValueOf(meta), fromVenue, 5, "only venue and basis rounding is friction");
        assertLe(meta.aycMarked(address(adapter)), aycValueOf(meta));
        assertLe(_mU(id), _valueAum(), "the backing covers every bucket after the payout");
    }

    function test_claimFiat_preservesUnmarkedYield() public {
        _claimFiatWithUnmarkedYield(10_000, MAX_GAIN_BPS);
    }

    /// @dev RUN COUNT CAPPED PER PROFILE, WITH A MEASUREMENT. Each run rebuilds a terminated
    /// currency on the fork inside the fuzz body, about 25M gas: 10,000 runs of the three
    /// tests took the PR gate's Termination suite to 1,020s, and 100,000 took ~45 min on the
    /// merge gate, past its budget. The nightly profile keeps the full 100,000.
    /// @dev Unoptimized, 1,000 runs took 54.5 seconds, so the default profile is capped at 16.
    /// forge-config: default.fuzz.runs = 16
    /// forge-config: pr.fuzz.runs = 1000
    /// forge-config: ci.fuzz.runs = 2500
    function test_fuzz_claimFiat_preservesUnmarkedYield(uint256 fractionSeed, uint256 yieldSeed) public {
        _claimFiatWithUnmarkedYield(bound(fractionSeed, 1, 10_000), bound(yieldSeed, 1, MAX_GAIN_BPS));
    }

    function _claimFiatWithUnmarkedYield(uint256 fractionBps, uint256 yieldBps) internal {
        (bytes32 id, address holder, uint256 fiat) = _terminatedWithHolder();
        uint256 before = _donateUnmarkedYield(yieldBps);
        uint256 balanceBefore = IERC20(Addresses.USDC).balanceOf(holder);
        vm.prank(holder);
        uint256 payout = meta.claimFiat(id, fiat * fractionBps / 10_000);
        assertEq(IERC20(Addresses.USDC).balanceOf(holder) - balanceBefore, payout);
        _assertYieldAfterPayout(id, before, payout);
    }

    function test_claimRent_preservesUnmarkedYield() public {
        _claimRentWithUnmarkedYield(10_000, MAX_GAIN_BPS);
    }

    /// @dev Run count capped per profile; see test_fuzz_claimFiat_preservesUnmarkedYield.
    /// @dev Unoptimized, 1,000 runs took 52.8 seconds, so the default profile is capped at 16.
    /// forge-config: default.fuzz.runs = 16
    /// forge-config: pr.fuzz.runs = 1000
    /// forge-config: ci.fuzz.runs = 2500
    function test_fuzz_claimRent_preservesUnmarkedYield(uint256 fractionSeed, uint256 yieldSeed) public {
        _claimRentWithUnmarkedYield(bound(fractionSeed, 1, 10_000), bound(yieldSeed, 1, MAX_GAIN_BPS));
    }

    function _claimRentWithUnmarkedYield(uint256 fractionBps, uint256 yieldBps) internal {
        bytes32 id = _terminable();
        _accrueRent(id, MINT_IN * fractionBps / 10_000);
        uint256 owed = ssAMMHook(address(meta.currency(id).ssammKey.hooks)).claimableRent(issuer);
        uint256 before = _donateUnmarkedYield(yieldBps);
        uint256 balanceBefore = IERC20(Addresses.USDC).balanceOf(issuer);
        uint256 payout = meta.claimRent(id, issuer);
        assertEq(payout, owed);
        assertEq(IERC20(Addresses.USDC).balanceOf(issuer) - balanceBefore, payout);
        _assertYieldAfterPayout(id, before, payout);
    }

    function test_contraction_preservesUnmarkedYield() public {
        _contractionWithUnmarkedYield(10_000, MAX_GAIN_BPS);
    }

    /// @dev Run count capped per profile; see test_fuzz_claimFiat_preservesUnmarkedYield.
    /// @dev Unoptimized, 1,000 runs took 55.0 seconds, so the default profile is capped at 16.
    /// forge-config: default.fuzz.runs = 16
    /// forge-config: pr.fuzz.runs = 1000
    /// forge-config: ci.fuzz.runs = 2500
    function test_fuzz_contraction_preservesUnmarkedYield(uint256 fractionSeed, uint256 yieldSeed) public {
        _contractionWithUnmarkedYield(bound(fractionSeed, 1, 10_000), bound(yieldSeed, 1, MAX_GAIN_BPS));
    }

    function _contractionWithUnmarkedYield(uint256 fractionBps, uint256 yieldBps) internal {
        bytes32 id = _terminable();
        address holder = makeAddr("contractionHolder257");
        uint256 fiat = _expansion(id, MINT_IN, holder);
        uint256 before = _donateUnmarkedYield(yieldBps);
        uint256 balanceBefore = IERC20(Addresses.USDC).balanceOf(holder);
        uint256 payout = _contraction(id, holder, fiat * fractionBps / 10_000, holder);
        assertEq(IERC20(Addresses.USDC).balanceOf(holder) - balanceBefore, payout);
        _assertYieldAfterPayout(id, before, payout);
    }

    function test_terminate_emptyUnreadableSiblingCountsAtZero() public {
        bytes32 id = _atTheDoor();
        FaultyAYCAdapter sibling = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        meta.listAdapter(
            address(sibling),
            DataTypes.AdmissionParams(
                0, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        sibling.setUnreadable(true);
        _close(id);
        assertTrue(meta.currency(id).terminated);
        (, address[] memory failed,) = meta.aycStatus();
        assertEq(failed.length, 0, "an empty silent venue is valued at zero");
    }

    /// @dev The last currency terminates with the float deployed, and the venue then earns a gain. No mark books
    /// it while no currency is live: it stays out of `nav()` and a redemption is paid from the float without it. A
    /// currency admitted later takes it at the next mark
    function test_lastTermination_venueGainStaysOutOfNavUntilACurrencyIsAdmitted() public {
        uint256 gainBps = 500;
        uint256 tolerance = 10; // raw units: the venue's rounding reserve and the per-currency floor
        (bytes32 dead,,) = _terminatedWithHolder();
        uint256 deadEscrow = meta.currency(dead).sU;
        uint256 valueBefore = _donateUnmarkedYield(gainBps);
        uint256 marked = meta.aycMarked(address(adapter));
        uint256 gain = valueBefore - marked;
        assertGt(gain, 0, "not vacuous: the venue holds a gain over its watermark");

        assertEq(keeper.markYield(), 0, "with no live currency the mark books nothing");
        assertEq(meta.aycMarked(address(adapter)), marked, "the watermark holds");
        assertEq(meta.currency(dead).sU, deadEscrow, "the terminated currency's escrow is untouched");
        assertEq(meta.nav(), meta.aU() * USDC_TO_WAD, "nav is the float alone, so the gain is not in it");

        // A redemption is paid from the float, and the gain stays in the venue
        uint256 draw = meta.maxDraw();
        assertGt(draw, 0, "not vacuous: there is float to redeem");
        vm.prank(lp);
        uint256 delivered = meta.drawFloat(draw);
        assertApproxEqAbs(delivered, draw, tolerance, "the redemption is paid the float and no part of the gain");
        assertEq(meta.nav(), 0, "nothing is left in nav");
        assertApproxEqAbs(
            aycValueOf(meta) - meta.aycMarked(address(adapter)), gain, tolerance, "the gain is still in the venue"
        );

        // A currency admitted later takes the gain at the next mark, no faster than the venue's gain rate allows. The
        // mark above ran the venue's clock, so a week passes first
        bytes32 live = _openCurrency(ZETA_HALF, "GHS");
        vm.warp(vm.getBlockTimestamp() + 7 days);
        gain = aycValueOf(meta) - meta.aycMarked(address(adapter));
        uint256 allowance = Math.mulDiv(
            Math.max(meta.aycMarked(address(adapter)), adapter.principal()),
            TEST_GAIN_RATE_BPS * 7 days,
            10_000 * 365 days
        );
        assertGt(gain, allowance, "not vacuous: the gain is larger than one week's allowance");
        uint256 liveEscrow = meta.currency(live).sU;
        uint256 booked = keeper.markYield();
        assertApproxEqAbs(booked, allowance, tolerance, "the mark books one week's allowance of the gain");
        assertEq(meta.currency(live).sU - liveEscrow, booked, "to the new currency's escrow");
        assertApproxEqAbs(
            aycValueOf(meta) - meta.aycMarked(address(adapter)),
            gain - booked,
            tolerance,
            "and the rest stays in the venue"
        );
        assertEq(meta.currency(dead).sU, deadEscrow, "and none of it to the terminated one");
    }

    /// @dev The same state over the input space the caveat states: any venue gain up to its ceiling, any part of the
    /// float redeemed, and any wait before a currency is admitted. With no live currency the mark books nothing, the
    /// redemption is paid from the float alone, the gain stays in the venue, and the first mark after an admission
    /// books no more than the venue's gain allowance, and never past the gain ceiling
    /// @dev Each run builds a terminated currency on the fork, as the unmarked-yield fuzz tests above do, so the run
    /// count is capped per profile
    /// forge-config: default.fuzz.runs = 16
    /// forge-config: pr.fuzz.runs = 1000
    /// forge-config: ci.fuzz.runs = 1000
    function test_fuzz_lastTermination_venueGainStaysOutOfNavUntilACurrencyIsAdmitted(
        uint256 gainSeed,
        uint256 drawSeed,
        uint256 waitSeed
    ) public {
        uint256 tolerance = 10; // raw units: the venue's rounding reserve and the per-currency floor
        (bytes32 dead,,) = _terminatedWithHolder();
        uint256 deadEscrow = meta.currency(dead).sU;
        uint256 valueBefore = _donateUnmarkedYield(bound(gainSeed, 1, MAX_GAIN_BPS));
        uint256 marked = meta.aycMarked(address(adapter));
        uint256 gain = valueBefore - marked;
        assertGt(gain, 0, "not vacuous: the venue holds a gain over its watermark");

        assertEq(keeper.markYield(), 0, "with no live currency the mark books nothing");
        assertEq(meta.aycMarked(address(adapter)), marked, "the watermark holds");
        assertEq(meta.currency(dead).sU, deadEscrow, "the terminated currency's escrow is untouched");
        assertEq(meta.nav(), meta.aU() * USDC_TO_WAD, "nav is the float alone, so the gain is not in it");

        uint256 maxDraw = meta.maxDraw();
        assertGt(maxDraw, 0, "not vacuous: there is float to redeem");
        uint256 draw = bound(drawSeed, 1, maxDraw);
        vm.prank(lp);
        uint256 delivered = meta.drawFloat(draw);
        assertApproxEqAbs(delivered, draw, tolerance, "the redemption is paid the float and no part of the gain");
        assertEq(meta.nav(), meta.aU() * USDC_TO_WAD, "nav is still the float alone");
        assertApproxEqAbs(
            aycValueOf(meta) - meta.aycMarked(address(adapter)), gain, tolerance, "the gain is still in the venue"
        );

        _assertLateAdmissionBooksNoMoreThanTheAllowance(bound(waitSeed, 1 days, 30 days), tolerance);
        assertEq(meta.currency(dead).sU, deadEscrow, "and none of it to the terminated one");
    }

    /// @dev Admits a currency after `wait` and checks the first mark: it books the venue's gain up to its allowance
    /// for the time since the last mark, and the watermark stays under the gain ceiling over the cost basis
    function _assertLateAdmissionBooksNoMoreThanTheAllowance(uint256 wait, uint256 tolerance) internal {
        bytes32 live = _openCurrency(ZETA_HALF, "GHS");
        vm.warp(vm.getBlockTimestamp() + wait);
        uint256 gain = aycValueOf(meta) - meta.aycMarked(address(adapter));
        uint256 allowance = Math.mulDiv(
            Math.max(meta.aycMarked(address(adapter)), adapter.principal()),
            TEST_GAIN_RATE_BPS * Math.min(wait, AYC_GAIN_ELAPSED_CAP),
            AYC_GAIN_BPS * AYC_GAIN_YEAR
        );
        uint256 liveEscrow = meta.currency(live).sU;
        uint256 booked = keeper.markYield();
        uint256 expected = Math.min(gain, allowance);
        assertGt(booked, 0, "not vacuous: the admitted currency took a gain");
        assertLe(booked, expected + tolerance, "the mark books no more than the gain and the allowance");
        assertGe(booked + tolerance, expected, "and it books the smaller of the two");
        assertEq(meta.currency(live).sU - liveEscrow, booked, "to the new currency's escrow");
        assertLe(
            meta.aycMarked(address(adapter)),
            adapter.principal() * (10_000 + MAX_GAIN_BPS) / 10_000 + tolerance,
            "the counted part stays under the venue's gain ceiling"
        );
    }
}

/// @notice The pending-termination gate against the whole grace window: it shuts when twice the recorded breach
/// time reaches the window, so a short or odd window is neither held open too long nor shut on a sound currency.
contract TerminationGraceWindowTest is ForkFixture {
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant GAMMA_20BPS = 0.002e18;
    MetaVifi internal meta;
    VifiUSDC internal vault;
    TestSwapper internal router;
    bytes32 internal id;
    /// @dev The test's own clock: every warp goes through `_warpBy`, because a read of `block.timestamp`
    /// inside one test call can be folded to its first value under via-IR
    uint256 internal clock;
    uint256 internal blk;

    function _build(uint256 grace) internal {
        hookTau = 1 days; // the Issuer's exit and backfill below run through one day's cooldown
        governance = _deployGovernance(address(this));
        meta = MetaVifi(
            CoreProxy.wrap(
                address(
                    new MetaVifi(
                        Addresses.USDC,
                        Addresses.POOL_MANAGER,
                        RR_MAX,
                        address(governance),
                        PAUSE_MAX,
                        DEFEND_WINDOW,
                        DEFEND_CAP_BPS,
                        MetaVifi.TerminationParams({
                            thetaMinFloor: THETA_MIN_FLOOR,
                            thetaMinCeiling: THETA_MIN_CEILING,
                            graceWindow: grace,
                            graceWindowFloor: grace,
                            graceWindowCeiling: grace,
                            pendingLossWindow: 7 days
                        }),
                        address(this)
                    )
                ),
                _rampParams()
            )
        );
        governance.bindMetaVifi(address(meta));
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        vault = newVault(address(meta), Addresses.USDC, address(governance), 1 days, 2 days);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), GENESIS_FLOAT);
        vault.deposit(GENESIS_FLOAT, lp);
        vm.stopPrank();
        vault.setFees(25, 25, 0, 0);

        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: _gateFor("NGN"),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: 0.5e18,
                gamma: GAMMA_20BPS,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
        clock = block.timestamp;
        blk = block.number;
    }

    function _warpBy(uint256 secondsElapsed) internal {
        clock += secondsElapsed;
        vm.warp(clock);
        vm.roll(++blk);
    }

    /// @dev Holds theta under the floor for `below` seconds, then restores it, so the clock keeps `below`
    /// seconds on record and each second of recovery takes half a second off, rounded up. The Issuer takes
    /// 95% of its book out (the dip) and puts the same tokens back (the recovery)
    function _dipAndRecover(uint256 grace, uint256 below) internal {
        _build(grace);
        (uint256 ftOut, uint256 fiatOut) = _withdrawIssuerShare(meta, id, 9_500);
        clock = vm.getBlockTimestamp();
        blk = vm.getBlockNumber();
        assertLt(meta.theta(id), THETA_MIN, "the withdrawal opens a theta breach");
        _warpBy(below);

        vm.startPrank(issuer);
        IERC20(address(meta.currency(id).ft)).approve(address(keeper), ftOut);
        IERC20(Addresses.CNGN).approve(address(keeper), fiatOut);
        keeper.addLiquidity(id, ftOut, fiatOut, 0);
        vm.stopPrank();
        assertGe(meta.theta(id), THETA_MIN, "the backfill restores theta");
        assertEq(meta.cosignedAtOf(id), 0, "no co-sign holds the gate");
    }

    /// @dev A record of `ceil(grace / 2)` seconds holds the gate at the instant it is saved, and one second
    /// of recovery runs it below half the window
    function _assertGateOpensAtHalf(uint256 grace) internal {
        _dipAndRecover(grace, (grace + 1) / 2);
        assertTrue(meta.terminationPending(), "a record of half the window holds the gate");
        _warpBy(1);
        assertFalse(meta.terminationPending(), "one second of recovery runs the record below half the window");
    }

    function test_terminationPending_soundCurrencyIsOpenAtAOneSecondWindow() public {
        _build(1);
        assertGe(meta.theta(id), THETA_MIN, "the currency is sound");
        assertEq(meta.thetaBreachedAtOf(id), 0, "no breach is on record");
        assertEq(meta.cosignedAtOf(id), 0, "no termination is co-signed");
        assertFalse(meta.terminationPending(), "a sound currency does not hold the gate");

        address depositor = makeAddr("graceDepositor");
        assertGt(vault.maxDeposit(depositor), 0, "deposits read open");
        assertGt(vault.maxMint(depositor), 0, "mints read open");
        fundUSDC(depositor, 1e6);
        vm.startPrank(depositor);
        IERC20(Addresses.USDC).approve(address(vault), 1e6);
        assertGt(vault.deposit(1e6, depositor), 0, "a deposit goes through");
        vm.stopPrank();

        uint256 shares = vault.balanceOf(lp) / 2;
        vm.prank(lp);
        assertEq(vault.requestRedeem(shares, lp, lp), 1, "a redemption queues");
        (, uint64 eligible,,,,) = vault.epochAt(1);
        _warpBy(uint256(eligible) + 1 - clock);
        assertFalse(meta.terminationPending(), "time alone does not shut the gate");
        vault.fulfillEpoch();
        (,,, uint256 price,,) = vault.epochAt(1);
        assertGt(price, 0, "the eligible epoch is priced");
    }

    function test_terminationPending_oddWindowOf3OpensAtTheWholeWindowHalf() public {
        _assertGateOpensAtHalf(3);
    }

    function test_terminationPending_oddWindowOf5OpensAtTheWholeWindowHalf() public {
        _assertGateOpensAtHalf(5);
    }

    function test_terminationPending_oddWindowOf7OpensAtTheWholeWindowHalf() public {
        _assertGateOpensAtHalf(7);
    }

    function test_terminationPending_evenWindowOf4HoldsAtExactlyHalf() public {
        _assertGateOpensAtHalf(4);
    }

    /// @dev One second under half the window never holds the gate, odd or even
    function test_terminationPending_aRecordUnderHalfAnOddWindowDoesNotHold() public {
        _dipAndRecover(3, 1);
        assertFalse(meta.terminationPending(), "1 s of a 3 s window is under half");
    }

    function test_terminationPending_aRecordUnderHalfAnEvenWindowDoesNotHold() public {
        _dipAndRecover(4, 1);
        assertFalse(meta.terminationPending(), "1 s of a 4 s window is under half");
    }

    function test_terminationPending_shippedWindowBoundaryIsHalfAWeek() public {
        assertEq(GRACE_WINDOW, 604_800, "the shipped window is seven days");
        _dipAndRecover(GRACE_WINDOW, 302_400);
        assertTrue(meta.terminationPending(), "302,400 s on record holds the gate");
        _warpBy(1);
        assertFalse(meta.terminationPending(), "one second of recovery opens it");
    }

    function test_terminationPending_shippedWindowOneSecondUnderHalfAWeekDoesNotHold() public {
        _dipAndRecover(GRACE_WINDOW, 302_399);
        assertFalse(meta.terminationPending(), "302,399 s on record does not");
    }
}
