// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Dollars, Fiat} from "src/utils/Money.sol";

/// @notice Enums and structs shared by more than one contract.
/// @dev Holds no logic and no state — type declarations only. May import
/// interface types for typed fields.
///
/// What belongs here: per-entity state records, parameter bundles, and swap
/// params — anything two or more contracts must agree on.
///
/// What does NOT belong here: a scratch struct that exists purely to dodge
/// stack-depth limits in one function. Those stay next to their consumer,
/// suffixed `...Locals` / `...Context` / `...Totals` / `...Params` / `...Quote`
/// / `...Snapshot` / `...State`.
///
/// Enum ordinals are load-bearing once stored calldata or an integrator depends
/// on them, so a superseded value is deprecated in place, never deleted:
/// `/// @notice DEPRECATED: <reason> — use <replacement> instead.`
///
/// Layout provenance: the types below transcribe the printed spec blocks
/// verbatim (vificore-tech-spec 3.7.4, 6.1, 6.2, 6.2.1) — printed-only, no
/// interpolated placements. Types the spec references but never prints
/// (Role, AdmissionParams, Roles, AYCPosition, PendingRelease,
/// OracleGateConfig, Status) carry prose-derived provisional shapes, each
/// flagged with the ticket that finalizes it. Money typing (Dollars / Fiat) is
/// the #16 adoption; the spec prints these fields as uint256 and absorbs the
/// refinement upstream.
library DataTypes {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Enums Definitions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The airlock's closed capital graph, one edge per move (spec 3.7.4).
    /// @dev Ordinals are load-bearing once an integrator indexes `Reallocated`;
    /// deprecate in place, never delete.
    enum Passage {
        FloatToHub,
        HubToFloat,
        HubToHeadroom,
        HubToDepth,
        DepthToHub
    }

    /// @notice Rotatable protocol roles: owner, curator, allocator, and guardian (spec 9.1).
    /// @dev Provisional (never printed; ordinals canonical once shipped);
    /// finalized with the role-wiring ticket (#39). Ordering mirrors `Roles`.
    enum Role {
        Owner,
        Curator,
        Allocator,
        Guardian
    }

    /// @notice VFE lifecycle state: Active | Terminated (rate-locked).
    /// @dev Provisional (never printed; ordinals canonical once shipped);
    /// finalized with the termination ticket (#54).
    enum Status {
        Active,
        Terminated
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Structs Definitions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Cooldown queue entry: rent-inactive but pool-active until tau
    /// elapses (spec 3.4).
    /// @dev Provisional shape (never printed); finalized with the Guarantor
    /// leave ticket (#44).
    struct PendingRelease {
        uint256 shares;
        uint64 releasableAt;
    }

    /// @notice The commitment lock over one book's liquidity (spec 3.4).
    struct GuarantorBook {
        /// @notice Committed shares S_G; the rent accumulator's denominator.
        uint256 sG;
        /// @notice Rent accumulator a_B: cumulative B_U per committed share.
        uint256 aB;
        /// @notice Committed shares per holder (g_i).
        mapping(address holder => uint256) gI;
        /// @notice Rent debt per holder (d_i); claimable_i = g_i * a_B - d_i.
        mapping(address holder => uint256) dI;
        /// @notice Cooldown queue per holder.
        mapping(address holder => PendingRelease[]) pending;
    }

    /// @notice Per-book parameters, fixed at listing (the Blue pattern, spec 2.3).
    struct BookConfig {
        /// @notice StableSwap amplification A_ss (default 1000).
        /// @dev The whitepaper's `A`, which is what the MSML reference model
        /// takes; the curve binds `Ann = A_ss * n^n`. NOT Curve's on-chain
        /// `amp`, which is `A * n^(n-1)` and 2x this at n = 2, nor a value read
        /// off a pool that scales `amp` by `A_PRECISION`. See `SSAMM.sol`.
        /// @dev Bounded at registration by genesis (#36), not here, for the
        /// reason `f_ss` below carries: a free input belongs guarded where it
        /// is supplied, and nothing in `src/` writes this field today. The
        /// bound is load-bearing, not stylistic. At zero `Ann` is zero and the
        /// book is bricked from listing rather than merely mispriced - every
        /// swap and every quote against it fails permanently, and the two
        /// solvers do not even fail alike: `computeD` panics `0x11` on
        /// `(Ann - 1) * D`, while `computeY` leaves through
        /// `SSAMM__CounterLegOutOfRange`, which names the symptom and not this
        /// cause. So the floor is 1, and 1 is a working value rather than a
        /// merely admissible one (`A_ss = 1` prices a balanced book exactly).
        /// The band above it is CM's `A_ss` range, deferred to the G-48
        /// addendum alongside `f_ss_max`.
        uint256 aSS;
        /// @notice Pool fee f_ss; may be zero; accrues to the book. // BPS
        /// @dev Bounded at registration by genesis , not here: a free
        /// input belongs guarded where it is supplied. The bound is
        /// load-bearing, not stylistic. At 10000 the fee consumes the whole
        /// payout and every trade returns zero; above it the skim underflows.
        /// The ceiling itself is CM's `f_ss_max`, deferred to the G-48
        /// addendum; 100 BPS is this PR's provisional figure, 20x the MSML
        /// reference default of 5 BPS, and is not a ratified value.
        uint256 fSS;
        /// @notice Guarantor cooldown tau (default 7d, min 1d).
        /// @dev Bounded on BOTH sides at registration by genesis
        uint64 tau;
    }

    /// @notice One stable book per (currency, wrapper); the wrapper key is the
    /// book's identity (spec 3.3, 7.1.1).
    struct WrapperBook {
        /// @notice Synthetic leg; a location within wF. // 18d
        Fiat xSynF;
        /// @notice rwa leg; user property, absent from every backing computation (I8). // 18d
        Fiat yRwaF;
        /// @notice The commitment lock over this book's liquidity.
        GuarantorBook guarantor;
        /// @notice Registration-fixed book parameters; immutable after listing.
        BookConfig cfg;
        /// @notice Shares in cooldown: rent-inactive, still pool-active, so
        /// they belong in the share price's denominator alongside `sG`.
        /// @dev A running aggregate because `guarantor.pending` is per-holder
        /// and not enumerable. Appended HERE rather than inside `GuarantorBook`
        /// on purpose: that struct inlines into this one, so a field added to
        /// its end would shift `cfg` off the offset spec 6.5 publishes and the
        /// layout snapshot pins. Written by the cooldown branch (#44); zero
        /// until it lands, which leaves the denominator equal to `sG`.
        uint256 pendingShares;
        /// @notice Wrapper-native to 18d scale, fixed from `decimals()` at
        /// registration (#36).
        uint256 rwaScale;
    }

    /// @notice Initial guard values for a currency's OracleGate (spec 3.7.1);
    /// the guard's own state lives in the gate.
    /// @dev Provisional shape (never printed); finalized with the OracleGate
    /// ticket (#40). Ordered so the two uint64 bounds pack into one slot.
    /// @dev **The handoff to the gate does not exist yet.** `IOracleGate`
    /// carries only `poke()`, so registration stores these values and passes
    /// none of them on; `b`, `m`, and `tauO` are read by nothing until #40
    /// lands the seeding call. `tauStale` is the exception and is live: Core
    /// reads it in `VARQ.issuance`, and genesis bounds it for that reason.
    struct OracleGateConfig {
        /// @notice Per-print deviation bound b. // 1e18-scaled
        uint256 b;
        /// @notice Windowed cumulative movement bound m. // 1e18-scaled
        uint256 m;
        /// @notice Publication-age bound tau_o.
        uint64 tauO;
        /// @notice Staleness threshold tau_stale; past it lambda degrades to 1.
        /// @dev Exception: Core owns this threshold even though the other
        ///      values seed the OracleGate at registration.
        uint64 tauStale;
    }

    /// @notice Currency-level immutables, written once at registerCurrency
    /// (spec 7.1).
    struct RegistrationConfig {
        /// @notice Issuer address; the genesis Guarantor.
        address issuer;
        /// @notice Issuer premium rate I_R; the genesis pool opens at rho = I_R. // 1e18-scaled
        uint256 iR;
        /// @notice Registration-fixed OracleGate that accepts this currency's
        /// oracle prints before Core stores them.
        address oracleGate;
        /// @notice Initial guard values handed to the currency's OracleGate.
        OracleGateConfig gateConfig;
        /// @notice The currency's ERC20Proxy address (CREATE2 on currencyId).
        address fiatProxy;
        /// @notice Swap-fee snapshot at registration: gamma, and the alpha
        /// share of it (beta = 1 - alpha). // BPS
        uint256 gamma;
        uint256 alphaShare;
    }

    /// @notice Per-currency runtime parameters, Curator-tunable within the
    /// G-48 ranges (spec 9.2, 9.8); genesis-valued by registerCurrency.
    /// @dev Printed as `VFE.params` in spec 6.2 and stored there as the VFE's
    /// tail field rather than at the printed position; the reason travels with
    /// the field, not the type. #39/#48 own its writers and governance ranges.
    struct CurrencyParams {
        /// @notice Reserve-ratio ceiling RR_max; vent fires iff RR > RR_max. // 1e18-scaled
        uint256 rrMax;
        /// @notice Funding-curve exponent n (lambda = FR^n; default 1).
        /// @dev Pinned to 1 at registration until #49 lands the general curve.
        uint256 fundingN;
        /// @notice Per-defend-window deploy cap: the headroom the Allocator may
        /// commit, by any route. // 18d
        /// @dev Bounds `allocatorDefendedAmountInWindow` over
        /// `ALLOCATOR_DEFEND_WINDOW_LENGTH`. Curator escalations do not accrue.
        /// Charged on `Delta C_U`, so P7's devaluation shortfall consumes it
        /// alongside P6 rather than composing around it. Clamped at use time by
        /// spec 9.8's ceiling of 25% of the VFE's `E_U`. The name is the spec's
        /// and stays (ViFiLabs/protocol_design_docs@dba4e38).
        uint256 deployEpochCap;
    }

    /// @notice Atomic currency-genesis inputs (spec 7.1 and 7.1.1).
    /// @dev The opening oracle rate is read from `oracleGate`, the wrapper token
    /// is the address encoded by `wrapper`, and #46 owns the admission delay's
    /// pending row. None is accepted as a second caller-supplied value.
    struct RegistrationParams {
        /// @notice Supplied versioned currency id; must not be address-shaped.
        bytes32 ccy;
        /// @notice Address-shaped key of the one wrapper listed at birth.
        bytes32 wrapper;
        /// @notice Genesis Guarantor; the Issuer leg itself lands with #50.
        address issuer;
        /// @notice Predeployed ERC20Proxy for this currency.
        address fiatProxy;
        /// @notice Registration-fixed gate polled for the opening rate.
        address oracleGate;
        /// @notice Initial gate thresholds retained by Core.
        OracleGateConfig gateConfig;
        /// @notice Parallel premium I_R. // 1e18-scaled
        uint256 iR;
        /// @notice Vault provision reserved as the headroom (`C_U`) buffer. // 1e18-scaled fraction
        uint256 zeta;
        /// @notice Vault provision Delta_gen. // 18d
        uint256 uVifi;
        /// @notice Issuer provision, required to be zero until #50 lands. // 18d
        uint256 uUser;
        /// @notice vpAMM swap fee. // BPS
        uint256 gamma;
        /// @notice Alpha share of the swap fee. // BPS
        uint256 alphaShare;
        /// @notice Stable-book amplification.
        uint256 aSS;
        /// @notice Stable-book fee. // BPS
        uint256 fSS;
        /// @notice Guarantor cooldown.
        uint64 tau;
        /// @notice Initial Curator-tunable currency parameters.
        CurrencyParams params;
    }

    /// @notice One move across the airlock's closed capital graph (spec 3.7.4).
    struct Reallocation {
        Passage passage;
        bytes32 ccy;
        uint256 amount;
    }

    /// @notice Role addresses: owner timelock, curator, allocator, guardian
    /// (spec 6.1).
    /// @dev Provisional shape (never printed); finalized with the role-wiring
    /// ticket (#39).
    struct Roles {
        address owner;
        address curator;
        address allocator;
        address guardian;
    }

    /// @notice Curator-fixed adapter parameters supplied at admission (spec 2.4, 7.4).
    /// @dev Provisional shape (never printed); finalized with the adapter
    /// interface (#42) and timelock modifier classes (#46). The stored row is
    /// `AYCPosition`, which additionally carries the live balance.
    struct AdmissionParams {
        /// @notice Exposure cap: principal at deployment, in USDC's 6 decimals. // 6d
        /// @dev **Curator: this bounds PRINCIPAL, not live valuation, and it is
        /// 6d rather than the ledger's 18d.** It is the size of the position
        /// the protocol chose to put at risk, quoted in the asset that
        /// position is denominated in. It is deliberately not a ceiling on
        /// what the adapter later reports: an AYC's value grows monotonically
        /// by construction, so a healthy position passes any fixed cap on
        /// valuation with certainty, and clamping there would confiscate the
        /// yield the position exists to earn.
        ///
        /// Enforced by whatever deploys principal into the position, which is
        /// unbuilt - the same posture as `staleness` and `harvestCadence`
        /// beside it, admission-fixed and awaiting their enforcer; it also
        /// bounds the FIRST mark of a fresh position, the one reading with no
        /// book to rate against (`Airlock._gainAllowance`). `uint256` rather
        /// than `Dollars` because the type would assert the 18d ledger scale
        /// this field does not carry.
        uint256 exposureCap;
        /// @notice Valuation haircut. // BPS
        uint256 haircut;
        /// @notice Publisher-trust band: the per-second growth rate of the
        ///         reported valuation the mark trusts; see `AYCPosition`. // 1e18-scaled
        uint256 trustBand;
        /// @notice Staleness posture for the adapter's valuation.
        uint64 staleness;
        /// @notice Harvest cadence.
        uint64 harvestCadence;
        /// @notice Timelock stamp consumed by `afterTimelock`.
        uint256 validAt;
    }

    /// @notice One adapter's position row: balance plus the Curator-fixed
    /// admission parameters (spec 2.4; Aave-style stewardship).
    /// @dev Provisional shape (never printed); finalized with the adapter
    /// interface ticket (#42). Ordered so the two uint64 cadence fields pack.
    /// The admission calldata bundle is `AdmissionParams`.
    struct AYCPosition {
        /// @notice Booked position balance. // 18d
        Dollars balance;
        /// @notice Exposure cap: principal at deployment; see `AdmissionParams`. // 6d
        /// @dev Serves twice, deliberately: non-zero is what `isAdmitted` reads,
        /// and the value is the principal bound the deploy path owes. It does
        /// NOT clamp `custodyValuation` - see `AdmissionParams` for why a cap
        /// on live valuation confiscates yield. Note it sits beside `balance`,
        /// which IS 18d: different units in adjacent slots, because they answer
        /// to different sides of the boundary.
        uint256 exposureCap;
        /// @notice Valuation haircut. // BPS
        uint256 haircut;
        /// @notice Publisher-trust band: the growth rate of the reported
        ///         valuation the protocol trusts, per second. // 1e18-scaled
        /// @dev Read by the mark's gain allowance (`Airlock._gainAllowance`):
        /// a gain books no faster than `booked * trustBand * elapsed`. Aave's
        /// CAPO adapters bound yield-bearing collateral the same way - a rate
        /// ceiling on the reported ratio, never a level ceiling - because the
        /// honest quantity at the level grows without bound while the honest
        /// rate is small and stable. Its compiled range is #48's ruling.
        uint256 trustBand;
        /// @notice Staleness posture for the adapter's valuation.
        uint64 staleness;
        /// @notice Harvest cadence.
        uint64 harvestCadence;
        /// @notice When the mark last advanced this book; the gain allowance's
        ///         clock. Zero until the first mark.
        uint64 lastMarkAt;
    }

    /// @notice One ledger per (logicalCurrency, version); all amounts
    /// 18-decimal fixed point (spec 6.2, transcribed verbatim).
    /// @dev cU = sU - sR and k = xR * yF are derived, never stored.
    struct VFE {
        /// @notice USD supply (CM 1). // 18d
        Dollars sU;
        /// @notice Redemption-token supply. // 18d, R units
        uint256 sR;
        /// @notice Fiat supply. // 18d
        Fiat sF;
        /// @notice vpAMM redemption-token reserve. // 18d, R units
        uint256 xR;
        /// @notice vpAMM fiat reserve. // 18d
        Fiat yF;
        /// @notice Circulating fiat, the aggregate over the modality leaves (I9). // 18d
        Fiat wF;
        /// @notice Tokenized leaf: the ERC-6909 table's total for this id (I10). // 18d
        Fiat wTknF;
        /// @notice Parked fiat book. // 18d
        Fiat zF;
        /// @notice Parked R book; fills on fiat-bound P7 deploys, drains on P8. // 18d, R units
        uint256 zR;
        /// @notice Escrowed USD, gross; stored aggregate of the four-term escrow (I1). // 18d
        Dollars eU;
        /// @notice Alpha-share fee bucket. // 18d
        Dollars qU;
        /// @notice Beta-share rent bucket; the Guarantor claim. // 18d
        Dollars bU;
        /// @notice Hub (airlock) bucket. // 18d
        Dollars hU;
        /// @notice L-book supply; NAV_LP and NAV_L are derived on read. // 18d, L units
        uint256 sL;
        /// @notice Last accepted oracle rate. // 1e18-scaled
        uint256 oR;
        /// @notice Acceptance time; the staleness input for the lambda degrade.
        uint64 oRTimestamp;
        /// @notice One stable book per listed wrapper (CM 5.7, multi-wrapper form).
        mapping(bytes32 wrapper => WrapperBook) books;
        /// @notice Registration-time currency-level immutables.
        RegistrationConfig config;
        /// @notice Active | Terminated (rate-locked).
        Status status;
        /// @notice Set once at termination. // 1e18-scaled
        uint256 lockedRate;
        /// @notice Exit-depth floor breach timestamp; 0 = none.
        uint64 thetaBreachedAt;
        /// @notice Book-entry leaf of the circulating supply: the sum of every
        /// wrapper book's synthetic leg, `sum_w X^syn_F(w)` (CM 5.7). Held as a
        /// running total because `books` is not enumerable, and paired with
        /// `wTknF` by I9: `wF == wTknF + xSynF`. Appended, so no offset the
        /// published 6.5 layout names moves. // 18d
        Fiat xSynF;
        /// @notice Curator-tunable runtime parameters (spec 6.2.1, 9.2).
        /// @dev Spec 6.2 prints this between `config` and `status`. It is
        /// appended instead, and the divergence is deliberate: three in-repo
        /// rules hold this layout append-only (AGENTS 2, `ViFiCoreStorage`,
        /// `CoreSlots`), the published offsets are a compatibility surface
        /// `CoreSlots` and `ViFiLens` already derive from, and the printed
        /// position would move `status`, `lockedRate`, `thetaBreachedAt`, and
        /// `xSynF` under both. The order divergence is filed upstream rather
        /// than resolved by breaking readers here (review of #140).
        CurrencyParams params;
        /// @notice HubToHeadroom the Allocator has spent in the current defend
        /// window; the Curator path never writes it. // 18d
        uint192 allocatorDefendedAmountInWindow;
        /// @notice When the live defend window opened; zero when none is open.
        /// @dev A start, not a calendar index. An index rolls over on a fixed
        /// boundary, so a defend just before one and another just after admit
        /// twice the cap within a single window's length. The start is stamped
        /// at a window's FIRST spend and never re-stamped, so the deadline
        /// cannot slide forward with each move.
        uint64 allocatorDefendWindowStart;
    }

    /// @notice ViFiCore's persistent state, rooted at the published ERC-7201
    /// namespace (spec 6.1 + 6.5, transcribed verbatim). Inherited v4 bases
    /// keep their own sequential slots; the two regimes coexist by
    /// construction.
    /// @custom:storage-location erc7201:vifi.core.main
    struct CoreStorage {
        /// @notice Allocatable USDC float. // 18d
        Dollars aU;
        /// @notice Manager treasury bucket (G-50); zero in the active configuration. // 18d
        Dollars tU;
        /// @notice Per-currency ledgers; currencyId = keccak256(logicalCurrencyId, version).
        mapping(bytes32 currencyId => VFE) vfes;
        /// @notice Append-only registry of every currency id ever registered.
        /// @dev Never compacted, including after termination: `nav()` must
        /// enumerate the complete lifetime registry in O(currencies). Placed
        /// here, not appended, to hold the field order spec 6.5 publishes: the
        /// layout is a read surface third parties derive offsets from, so it
        /// is fixed at the position the field is introduced.
        bytes32[] currencyIds;
        /// @notice Adapter positions (spec 2.4).
        mapping(address adapter => AYCPosition) ayc;
        /// @notice Role addresses.
        Roles roles;
        /// @notice Append-only registry of every admitted AYC adapter.
        /// @dev PROVISIONAL - the first join between the core and the adapters,
        /// added with #42 because no other issue introduced one and I7 cannot
        /// enumerate a mapping. How adapters are registered is an open decision
        /// on #81, which weighs this array against a caller-supplied list and
        /// against a running aggregate that would need no enumeration at all.
        /// If either wins, this field is the thing that changes. Appended, so
        /// the offsets spec 6.5 publishes are unmoved either way.
        ///
        /// Never compacted, matching `currencyIds`: a de-admitted adapter that
        /// still holds value must stay in the custody sum, so removal is a
        /// position question, not a registry one.
        address[] adapters;
    }
}
