// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IRent} from "src/interfaces/core/IRent.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {ThetaClockLib} from "src/lib/ThetaClockLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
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
/// effect below is common to all three doors -- unwind the position, exercise the parked books
/// and cancel what is left of them, collapse the Vault's share through the hub to the float --
/// while the guards differ: stage 3a's pro-rata share against liquid capacity for the
/// collateral-driven door, an s4 predicate for the governance one, a theta floor for the third. `MetaVifi.terminate` keeps its guard and calls
/// this; a second door adds its own guard and calls the same function, which is what stops the
/// terminal effect from being written twice.
/// @dev `aU` IS RETURNED, NOT WRITTEN. Solidity takes a storage pointer only to a reference type,
/// so the float comes back as a return value for `MetaVifi` to write. A dropped return compiles,
/// type-checks, and silently strands the whole vault take.
library TerminationLib {
    using SafeERC20 for IERC20;
    using ThetaClockLib for DataTypes.ThetaClock;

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
    function claimRent(mapping(bytes32 => DataTypes.Currency) storage currencies, bytes32 id, address holder)
        external
        returns (uint256 usdcOut)
    {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);

        usdcOut = IssAMMHook(address(c.ssammKey.hooks)).settleRent(holder);
        if (usdcOut > c.bU) usdcOut = c.bU;
        c.bU -= usdcOut;

        emit IRent.RentClaimed(id, holder, usdcOut);
    }

    /// @dev CANON'S SENIOR CLAIM, THE BODY (D91, D94): a holder burns `fiatAmount` of a terminated
    /// currency's vFiat and collects it out of `S_U` at the rate the touch locked.
    /// @dev IT BURNS THE HOLDER'S FIAT AND NOTHING ELSE, BECAUSE THE TOUCH ALREADY SETTLED THE REST.
    /// `terminate` cancels every parked R and leaves the escrow holding exactly the user claim
    /// `ceil(W_F / lockedD)` (ruling 2026-10-08, release at the touch; vificore-tech-spec section 13, D127), so a
    /// claim is a liability settling against the dollars set aside for it: `S_U` and the holder's
    /// fiat fall together, and neither `A_U` nor `nav()` moves. There is no R left to cancel and no
    /// rate left to hold still -- `P_R` stopped existing with the parked book, and the price a
    /// holder is paid at is `lockedD`, fixed at the touch.
    /// @dev THE ESCROW CANNOT RUN SHORT OF THE CLAIMS IT BACKS, AND THE ROUNDING IS WHY. The escrow
    /// is the user claim CEILED and every payout here is FLOORED, so the claims over any partition
    /// of `W_F` sum to at most the escrow; the fiat the protocol itself holds (the wei the unwind
    /// stranded, the ssAMM's dead-share slice) is inside `W_F` and has no door, so it only widens
    /// the margin. `ClaimExceedsEscrow` stands behind that for the one corner it does not cover:
    /// a touch at `rho ~ 0`, where the claim can exceed the escrow by a unit and the partition
    /// releases nothing (see `terminate`).
    /// @dev IT MOVES NO DOLLARS AND THAT IS THE CALLER'S HALF. The payout has to come out of
    /// CUSTODY, which may be sitting in the AYC venue rather than idle, and topping it up is
    /// `MetaVifi._fund` -- an internal reading `adapter`, `aycMarked` and the float, none of which a
    /// delegatecalled library can reach without being handed the float back to write. So this
    /// returns the figure and the door funds and pays it, which is where `drawFloat` puts the same
    /// two steps.
    /// @dev THE USDC LEG FLOORS TO 6 dp WITH THE RESIDUE PROTOCOL-SIDE, the convention every other
    /// dollar leg here takes, and is bounded by the escrow it is paid from.
    /// @dev `Claimed` KEEPS ITS R FIELD AND EMITS ZERO (AGENTS.md section 12, deprecate by
    /// annotation): dropping it would change the event's signature and topic under every indexer.
    function claimFiat(mapping(bytes32 => DataTypes.Currency) storage currencies, bytes32 id, uint256 fiatAmount)
        external
        returns (uint256 usdcOut)
    {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        address holder = msg.sender;

        usdcOut = Math.mulDiv(fiatAmount, 1e18, c.lockedD) / USDC_TO_WAD;
        if (usdcOut > c.sU) revert MetaVifi.ClaimExceedsEscrow(usdcOut, c.sU);

        // Effect before the burn and the payout: the escrow falls by exactly what leaves.
        c.sU -= usdcOut;

        c.ft.burn(holder, fiatAmount);

        emit ITerminator.Claimed(id, holder, fiatAmount, 0, usdcOut);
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
    function theta(mapping(bytes32 => DataTypes.Currency) storage currencies, IPoolManager poolManager, bytes32 id)
        external
        view
        returns (uint256)
    {
        return _theta(CoreLib.currency(currencies, id), poolManager);
    }

    /// @notice Moves `id`'s breach clock to now, at the theta it reads now. Every write that can
    /// move theta calls it, so the clock measures each stretch below the floor exactly.
    /// @return The arm of the rule door this step reaches. Only `enforceTermination` acts on it.
    function syncTheta(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        mapping(bytes32 => DataTypes.ThetaClock) storage clocks,
        mapping(bytes32 => uint256) storage thetaMinOf,
        mapping(bytes32 => uint256) storage pausedUntilOf,
        IPoolManager poolManager,
        bytes32 id,
        uint256 grace
    ) external returns (DataTypes.ThetaOutcome) {
        (DataTypes.ThetaClock memory k, bool opened) =
            _syncTheta(currencies, clocks, thetaMinOf, pausedUntilOf, poolManager, id, grace);
        if (k.breachedAt == 0) return DataTypes.ThetaOutcome.Sound;
        if (opened) return DataTypes.ThetaOutcome.Checkpointed;
        if (!k.due(block.timestamp, pausedUntilOf[id], pausedUntilOf[bytes32(0)], grace)) {
            return DataTypes.ThetaOutcome.Curing;
        }
        return DataTypes.ThetaOutcome.Closed;
    }

    /// @notice Stores a new pause deadline and updates the breach clocks that the change touches.
    /// @dev A breach clock counts the time a currency stays below its theta floor, minus the paused
    /// time. When a pause changes, each clock first adds the paused time it has earned so far. Then
    /// it counts again from now, under the new deadline.
    /// @dev A currency pause (`ccy` not zero) updates the clock of that currency. The global pause
    /// (`ccy` zero) updates the clock of every currency, because it stops all of them.
    /// @dev The global deadline has two copies: `MetaVifi.pausedUntil`, which the pause gates read, and
    /// `pausedUntilOf[0]`, which the clocks read. No currency uses key zero. This function writes
    /// `pausedUntilOf[ccy]`, so for the global pause it writes the second copy.
    /// @param until The new deadline.
    function repause(
        mapping(bytes32 => DataTypes.ThetaClock) storage clocks,
        bytes32[] storage ids,
        mapping(bytes32 => uint256) storage pausedUntilOf,
        bytes32 ccy,
        uint256 until
    ) external {
        uint256 gUntil = pausedUntilOf[bytes32(0)];
        if (ccy != bytes32(0)) {
            _repause(clocks, ccy, pausedUntilOf[ccy], gUntil);
        } else {
            for (uint256 i; i < ids.length; ++i) {
                _repause(clocks, ids[i], pausedUntilOf[ids[i]], gUntil);
            }
        }
        pausedUntilOf[ccy] = until;
    }

    function _repause(mapping(bytes32 => DataTypes.ThetaClock) storage clocks, bytes32 id, uint256 cOld, uint256 gOld)
        private
    {
        DataTypes.ThetaClock memory k = clocks[id];
        if (!k.below) return;
        k.repause(block.timestamp, cOld, gOld);
        clocks[id] = k;
    }

    function _syncTheta(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        mapping(bytes32 => DataTypes.ThetaClock) storage clocks,
        mapping(bytes32 => uint256) storage thetaMinOf,
        mapping(bytes32 => uint256) storage pausedUntilOf,
        IPoolManager poolManager,
        bytes32 id,
        uint256 grace
    ) private returns (DataTypes.ThetaClock memory k, bool opened) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        k = clocks[id];
        if (c.terminated) return (k, false);

        bool below = _theta(c, poolManager) < thetaMinOf[id];
        (uint40 breachedAt, uint40 since, bool wasBelow) = (k.breachedAt, k.since, k.below);
        // The pause deadlines matter only when a stretch below the floor starts or ends.
        bool flips = below != wasBelow;
        opened =
            k.step(below, block.timestamp, flips ? pausedUntilOf[id] : 0, flips ? pausedUntilOf[bytes32(0)] : 0, grace);
        if (k.breachedAt != breachedAt || k.since != since || k.below != wasBelow) clocks[id] = k;
    }

    function _theta(DataTypes.Currency storage c, IPoolManager poolManager) private view returns (uint256) {
        (, uint256 yF) = CoreLib.reserves(poolManager, c);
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
        uint256 userClaim;
        uint256 release;
    }

    /// @dev CANON'S THEOREM 2 EFFECT, whole: the rate lock, the unbounded pull, the
    /// exercise-from-parked, the cancellation of the parked books, and §10's partition. The
    /// reasoning for each -- why `lockedD` is `D` and not the oracle print, why it is snapshotted
    /// for what comes AFTER rather than because termination makes `D` unreadable, why the
    /// exercise is bounded by the R book as well as the fiat, why the parked R is cancelled and
    /// its mark released here rather than claim by claim, and why `B_U` is not named in the
    /// partition -- is on `MetaVifi._runTermination` and on the `lockedD` field, where a reader
    /// meets them.
    /// @dev `lockedD` ARRIVES AS AN ARGUMENT rather than being read here, because `dMark(id)` is
    /// `pR(id) + rho(id)` and both are `MetaVifi` ABI. Passing it keeps the read-once property the
    /// snapshot block depends on, and keeps `pR`/`rho` from needing a second home.
    function terminate(IPoolManager poolManager, DataTypes.Currency storage c, bytes32 id, uint256 aU, uint256 lockedD)
        external
        returns (uint256 vaultTake, uint256 newAU)
    {
        // === Snapshots. Only `wF` must be read here: it is `S_F - Y_F - Z_F`, and the unwind
        // empties both subtrahends. `rate` and `lockedD` are read here for `removeDepth`'s reason:
        // both legs below keep the rate, and one read stops two reads disagreeing about the state.
        WindDownLocals memory s;
        (s.xR, s.yF) = CoreLib.reserves(poolManager, c);
        s.wF = c.ft.totalSupply() - s.yF - c.zF; // S_F = W_F + Y_F + Z_F
        // P_R, inlined for `removeDepth`'s reason and read here for its second one: the
        // balanced pull below is supply-neutral, so this is the same number afterwards.
        s.rate = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
        c.lockedD = lockedD;
        c.terminated = true;

        // === LEG 1: the balanced pull, unbounded. The whole position, at the live price.
        (s.rGot, s.fGot) = AirlockLib.pullvpAMM(poolManager, c, s.xR);
        c.zR += s.rGot;
        c.zF += s.fGot;

        // === LEG 2: exercise from parked, `removeDepth`'s row with the parked fiat as the bound.
        // The R book bounds it too, because the binding leg flips as `W_F` falls: the fiat bound
        // is the smaller while anything circulates, the R bound at a fully-exited currency.
        s.exercisable = Math.mulDiv(c.zF, 1e18, s.rate); // Z_F / P_R
        s.rExercised = s.exercisable < c.zR ? s.exercisable : c.zR;
        s.requiredF = Math.mulDiv(s.rExercised, s.rate, 1e18); // == Z_F, modulo one wei
        s.usdcToHub = s.rExercised / USDC_TO_WAD;
        c.zR -= s.rExercised;
        c.zF -= s.requiredF;
        c.sU -= s.usdcToHub;
        c.hU += s.usdcToHub;
        CoreLib.burn(c, s.requiredF, s.rExercised);

        // The cancellation below zeroes `Z_F`, so the fiat clause can only fire here: a core that
        // holds less fiat than `Z_F` books must refuse with the named error, not inside the burn.
        CoreLib.assertLocations(c);

        // The cancellation: the parked `Z_R` and `Z_F` are protocol-held, so they burn here.
        // Neither burn touches a holder's fiat, so the senior claim `W_F` is untouched. It is not
        // a naked burn of a live venue's R: this venue prices nobody any more.
        uint256 zR = c.zR;
        uint256 zF = c.zF;
        c.zR = 0;
        c.zF = 0;
        CoreLib.burn(c, zF, zR);

        // The escrow keeps the user claim `W_F / lockedD`; everything above it goes to the Vault.
        // The claim rounds up, against the protocol, so floored `claimFiat`s never outrun the
        // escrow. If that pushes the claim past the escrow (dust only), `release` is zero rather
        // than an underflow, so the close always succeeds.
        s.userClaim = Math.mulDiv(s.wF, 1e6, lockedD, Math.Rounding.Ceil);
        s.release = c.sU > s.userClaim ? c.sU - s.userClaim : 0;
        vaultTake = c.qU + c.hU + s.release;
        c.qU = 0;
        c.hU = 0;
        c.sU -= s.release;
        newAU = aU + vaultTake;

        // FRE-PI's P step, as in `addDepth` and `removeDepth`: the pull, the exercise and the
        // cancellation all move R, so `S_R = X_R + Z_R` must hold after them, here as
        // `X_R^dust + 0`.
        CoreLib.assertLocations(c);

        emit ITerminator.Terminated(id, c.lockedD, s.wF, vaultTake);
    }
}
