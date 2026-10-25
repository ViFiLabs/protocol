// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The core's event surface, and the whole of it. AGENTS.md section 11 admits ONE
/// declaration site for every first-party event under `src/` — `tooling/check_event_surface.py`
/// enforces it in pre-commit and both build gates — so this file exists to be that site for
/// `MetaVifi`, the POC's core. It carries no functions: the core is a concrete, constructor-
/// configured contract with no second implementation, so an ABI interface would be a copy to
/// keep in step rather than a contract between two parties. The oracle pair (`OracleGate`,
/// `OracleZk`) declares its events here too, under their own banner, for the same one-site rule.
interface IMetaVifi {
    /**
     * @notice Records a venue's admission and fixed risk row.
     * @param  adapter The admitted synchronous USDC adapter.
     * @param  params  The principal cap [USDC 6d], gain ceiling [bps], fixed maximum price age
     *                 [seconds, 1 day..30 days], and freeze window [seconds, 0..pauseMax].
     */
    event AdapterListed(address indexed adapter, DataTypes.AdmissionParams params);

    /**
     * @notice Records the removal of a fully unwound venue from the registry.
     * @param  adapter The delisted adapter.
     */
    event AdapterDelisted(address indexed adapter);

    /**
     * @notice Records one step of a venue's exposure cap.
     * @param  adapter The listed adapter.
     * @param  newCap  The new principal cap [USDC 6d].
     */
    event AdapterCapStepped(address indexed adapter, uint256 newCap);

    /**
     * @notice Reports an unreadable or stale venue during marking, or an unreadable venue during funding.
     * @param  adapter The unreadable or stale venue.
     * @param  heldValue The unchanged recognition watermark used as fallback [USDC 6d].
     */
    event AdapterUnreadable(address indexed adapter, uint256 heldValue);

    /**
     * @notice Reports that a trusted venue's price is old.
     * @dev Emitted by every mark while `age` is at least 70% of `maxAge` and no greater than
     *      `maxAge`. Past `maxAge`, the venue is silent and `AdapterUnreadable` is emitted instead.
     * @param  adapter The trusted venue.
     * @param  age The price age in seconds.
     * @param  maxAge The venue's maximum trusted price age in seconds.
     */
    event AdapterPriceAging(address indexed adapter, uint256 age, uint256 maxAge);

    /// @notice One currency's OTC routing state: the Allocator's premium limit and the two
    ///         parked-book floor dials the Curator sets.
    /// @dev    Three fields, one family. The effective FMR is `O_R + premiumLimit` and is both the
    ///         routing reference and the fill price, so storing the premium rather than a rate
    ///         keeps it tracking the oracle. The floors are fractions of each book's own genesis
    ///         level (`floor x genesis`), measured there rather than against the fill-time book.
    struct OtcState {
        uint128 premiumLimit; // fiat per USD, WAD, above O_R; zero means no facility
        uint128 floorZF; // fraction of genesis Z_F the forward may not sell below, WAD
        uint128 floorZR; // fraction of genesis Z_R, WAD; genesis Z_R = 0 and no fill moves Z_R, so it cannot bind
    }

    /**
     * @notice Announces the Allocator's OTC premium limit for one currency.
     * @dev    Strictly positive: the hard limit canon pins (`otc.md` section 5.1). The effective
     *         FMR is `O_R + premiumLimit`, so the derived rate tracks the oracle instead of
     *         drifting stale.
     * @param  ccy          The VFE, as `keccak256(bytes(currencyName))`.
     * @param  premiumLimit The premium over `O_R`, fiat per USD WAD, the same unit as `I_R`.
     */
    event OtcPremiumLimitSet(bytes32 indexed ccy, uint256 premiumLimit);

