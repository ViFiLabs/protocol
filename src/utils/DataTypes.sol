// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {FT} from "src/tokens/FT.sol";
import {RT} from "src/tokens/RT.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";

library DataTypes {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         AYC types                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev How a venue read ends: a trusted value, an answer with a stale or future price time,
    /// or no answer.
    enum VenueState {
        Trusted,
        Stale,
        Unreadable
    }

    struct AdmissionParams {
        uint256 exposureCap; // Remaining principal, USDC 6 decimals.
        uint256 maxGainBps; // Maximum admitted gain over principal, bps.
        uint256 maxAge; // Maximum price age, seconds.
        uint256 freezeWindow; // How long a silent venue closes the vault's price doors, seconds.
    }

    /// @dev The exposure-cap ramp, fixed at construction. Each bound is a share of AUM when the cap is written.
    struct RampParams {
        uint256 initialBps; // Largest cap at listing, bps.
        uint256 stepBps; // Largest raise in one step, bps.
        uint256 ceilingBps; // Largest cap, bps.
        uint256 window; // Shortest time between two raises, seconds.
    }

    struct AycRegistry {
        address[] venues;
        mapping(address venue => bool listed) listed;
        mapping(address venue => AdmissionParams params) params;
        mapping(address venue => uint256 since) silentSince; // First mark that saw it silent.
        RampParams ramp;
        mapping(address venue => uint256 raisedAt) capRaisedAt; // Listing or last cap raise.
        bool exemptionSpent; // The first listing in the core's life skips the ramp, once.
        mapping(address venue => bool closed) closed; // A step to zero closed it until it is delisted.
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Oracle types                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The one approved Reclaim proof request for a currency: the verifier, the URL prefix,
    ///         and the hash of the exact request JSON. The Curator binds it and may replace it.
    /// @dev A trust anchor, not policy: it decides what the gate measures, not how tightly.
    struct RateProofRequestParams {
        address verifier; // Reclaim verifier the proof must pass.
        string trustedUrlPrefix; // HTTPS prefix the proof's request URL must start with.
        bytes32 parametersHash; // keccak256 of the exact request JSON the proof must sign.
    }

    /// @notice The latest proven print for one currency, as OracleZk published it.
    /// @dev Proven origin only. The gate may still reject it; never price off it directly.
    struct OraclePrint {
        uint128 rate; // Fiat per USD, 18 decimals.
        uint64 publishedAt; // Signed observation time, Unix seconds.
    }

    /// @notice The Curator-tunable guard for one currency.
    /// @dev Each value moves only inside the gate's compiled bounds, and tauStale must exceed tauO.
    struct OracleGuardParams {
        uint64 bandBps; // Maximum move of one print against the accepted rate, bps.
        uint64 moveBudgetBps; // Maximum sum of absolute moves per window, bps.
        uint64 tauO; // Maximum age of a print's observation, seconds.
        uint64 tauM; // Length of the fixed move window, seconds.
        uint64 tauStale; // Maximum age of the last acceptance before lambda = 1, seconds.
    }

    /// @notice Everything the gate keeps for one currency: its guard, its anchor, and its window.
    /// @dev A zero acceptedRate means the currency is not registered.
    struct OracleGateState {
        OracleGuardParams guard;
        uint128 acceptedRate; // Fiat per USD, 18 decimals.
        uint64 acceptedAt; // Last acceptance, Unix seconds; registration starts this clock.
        uint64 acceptedPublishedAt; // Signed time behind acceptedRate; zero at genesis.
        uint64 windowEnd; // End of the current move window, Unix seconds.
        uint64 moveAccumBps; // Absolute moves spent in the current window, bps, rounded up.
    }

    /// @notice Why the gate kept its last accepted rate instead of the latest print.
    enum RejectReason {
        NONE,
        NO_PRINT,
        ALREADY_ACCEPTED,
        STALE_PUBLICATION,
        DEVIATION,
        MOVE_BUDGET
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Termination types                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice One currency's theta breach clock, packed into one slot.
    /// @dev `ThetaClockLib` moves it. All times are Unix seconds.
    struct ThetaClock {
        uint40 breachedAt; // Start of the open breach record; zero means no record.
        uint40 since; // Start of the current stretch: below the floor if `below`, else a recovery.
        uint40 heldSince; // Start of the recovery that the current stretch below interrupted.
        uint40 belowFor; // Seconds below the floor in the stretches that ended, paused time included.
        uint40 pausedFor; // Paused seconds inside stretches below the floor.
        uint40 pauseStartedAt; // Start of a pause not yet settled against the stretch below; zero = none.
        bool below; // True while theta is below the floor.
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        OTC desk types                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice One currency's OTC desk state: the Allocator's premium limit and the Curator's floors
    struct OtcState {
        uint128 premiumLimit; // fiat per USD, WAD, over the oracle rate; zero means the desk does not fill
        uint128 floorZF; // share of the parked FT book at genesis a forward fill may not sell below, WAD
        uint128 floorZR; // share of the parked redemption book at genesis, WAD; recorded but never binds
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Termination types                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Where a currency stands on its theta breach clock, as the clock's sync reports it
    enum ThetaOutcome {
        Sound, // theta is at or above the floor; any breach on record was cleared
        Checkpointed, // a new breach was recorded and the grace window started
        Curing, // a recorded breach is still inside its grace window
        Closed // the grace window passed; enforceTermination terminates the currency on this outcome
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Registry types                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice One currency's full registry entry.
    /// @dev provision/premium/buffer are registration parameters (Delta^gen_U, I_R, zeta),
    /// and `genesisOr` is the fourth: the `O_R` the construction was actually built at.
    /// Genesis is a moment, not a formula evaluated whenever someone asks — `createCurrency`
    /// mints the Issuer's `W_F` at the rate it read, and nothing afterwards can change how
    /// many tokens that is. Recomputing `W_F` from a LIVE rate in `ViFiFactory.seedAmounts`
    /// would pull the wrong number in both directions: a risen rate asks for more than the core
    /// kept, a fallen one seeds short and strands the difference on the core with no second
    /// call able to place it. Storing the rate rather than `W_F` keeps the WHOLE genesis
    /// reconstructible from one entry instead of pinning one leg of it.
    /// @dev RECORDING THE GENESIS INPUTS IS NOT BOOKING DEFINITION 10'S LEDGER. `W_F`, `Z_F`
    /// and `C_U` are still derived on demand rather than stored; the four fields above are the
    /// registration parameters they are derived FROM.
    /// @dev `ssammKey` is a v4 `PoolKey`, not a pool ADDRESS: the ssAMM is a Uniswap v4
    /// pool priced by the ssAMM hook, which has no per-pool contract and no LP token.
    /// The G-book claim is the hook's `shares` row rather than an LP balance.
    /// @dev The whole key rather than its `PoolId`, mirroring `vpammKey`. A `PoolId` is a
    /// hash, so an entry holding only the id can neither be checked at registration nor be
    /// used to call the hook, which takes the key — and the hook's ledger is where `S_G`
    /// lives. The id is derived where it is wanted.
    /// @dev The domain name `Currency` collides with v4-core's own `Currency` (a wrapped-address
    /// type this file already used for pool leg addresses), so that import is aliased to
    /// `V4Currency` throughout and this struct keeps the domain name.
    /// @dev `gamma` and `alphaBps` are registration parameters like the three above them, and
    /// canon's fee is exactly two numbers: ONE rate `gamma` and ONE share `alpha`, with
    /// `alpha + beta = 1` (`core-maths.md:107`). `beta` is DERIVED rather than stored for that
    /// reason — a second field could disagree with the first, and the identity canon states is
    /// the thing that must not be storable in a broken state. `_splitFee` takes the complement.
    /// @dev THEY ARE NOT VENUE FEES, AND THE DISTINCTION IS THE WHOLE POINT. `alpha`/`beta` names
    /// two CLAIMANTS of one protocol-level fee — the vault and the Guarantor (Proposition 9,
    /// `:671`) — not a rate each pool charges. The factory refuses both downstream AMM fees
    /// outright (`ssAMMFeeUnsupported`, `vpAMMFeeUnsupported`), measured reasons in its own
    /// docblocks.
    /// @dev The last SIX fields are the CORE's to write, not registration parameters the
    /// factory supplies: `registerCurrency` overwrites whatever arrives in them. `sU`
    /// is `S_U`, the dollars escrowed against this currency's live redemption claims; `zF`
    /// and `zR` are canon's parked books `(Z_F, Z_R)` — the fiat and redemption tokens the
    /// protocol holds outside the pool (`core-maths.md:87`); `hU` is canon's HUB, below.
    /// @dev `hU` IS PER-VFE, NOT A SINGLETON, and the placement is canon's rather than a
    /// convenience. `NAV_LP = Q_U + C_U + H_U + V_P + V_F(Z_F) + V_R(Z_R)`
    /// (`core-maths.md:661`) puts `H_U` inside each VFE's own `NAV_LP`, hence inside its
    /// `E_U` — the float `aU` is the one bucket that sits outside every VFE. A singleton
    /// hub would make canon's `H_U -> C_U` deploy (P6) and `H_U <-> XYZ` depth passages
    /// (P7/P8) unable to say WHICH currency's headroom or pool they were funding.
    /// @dev It is USDC 6 dp, the same domain as `sU` and `aU`, and NOT the WAD the parked
    /// books carry: the hub holds dollars, not fiat or redemption tokens, so it is marked
    /// at par and enters `navL()` without passing through `D`.
    /// @dev THERE IS NO `cU` FIELD BESIDE IT AND THAT IS DELIBERATE. Canon's fourth USD
    /// bucket `C_U` is the derived over-collateralization `S_U - S_R` (`core-maths.md:72`),
    /// not a ledger — the four-term escrow is `E_U = S_U + Q_U + B_U + H_U` and `C_U` is
    /// outside it. It is read through the lens's `cU(id)`, and the reasoning is in `CoreLib.headroom`.
    /// @dev `qU` AND `bU` ARE STORED WHERE `C_U` IS DERIVED, AND THAT ASYMMETRY IS THE CORRECT
    /// ONE RATHER THAN AN INCONSISTENCY. `C_U` has an identity to fall out of: it is `S_U - S_R`
    /// by definition (`:149`), two supplies this contract already keeps, so a stored copy would
    /// be a fifth ledger with four places to drift from the subtraction. Fee income has no such
    /// identity — nothing in `S_U`, `S_R`, `S_F` or the parked books determines how much
    /// `gamma` has been collected or how it was split — so `Q_U` and `B_U` can only be BOOKED.
    /// They are three of the four escrow terms' worth of state (`E_U = S_U + Q_U + B_U + H_U`,
    /// `:147`) precisely because canon lists them there and lists `C_U` after the bar in
    /// Theorem 1 (`:596`).
    /// @dev AND THEY DO NOT BELONG TO THE SAME CLAIMANT, WHICH IS WHY `navL()` TAKES ONE AND NOT
    /// THE OTHER. `Q_U` is "the vault's alpha-share of swap fees — the LPs' income" (`:89`) and
    /// sits inside `NAV_LP` (`:661`); `B_U` is "the beta-share as rent owed to wrapper-side LPs"
    /// (`:89`), Proposition 9's separate claimant `pi_U` (`:671`), and `:686` is blunt that
    /// "`B_U` accrues only to `S_G`". Adjacency in this struct is the only thing they share.
    /// Both are USDC 6 dp, the domain `sU`, `hU` and `aU` live in.
    /// @dev THE ENTRY KEEPS NO HANDLE ON ITS POSITION, BECAUSE NONE IS NEEDED (D109). The
    /// position's v4 key is `(vpammKey.toId(), address(this), fullRange, bytes32(0))`. This
    /// contract owns it inside the PoolManager directly, so `vpammKey` alone names it.
    /// @dev They are ledgers RATHER THAN BALANCE READS on purpose. `navL()` marks both
    /// parked books straight off `zF` and `zR` (see `_marks`), the same way it marks
    /// positions out of the PoolManager's own accounting: `ft.balanceOf(address(this))`
    /// would let anyone inflate the vault's reported assets by sending the core tokens it
    /// never minted.
    /// @dev The cost of that choice is that WHATEVER MOVES EITHER PARKED BOOK MUST MOVE ITS
    /// LEDGER, or every mark taken off it goes stale. FIVE things move them today —
    /// `registerCurrency`, `expansion`, the two depth passages `addDepth`/`removeDepth`
    /// (canon's P7/P8), which route through the parked books precisely because canon's
    /// routing discipline (`core-maths.md:377`) admits no other door to the pool, and
    /// `terminate`, which is P8's unbounded sibling and routes the same way — and a sixth
    /// must add its own line here.
    /// @dev `terminated` AND `lockedD` ARE APPENDED, never inserted, per AGENTS.md section 2 —
    /// and `registerCurrency` zeroes both for `qU`/`bU`'s reason: a newborn currency arriving
    /// with a rate already locked, or already closed, is a factory literal the core must not
    /// trust. `terminate` is the ONLY writer of either.
    /// @dev `lockedD` IS `D`, NOT THE ORACLE PRINT, AND THAT IS AN INTERPRETATION OF TERSE
    /// PROSE AGAINST AN EXPLICIT EQUATION rather than a quotation. Canon's section 10 prose says only
    /// that "the vFiat rate is **locked** ... the last accepted rate" (`core-maths.md:848`),
    /// which reads like `O_R`; but the quantity the lock has to serve is Definition 4's user
    /// claim `V_F(W_F) = W_F/D` with `D = P_R + rho` (`:170`), and Theorem 2's Step 2 settles
    /// exactly that claim "at the **locked** rate against escrowed USD" (`:862`). `O_R` would
    /// not do: it is the oracle's view of the street rate and appears in no valuation function.
    /// @dev IT IS NOT SNAPSHOTTED BECAUSE `terminate` MAKES `D` UNREADABLE — MEASURED, IT DOES
    /// NOT. Both legs are rate-preserving: `modifyLiquidity` never touches `slot0`, so `rho`
    /// comes out bit-identical off an emptied pool, and the exercise burns `r` R against exactly
    /// `r P_R` F, so `(S_F - r P_R)/(S_R - r) = P_R` (Proposition 5). `dMark(id)` therefore reads
    /// the SAME number the instant after termination as before it, and
    /// `Termination.t.sol:test_terminate_locksARateThatSurvivesTheCallUnchanged` pins that.
    /// @dev IT IS SNAPSHOTTED FOR WHAT COMES AFTER. `pR(id)` divides by `rt.totalSupply()` and
    /// `V_F` divides by `D`; the payout rows drain both supplies toward zero as holders collect,
    /// so the last claim would have no rate left to settle at. And canon wants the stronger
    /// property anyway — "the locked `V_F(W_F)` protects users even under total wrapper failure"
    /// (`:848`) — which only a fixed rate gives: every holder is paid at the rate that stood at
    /// termination, whatever the collections before theirs did to the live one.
    /// @dev TWO THINGS READ IT, BOTH IN `TerminationLib`, AND BOTH DIVIDE BY IT. `terminate` sizes
    /// the escrow it leaves standing as the user claim `ceil(W_F / lockedD)`, and `claimFiat` pays
    /// each holder `d_F / lockedD`. Nothing else can: the touch cancels the parked R, so the live
    /// `P_R` and `D` stop existing the instant this is written, and this field is the only rate
    /// a closed currency has left.
    /// @dev `varqKey` IS APPENDED LAST (D107). It names the fee-0, liquidity-free USDC/FT pool
    /// whose `VARQHook` runs `expansion` or `contraction` on every swap, so a router can find
    /// hop one in the registry. No swap path in this contract reads it.
    struct Currency {
        FT ft;
        RT rt;
        IRateSource rateSource;
        PoolKey vpammKey;
        bool ftIsCurrency0;
        PoolKey ssammKey;
        address rwaFiat;
        address issuer;
        uint256 provision;
        uint256 premium;
        uint256 buffer;
        uint256 gamma; // the fee rate, WAD
        uint256 alphaBps; // alpha, the vault's share of it, bps; beta = 1 - alpha is derived
        uint256 genesisOr;
        uint256 sU; // S_U, escrowed dollars behind this currency's claims, USDC 6 dp
        uint256 zF; // Z_F, the parked fiat book, WAD
        uint256 zR; // Z_R, the parked redemption book, WAD
        uint256 hU; // H_U, hub USD — allocated to this VFE, not yet deployed, USDC 6 dp
        uint256 qU; // Q_U, the alpha-share of fees — the vault LPs' income, USDC 6 dp
        uint256 bU; // B_U, the beta-share as rent owed to the Guarantor, USDC 6 dp
        bool terminated; // the termination touch has run on this entry; the venue is closed
        uint256 lockedD; // the terminal rate-lock, `D = P_R + rho` at that moment, WAD
        PoolKey varqKey; // the VARQ pool, USDC against this FT, priced by its `VARQHook`
        uint256 xR; // X_R, the RT the core has settled into the vpAMM net of what it took back, WAD
    }
}
