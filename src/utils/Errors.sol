// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Every custom error in the protocol, grouped by contract scope.
/// @dev Holds no logic and no state — declarations only. Consumers
/// `import {Errors} from "src/utils/Errors.sol";` and revert with them directly:
/// `require(cond, Errors.VFE__TransferFailed())` or
/// `if (!cond) revert Errors.VFE__TransferFailed();`.
///
/// Naming is `Scope__PascalCaseName`, where `Scope` is the owning contract's
/// short name. Keep one blank-line-separated group per scope, ordered to match
/// the `src/` layout, and give an error parameters whenever the revert is worth
/// debugging from the trace (`VFE__SwapBalanceMismatch(uint256 reported, uint256 received)`).
///
/// An error that becomes unreachable is deprecated in place, never deleted:
/// `/// @notice DEPRECATED: <reason> — use <replacement> instead.`
library Errors {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Shared                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    // Errors raised from more than one scope. Anything used by a single contract
    // belongs in that contract's group below, not here.

    /// @notice Stub member whose body lands with a later ticket; callable but
    /// deliberately unimplemented until then.
    error ViFi__NotImplemented();

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     ViFiCore ( VFC )                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The core would be permanently ungovernable, so construction is rejected outright.
    error VFC__ZeroGovernance();

    /// @notice The core would have no boundary asset to book expansion's external leg against.
    error VFC__ZeroUsdc();

    /// @notice The raw ERC-6909 `transfer` is closed by design: vFiat moves only through its
    /// currency's proxy (spec 6.3, decision 2026-07-19).
    error VFC__VFiatTransferClosed();

    /// @notice `transferFrom` is proxy-only: the currency's ERC20Proxy is the born operator of
    /// its id, replacing the v4 operator/allowance authorization (spec 6.3).
    error VFC__NotFiatProxy();

    /// @notice Either door is already held: nested unlocks and cross-door entry are
    /// mutually exclusive by construction (spec 5.1).
    error VFC__AlreadyUnlocked();

    /// @notice The lock cannot close over an unsettled per-token delta (spec 2.1).
    error VFC__CurrencyNotSettled();

    /// @notice A session-interior function was called with no session open: the
    /// primitives and settlement verbs never open the lock, they require a door
    /// already did (spec 5.1).
    error VFC__CoreLocked();

    /// @notice `settle` found no synced token. v4 falls through to native-currency
    /// settling here; ViFiCore holds no native currency (spec 2.1), so a settle
    /// whose sync was skipped or already consumed is an error, not a payment.
    error VFC__TokenNotSynced();

    /// @notice The vFiat verbs clear registered currency ids only: an unregistered id has no
    /// VFE, so booking `wF` against it would write a ledger that does not exist (spec 6.3).
    error VFC__NotVFiat();

    /// @notice The external verbs clear tokens only: neither native currency, whose paths the
    /// core strips (spec 2.1), nor a registered vFiat id, which clears by burn/mint instead.
    error VFC__NotExternalToken();

    /// @notice A batch of no moves. Every check `reallocate` runs - the role
    /// ladder, the active-currency test, the pause gate - sits inside the loop
    /// with the move it guards, so an empty batch steps over all of them while
    /// still opening the lock and running the close checkpoint. A request to do
    /// nothing is refused rather than served ungated.
    error VFC__EmptyReallocation();

    /// @notice I1: gross USD escrow must equal USD supply plus the three protocol buckets.
    error VFC__I1EscrowMismatch(bytes32 ccy, uint256 eU, uint256 sum);

    /// @notice I2: fiat supply must be conserved across circulation, pool reserves, and parking.
    error VFC__I2FiatConservation(bytes32 ccy, uint256 sF, uint256 sum);

    /// @notice I3: redemption-token supply must be located in the pool or the parked book.
    error VFC__I3RedemptionLocation(bytes32 ccy, uint256 sR, uint256 sum);

    /// @notice I4: USD supply must cover redemption-token supply at par.
    error VFC__I4HeadroomNegative(bytes32 ccy, uint256 sU, uint256 sR);

    /// @notice I5: the five marked coverage legs moved outside their derived fixed-point band.
    error VFC__I5CoverageDrift(bytes32 ccy, uint256 marked, uint256 sR, uint256 tolerance);

    /// @notice A live redemption supply priced against a zero denominator. The
    /// vault's pricing read refuses rather than returning a NAV missing its
    /// reserve legs, which would understate the claim silently.
    error VFC__NavDenominatorZero(uint256 sR);

    /// @notice I6: the post-state pool no longer holds the `W_F`-service
    /// reserve (CM Def. 8). Operation-scoped, asserted after a removal rather
    /// than at the close: contraction is not a standing identity.
    error VFC__I6RemovalBound(bytes32 ccy, uint256 xR, uint256 required);

    /// @notice I9: circulating fiat differs from the currently enumerable modality leaves.
    error VFC__I9ModalityChecksum(bytes32 ccy, uint256 wF, uint256 leaves);

    /// @notice A privileged entry called by anyone but governance. Scoped VFC rather than AYC
    /// because `ViFiCore._onlyGovernance` throws it: the error names the gate, not the surface
    /// behind the gate. A provisional gate - spec 2.4 puts admission behind Curator plus a
    /// timelock and a Guardian veto, and the modifier classes that express it are unbuilt.
    error VFC__NotGovernance();

    /// @dev Caller holds neither the selected role nor the interim governance
    /// superuser authority. `roleHolder` is zero while that role is unseeded.
    error VFC__NotRole(address caller, address roleHolder);

    /// @dev A discretionary capital move targeted a terminated currency.
    error VFC__CurrencyNotActive(bytes32 ccy);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Lifecycle ( LIFECYCLE )                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    error LIFECYCLE__AlreadyRegistered(bytes32 ccy);
    error LIFECYCLE__CurrencyIdAddressShaped(bytes32 ccy);
    error LIFECYCLE__WrapperKeyNotAddressShaped(bytes32 wrapper);
    error LIFECYCLE__InvalidWrapperToken(address wrapperToken);
    error LIFECYCLE__WrapperNotDistinct(address wrapperToken, address collidesWith);
    error LIFECYCLE__InvalidFiatProxy(address fiatProxy);
    error LIFECYCLE__ZeroIssuer();
    error LIFECYCLE__InvalidOracleGate(address oracleGate);
    error LIFECYCLE__ZeroPremium();
    error LIFECYCLE__PremiumFlooredToZero(uint256 xR, uint256 iR);
    error LIFECYCLE__ZeroStalenessThreshold();
    error LIFECYCLE__GammaAboveRange(uint256 gamma, uint256 maxGamma);
    error LIFECYCLE__AlphaShareAboveRange(uint256 alphaShare, uint256 maxAlphaShare);
    error LIFECYCLE__AmplificationOutOfRange(uint256 aSS, uint256 minASS, uint256 maxASS);
    error LIFECYCLE__StableFeeAboveRange(uint256 fSS, uint256 maxFSS);
    error LIFECYCLE__CooldownOutOfRange(uint64 tau, uint64 minTau, uint64 maxTau);
    error LIFECYCLE__BufferOutOfRange(uint256 zeta);
    error LIFECYCLE__ReserveRatioOutOfRange(uint256 rrMax, uint256 minRrMax, uint256 maxRrMax);
    error LIFECYCLE__UnsupportedFundingExponent(uint256 fundingN, uint256 supported);
    error LIFECYCLE__IssuerLegDeferred(uint256 uUser);
    error LIFECYCLE__ZeroVaultProvision();
    error LIFECYCLE__NoOpeningRate();
    error LIFECYCLE__InfeasibleGenesis(uint256 availableFiat, uint256 requiredFiat);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    ViFiRouter ( VFR )                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The router was constructed without a core address.
    error VFR__ZeroCore();

    /// @notice The router was constructed without a USDC boundary token.
    error VFR__ZeroUsdc();

    /// @notice The core and router were constructed with different USDC boundary assets.
    error VFR__UsdcMismatch(address core, address router);

    /// @notice Plan execution began after the caller's last acceptable timestamp.
    error VFR__DeadlineExpired(uint256 deadline, uint256 nowTs);

    /// @notice The unlock callback was invoked by an address other than the immutable core.
    error VFR__NotCore();

    /// @notice A primitive arm whose body lands with a later core ticket; callable
    /// but deliberately unimplemented until then.
    error VFR__NotImplemented();

    /// @notice A plan did not supply exactly one parameter blob for each action.
    error VFR__ActionsParamsLengthMismatch(uint256 actions, uint256 params);

    /// @notice A plan used an action code outside the append-only router table.
    error VFR__UnknownAction(uint256 action);

    /// @notice A take would return less than the caller's settlement bound.
    error VFR__MinimumOutNotMet(uint256 expected, uint256 actual);

    /// @notice A settlement would pull more than the caller's settlement bound.
    error VFR__MaximumInExceeded(uint256 max, uint256 actual);

    // @notice Temporary error for unimplemented VARQ functions.
    /// @notice DEPRECATED: VARQ's pure-math stubs gained bodies (#23) - kept in place per the
    /// deprecate-by-annotation rule.
    error VARQ__NotImplemented();

    /// @notice A mint with no stored oracle rate to mint its fiat leg against; a
    /// currency with no accepted print has nothing to price the leg by (spec
    /// 3.1, CM 5.1). Raised by `VARQ.expansion` and by the `HubToDepth` airlock
    /// passage, which mints the same two legs without the fee.
    error VARQ__NoRate();

    /// @notice Contraction redeems against the redemption supply and prices the exercise
    /// leg at P_R = S_F / S_R; an empty S_R has nothing to redeem and no rate (spec 3.2).
    error VARQ__NoRedemption();

    /// @dev A row that would take the caller's commitment and return nothing.
    /// Distinct from the conservation identities checked at lock close: a
    /// zero-output row satisfies every one of them, because the value lands in
    /// a protocol bucket rather than vanishing.
    error VARQ__ZeroOutput();
    // @notice Temporary error for unimplemented SSAMM functions.
    error SSAMM__NotImplemented();

    /// @notice The StableSwap Newton iteration did not converge within its bound (spec 3.3, CM 5.7).
    /// Live in `computeD`, where a far-from-balance book can enter a two-cycle and the suite pins a
    /// witness for it.
    ///
    /// @notice UNREACHABLE IN `computeY`, AND IT STAYS. A ~201k sweep and a 270-point grid both
    /// found zero exhaustions there - the iterate overflows first, and the bounds now name that
    /// case instead. It is not dead weight, because it is the loop's terminator rather than a
    /// guard: Solidity returns zero from a function that falls off its end, and `outFor` computes
    /// `dy = outReserve - yNew - 1`, so a silent zero pays out the entire output leg less one wei.
    /// The compiler accepts the fallthrough without a warning. Deleting this converts an
    /// unreachable revert into a book drain, which is why AGENTS 11's delete-the-guard rule does
    /// not reach it - that rule is for guards a call could plausibly violate while succeeding, and
    /// this one only ever fires instead of succeeding wrongly.
    error SSAMM__DidNotConverge();

    /// @notice The named wrapper has no book on this currency: an unlisted wrapper has no reserves
    /// to trade against, and swapping it would price against an empty curve.
    error SSAMM__BookNotListed(bytes32 ccy, bytes32 wrapper);

    /// @notice The counter-leg solver was handed an empty input leg. `c` divides by it, and the
    /// curve's counter leg diverges as the input leg empties, so there is no finite root to
    /// return - a named refusal rather than the division's panic (spec 3.3, CM 5.7).
    error SSAMM__EmptyInputLeg();

    /// @notice The counter leg that would restore `D` is too large to square inside a word. The
    /// curve sends it to infinity as the input leg empties; this is where the fixed width stops
    /// following, not where a book stops being valid, so it is named rather than a panic.
    error SSAMM__CounterLegOutOfRange(uint256 xNew, uint256 d);

    /// @dev A trade that would take the caller's leg and return nothing. The
    /// wei that favors the book floors the smallest input to a zero payout,
    /// and the input still settles into the book, so refuse it.
    error SSAMM__ZeroOutput();

    /// @dev A join priced against a book that holds no shares. The share price
    /// is `reserves / S_G`, undefined at zero, and the first depositor would
    /// set it unilaterally - the donation-inflation surface. Genesis seeds the
    /// designated book so `S_G > 0` from birth (spec 7.1.1), which is what
    /// closes it; this is the assertion that the seeding actually happened.
    error SSAMM__BookNotSeeded(bytes32 ccy, bytes32 wrapper);

    /// @dev A join for zero shares, or one whose proportional legs both floor
    /// to nothing: it would mint a commitment the book was not paid for.
    error SSAMM__ZeroShares();

    /// @dev Genesis seeding a book that already holds reserves or shares. The
    /// opening price is set once, at birth, by the Issuer's commitment; a
    /// second seeding would reset it out from under the standing Guarantors.
    error SSAMM__BookAlreadySeeded(bytes32 ccy, bytes32 wrapper);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     ViFiLens ( VFL )                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice ViFiLens constructor zero-check.
    error VFL__ZeroCore();

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Money                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice A token reporting more than 18 decimals is inadmissible: the
    /// scale factor would divide and lose precision (spec 7.1.1).
    error Money__DecimalsTooLarge();

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            AYC                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The caller reached an adapter read without enough gas to give it a
    /// fair attempt under the 63/64 rule. Reverting rather than reporting zero:
    /// a starved read is indistinguishable from an honest zero, and reporting
    /// one would understate custody in the bound that sums it.
    error AYC__InsufficientGasForRead();

    /// @dev An adapter constructed against a zero core or zero asset; it would
    /// value a position that cannot exist.
    error AYC__ZeroAddress();

    /// @dev Re-admitting an adapter already in the registry. The array is never
    /// compacted, so a second listing would double-count it in the custody sum.
    error AYC__AlreadyAdmitted(address adapter);

    /// @dev Admitting at a zero exposure cap. The cap is what marks an adapter
    /// admitted, so this would append one the set can never see.
    error AYC__ZeroExposureCap();

    /// @dev Admitting at a zero trust band. The band is the mark's gain
    /// allowance rate, so zero would freeze gain recognition for the
    /// position's whole life - there is no setter to repair it.
    error AYC__ZeroTrustBand();

    /// @dev Admitting at a haircut above 100%. The discount would underflow
    /// inside the loop every mark runs over every adapter, so one bad listing
    /// would brick marking for all of them - permanently, with no delist.
    error AYC__HaircutExceedsTotal();

    /// @dev Marking an address the registry never admitted. The mark keys on the
    /// adapter as its valuation source (spec 3.7.2), so an unadmitted one has no
    /// booked balance to measure a change against.
    error AYC__NotAdmitted(address adapter);

    /// @dev The marked adapter did not answer its own read. A sibling's silence
    /// is survivable - it contributes its last booked balance and no mark - but
    /// the target's is not: there is no signed input without a valuation.
    error AYC__AdapterUnreadable(address adapter);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Airlock                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A depth pull found a zero ceiling. Above a nonzero ceiling it partial-fills.
    error AIRLOCK__NothingRemovable(bytes32 ccy);

    /// @dev A move asked the global float for more USD than it holds.
    error AIRLOCK__InsufficientFloat(uint256 needed, uint256 held);

    /// @dev A move asked one VFE's hub for more USD than it holds.
    error AIRLOCK__InsufficientHub(bytes32 ccy, uint256 needed, uint256 held);

    /// @notice DEPRECATED: a pull is now capped at the bound instead of refused
    /// by it, and what remains is asserted after the effects - use
    /// `VFC__I6RemovalBound` instead. Kept in place per the
    /// deprecate-by-annotation rule, so a decoder still finds the name.
    /// @dev A pull that would take the pool below the W_F-service reserve. The
    /// bound reads X_R rather than S_R on purpose: re-basing it onto the pool
    /// IS the seniority protection, since keeping it on S_R would inflate the
    /// allowance by exactly Z_R (CM Def. 8).
    error AIRLOCK__RemovalBoundExceeded(bytes32 ccy, uint256 requested, uint256 removable);

    /// @dev The parked books cannot fund the exercise's fiat leg. Exercising R
    /// consumes commensurate fiat, and a burn without it would raise
    /// P_R = S_F/S_R and reprice the VFE - a different instrument, not a
    /// degraded version of this one (CM section 5.3, guard (a)).
    error AIRLOCK__InsufficientParkedFiat(bytes32 ccy, uint256 needed, uint256 held);

    /// @dev Vent cannot represent a reserve-ratio ceiling below parity: its P5
    /// row would leave `S_U < S_R` and break I4. The band above parity belongs
    /// to #48; this is the operation's own representability floor.
    error AIRLOCK__VentCeilingBelowParity(bytes32 ccy, uint256 rrMax);

    /// @dev Vent will not read a reserve-ratio ceiling past the point where its
    /// P5 row stops being representable against any supply the protocol can
    /// hold. Names the bad write instead of leaving vent bricked behind an
    /// arithmetic panic. The compiled band is #48's; this is the outer limit.
    error AIRLOCK__VentCeilingAboveRange(bytes32 ccy, uint256 rrMax, uint256 maxRrMax);

    /// @dev The reserve ratio has not crossed its configured ceiling. Both
    /// operands are returned so a keeper can measure the remaining distance.
    error AIRLOCK__VentNotDue(bytes32 ccy, uint256 sU, uint256 ceiling);

    /// @dev A pull of nothing.
    error AIRLOCK__ZeroAmount();

    /// @dev A `Passage` ordinal no branch names. The enum is documented
    /// append-only, so a sixth passage is how this evolves rather than a
    /// hypothetical, and Solidity has no exhaustiveness check on an if-else
    /// chain: without this branch the new member would fall through to
    /// whichever arm sits last, which is the passage with the most side
    /// effects to run by accident. Unreachable today, because the calldata
    /// enum decode range-checks the ordinal before either caller sees it, so
    /// naming it costs nothing at runtime.
    error AIRLOCK__UnknownPassage();

    /// @dev The impairment ladder exhausted every stage it can execute and the
    /// residual still stands, which is CM section 5.5's collateral-driven
    /// termination - the third door into Theorem 2 (spec 7.3). That door runs
    /// the termination procedure, which #54 owns and which does not exist, so
    /// the mark refuses rather than half-booking a loss the senior claimants
    /// would then be carrying unrecorded.
    error AIRLOCK__CollateralTerminationRequired(uint256 residual);
}