    /**
     * @notice Announces the Curator's parked-book floors for one currency.
     * @dev    Each floor is a fraction of its own book's genesis level, and bounds only a fill
     *         that drains that book (`otc.md` section 5.3). A forward fill sells `Z_F`, so it
     *         may not take `Z_F` below `floorZF x genesis Z_F`, and does not route once `Z_F` is
     *         at or under it. A reverse fill only raises `Z_F`, so no floor blocks it. The
     *         E30/S09 arms are F00/F25/F50 on the `Z_F` dial.
     * @dev    `floorZR` CANNOT BIND TODAY. Its level is `floorZR x genesis Z_R`, canon's genesis
     *         has `Z_R = 0`, so the level is zero, and no fill moves `Z_R`. Canon keeps the dial,
     *         so it is recorded, but it bounds nothing until canon gives it a basis (`otc.md`
     *         section 8.3, docs#152).
     * @param  ccy      The VFE, as `keccak256(bytes(currencyName))`.
     * @param  floorZF  The `Z_F` retention fraction, WAD.
     * @param  floorZR  The `Z_R` retention fraction, WAD. Inert, as above.
     */
    event OtcFloorsSet(bytes32 indexed ccy, uint256 floorZF, uint256 floorZR);

    /**
     * @notice Records a P1 expansion: gross USDC in and FT delivered by the VARQ leg of
     *         `MetaVifi.expansion`.
     * @dev    Canon's event (vificore tech-spec section 4). Emitted by the core whenever the VARQ
     *         leg runs, whatever called it: the VARQ hook inside a swap or any `IVARQCallback`
     *         contract calling the core directly, in either mode. It carries the VARQ leg alone:
     *         an OTC fill is not an expansion, so its share of the swap is in `OtcFilled` and
     *         the two sum to the swap. A request OTC fills whole emits no `Expansion`.
     * @param  ccy       The VFE, as `keccak256(bytes(symbol))`.
     * @param  to        The FT recipient the caller named; the VARQ hook when the swap came
     *                   through the pool, whose `HookSwap` names the swapper.
     * @param  amountIn  The VARQ leg's gross USDC, before `gamma`, 6 dp.
     * @param  amountOut The FT the VARQ leg delivered, WAD; on exact-out, net of the rounding
     *                   surplus swept to `Z_F`.
     */
    event Expansion(bytes32 indexed ccy, address indexed to, uint256 amountIn, uint256 amountOut);

    /**
     * @notice Records a P2 contraction: FT in and net USDC out through the VARQ leg of
     *         `MetaVifi.contraction`.
     * @dev    Canon's event (vificore tech-spec section 4). Emitted by the core whenever the VARQ
     *         exit runs, whatever called it, in either mode. It carries the exit alone: an OTC
     *         fill's share is in `OtcFilled`, and a request OTC fills whole emits no
     *         `Contraction`. A dust exit that redeems nothing still emits, with `amountOut` zero.
     * @param  ccy       The VFE, as `keccak256(bytes(symbol))`.
     * @param  from      The caller that paid the FT through `varqCallback`; the VARQ hook when
     *                   the swap came through the pool.
     * @param  amountIn  The FT the exit consumed, WAD, rounding swept to `Z_F` included.
     * @param  amountOut The USDC the exit pays, after the terminal fee skim, 6 dp.
     */
    event Contraction(bytes32 indexed ccy, address indexed from, uint256 amountIn, uint256 amountOut);

    /**
     * @notice Announces that the shared entry routed a user's flow through OTC instead of the
     *         normal path: an inventory swap that leaves `S_F`, `S_U`, `S_R`, `X_R` and `Z_R`
     *         untouched, so `P_R`, `FR` and `lambda` do not move.
     * @dev    Emitted only when the branch fires, so OTC volume is never read as expansion or
     *         contraction volume. `filled < amountIn` is the partial-fill signal: the remainder
     *         ran through ordinary expansion or contraction in the same call (D119).
     * @param  ccy         The VFE, as `keccak256(bytes(currencyName))`.
     * @param  forward     True for a forward fill (USD in, parked fiat out), false for a reverse.
     * @param  caller      The swap's caller (the lock holder that called the core), permissionless:
     *                     the branch chooses, not the user.
     * @param  fmr         The effective FMR the fill executed at, fiat per USD, WAD.
     * @param  amountIn    The request: USDC 6 dp forward, fiat WAD reverse.
     * @param  filled      The part of the request the bounds admitted, same units.
     * @param  moved       The other leg: fiat WAD out on a forward, USDC 6 dp out on a reverse.
     * @param  fee         The fee leg, USDC 6 dp, the shared swap fee `gamma` of the gross.
     */
    event OtcFilled(
        bytes32 indexed ccy,
        bool indexed forward,
        address indexed caller,
        uint256 fmr,
        uint256 amountIn,
        uint256 filled,
        uint256 moved,
        uint256 fee
    );

