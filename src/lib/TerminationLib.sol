// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IPositionManager} from "v4-periphery/src/interfaces/IPositionManager.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {MetaVifi, USDC_TO_WAD, IssAMMHook} from "src/MetaVifi.sol";

/// @notice CANON'S THEOREM 2 (`core-maths.md:848`), the terminal edge and everything that hangs
/// off it, moved out of `MetaVifi` and reached by `DELEGATECALL`.
/// @dev `external` IS THE LEVER, as in `WaterfallLib` and `AirlockLib`: an `internal` library
/// function is inlined into its caller and removes nothing. See `WaterfallLib`'s header for the
/// mechanism, `CoreLib`'s for why the shared reads went the other way, and
/// `docs/extraction-spike.md` for the measurement of every candidate seam.
/// @dev THIS FILE IS SIZED FOR WHAT IS COMING, NOT FOR WHAT IT HOLDS TODAY, and that is the whole
/// reason it exists as its own library rather than staying inline for its measured -553 B. Canon
/// puts THREE doors into Theorem 2 and this POC has built ONE -- the collateral-driven door
/// (`:429`, "no longer a functioning venue and terminates"). The other two are canon's own: the
/// governance option in s4 ("Termination is a governance option there, never a forced outcome",
/// `:612`) and the theta floor. Past the doors sit canon's stages 4 and 5 -- the Beta rung
/// (`:429`, row `(0,0,0,-y,0 | 0,-y)`) and the Fiat stage, "a *payment rule*, not a bucket
/// decrement", which needs a coverage snapshot -- and the claim paths that collect what §10 holds
/// "static awaiting collection" (`:848`). The extraction spike measured stages 4 and 5 alone at
/// +1,442 B on `MetaVifi`. Every one of those belongs HERE, where there is 15 KB of headroom,
/// rather than back in a contract with under 4 KB. Build into this file.
/// @dev THE PRIOR ART IS ONE LIBRARY, NOT TWO. `univifi`'s `TermLib` holds `claimF`/`claimR`
/// alongside `propose`/`confirm`/`checkTheta`/`thetaTerminate`/`theta` -- doors and claim paths
/// together; its `ClaimLib` is the vault's epoch machinery, a different domain entirely. So the
/// boundary this file draws is the mature one rather than a first cut.
/// @dev THE DOOR'S REQUIREMENTS STAY WITH THE DOOR, AND THAT IS THE SHAPE THE GROWTH WANTS. The
/// effect below is common to all three doors -- unwind the position, exercise the parked books,
/// collapse the Vault's share through the hub to the float -- while the guards differ: stage 3a's
/// pro-rata share against liquid capacity for the collateral-driven door, an s4 predicate for the
/// governance one, a theta floor for the third. `MetaVifi.terminate` keeps its guard and calls
/// this; a second door adds its own guard and calls the same function, which is what stops the
/// terminal effect from being written twice.
/// @dev `aU` IS RETURNED, NOT WRITTEN. Solidity takes a storage pointer only to a reference type,
/// so the float comes back as a return value for `MetaVifi` to write. A dropped return compiles,
/// type-checks, and silently strands the whole vault take.
library TerminationLib {
    using SafeERC20 for IERC20;

    /// @dev CANON'S RENT CLAIM, THE BODY (D91, D95, D96): pays a Guarantor the beta-share fees their
    /// position has earned, out of `B_U`.
    /// @dev THE ACCOUNTING IS THE HOOK'S AND THE MONEY IS THE CORE'S, which is the seam this claim
    /// is built on. `settleRent` credits what the holder's shares have earned, zeroes their pending
    /// balance and re-bases their debt, all in the contract where a share balance changes; this
    /// debits `B_U` and the door pays. Canon's `claimable_i = g_i * a_B - d_i` (`core-maths.md:545`)
    /// is evaluated there, over `g_i` the hook owns and `a_B` the core keeps.
    /// @dev IT IS BOUNDED BY `B_U` AND THE BOUND IS NOT DECORATION. The rent a holder is owed and
    /// the dollars booked to the bucket are computed from different places -- an index over share
    /// balances, against a running sum of beta shares -- so a rounding residue can leave the two a
    /// unit apart. `B_U` is what was actually collected, so it wins, and the residue stays with the
    /// bucket rather than being paid out of another Guarantor's rent.
    /// @dev NO LIFECYCLE GATE (D96). Canon makes rent status-invariant: live rent while the venue
    /// quotes, residual rent after it closes, because the accrual freezes at the touch and `B_U`
    /// survives the unwind -- the partition leaves it out of the Vault's take.
    function claimRent(mapping(bytes32 => MetaVifi.Currency) storage currencies, bytes32 id, address holder)
        external
        returns (uint256 usdcOut)
    {
        MetaVifi.Currency storage c = CoreLib.currency(currencies, id);

        usdcOut = IssAMMHook(address(c.ssammKey.hooks)).settleRent(holder);
        if (usdcOut > c.bU) usdcOut = c.bU;
        c.bU -= usdcOut;

        emit IMetaVifi.RentClaimed(id, holder, usdcOut);
    }

    /// @dev CANON'S SENIOR CLAIM, THE BODY (D91, D94): a holder burns `fiatAmount` of a terminated
    /// currency's vFiat and collects it out of `S_U` at the rate the touch locked.
    /// @dev IT BURNS R AS WELL AS FIAT, AND THAT IS THE WHOLE OF WHY IT IS NOT A ONE-LINE PAYOUT.
    /// Paying out of `sU` while `S_R` stands would leave `sU < S_R`, and `CoreLib.headroom` reverts
    /// `HeadroomNegative` there -- taking `navL()`, `cU(id)` and `WaterfallLib._absorbStage` with it.
    /// The vault's share price and the whole loss ladder would die on the FIRST claim.
    /// @dev THE R LEG BURNS AT THE FROZEN `P_R`, NOT AT `lockedD`, AND THE DIFFERENCE IS THE RATE.
    /// Post-touch `X_R = 0`, so `Z_R = S_R`, `S_F = W_F` and `sU == S_R`. Cancelling `d_F / P_R` of R
    /// against `d_F` of fiat leaves `(W_F - d_F) / (Z_R - d_F/P_R) = P_R` -- rate-neutral, so `P_R`
    /// never moves and `dMark` stays equal to `lockedD` for the life of the collection. Burning at
    /// `lockedD` instead would drop `sU` and `S_R` together: headroom would stay pinned at zero,
    /// nothing would ever surface, `navL` would leak on every claim, `P_R` would drift so equal
    /// holders were paid unequally by order of arrival, and `Z_R` would be left stranded with no
    /// fiat to exercise against. Canon forbids it outright (`core-maths.md:407`).
    /// @dev SO EACH CLAIM SURFACES `V_R(d_R)` AS FRESH HEADROOM while the parked mark falls by the
    /// same amount: headroom goes from zero to `d_F * (1/P_R - 1/D)`, `navL` is flat claim by claim,
    /// and at `W_F -> 0` the cumulative burn is `W_F/P_R = Z_R`, so the two legs land on zero
    /// together and the Vault's whole residual has surfaced as dollars.
    /// @dev `P_R` ARRIVES AS AN ARGUMENT, READ FROM `pR(id)` BEFORE ANYTHING BURNS. `pR` is the live
    /// supply ratio, which no swap can move and which this burn provably holds constant, so it is
    /// self-consistent. The alternative spelling, `lockedD - rho(id)`, is equal at the touch but
    /// needs a live `slot0` read -- the surface #178 exists for -- so the claim path does not take it.
    /// @dev IT MOVES NO DOLLARS AND THAT IS THE CALLER'S HALF. The payout has to come out of
    /// CUSTODY, which may be sitting in the AYC venue rather than idle, and topping it up is
    /// `MetaVifi._fund` -- an internal reading `adapter`, `aycMarked` and the float, none of which a
    /// delegatecalled library can reach without being handed the float back to write. So this
    /// returns the figure and the door funds and pays it, which is where `drawFloat` puts the same
    /// two steps.
    /// @dev THE USDC LEG FLOORS TO 6 dp WITH THE RESIDUE PROTOCOL-SIDE, the convention every other
    /// dollar leg here takes, and is bounded by the escrow it is paid from. The R decrement has no
    /// guard of its own: `c.zR` underflowing is unreachable while the identity above holds, and a
    /// panic is the honest backstop for a state that would mean the identity had already broken.
    function claimFiat(mapping(bytes32 => MetaVifi.Currency) storage currencies, bytes32 id, uint256 fiatAmount)
        external
        returns (uint256 usdcOut)
    {
        MetaVifi.Currency storage c = CoreLib.currency(currencies, id);
        address holder = msg.sender;

        // `P_R` READ HERE RATHER THAN PASSED IN, and it is `MetaVifi.pR`'s expression to the
        // character: the supply ratio off this entry's own two tokens. The plan names `pR(id)`
        // against `lockedD - rho(id)` to settle WHICH QUANTITY prices the burn, and this is that
        // quantity -- taken off the entry the body already holds, so the core does not pay a
        // second `_currency` lookup and a call to hand back a number the library can read.
        uint256 rBurnt = Math.mulDiv(fiatAmount, 1e18, Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply()));

        // === THE LAST CLAIM CLEARS THE BOOK, AND THE CLAMP IS WHY IT CAN. `Z_R = W_F / P_R` holds
        // at the touch as an identity over CIRCULATING fiat, but the supply the ratio is taken over
        // also carries the protocol's own dust -- the parked `Z_F` the exercise floored, and the
        // wei the unwind left in the core's own balance -- so the R implied by the final claim can
        // exceed the parked book by a few units. MEASURED: claiming the last of a currency's fiat
        // underflowed `c.zR` by dust, which would have stranded the final holder permanently.
        //
        // CLAMPING IS RIGHT AND REVERTING WOULD NOT BE, AND THE REASON IS A PRIORITY ORDERING RATHER
        // THAN A CONVENIENCE. The senior claim must always be collectible: that is what SENIOR means
        // here, and it is the whole purpose this function exists to serve. A revert on the final
        // claim is a holder who can never collect, permanently, because no later call changes the
        // arithmetic that refused them. The clamp pays them in full, cancels every R that is left,
        // and moves the rate by dust on a call after which there is nobody left to price. One of
        // those harms is bounded by a few wei and the other is total.
        //
        // SO DO NOT "FIX" THIS INTO A REVERT. A silent clamp on a money path is the right thing to
        // be suspicious of, which is why the reason is written here rather than in a commit message:
        // the check it looks like it should be would strand the last holder of every currency.
        //
        // IT ALSO LANDS `Z_R` ON EXACTLY ZERO, which is the state #187 is about: the `_marks` guard
        // in `MetaVifi` is what keeps `navL()` answering once it does.
        uint256 parked = c.zR;
        if (rBurnt > parked) rBurnt = parked;
        usdcOut = Math.mulDiv(fiatAmount, 1e18, c.lockedD) / USDC_TO_WAD;
        if (usdcOut > c.sU) revert MetaVifi.ClaimExceedsEscrow(usdcOut, c.sU);

        // Effects before the payout, and both legs before either token moves: the two burns are
        // what make the rate hold, so a version that paid first and cancelled after would have a
        // window in which `S_U` had fallen and `S_R` had not.
        c.sU -= usdcOut;
        c.zR -= rBurnt;

        c.ft.burn(holder, fiatAmount);
        c.rt.burn(address(this), rBurnt);

        emit IMetaVifi.Claimed(id, holder, fiatAmount, rBurnt, usdcOut);
    }

    /// @dev CANON'S THETA FOR ONE CURRENCY, WAD: the rwa depth an exiting holder can actually reach,
    /// over the claim that may come at it. `MetaVifi.theta` is the door a reader meets; this is the
    /// arithmetic.
    /// @dev THE NUMERATOR IS THE SSAMM BOOK'S RWA LEG AND NOTHING ELSE. That is the leg an exit
    /// swaps INTO: the FT leg is what a holder brings, and counting it would have a venue passing
    /// the test on the very claims it cannot serve. Read in token units off the hook and scaled by
    /// the hook's OWN frozen `wadScales`, never by a live `decimals()` -- `ViFiFactory`'s seed leg
    /// takes the same number from the same place, so the two cannot disagree about what a unit is.
    /// @dev THE DENOMINATOR IS `W_F`, THE CIRCULATING CLAIM, `S_F - Y_F - Z_F` (`core-maths.md:148`)
    /// -- supply less what the pool holds and less what the protocol parked. Neither of those can
    /// ask the book for anything: the pooled leg is the venue's own inventory and the parked leg is
    /// protocol-held, cancelled in the final partition. Counting them would report a promise broken
    /// on claims that do not exist.
    /// @dev A CURRENCY WITH NOTHING CIRCULATING HAS AN UNBREAKABLE PROMISE, and that is the honest
    /// answer rather than a guard against division by zero. There is no holder to serve, so no depth
    /// fails to serve them; `type(uint256).max` is above every floor a deployment may configure.
    function theta(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        IPoolManager poolManager,
        IPositionManager positionManager,
        bytes32 id
    ) external view returns (uint256) {
        MetaVifi.Currency storage c = CoreLib.currency(currencies, id);
        (, uint256 yF) = CoreLib.reserves(poolManager, positionManager, c);
        uint256 wF = c.ft.totalSupply() - yF - c.zF;
        if (wF == 0) return type(uint256).max;

        IssAMMHook hook = IssAMMHook(address(c.ssammKey.hooks));
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = hook.wadScales();
        bool ftIsCurrency0 = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);

        return Math.mulDiv(ftIsCurrency0 ? r1 * s1 : r0 * s0, 1e18, wF);
    }

    /// @dev `terminate`'s working scalars, grouped so the frame keeps one memory pointer rather
    /// than a dozen stack slots. The snapshots, the exercise operands and the partition operands
    /// together outnumber the EVM's 16 reachable slots, and the optimizer-off, `viaIR`-off build
    /// `forge coverage` compiles with cannot spill them for us.
    struct WindDownLocals {
        uint256 xR;
        uint256 yF;
        uint256 wF;
        uint256 rate;
        uint256 rGot;
        uint256 fGot;
        uint256 exercisable;
        uint256 rExercised;
        uint256 requiredF;
        uint256 usdcToHub;
    }

    /// @dev CANON'S THEOREM 2 EFFECT, whole: the rate lock, the unbounded pull, the
    /// exercise-from-parked, and §10's partition. The reasoning for each -- why `lockedD` is `D`
    /// and not the oracle print, why it is snapshotted for what comes AFTER rather than because
    /// termination makes `D` unreadable, why the exercise is bounded by the R book as well as the
    /// fiat, and why `B_U` is not named in the partition -- is on `MetaVifi.terminate` and on the
    /// `lockedD` field, where a reader meets them.
    /// @dev `lockedD` ARRIVES AS AN ARGUMENT rather than being read here, because `dMark(id)` is
    /// `pR(id) + rho(id)` and both are `MetaVifi` ABI. Passing it keeps the read-once property the
    /// snapshot block depends on, and keeps `pR`/`rho` from needing a second home.
    function terminate(
        IPoolManager poolManager,
        IPositionManager positionManager,
        MetaVifi.Currency storage c,
        bytes32 id,
        uint256 aU,
        uint256 lockedD
    ) external returns (uint256 vaultTake, uint256 newAU) {
        // === THE SNAPSHOTS. Only `wF` is FORCED to be here -- it is `S_F - Y_F - Z_F` (`:148`)
        // and the unwind empties both subtrahends, so after it there is nothing left to
        // subtract. `rate` and `lockedD` are read here for `removeDepth`'s reason instead: both
        // legs below are rate-preserving, so these are the same numbers afterwards, and reading
        // them once is what stops two reads disagreeing about which state they priced.
        WindDownLocals memory s;
        (s.xR, s.yF) = CoreLib.reserves(poolManager, positionManager, c);
        s.wF = c.ft.totalSupply() - s.yF - c.zF; // `:148`, S_F = W_F + Y_F + Z_F
        // P_R, inlined for `removeDepth`'s reason and read here for its second one: the
        // balanced pull below is supply-neutral, so this is the same number afterwards.
        s.rate = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
        c.lockedD = lockedD;
        c.terminated = true;

        // === LEG 1: the balanced pull, unbounded. The whole position, at the live price.
        (s.rGot, s.fGot) = AirlockLib.pullVpamm(poolManager, positionManager, c, s.xR);
        c.zR += s.rGot;
        c.zF += s.fGot;

        // === LEG 2: exercise from parked, `removeDepth`'s row with the parked fiat as the
        // bound instead of a caller's request. `requiredF` is `Z_F` to the wei; the floor on
        // the R leg leaves the residue in `Z_F`, protocol-side.
        //
        // Bounded by the R book as well as by the fiat, because the binding leg flips as `W_F`
        // falls -- see the docblock. While anything circulates the first term is the smaller by
        // the whole senior reserve `W_F/P_R`; at a fully-exited currency the second is, by the
        // wei the pull's floor could not withdraw.
        s.exercisable = Math.mulDiv(c.zF, 1e18, s.rate); // Z_F / P_R
        s.rExercised = s.exercisable < c.zR ? s.exercisable : c.zR;
        s.requiredF = Math.mulDiv(s.rExercised, s.rate, 1e18); // == Z_F, modulo one wei
        s.usdcToHub = s.rExercised / USDC_TO_WAD;
        c.zR -= s.rExercised;
        c.zF -= s.requiredF;
        c.sU -= s.usdcToHub;
        c.hU += s.usdcToHub;
        CoreLib.burn(c, s.requiredF, s.rExercised);

        // === THE PARTITION (`:848`): "the Vault's share collapsing through the hub to the
        // float, the rent and the user claim held static awaiting collection". `B_U` is not
        // named because it does not move -- that IS the rent held static -- and `sU` is left
        // holding exactly `S_R`, which is `_headroom`'s own definition of what is left.
        // The headroom is whatever the purse holds, plus or minus the raw unit the exercise's
        // two 6-dp floors can disagree by. Taking exactly it is what leaves `sU == S_R`.
        uint256 headroom = CoreLib.headroom(c);
        vaultTake = c.qU + c.hU + headroom;
        c.qU = 0;
        c.hU = 0;
        c.sU -= headroom;
        newAU = aU + vaultTake;

        // FRE-PI's P step, `addDepth`'s and `removeDepth`'s: the pull and the burn are the
        // fourth and fifth operations that move R between its two locations, and Proposition
        // 9's partition-completeness (`:673`) rests on `S_R = X_R + Z_R` holding after them.
        CoreLib.assertRLocation(poolManager, c);

        emit IMetaVifi.Terminated(id, c.lockedD, s.wF, vaultTake);
    }
}
