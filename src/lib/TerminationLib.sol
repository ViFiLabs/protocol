// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IPositionManager} from "v4-periphery/src/interfaces/IPositionManager.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {MetaVifi, USDC_TO_WAD, ISsammHook} from "src/MetaVifi.sol";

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

        ISsammHook hook = ISsammHook(address(c.ssammKey.hooks));
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = hook.wadScales();
        bool ftIsCurrency0 = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);

        return Math.mulDiv(ftIsCurrency0 ? r1 * s1 : r0 * s0, 1e18, wF);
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
        (uint256 xR, uint256 yF) = CoreLib.reserves(poolManager, positionManager, c);
        uint256 wF = c.ft.totalSupply() - yF - c.zF; // `:148`, S_F = W_F + Y_F + Z_F
        // P_R, inlined for `removeDepth`'s reason and read here for its second one: the
        // balanced pull below is supply-neutral, so this is the same number afterwards.
        uint256 rate = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
        c.lockedD = lockedD;
        c.terminated = true;

        // === LEG 1: the balanced pull, unbounded. The whole position, at the live price.
        (uint256 rGot, uint256 fGot) = AirlockLib.pullVpamm(poolManager, positionManager, c, xR);
        c.zR += rGot;
        c.zF += fGot;

        // === LEG 2: exercise from parked, `removeDepth`'s row with the parked fiat as the
        // bound instead of a caller's request. `requiredF` is `Z_F` to the wei; the floor on
        // the R leg leaves the residue in `Z_F`, protocol-side.
        //
        // Bounded by the R book as well as by the fiat, because the binding leg flips as `W_F`
        // falls -- see the docblock. While anything circulates the first term is the smaller by
        // the whole senior reserve `W_F/P_R`; at a fully-exited currency the second is, by the
        // wei the pull's floor could not withdraw.
        uint256 exercisable = Math.mulDiv(c.zF, 1e18, rate); // Z_F / P_R
        uint256 rExercised = exercisable < c.zR ? exercisable : c.zR;
        uint256 requiredF = Math.mulDiv(rExercised, rate, 1e18); // == Z_F, modulo one wei
        uint256 usdcToHub = rExercised / USDC_TO_WAD;
        c.zR -= rExercised;
        c.zF -= requiredF;
        c.sU -= usdcToHub;
        c.hU += usdcToHub;
        CoreLib.burn(c, requiredF, rExercised);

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

        emit IMetaVifi.Terminated(id, c.lockedD, wF, vaultTake);
    }
}