    /**
     * @notice Announces that canon's Theorem 2 (`core-maths.md:856`) has run on `id` through the
     *         collateral-driven door (`:429`): the vpAMM position is unwound, the rate is locked,
     *         the parked books are exercised and cancelled, and the escrow has partitioned into
     *         its three claims.
     * @dev    Emitted exactly once per currency. `MetaVifi.terminate` is the only writer of the
     *         `terminated` flag and refuses a second pass, so this event is the terminal edge of
     *         a currency's lifecycle rather than a state that can be re-entered.
     * @param  id        The currency, as `keccak256(bytes(currencyName))` over its name.
     * @param  lockedD   The terminal rate-lock, canon's valuation denominator `D = P_R + rho`
     *                   (Definition 4, `:170`), WAD. It is `D` and NOT the oracle print `O_R`:
     *                   the claim it settles is `V_F(W_F) = W_F/D`, and `O_R` appears in no
     *                   valuation function. Every user claim collected afterwards divides by
     *                   THIS number, whatever later burns do to the live one.
     * @param  wF        Canon's circulating vFiat `W_F = S_F - Y_F - Z_F` (`:148`), WAD,
     *                   snapshotted BEFORE the unwind — the senior claim's base. The unwind
     *                   empties `Y_F` and the exercise and cancellation empty `Z_F`, so from
     *                   here on `ft.totalSupply()` is this same quantity to the wei the pool's
     *                   rounding stranded. The escrow left standing is `ceil(wF / lockedD)`.
     * @param  vaultTake The dollars the Vault's share collapsed through the hub to the float,
     *                   USDC 6 dp — `Q_U + H_U + C_U + V_R(Z_R)` at the moment of the partition,
     *                   where `H_U` already carries what the exercise raised and `V_R(Z_R)` is
     *                   the mark of the parked R the touch cancelled: everything in the escrow
     *                   above the user claim. `B_U` and the user claim are NOT in it: canon holds
     *                   both static awaiting collection (`:848`).
     */
    event Terminated(bytes32 indexed id, uint256 lockedD, uint256 wF, uint256 vaultTake);

    /**
     * @notice Announces one pass of canon's stage 3a (`core-maths.md:429`), the forced
     *         realization of vault position equity: depth pulled out of every live VFE
     *         pro-rata to its liquid realizable capacity, and the proceeds written down
     *         through the `H_U` row.
     * @dev    Emitted once per raise: each `MetaVifi.realizeForLoss` call, and each
     *         `markYield` that escalates. The core admits both only from the bound keeper;
     *         `VifiKeeper.realizeForLoss` and `VifiKeeper.markYield` are the permissionless
     *         entries, each behind a fresh lock (D114). Either may be called repeatedly as an
     *         impairment deepens. Unlike `Terminated`, this is not a terminal edge. It carries NO currency id: canon's stage is an
     *         apportionment over the whole live registry rather than an operation on one VFE,
     *         so there is no lookup key to index by. Which VFEs actually paid is read off the
     *         `MetaVifi.realizationShare` view against `MetaVifi.liquidCapacity`, per entry.
     * @param  residual   The GROSS unbooked impairment at the call, `M_U - value(AUM)`
     *                    (`:154`), USDC 6 dp -- the same quantity `markYield`'s
     *                    shortfall report and the collateral door's
     *                    `ForcedRealizationNotRequired` report, so the three read on one
     *                    scale. Stage 3a is sized by what sits PAST the Vault claim, which is
     *                    `realized + unrealized`; this is that sum plus the Vault claim, so it
     *                    is never smaller and is strictly larger whenever the claim is
     *                    non-empty. The two COINCIDE at an exhausted claim -- no float, no hub,
     *                    no fees and no headroom anywhere in the registry -- which is a
     *                    reachable state and not a degenerate one.
     * @param  realized   The dollars raised out of positions and written down, USDC 6 dp. It
     *                    is what `M_U` fell by across the call, and it can be a raw unit or
     *                    two under the amount asked for: v4 rounds a balanced removal DOWN,
     *                    so a pull can deliver a wei less than the gauge promised.
     * @param  unmet      The part of the post-claim residual no live VFE could carry without
     *                    dipping into its `Delta^max_R` reserve, USDC 6 dp. Zero means the
     *                    impairment is covered once a following `markYield` books the Vault
     *                    claim; non-zero is what canon's stage 3b -- the collateral door the
     *                    raise now fires itself -- must make up, and its presence is the
     *                    signal that at least one VFE is no longer a functioning venue.
     * @dev    IT IS NOT THE UNBOOKED LOSS, WHICH IS WHY IT IS NO LONGER CALLED `unrealized`. The
     *         call books what it RAISED and nothing else: the Vault claim's own absorption belongs
     *         to `markYield`, and the collateral door does not mark. A consumer wanting the gap
     *         still standing after this call subtracts -- `residual - realized` -- and both are
     *         here. Measured once: `unmet` of 2 raw units reported beside 51,018.00 of gap.
     */
    event Realized(uint256 residual, uint256 realized, uint256 unmet);

