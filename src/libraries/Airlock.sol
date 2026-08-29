// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "v4-core/src/libraries/SafeCast.sol";
import {AYCRead} from "src/libraries/AYCRead.sol";
import {AYCRegistry} from "src/libraries/AYCRegistry.sol";
import {Governance} from "src/libraries/Governance.sol";
import {Valuations} from "src/libraries/Valuations.sol";
import {VARQ} from "src/libraries/VARQ.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars, Fiat, MoneyLibrary} from "src/utils/Money.sol";

/// @notice The signed mark and the complete airlock passage set, P4-P8 (spec 5, 3.7).
/// @dev `mark` and `vent` are whole. `vent` is not a passage: P5 has no
/// `DataTypes.Passage` ordinal, so the gate matrix does not reach it. Recall
/// rung 4 has none either, and belongs to whichever ticket lands the recall.
///
/// Spec 3.7.4 splits the surface: the named internal edges serve the impairment
/// ladder, the recall, and genesis, while the dispatcher serves the external
/// Allocator-gated batch.
library Airlock {
    uint256 internal constant WAD = 1e18;
    uint256 internal constant TOTAL_BPS = 10_000;
    /// @dev The period the Allocator's defend budget refreshes over. The core's
    /// own window, not the vault's settlement epoch: the spec writes "per
    /// epoch" and never says whose, and the vault's `epochLength` sits behind a
    /// boundary that runs the other way, so the core cannot read it
    /// (ViFiLabs/protocol_design_docs#147). Compiled rather than stored because
    /// the Curator already reaches any spending rate through the per-currency
    /// cap, so a second knob would buy no control.
    uint64 internal constant ALLOCATOR_DEFEND_WINDOW_LENGTH = 1 days;

    /// @dev The largest reserve-ratio ceiling `vent` will read: `RR_max` of
    /// 1000x. Not the G-48 band - that is #48's - but the point past which the
    /// ceiling multiplication stops being representable against any supply the
    /// protocol can hold, so a bad write from a future setter surfaces as a
    /// named revert rather than an arithmetic panic.
    uint256 internal constant MAX_RR_MAX = 1_000 * WAD;

    /// @dev The ledger stages of CM 5.5's Vault-claim tier, in seniority order.
    /// Locals rather than a `DataTypes` enum: nothing outside this library
    /// names them, and no stored value or event carries the ordinal.
    uint8 private constant STAGE_HUB = 0;
    uint8 private constant STAGE_FEES = 1;
    uint8 private constant STAGE_HEADROOM = 2;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  P4 / P4- - the signed mark                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Marks one adapter, both signs on one entry (spec 3.7.2, CM 5.5).
    /// @dev `y` is the change this mark BOOKED: the valuation change since the
    ///      last mark for a loss, and that change under two gain ceilings -
    ///      the trust-band rate and recognized custody - for a gain, with the
    ///      remainder deferred to later marks rather than lost (see the gain
    ///      branch).
    ///      Harvest is the other half of the spec's definition and is absent
    ///      here because `IAYCAdapter` carries the read alone: the asset-side
    ///      `harvest` needs the transient custody flow the AYC adapter spec
    ///      owns and which is unwritten (#42). A harvest that lands as USDC in
    ///      the core is already inside `custodyNative` below, so it is measured
    ///      rather than missed - it simply arrives through the balance term.
    ///
    ///      `y >= 0` books as headroom, the P4 row `(+y, 0, 0, 0, 0 | +y, +y)`,
    ///      spread across VFEs proportional to `E_U`. `y < 0` walks CM 5.5's
    ///      stages in order and is documented at `_absorb`.
    ///
    ///      **The G-50 yield-fee skim is not implemented.** Spec 3.7.2 reserves
    ///      it at this recognition gate; CM 7.3 fixes every fee parameter at
    ///      zero in the active configuration, so the whole of `y` books, which
    ///      is that configuration exactly rather than an omission of it.
    /// @param s The core's namespaced storage.
    /// @param adapter The valuation source; the mark keys on it, not a currency.
    /// @param custodyNative The core's own USDC balance, native 6d - the other
    ///        half of `value(AUM)` alongside the adapter sum (spec 3.8).
    /// @param usdScale The 6d-to-18d up-scale for USDC (`MoneyLibrary`).
    /// @return y The signed mark, 18d: what this call booked. Negative in
    ///         full, positive up to the gain ceilings.
    function mark(DataTypes.CoreStorage storage s, address adapter, uint256 custodyNative, uint256 usdScale)
        internal
        returns (int256 y)
    {
        require(AYCRegistry.isAdmitted(s, adapter), Errors.AYC__NotAdmitted(adapter));

        (uint256 recognized, uint256 net) = _recognizedAssets(s, adapter, custodyNative, usdScale);
        DataTypes.AYCPosition storage position = s.ayc[adapter];
        uint256 booked = Dollars.unwrap(position.balance);
        uint256 mU = _solvencyAggregate(s);

        if (net >= booked) {
            // Two ceilings on the gain, and the book advances by what BOOKS
            // rather than to the reading - so anything a ceiling defers
            // re-presents at the next mark instead of being confiscated, which
            // is what lets a ceiling exist at all against a quantity that
            // grows without bound (the level-cap lesson of the exposure cap).
            //
            //   the trust band   `booked * trustBand * elapsed`: honest yield
            //                    arrives at a rate, a fabrication arrives as a
            //                    step, and the two are separable by speed
            //                    where no level bound can separate them by
            //                    size. Aave's CAPO adapters bound yield-
            //                    bearing collateral the same way.
            //   recognized       what custody supports: booking past it is
            //                    I7's `M_U <= value(AUM)` broken by the very
            //                    call that computed both sides. Not a bare
            //                    require - a sibling holding a real unbooked
            //                    gain makes `recognized` understate custody,
            //                    and an honest mark must not revert for it.
            //
            // The deferred remainder rests where an unbooked gain always
            // rests: as slack, priced live by the next mark's `recognized`.
            uint256 allowance = _gainAllowance(position, booked, usdScale);
            uint256 gain = Math.min(net - booked, allowance);
            gain = Math.min(gain, recognized > mU ? recognized - mU : 0);

            position.balance = Dollars.wrap(booked + gain);
            _advanceClock(position, gain, allowance);
            _bookGain(s, gain);
            return SafeCast.toInt256(gain);
        }

        // A loss advances the book to the reading in full - impairment is
        // never deferred, only gains are throttled. Stage 1, slack: the loss
        // nets against unrecognized gain with no bucket entry at all. It needs
        // no branch of its own - `recognized` prices custody live, so a
        // residual exists only once slack is spent.
        position.balance = Dollars.wrap(net);
        position.lastMarkAt = uint64(block.timestamp);
        if (mU > recognized) _absorb(s, mU - recognized);

        return -SafeCast.toInt256(booked - net);
    }

    /// @notice The most a mark may book as gain right now, 18d.
    /// @dev The rate bound: `booked * trustBand * elapsed`, the admission row's
    ///      trust in the publisher integrated over the time since the book
    ///      last advanced. Repeated marks integrate to the same allowance one
    ///      mark would have had, so walking a fabrication in through many
    ///      small marks buys nothing; marks in one block book nothing extra.
    ///
    ///      The exposure cap enters twice, one narrow role each. The TRUE
    ///      first mark - `lastMarkAt == 0`, a book that has never advanced -
    ///      is bounded by the cap whole: no book to rate against, and the
    ///      principal the protocol chose to put at risk is what a first
    ///      reading should approximate. A book that RETURNED to zero is not
    ///      that: the loss branch writes a zero reading straight to the book,
    ///      so a collapsed-then-recovered feed re-enters with `booked == 0`
    ///      and the clock still running - the Summer.fi shape - and it rates
    ///      on the clock like everyone else, the cap standing in only for the
    ///      base a zero book cannot provide. The checked `trustBand *
    ///      elapsed` product reverts only on a band far past #48's range.
    function _gainAllowance(DataTypes.AYCPosition storage position, uint256 booked, uint256 usdScale)
        private
        view
        returns (uint256)
    {
        uint256 cap = Dollars.unwrap(MoneyLibrary.toDollars(position.exposureCap, usdScale));
        if (position.lastMarkAt == 0) return cap;

        uint256 base = booked == 0 ? cap : booked;
        uint256 elapsed = block.timestamp - position.lastMarkAt;
        return Math.mulDiv(base, position.trustBand * elapsed, WAD);
    }

    /// @dev The allowance clock advances by what the mark CONSUMED, not by the
    ///      call: `elapsed * gain / allowance`, floored. A no-op mark - a flat
    ///      adapter, or the recognized ceiling binding while the protocol is
    ///      short - moves nothing, so spam that reads as keeper activity
    ///      cannot burn the allowance honest yield accrues under. A gain that
    ///      consumes the whole allowance stamps to now, and so does the true
    ///      first mark, whose one-shot principal grant has no window to carry.
    function _advanceClock(DataTypes.AYCPosition storage position, uint256 gain, uint256 allowance) private {
        uint64 last = position.lastMarkAt;
        if (last == 0 || gain == allowance) {
            position.lastMarkAt = uint64(block.timestamp);
            return;
        }
        if (gain == 0) return;
        position.lastMarkAt = last + uint64(((block.timestamp - last) * gain) / allowance);
    }

    /// @notice `value(AUM)` as this mark is entitled to read it, 18d.
    /// @dev Custody plus one term per admitted adapter, and the term is where
    ///      the care is:
    ///
    ///        the target     its live value, which is the point of the call.
    ///                       A silent target reverts - there is no signed input
    ///                       without a valuation, and inventing one either
    ///                       fabricates a loss or conceals it.
    ///        a sibling      `min(live, booked)`. Flooring at the book excludes
    ///                       an unbooked sibling GAIN, so a gain elsewhere can
    ///                       never conceal this adapter's impairment (the
    ///                       reference model's `ignored_slack`, msml
    ///                       `vault.recognize_yield`). A sibling LOSS is left in
    ///                       and absorbs here, which is conservative and cannot
    ///                       double-book: once absorbed, that sibling's own mark
    ///                       finds no residual left to take.
    ///        a silent one   its last booked balance. Silence is not evidence of
    ///                       loss, so it contributes neither slack nor
    ///                       impairment - a choice `AYCRegistry.custodyValuation`
    ///                       deliberately leaves open for its own caller, so the
    ///                       two readers diverge until #115 rules the
    ///                       silent-adapter posture once, for both.
    /// @return recognized The recognized custody value, 18d.
    /// @return net The target's own haircut valuation, 18d. Not capped: the
    ///         exposure cap bounds principal at deployment, not the value a
    ///         position accrues to (`AYCRegistry.netValuationOf`).
    function _recognizedAssets(DataTypes.CoreStorage storage s, address target, uint256 custodyNative, uint256 usdScale)
        private
        view
        returns (uint256 recognized, uint256 net)
    {
        recognized = Dollars.unwrap(MoneyLibrary.toDollars(custodyNative, usdScale));

        uint256 len = s.adapters.length;

        // The one aggregate floor for every read below, in place of a per-read
        // check inside `AYCRead` - which would put a revert in the one library
        // built never to revert, and pay for it `len` times. Below the floor a
        // read can be starved by the caller's own gas rather than failing for
        // cause, and `unreadable` must stay a fact about the adapter. Gas is
        // the caller's own to supply, so this reverts nobody but them. The
        // 63/64 slack EIP-150 leaves on the last reads is immaterial against a
        // measured honest read of ~24k gas, an order under the per-read cap.
        require(gasleft() >= len * AYCRead.READ_GAS_LIMIT, Errors.AYC__InsufficientGasForRead());

        for (uint256 i = 0; i < len; i++) {
            address adapter = s.adapters[i];
            (bool ok, uint256 live) = AYCRegistry.netValuationOf(s, adapter);

            // The 6d read crosses into the 18d ledger here, at the one write
            // boundary the mark has (spec 6.6).
            uint256 live18 = Dollars.unwrap(MoneyLibrary.toDollars(live, usdScale));
            uint256 booked = Dollars.unwrap(s.ayc[adapter].balance);

            if (adapter == target) {
                require(ok, Errors.AYC__AdapterUnreadable(target));
                net = live18;
                recognized += live18;
                continue;
            }
            recognized += !ok ? booked : Math.min(live18, booked);
        }
    }

    /// @dev `M_U = A_U + T_U + sum E_U(i)` (CM Def. 14, the purse-active form;
    /// `T_U` is zero in the active configuration and is summed anyway, so the
    /// day G-50 switches on this reads correctly rather than silently short).
    /// The registry is a lifetime one and is never compacted, so this is
    /// O(currencies) by construction - the growth question #37 rules on, and
    /// the mark's own cost rather than a dependency on that ruling.
    function _solvencyAggregate(DataTypes.CoreStorage storage s) private view returns (uint256 mU) {
        mU = Dollars.unwrap(s.aU) + Dollars.unwrap(s.tU);
        uint256 len = s.currencyIds.length;
        for (uint256 i = 0; i < len; i++) {
            mU += Dollars.unwrap(s.vfes[s.currencyIds[i]].eU);
        }
    }

    /// @notice The P4 row: recognized yield lands as headroom.
    /// @dev `E_U' = E_U + y`, `S_U' = S_U + y`, hence `C_U' = C_U + y` - the
    ///      stream refills the headroom (`C_U`) reserve before overflow reaches vault
    ///      liquidity through P5 (CM 5.5). The cross-VFE split is proportional
    ///      to `E_U` (map D-G). Every share floors, so the row never books more
    ///      escrow than the custody behind it; the residue rests as slack.
    function _bookGain(DataTypes.CoreStorage storage s, uint256 gain) private {
        uint256 len = s.currencyIds.length;
        uint256 total;
        for (uint256 i = 0; i < len; i++) {
            total += Dollars.unwrap(s.vfes[s.currencyIds[i]].eU);
        }
        // No live escrow is no P4 destination, and the gain stays slack in
        // full - which is what keeps `M_U <= value(AUM)` true of a protocol
        // whose adapters are earning before its first currency exists.
        if (total == 0) return;

        for (uint256 i = 0; i < len; i++) {
            DataTypes.VFE storage vfe = s.vfes[s.currencyIds[i]];
            uint256 share = Math.mulDiv(gain, Dollars.unwrap(vfe.eU), total);
            if (share == 0) continue;
            vfe.sU = vfe.sU + Dollars.wrap(share);
            vfe.eU = vfe.eU + Dollars.wrap(share);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 P4- - the impairment ladder                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Walks the residual down CM 5.5's seniority ladder, in order.
    /// @dev The order is the whole mechanism, so it is written as one function
    ///      rather than distributed across helpers that could be reordered:
    ///
    ///        1  slack        absorbed by the caller before this runs; a
    ///                        residual reaching here is what slack could not
    ///                        cover, and it books nothing of its own.
    ///        2  the Vault    `A_U` (a float write-down, outside `E_U`), then
    ///                        the per-VFE ledger buckets `H_U -> Q_U -> C_U`,
    ///                        each spread proportional to `E_U`. `C_U` is last
    ///                        on purpose: a collateral event degrades repricing
    ///                        capacity only as a final resort.
    ///        3  realization  forced, mandatory: the Vault's remaining equity
    ///                        is positions, decrementable only by realizing
    ///                        them. P8 raises USD into `H_U` pro-rata across
    ///                        liquid realizable capacity, and the `H_U` row
    ///                        above writes it straight back down.
    ///
    ///      **Past stage 3 this reverts, and that is the scope line.** CM sends
    ///      a VFE that must dip past its `Delta^max_R` reserve into
    ///      collateral-driven termination - the third door into Theorem 2 (spec
    ///      7.3) - which runs the termination procedure #54 owns and which does
    ///      not exist. Stages 4 (Beta) and 5 (Fiat) sit BEHIND that door, and a
    ///      loss only reaches them by passing through it, so implementing
    ///      either here would invert seniority exactly as CM's errata E-7
    ///      describes: `B_U` written down while vault equity still stood.
    ///      Refusing the mark records nothing and books nothing; booking half a
    ///      catastrophic loss would leave the senior claimants carrying the
    ///      rest with no entry saying so.
    function _absorb(DataTypes.CoreStorage storage s, uint256 residual) private {
        // The float first. Outside `E_U`, so it is a write-down and not a row.
        uint256 fromFloat = Math.min(Dollars.unwrap(s.aU), residual);
        if (fromFloat != 0) {
            s.aU = s.aU - Dollars.wrap(fromFloat);
            residual -= fromFloat;
        }

        if (residual != 0) residual -= _spread(s, residual, STAGE_HUB);
        if (residual != 0) residual -= _spread(s, residual, STAGE_FEES);
        if (residual != 0) residual -= _spread(s, residual, STAGE_HEADROOM);
        if (residual != 0) residual -= _realize(s, residual);

        require(residual == 0, Errors.AIRLOCK__CollateralTerminationRequired(residual));
    }

    /// @notice One ledger stage, spread across VFEs proportional to `E_U` and
    ///         capped by what each holds in that bucket.
    /// @dev The rounds are the reference model's overflow re-spread
    ///      (msml `vault.pro_rata_capped`): a VFE whose bucket is thinner than
    ///      its proportional share takes what it has, and the overflow
    ///      re-spreads across the rest. Weights are snapshotted so a write-down
    ///      inside the stage cannot reweight the stage that is producing it.
    ///
    ///      Three VFEs weighted 60/30/10 and holding 100/5/100 in this bucket,
    ///      against a need of 60:
    ///
    ///        round 1        open 100. Takes 36/5/6: B's bucket of 5 caps the
    ///                       18 its weight asks for, and B leaves the open
    ///                       set. taken 47.
    ///        round 2        open 70 - membership fell, the weights did not.
    ///                       Takes 11/-/1 of the 13 still owed. taken 59.
    ///        round 3        1 owed, and both 1*60/70 and 1*10/70 floor to
    ///                       zero, so nothing spends and the rounds break one
    ///                       short with A and C still holding.
    ///        the finisher   A gives the last 1. taken 60, and no bucket that
    ///                       could have paid was left holding.
    ///
    ///      Bounded at `len` rounds, which is exact rather than approximate: a
    ///      round that spends less than the need either exhausted a cap -
    ///      shrinking the open set, so at most `len` of those exist - or stopped
    ///      on integer floors, which strand under one wei per VFE. The greedy
    ///      finisher closes that remainder, so the pair leaves nothing.
    /// @return taken What the stage absorbed: `min(need, the stage's own
    ///         capacity)`, exactly. The finisher is what makes it an equality.
    function _spread(DataTypes.CoreStorage storage s, uint256 need, uint8 stage) private returns (uint256 taken) {
        uint256 len = s.currencyIds.length;
        uint256[] memory weights = new uint256[](len);
        for (uint256 i = 0; i < len; i++) {
            weights[i] = Dollars.unwrap(s.vfes[s.currencyIds[i]].eU);
        }

        for (uint256 round = 0; round < len && taken < need; round++) {
            uint256 open;
            for (uint256 i = 0; i < len; i++) {
                if (_capOf(s.vfes[s.currencyIds[i]], stage) != 0) open += weights[i];
            }
            if (open == 0) break;

            uint256 remaining = need - taken;
            uint256 spent;
            for (uint256 i = 0; i < len; i++) {
                DataTypes.VFE storage vfe = s.vfes[s.currencyIds[i]];
                uint256 cap = _capOf(vfe, stage);
                if (cap == 0) continue;

                uint256 take = Math.min(Math.mulDiv(remaining, weights[i], open), cap);
                if (take == 0) continue;
                _writeDown(vfe, stage, take);
                spent += take;
            }
            if (spent == 0) break;
            taken += spent;
        }

        for (uint256 i = 0; i < len && taken < need; i++) {
            DataTypes.VFE storage vfe = s.vfes[s.currencyIds[i]];
            uint256 take = Math.min(_capOf(vfe, stage), need - taken);
            if (take == 0) continue;
            _writeDown(vfe, stage, take);
            taken += take;
        }
    }

    /// @dev What one VFE can give up at this stage. `C_U` is derived, never
    /// stored, so the headroom cap is read as `S_U - S_R`; I4 makes that
    /// subtraction total at every reachable state.
    function _capOf(DataTypes.VFE storage vfe, uint8 stage) private view returns (uint256) {
        if (stage == STAGE_HUB) return Dollars.unwrap(vfe.hU);
        if (stage == STAGE_FEES) return Dollars.unwrap(vfe.qU);
        return Dollars.unwrap(vfe.sU) - vfe.sR;
    }

    /// @dev The three write-down rows of CM 5.5, each satisfying the escrow
    /// identity with `Delta E_U = -y`: `H_U` gives `(0,0,0,0,-y | 0,-y)`, `Q_U`
    /// gives `(0,0,-y,0,0 | 0,-y)`, and the headroom stage `(-y,0,0,0,0 | -y,
    /// -y)` - the only one of the three that moves `S_U`, and hence the only one
    /// that costs the VFE repricing capacity.
    function _writeDown(DataTypes.VFE storage vfe, uint8 stage, uint256 y) private {
        if (stage == STAGE_HUB) {
            vfe.hU = vfe.hU - Dollars.wrap(y);
        } else if (stage == STAGE_FEES) {
            vfe.qU = vfe.qU - Dollars.wrap(y);
        } else {
            vfe.sU = vfe.sU - Dollars.wrap(y);
        }
        vfe.eU = vfe.eU - Dollars.wrap(y);
    }

    /// @notice Stage 3: forced realization of vault position equity.
    /// @dev The ledger stages can only decrement USD buckets, and what the Vault
    ///      still owns past them is positions - pool legs and parked books whose
    ///      marks are coverage-identity terms, decrementable only by realizing
    ///      them (CM 5.5, errata E-7). So the residual raises USD through P8 and
    ///      the raise absorbs against the `H_U` row it lands in. Net per VFE:
    ///      `S_U` and `S_R` fall by the raise, `E_U` falls by it, `H_U` is
    ///      unchanged - the passage put it there and the row took it straight
    ///      out again.
    ///
    ///      Pro-rata across liquid realizable capacity, which makes the weights
    ///      the caps themselves; no VFE can overflow its own share, so one
    ///      proportional pass plus the floor finisher is exact and the
    ///      re-spread rounds of `_spread` are not needed here.
    /// @return raised The USD realized; at most `residual`.
    function _realize(DataTypes.CoreStorage storage s, uint256 residual) private returns (uint256 raised) {
        uint256 len = s.currencyIds.length;
        uint256[] memory caps = new uint256[](len);
        uint256 capSum;
        for (uint256 i = 0; i < len; i++) {
            caps[i] = _raisable(s.vfes[s.currencyIds[i]]);
            capSum += caps[i];
        }
        if (capSum == 0) return 0;

        uint256 need = Math.min(residual, capSum);
        uint256[] memory draws = new uint256[](len);
        uint256 allocated;
        for (uint256 i = 0; i < len; i++) {
            draws[i] = Math.mulDiv(need, caps[i], capSum);
            allocated += draws[i];
        }
        for (uint256 i = 0; i < len && allocated < need; i++) {
            uint256 extra = Math.min(caps[i] - draws[i], need - allocated);
            draws[i] += extra;
            allocated += extra;
        }

        // The uncapped pull, not the passage. Every `draws[i]` is already
        // bounded by the `caps[i]` this function quoted, so asking the gauge
        // again on identical state would return `draws[i]` and nothing else.
        for (uint256 i = 0; i < len; i++) {
            uint256 draw = draws[i];
            if (draw == 0) continue;
            bytes32 ccy = s.currencyIds[i];
            _pull(s, ccy, draw);

            DataTypes.VFE storage vfe = s.vfes[ccy];
            vfe.hU = vfe.hU - Dollars.wrap(draw);
            vfe.eU = vfe.eU - Dollars.wrap(draw);
            raised += draw;
        }
    }

    /// @notice The USD one VFE can raise through P8 right now, 18d.
    /// @dev What the number is, before what it equals: the protocol raises USD
    ///      by exercising R against escrow at par, and every exercise also
    ///      consumes fiat at `P_R` that only the PARKED book can pay - pool
    ///      fiat is not spendable until a balanced slice carries it across (CM
    ///      5.3's routing discipline; the parked books are the only door to
    ///      the pool). So `Z_F` is not merely a source. It is the budget for
    ///      the whole operation, the pool half included, and the sign of
    ///      `P_R - rho` is this function's only real question.
    ///
    ///      CM Def. 15's effective gauge `z* + r*` in USD-raised semantics
    ///      (R-1), expressed as the largest `r` the executor below actually
    ///      accepts rather than as the closed form - a capacity a caller cannot
    ///      draw would revert the whole ladder, and the ladder has nowhere to
    ///      retry. Two branches, matching that executor's two:
    ///
    ///        parked only   `r <= Z_R` leaves the pool alone, and the fiat leg
    ///                      admits `r <= floor(Z_F WAD / P_R)`. That is `z*`,
    ///                      and it is exact - the leg ceils into an integer
    ///                      `Z_F`, so nothing is lost.
    ///        with the pool `r > Z_R` pulls a balanced slice bringing `rho` per
    ///                      unit against an exercise costing `P_R`, so each
    ///                      unit runs a deficit the standing `Z_F` funds:
    ///                      `r (P_R - rho) <= Z_F WAD - rho Z_R`. The closed
    ///                      form does not see the fiat leg's ceiling or the
    ///                      slice's own floor, so the candidate it produces is
    ///                      verified against the passage's arithmetic
    ///                      (`_canPull`) rather than margined. At
    ///                      `P_R <= rho` the slice over-funds its own exercise
    ///                      and only the removal bound binds.
    ///
    ///      Both are capped by the removal bound `Z_R + (X_R - x(W_F))`, which
    ///      is what keeps the `W_F`-service reserve in the pool (CM Def. 8).
    ///
    ///      A drained pool takes the first branch on its own. There is no slice
    ///      to price and no reserve to keep back, so the answer is the parked
    ///      capacity alone - see the `X_R == 0` arm below.
    ///
    ///      The reference VFE (`P_R 18`, `rho 10`, `Z_F 300`, `Z_R 0`):
    ///      `z* = min(0, 300/18) = 0`, the removal ceiling reads `83.33`, and
    ///      the budget arm gives `300 / 8 = 37.5`, which binds. Nothing is
    ///      parked in R and the answer is still 37.5 - the parked book is the
    ///      door, not the stock, and note which ceiling bound: the pool held
    ///      83.33 and the budget reached 37.5.
    ///
    ///      This is Def. 15's `liquid^eff_c` LESS `H_U + Q_U`. Those are not
    ///      missing: `_absorb` drains both stages before stage 3 can run, so
    ///      counting them here would raise the same dollars twice.
    function _raisable(DataTypes.VFE storage vfe) internal view returns (uint256) {
        return _raisableUpTo(vfe, type(uint256).max);
    }

    /// @notice The gauge above, capped: the largest pull at or below `request`
    ///         that the effects will accept.
    /// @dev Two questions live here, and `_canPull` answers the cheap one:
    ///
    ///        `_canPull`      yes or no on ONE exact amount. It replays the
    ///                        effects and reports whether they would accept
    ///                        that amount. It does not search, so it costs a
    ///                        few storage reads and two multiplications.
    ///        this function   the largest amount that works, at or below the
    ///                        request. It derives a ceiling from the reserve
    ///                        formulas, which costs a Babylonian root, then
    ///                        calls `_canPull` up to sixteen times, stepping
    ///                        down until one answer is yes.
    ///
    ///      The fast path asks the cheap question alone, because at or below
    ///      `Z_R` that is the whole question. The pool stays untouched, so the
    ///      only cost is the exercise leg, and that leg only grows as the pull
    ///      grows. So if a pull of `request` can pay its own fiat bill, every
    ///      smaller pull can too: there is no gap to step past and no root to
    ///      take. That is the case P8 is asked about most often, and before
    ///      this PR it paid for `optimalR` anyway.
    ///
    ///      Above `Z_R` the search is needed, and the cap has to go INSIDE it.
    ///      Once a pull takes R from the pool, a smaller request is not always
    ///      easier to fill: the pool slice rounds down while the exercise leg
    ///      rounds up, so a few single-wei amounts cannot be drawn even though
    ///      the amount just above them can. Taking `min(r, _raisable(vfe))`
    ///      outside handed one of those straight to the effects, which then
    ///      refused it with `InsufficientParkedFiat` instead of the partial
    ///      fill 3.7.4 promises. `mark` hit the same hole, because `_realize`
    ///      draws pro rata and lands below `caps[i]` whenever more than one VFE
    ///      has capacity. Capping inside means the walk checks the request
    ///      itself and steps down past any such gap, so what comes out is
    ///      always an amount the effects accept.
    ///
    ///      Stepping down is always safe. When `rho > pR` the pool is never
    ///      touched: the ceiling arm needs `Z_F >= rho Z_R`, while I2 and I3
    ///      force `Z_F <= S_F - rho X_R`, and both hold only when `rho <= pR`.
    ///      So that case answers with `parked`, which is at most `Z_R`, and at
    ///      or below `Z_R` a smaller request is always easier to fill.
    function _raisableUpTo(DataTypes.VFE storage vfe, uint256 request) private view returns (uint256) {
        uint256 sR = vfe.sR;
        if (sR == 0) return 0;

        uint256 pR = Math.mulDiv(Fiat.unwrap(vfe.sF), WAD, sR);
        if (pR == 0) return 0;

        if (request <= vfe.zR && _canPull(vfe, request, pR, 0)) return request;

        (uint256 candidate, uint256 removable) = _capacity(vfe, pR);
        candidate = Math.min(candidate, request);

        // The passage's own answer, asked ahead of the pull rather than
        // approximated with a margin. The closed form mis-prices the slice's
        // floor against the leg's ceil by a wei or two, and the acceptance
        // set has holes exactly that wide - a constant margin can land INSIDE
        // one, which is how the old `withPool - 2` produced a quote the
        // passage refused. So the quote verifies, and walks down past any
        // hole; the sixteen-step bound is an order above the widest hole the
        // rounding interplay can dig, and a walk that somehow exhausts it
        // quotes nothing rather than something undrawable.
        for (uint256 i = 0; candidate != 0 && i < 16; i++) {
            if (_canPull(vfe, candidate, pR, removable)) return candidate;
            candidate--;
        }
        return 0;
    }

    /// @dev The closed form's answer, before the walk above verifies it: the
    ///      capacity, and the pool's removal allowance for `_canPull` to hold
    ///      the walk against. A function of its own rather than a branch inside
    ///      the caller, because between them the two hold more locals than the
    ///      legacy code generator has stack for - which the instrumented,
    ///      unoptimized coverage build is the first to hit.
    function _capacity(DataTypes.VFE storage vfe, uint256 pR)
        private
        view
        returns (uint256 candidate, uint256 removable)
    {
        uint256 zR = vfe.zR;
        uint256 zF = Fiat.unwrap(vfe.zF);
        uint256 parked = Math.min(zR, Math.mulDiv(zF, WAD, pR));

        uint256 xR = vfe.xR;
        // A drained pool. P8 itself reaches this state - a currency with no
        // circulating fiat keeps no `W_F`-service reserve, so a pull takes
        // `X_R` flat - and the next P7 then parks its whole mint against it
        // (CM 5.3). There is no slice to take and no reserve left to protect,
        // so the parked books ARE the capacity here.
        if (xR == 0) return (parked, 0);

        uint256 yF = Fiat.unwrap(vfe.yF);
        uint256 rho = Math.mulDiv(yF, WAD, xR);
        removable = xR - VARQ.optimalR(xR, yF, pR, Fiat.unwrap(vfe.wF));

        uint256 budget = zF * WAD;
        uint256 head = rho * zR;
        // Both regimes refuse the same way. The head of the pull has to clear
        // whatever the slice is worth, and only the parked fiat can carry it;
        // where it cannot, the honest answer is the parked books rather than a
        // capacity that reverts on its first wei.
        if (budget < head) return (parked, removable);

        uint256 ceiling = zR + removable;
        // The slice over-funds its own exercise, so every unit past the parked
        // book pays for itself and only the removal bound binds.
        if (pR <= rho) return (ceiling, removable);

        // The removal bound applied unconditionally, not as a branch. No
        // fixture has yet found a state where it binds before the fiat budget,
        // but CM Def. 8 states the bound without that caveat, and it is cheaper
        // to hold it than to depend on an inequality nothing here proves.
        return (Math.max(parked, Math.min((budget - head) / (pR - rho), ceiling)), removable);
    }

    /// @notice Whether `depthToHub` would accept a pull of `r`, asked ahead.
    /// @dev The passage's own arithmetic replayed without effects - the slice
    ///      floored, the leg ceiled, the removal bound checked - plus one
    ///      refusal the passage itself does not make: a draw resting at
    ///      `S_R = 0` with fiat surviving. That state is I5's to refuse at
    ///      the close ("#54 must unwind fiat before S_R reaches zero"), so a
    ///      quote that produces it converts a truthful
    ///      `CollateralTerminationRequired` into an invariant revert.
    function _canPull(DataTypes.VFE storage vfe, uint256 r, uint256 pR, uint256 removable) private view returns (bool) {
        uint256 zF = Fiat.unwrap(vfe.zF);
        if (r > vfe.zR) {
            uint256 need = r - vfe.zR;
            if (need > removable) return false;
            zF += _balancedFiat(Fiat.unwrap(vfe.yF), need, vfe.xR);
        }

        uint256 leg = Math.mulDiv(r, pR, WAD, Math.Rounding.Ceil);
        if (leg > zF) return false;

        return r != vfe.sR || Fiat.unwrap(vfe.sF) == leg;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         P5 - Vent                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Reclassifies headroom above `RR_max` into the hub (P5, spec 3.7.3).
    /// @dev `e = C_U - (RR_max - 1) S_R = S_U - RR_max S_R`. One floored ceiling
    ///      supplies both the firing test and the amount, so a successful call
    ///      rests AT OR JUST BELOW `RR_max` - exactly at it only when the
    ///      product divides `WAD` - and a repeat call reverts either way.
    ///      A keeper deriving an expected post-state should read the floor, not
    ///      the equality.
    ///      `E_U` is not rewritten: the two writes move value between terms of
    ///      its four-bucket identity, so the aggregate is unchanged by
    ///      construction.
    ///
    ///      The ceiling is bracketed on both sides, and neither bound is the
    ///      G-48 band #48 will compile - both are this operation's own
    ///      representability limits, the posture `AYCRegistry.list` takes for
    ///      its zero cap. Below `WAD` the row would rest at `S_U < S_R`, which
    ///      is I4 broken by the call that computed it. Above `MAX_RR_MAX` the
    ///      ceiling multiplication can overflow, and vent would brick for that
    ///      currency behind a bare arithmetic panic rather than a named reason.
    ///
    ///      **At `S_R == 0` the ceiling is zero for every admissible `RR_max`**,
    ///      so the row degenerates to "move all of `C_U` to the hub" and the
    ///      parameter has no influence on the amount. That is the continuous
    ///      reading, not an oversight: `RR = S_U / S_R` grows without bound as
    ///      `S_R` falls, so the firing test tends to "always" and the ceiling to
    ///      zero. Headroom funds repricing, and a VFE with no redemption supply
    ///      has nothing to reprice, so the alternative would be an unbounded
    ///      unvented buffer in exactly the state where it serves nothing.
    /// @param s The core's namespaced storage.
    /// @param ccy The currency whose excess headroom is vented.
    /// @return e The USD reclassified from `S_U` into `H_U`, 18d.
    function vent(DataTypes.CoreStorage storage s, bytes32 ccy) internal returns (uint256 e) {
        DataTypes.VFE storage vfe = s.vfes[ccy];
        uint256 rrMax = vfe.params.rrMax;
        require(rrMax >= WAD, Errors.AIRLOCK__VentCeilingBelowParity(ccy, rrMax));
        require(rrMax <= MAX_RR_MAX, Errors.AIRLOCK__VentCeilingAboveRange(ccy, rrMax, MAX_RR_MAX));

        uint256 sU = Dollars.unwrap(vfe.sU);
        uint256 ceiling = Math.mulDiv(rrMax, vfe.sR, WAD);
        require(sU > ceiling, Errors.AIRLOCK__VentNotDue(ccy, sU, ceiling));

        e = sU - ceiling;
        vfe.sU = Dollars.wrap(ceiling);
        vfe.hU = vfe.hU + Dollars.wrap(e);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Airlock passages                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Runs one move under its authority ladder, and bills the budget.
    /// @dev The gate, the passage, and the budget the passage consumed, all in
    ///      the library that owns the passages. The core keeps only what is the
    ///      core's: the currency gates, the touch, and the event.
    ///
    ///      The gate runs before the effect, so `headroomAdded` prices the move
    ///      off the pre-state, which is why the P7 charge pays for a second
    ///      `VARQ.issuance`. A modifier on the passage functions cannot express
    ///      this: the charge the gate computes is the charge the recorder must
    ///      write, and a modifier has no way to hand it to the body.
    /// @return executed The amount moved; `DepthToHub` can partial-fill.
    function reallocateGated(DataTypes.CoreStorage storage s, DataTypes.Reallocation calldata move, address governance)
        internal
        returns (uint256 executed)
    {
        DataTypes.VFE storage vfe = s.vfes[move.ccy];
        uint256 headroom = headroomAdded(vfe, move.passage, move.amount);

        // A move that grows no headroom has no budget to check, so it takes the
        // plain ladder. One that does takes the stricter gate: the same ladder,
        // plus a cap the Allocator alone must fit inside.
        if (headroom == 0) {
            Governance.requireAtLeastAllocator(s.roles, governance);
        } else {
            Governance.requireAtLeastAllocatorWithinCap(s.roles, governance, vfe, headroom);
        }

        executed = reallocate(s, move.passage, move.ccy, move.amount);

        // Charged on the caller, never on the role class the amount fell into:
        // the gate above cap-checks exactly this predicate, so a Curator or
        // governance defend leaves the Allocator's window untouched.
        if (headroom != 0 && msg.sender == s.roles.allocator) recordAllocatorDefend(vfe, headroom);
    }

    /// @notice Dispatches one nonzero move across the airlock's closed graph.
    /// @return executed The amount moved; `DepthToHub` can partial-fill.
    function reallocate(DataTypes.CoreStorage storage s, DataTypes.Passage p, bytes32 ccy, uint256 amount)
        internal
        returns (uint256 executed)
    {
        require(amount != 0, Errors.AIRLOCK__ZeroAmount());

        if (p == DataTypes.Passage.FloatToHub) {
            floatToHub(s, ccy, amount);
        } else if (p == DataTypes.Passage.HubToFloat) {
            hubToFloat(s, ccy, amount);
        } else if (p == DataTypes.Passage.HubToHeadroom) {
            hubToHeadroom(s, ccy, amount);
        } else if (p == DataTypes.Passage.HubToDepth) {
            hubToDepth(s, ccy, amount);
        } else if (p == DataTypes.Passage.DepthToHub) {
            return depthToHub(s, ccy, amount);
        } else {
            revert Errors.AIRLOCK__UnknownPassage();
        }
        return amount;
    }

    /// @notice Moves global float into one currency's hub and escrow row.
    /// @dev **No net-inflow gate, and the absence is a ruling rather than an
    ///      omission.** Spec 3.7.4's column reads "aU >= amount; net inflow is
    ///      Allocator direction judgment, not a core reservation": CM 5.4
    ///      glosses net inflow as stakers exceeding unstakers, that queue lives
    ///      in the vault's epoch machinery, and vifiusdc section 4 keeps it
    ///      outside the five core crossings - so `aU >= amount` is the only
    ///      half the core can prove.
    function floatToHub(DataTypes.CoreStorage storage s, bytes32 ccy, uint256 amount) internal {
        uint256 float = Dollars.unwrap(s.aU);
        require(float >= amount, Errors.AIRLOCK__InsufficientFloat(amount, float));

        DataTypes.VFE storage vfe = s.vfes[ccy];
        s.aU = Dollars.wrap(float - amount);
        vfe.hU = vfe.hU + Dollars.wrap(amount);
        vfe.eU = vfe.eU + Dollars.wrap(amount);
    }

    /// @notice Returns one currency's hub balance to global float.
    function hubToFloat(DataTypes.CoreStorage storage s, bytes32 ccy, uint256 amount) internal {
        DataTypes.VFE storage vfe = s.vfes[ccy];
        _drawHub(vfe, ccy, amount);

        vfe.eU = vfe.eU - Dollars.wrap(amount);
        s.aU = s.aU + Dollars.wrap(amount);
    }

    /// @notice Reclassifies one currency's hub balance into reserve headroom (P6).
    function hubToHeadroom(DataTypes.CoreStorage storage s, bytes32 ccy, uint256 amount) internal {
        DataTypes.VFE storage vfe = s.vfes[ccy];
        _drawHub(vfe, ccy, amount);

        vfe.sU = vfe.sU + Dollars.wrap(amount);
    }

    /// @dev The hub-draw prologue the three outbound passages share: prove the
    /// bucket holds it, then debit it. One copy so the three cannot drift.
    function _drawHub(DataTypes.VFE storage vfe, bytes32 ccy, uint256 amount) private {
        uint256 hub = Dollars.unwrap(vfe.hU);
        require(hub >= amount, Errors.AIRLOCK__InsufficientHub(ccy, amount, hub));
        vfe.hU = Dollars.wrap(hub - amount);
    }

    /// @dev The pool's balanced (proportional) fiat leg for `r` R units, floored so the pool
    /// keeps the residue. Shared because `_canPull` replays it: a quote whose
    /// replay drifts from the passage widens the acceptance holes it exists to
    /// walk past.
    function _balancedFiat(uint256 yF, uint256 r, uint256 xR) private pure returns (uint256) {
        return Math.mulDiv(yF, r, xR);
    }

    /// @notice How much headroom this move creates: `Delta C_U`, 18d.
    /// @dev Headroom is `C_U = S_U - S_R`, the USD a VFE holds above what its
    ///      redemption supply needs at par. Headroom is what pays for
    ///      repricing, so committing it is the thing the defend budget bounds.
    ///      The budget bounds the OUTCOME, so it charges by how much headroom a
    ///      move grows rather than by which passage grew it:
    ///
    ///        P6  HubToHeadroom   `S_U` rises by the amount and `S_R` does not,
    ///                            so the whole amount lands as headroom.
    ///        P7  HubToDepth      `S_U` rises by the amount while `S_R` rises
    ///                            only by the mint `dR = lambda * amount`, so a
    ///                            devalued currency banks the shortfall
    ///                            `amount - dR`. At par it banks nothing.
    ///        the rest            move USD with `S_U - S_R` unchanged, so they
    ///                            grow no headroom at all.
    ///
    ///      Charging the outcome makes the budget route-independent: two ways
    ///      to reach the same state cost the same. A direct `HubToHeadroom 5`
    ///      charges 5, and so does `[HubToDepth 10, DepthToHub 5]` at
    ///      `lambda = 0.5` - 5 for the P7 leg, and nothing for the P8, which
    ///      unwinds `S_U` and `S_R` together. Charging the hub USD a move
    ///      spends instead would price those two routes differently, and would
    ///      bill `HubToFloat` for returning USD that never became a buffer.
    ///      Charging P6 alone left the second route free of charge, and
    ///      repeatable per block while the currency is devalued.
    function headroomAdded(DataTypes.VFE storage vfe, DataTypes.Passage p, uint256 amount)
        internal
        view
        returns (uint256)
    {
        if (p == DataTypes.Passage.HubToHeadroom) return amount;
        if (p == DataTypes.Passage.HubToDepth) {
            uint256 dR = VARQ.issuance(vfe, amount);
            return amount > dR ? amount - dR : 0;
        }
        if (p == DataTypes.Passage.FloatToHub || p == DataTypes.Passage.HubToFloat || p == DataTypes.Passage.DepthToHub)
        {
            return 0;
        }
        revert Errors.AIRLOCK__UnknownPassage();
    }

    /// @notice Whether the Allocator's live window still has room for `headroom`.
    function withinDefendCap(DataTypes.VFE storage vfe, uint256 headroom) internal view returns (bool) {
        (uint256 spent,) = _defendSpent(vfe);
        uint256 cap = _defendCap(vfe);

        // Not a redundant third cap check: it is the only proof behind the
        // unchecked cast in `recordAllocatorDefend`.
        if (headroom > type(uint192).max - spent) return false;
        return headroom <= cap && spent <= cap - headroom;
    }

    /// @notice Records a defend already admitted to the Allocator path.
    function recordAllocatorDefend(DataTypes.VFE storage vfe, uint256 headroom) internal {
        (uint256 spent, uint64 windowStart) = _defendSpent(vfe);

        // Anchor a NEW window at its first spend only. Re-stamping on every
        // defend would slide the deadline forward with each move, and the
        // window would never close.
        if (windowStart == 0) vfe.allocatorDefendWindowStart = uint64(block.timestamp);

        // `withinDefendCap` admits the Allocator only when the sum fits uint192.
        // forge-lint: disable-next-line(unsafe-typecast)
        vfe.allocatorDefendedAmountInWindow = uint192(spent + headroom);
    }

    /// @dev The live window's spend, and its start - zero when no window is
    /// open, which is the recorder's signal to anchor one. Shared, so the gate
    /// and the recorder can never disagree on the number.
    function _defendSpent(DataTypes.VFE storage vfe) private view returns (uint256 spent, uint64 windowStart) {
        windowStart = vfe.allocatorDefendWindowStart;
        if (windowStart == 0 || block.timestamp >= uint256(windowStart) + ALLOCATOR_DEFEND_WINDOW_LENGTH) {
            return (0, 0);
        }
        spent = vfe.allocatorDefendedAmountInWindow;
    }

    /// @dev The cap as it binds right now: the Curator's setting, clamped by
    /// spec 9.8's ceiling of 25% of the VFE's `E_U`. Clamped at USE time and
    /// not only where the parameter is written, because `E_U` moves - a loss
    /// mark shrinks it, and a setter-side check alone would run loosest in
    /// exactly the state a defend is most likely to be called for. The
    /// setter-side clamp belongs to whichever ticket lands `setCurrencyParams`.
    function _defendCap(DataTypes.VFE storage vfe) private view returns (uint256) {
        return Math.min(vfe.params.deployEpochCap, Dollars.unwrap(vfe.eU) / 4);
    }

    /// @notice Mints depth from one currency's hub and pushes its balanced slice (P7).
    /// @dev Against an empty pool the whole mint stays parked; P7 never opens one.
    function hubToDepth(DataTypes.CoreStorage storage s, bytes32 ccy, uint256 amount) internal {
        DataTypes.VFE storage vfe = s.vfes[ccy];
        require(vfe.oR != 0, Errors.VARQ__NoRate());
        _drawHub(vfe, ccy, amount);

        uint256 dR = VARQ.issuance(vfe, amount);
        uint256 dF = VARQ.fiatMint(amount, vfe.oR);
        uint256 xR = vfe.xR;
        uint256 yF = Fiat.unwrap(vfe.yF);
        uint256 q;
        uint256 f;
        if (xR != 0 && yF != 0) {
            q = Math.min(dR, Math.mulDiv(dF, xR, yF));
            f = _balancedFiat(yF, q, xR);
        }

        vfe.sU = vfe.sU + Dollars.wrap(amount);
        vfe.sR = vfe.sR + dR;
        vfe.sF = vfe.sF + Fiat.wrap(dF);
        vfe.zR = vfe.zR + dR - q;
        vfe.zF = vfe.zF + Fiat.wrap(dF - f);
        vfe.xR = xR + q;
        vfe.yF = Fiat.wrap(yF + f);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     P8 - DepthToHub                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Pulls up to `r` USD of deployed depth back into the hub (P8, CM 5.3).
    /// @dev `balanced pull ∘ exercise-from-parked`, in that order and not the
    ///      other: the parked layer drains first because it sits one step from
    ///      USD, and the pool gives up nothing until parked R is exhausted.
    ///
    ///      The escrow row is `(-r, -r, 0, 0, +r | 0, 0)` - `S_U` and `S_R`
    ///      fall by `r`, `H_U` rises by it, `C_U` and `E_U` unchanged, so this
    ///      is a reclassification within the VFE and `M_U` never moves. The
    ///      fiat side is absent from that row and is not absent from the
    ///      mechanism: exercising R consumes commensurate fiat, which is what
    ///      keeps `P_R = S_F/S_R` still. A burn without it would reprice the
    ///      whole VFE.
    ///
    ///      NAV-neutral at every step, which is what makes it safe to invoke
    ///      mid-impairment: exercising `z` parked R consumes marks
    ///      `V_R(z) + V_F(z P_R) = z rho/D + z P_R/D = z` and yields exactly
    ///      `z` USD (CM 5.3, guard (a)).
    /// @param s The core's namespaced storage.
    /// @param ccy The currency whose depth is pulled.
    /// @param r The maximum USD to raise, 18d. Also the maximum R exercised,
    ///        since S_R's units are redeemable at par within S_U.
    /// @return executed The USD raised, capped at the live removal ceiling.
    function depthToHub(DataTypes.CoreStorage storage s, bytes32 ccy, uint256 r) internal returns (uint256 executed) {
        require(r != 0, Errors.AIRLOCK__ZeroAmount());

        DataTypes.VFE storage vfe = s.vfes[ccy];
        executed = _raisableUpTo(vfe, r);
        require(executed != 0, Errors.AIRLOCK__NothingRemovable(ccy));
        _pull(s, ccy, executed);
    }

    /// @notice Executes a P8 pull: moves `executed` USD from depth into the hub.
    /// @dev Takes an amount already proved drawable, and applies no cap of its
    ///      own.
    ///
    ///      Uncapped on purpose. The impairment ladder holds a cap it verified
    ///      itself, and `_realize` bounds `draws[i] <= caps[i]` twice - in the
    ///      proportional pass and again in the finisher - so re-quoting there
    ///      resolves to `draws[i]` by construction. That second quote was a
    ///      provable no-op, paid once per VFE on every loss mark, sqrt
    ///      included.
    function _pull(DataTypes.CoreStorage storage s, bytes32 ccy, uint256 executed) private {
        DataTypes.VFE storage vfe = s.vfes[ccy];
        uint256 sR = vfe.sR;
        uint256 pR = Math.mulDiv(Fiat.unwrap(vfe.sF), WAD, sR);

        // Step one, only if the parked layer cannot cover it: move a balanced
        // slice from the pool into the parked books. Supply-neutral - a
        // location move with no row of its own - and it preserves rho, hence
        // every mark that reads it.
        //
        // I6's before-image is taken here and nowhere else. The bound compares
        // the pool AFTER the slice against the reserve it needed BEFORE, and
        // this is the last point at which the pool still holds the before
        // state. A pull the parked layer covers leaves the pool untouched, so
        // it carries a zero before-image and the bound cannot bind.
        uint256 requiredR;
        if (vfe.zR < executed) {
            uint256 need = executed - vfe.zR;
            uint256 xR = vfe.xR;
            uint256 yF = Fiat.unwrap(vfe.yF);
            requiredR = VARQ.optimalR(xR, yF, pR, Fiat.unwrap(vfe.wF));

            uint256 f = _balancedFiat(yF, need, xR);
            vfe.xR = xR - need;
            vfe.yF = Fiat.wrap(yF - f);
            vfe.zR = vfe.zR + need;
            vfe.zF = vfe.zF + Fiat.wrap(f);
        }

        // Step two: exercise `executed` parked R against escrow at par, with its fiat
        // leg drawn from the parked books. Ceiled, so the fiat consumed is
        // never short of what the R redeemed is worth.
        uint256 fiatLeg = Math.mulDiv(executed, pR, WAD, Math.Rounding.Ceil);
        uint256 parkedFiat = Fiat.unwrap(vfe.zF);
        require(fiatLeg <= parkedFiat, Errors.AIRLOCK__InsufficientParkedFiat(ccy, fiatLeg, parkedFiat));

        vfe.zR = vfe.zR - executed;
        vfe.zF = Fiat.wrap(parkedFiat - fiatLeg);
        vfe.sR = sR - executed;
        vfe.sF = vfe.sF - Fiat.wrap(fiatLeg);

        // The row itself. E_U is untouched: the USD moves between buckets.
        vfe.sU = vfe.sU - Dollars.wrap(executed);
        vfe.hU = vfe.hU + Dollars.wrap(executed);

        Valuations.checkRemovalBound(s, ccy, requiredR);
    }
}