    /**
     * @notice Announces canon's senior claim: a holder burnt `fiat` of a terminated currency's
     *         vFiat and collected `usdcOut` at the rate the touch locked.
     * @dev    A CLAIM BURNS THE HOLDER'S FIAT AND NOTHING ELSE. The touch cancels every parked R
     *         ("termination cancellation", `core-maths.md:407`) and leaves the escrow holding
     *         exactly the user claim `ceil(W_F / lockedD)` (ruling 2026-10-08), so `usdcOut` is
     *         `fiat / lockedD` and the escrow falls by that and nothing else.
     * @dev    `usdcOut` IS FLOORED TO 6 DECIMALS AND THE RESIDUE STAYS PROTOCOL-SIDE, which is the
     *         same convention every other USDC leg in this contract takes. Against an escrow the
     *         touch ceiled, those residues are what is left standing in `S_U` after a full
     *         collection -- a unit or two, never the Vault's.
     * @param  ccy     The terminated VFE, as `keccak256(bytes(currencyName))`.
     * @param  holder  The address whose fiat was burnt and whose USDC this paid.
     * @param  fiat    The vFiat burnt, WAD.
     * @param  rBurnt  DEPRECATED: always 0 -- the touch cancels the parked R, so no claim burns
     *                 any. Kept so the event's signature and topic stay stable for indexers;
     *                 read `fiat` and `usdcOut` instead. It carried the R a claim cancelled at
     *                 `P_R` under the superseded release-on-each-claim rule.
     * @param  usdcOut The dollars paid out of `S_U`, USDC 6 dp.
     */
    event Claimed(bytes32 indexed ccy, address indexed holder, uint256 fiat, uint256 rBurnt, uint256 usdcOut);

    /**
     * @notice Announces canon's rent claim: a Guarantor collected `usdcOut` of accrued beta-share
     *         fees against their position in `ccy`'s G-book.
     * @dev    IT IS NOT AN EXIT. The shares are untouched -- rent is income on a position the holder
     *         still has, and canon makes it status-invariant, so this fires on a live currency and
     *         on a closed one alike. The in-kind claim on the book itself is a separate event on
     *         `ssAMMHook`.
     * @dev    `holder` IS THE PAYEE AND NOT NECESSARILY THE CALLER. The claim is permissionless so a
     *         keeper can collect on a Guarantor's behalf, and it always pays the holder, never the
     *         sender -- a consumer reading the sender would attribute the rent to the wrong address.
     * @param  ccy     The currency whose G-book the rent accrued in.
     * @param  holder  The Guarantor paid.
     * @param  usdcOut The dollars paid out of `B_U`, USDC 6 dp.
     */
    event RentClaimed(bytes32 indexed ccy, address indexed holder, uint256 usdcOut);

    /**
     * @notice The Owner collected `amount` of the manager purse `T_U` (#239).
     * @dev    `friction` is what the AYC venue kept beyond the dollars it delivered, booked against
     *         the float `A_U` rather than the purse; 0 when idle USDC covered the payment.
     * @param  to       The recipient the Owner named, which need not be the caller (#239).
     * @param  amount   The dollars paid out of `T_U`, USDC 6 dp.
     * @param  friction The venue friction the float bore, USDC 6 dp.
     */
    event ManagerFeeCollected(address indexed to, uint256 amount, uint256 friction);

    /**
     * @notice Announces a sweep of `ccy`'s ssAMM: value in the pool that no live or pending share
     *         owns left it, the FT into the core's parked book and the rwaFiat to the Issuer (#81).
     * @dev    TWO SOURCES, ONE EVENT. Tokens and ERC-6909 claims sent straight to the hook sit above
     *         its reserve ledger and are swept whenever they exist. The reserves themselves are
     *         swept only once the locked `address(0)` row is their sole owner, after the last
     *         Guarantor has left, and that sweep also resets the row so the pool reopens empty.
     * @param  ccy          The currency whose ssAMM was swept.
     * @param  ftToZF       The FT credited to `Z_F`, WAD.
     * @param  fiatToIssuer The rwaFiat paid to the currency's Issuer, in the token's own decimals.
     */
    event ssAMMSwept(bytes32 indexed ccy, uint256 ftToZF, uint256 fiatToIssuer);

    /**
     * @notice Announces that the Guardian has set a stop deadline, at one of the two scopes.
     * @dev    Emitted on EVERY `MetaVifi.pause` call, including the release. There is no
     *         separate `Unpaused`: canon's duration range is `[0, 7d]` and the zero end IS
     *         early release, so a release is this event carrying `until == block.timestamp`.
     *         A consumer distinguishes the two by comparing `until` to the block, exactly as
     *         `isPaused` does, rather than by which event arrived.
     * @dev    NOT RELATED TO I2's PAUSE. `MetaVifi`'s funding rule has a state canon calls s4,
     *         also named "PAUSE", which clamps issuance when the convergence purse is spent
     *         (`MetaVifi:2768`). That one is arithmetic on `lambda`: it arms and disarms
     *         itself, has no duration, no scope and no actor, and emits nothing. An indexer
     *         that treated this event as an s4 transition would report a Guardian action every
     *         time the purse moved, and would miss every real s4 transition.
     * @param  isGlobal True when the singleton was stopped, false when one VFE was.
     *                  Deliberately NOT indexed: there are two values, so an index would buy a
     *                  filter that a consumer can apply in one comparison off the decoded log.
     * @param  ccy      The VFE, as `keccak256(bytes(currencyName))`, or zero for the singleton scope.
     *                  `pause` refuses a non-zero `ccy` under `isGlobal`, so the zero here is a
     *                  guaranteed sentinel rather than an ignored argument.
     * @param  until    The timestamp the scope is live again at, EXCLUSIVE: the protocol is
     *                  stopped while `block.timestamp < until` and live at `until` itself.
     *                  Equal to the emitting block's timestamp for an early release.
     */
    event PauseSet(bool isGlobal, bytes32 indexed ccy, uint256 until);

    /**
     * @notice Announces the Guardian's co-sign on `ccy`, the half of canon's
     *         `onlyCuratorWithGuardianCosign` (`vificore:159`) that opens the governance arm of
     *         `MetaVifi.terminate` to the Curator.
     * @dev    IT IS AN AUTHORISATION, NOT AN OUTCOME. A co-signed currency is not a terminated
     *         one and may never become one: the Curator still has to call `terminate`, and it
     *         may simply never do so. A consumer that treated this as a wind-down signal would
     *         announce closures that never happen.
     * @dev    THE CO-SIGN DOES NOT EXPIRE (D76) AND CANNOT BE WITHDRAWN, so there is no revocation
     *         event and this is the only record of when the authorisation was granted. That
     *         matters more than it would under a validity window: the hazard the non-expiry
     *         accepts is a co-sign spent long after it was written, possibly by a later Curator,
     *         and the gap between this event and the `Terminated` that follows is what makes that
     *         visible after the fact. A consumer should read an announced co-sign as standing
     *         until the currency terminates.
     * @dev    A GUARDIAN THAT CHANGES ITS MIND HAS NO WAY BACK. `pause` does not stop the
     *         governance arm of `terminate`, which canon leaves unpaused (`vificore:1552`), and a
     *         repeat co-sign only refreshes the timestamp. See `MetaVifi.cosignTermination`.
     * @dev    RE-EMITTED ON EVERY CALL, and each one overwrites the stored timestamp. A second
     *         co-sign is therefore a refresh rather than a no-op, and the LATEST event is the
     *         one that describes the record.
     * @param  ccy       The VFE, as `keccak256(bytes(currencyName))`.
     * @param  cosignedAt The block timestamp written to `Currency.cosignedAt`. Stored as a time
     *                   rather than a flag precisely so the age of an authorisation can be read.
     */
    event TerminationCosigned(bytes32 indexed ccy, uint256 cosignedAt);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Oracle (OracleGate, OracleZk)             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice The gate admitted a currency at its governance genesis rate.
     * @param  currencyId  The VFE, as `keccak256(bytes(currencyName))`.
     * @param  genesisRate Fiat per USD, WAD. Not a proven print.
     */
    event OracleCurrencyRegistered(bytes32 indexed currencyId, uint256 genesisRate);

    /**
     * @notice The gate accepted a proven print as the currency's rate.
     * @param  currencyId  The VFE.
     * @param  rate        The accepted rate, fiat per USD, WAD.
     * @param  publishedAt The proof's signed observation time.
     * @param  windowTotal The move spent in the current window after this print, bps.
     */
    event PrintAccepted(bytes32 indexed currencyId, uint256 rate, uint64 publishedAt, uint256 windowTotal);

    /**
     * @notice The gate judged a proven print and kept the last accepted rate.
     * @param  currencyId  The VFE.
     * @param  reason      Which guard check refused it.
     * @param  offeredRate The refused print, fiat per USD, WAD; zero for NO_PRINT.
     */
    event PrintRejected(bytes32 indexed currencyId, DataTypes.RejectReason reason, uint256 offeredRate);

    /**
     * @notice The Curator set a currency's guard (also emitted at registration).
     * @param  currencyId    The VFE.
     * @param  bandBps       Maximum move of one print, bps.
     * @param  moveBudgetBps Maximum sum of moves per window, bps.
     * @param  tauO          Maximum print age, seconds.
     * @param  tauM          Move window length, seconds.
     * @param  tauStale      Acceptance age after which the rate is stale, seconds.
     */
    event GuardTuned(
        bytes32 indexed currencyId, uint256 bandBps, uint256 moveBudgetBps, uint256 tauO, uint256 tauM, uint256 tauStale
    );

    /**
     * @notice OracleZk stored a verified print; the gate judges it in the same call.
     * @param  currencyId  The VFE.
     * @param  rate        The proven rate, fiat per USD, WAD.
     * @param  publishedAt The proof's signed observation time.
     * @param  submitter   Whoever submitted the proof.
     */
    event RatePublished(bytes32 indexed currencyId, uint256 rate, uint64 publishedAt, address indexed submitter);

    /**
     * @notice The Curator bound or replaced a currency's proof request.
     * @param  currencyId       The VFE.
     * @param  verifier         The Reclaim verifier proofs must pass.
     * @param  trustedUrlPrefix The HTTPS prefix the request URL must start with.
     * @param  parametersHash   keccak256 of the one approved request JSON.
     */
    event ProofRequestBound(
        bytes32 indexed currencyId, address indexed verifier, string trustedUrlPrefix, bytes32 parametersHash
    );

    /**
     * @notice Announces the Curator spending the Guardian's co-sign on `id` through
     *         `VifiKeeper.declareTermination`, the governance door (D113).
     * @dev    EMITTED BY THE KEEPER, NOT THE CORE. The core admits the door only from the
     *         bound keeper, so its own `msg.sender` is always the keeper; this event is what
     *         keeps the Curator's identity on chain beside the Guardian's `TerminationCosigned`,
     *         so the log still shows which two roles acted (D74). `Terminated` follows in the
     *         same transaction.
     * @param  id      The VFE, as `keccak256(bytes(symbol))`.
     * @param  curator The Curator who called the door.
     */
    event TerminationDeclared(bytes32 indexed id, address indexed curator);
}
