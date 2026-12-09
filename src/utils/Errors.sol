// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

library Errors {
    error Vault__InvalidController(address controller);
    error Vault__ReceiverIsVault(address receiver);
    error Vault__LossNotMarked();
    error Vault__ReleaseExceedsReserve(uint256 requested, uint256 reserved);
    error Vault__TerminationPending();
    error Vault__EntryFeeBelowDepthFloor(uint256 fee, uint256 minimum);
    error Vault__ExitFeeBelowDepthFloor(uint256 fee, uint256 minimum);

    error Core__CosignExpired(bytes32 id);
    error Core__DepthCooldown(uint256 nextAt);
    error Core__DepthDuringEligibleEpoch();
    error Core__DepthFeeFloor(uint256 total, uint256 minimum);
    error Core__DepthNavExceeded(uint256 movement, uint256 cap);
    error Core__ExitImpactTooHigh(uint256 beforeQuote, uint256 afterQuote);
    error Core__OtcPriceTooLow(uint256 price, uint256 minPrice);
    /// @notice DEPRECATED: the desk needs a fee of at least 20 bps, not only a non-zero one - use Core__OtcFeeTooLow instead.
    error Core__OtcNeedsFee();
    error Core__OtcFeeTooLow(uint256 gamma, uint256 minGamma);
    error Core__OtcRateNotUsable();
    error Core__OtcReverseBelowReference(uint256 pRev, uint256 minPRev);
    error Core__OtcForwardCapacityTooHigh(uint256 capacity, uint256 maxCapacity);
    error Core__OtcHubTooHigh(uint256 hub, uint256 maxHub);
    error Core__DeprecatedSelector();
    error Core__ManagerFeeWaitsForReservation(uint256 drawable, uint256 reserved);
    error Core__RentWaitsForWriteDown(uint256 pastVaultClaim);
    error Core__PendingLossWindowOutOfRange(uint256 window, uint256 floor, uint256 ceiling);
    error Core__AlphaBpsAboveMax(uint256 alphaBps, uint256 max);

    error Governance__CuratorDelayAboveMax(uint256 executionDelay, uint256 max);

    error Keeper__PoolPriceOutOfBand(uint160 sqrtPriceX96, uint160 minSqrtPriceX96, uint160 maxSqrtPriceX96);
    error Keeper__ZeroGovernance();

    error AYC__ZeroAdapter();
    error AYC__AdapterHasNoCode(address venue);
    error AYC__AlreadyListed(address venue);
    error AYC__NotListed(address venue);
    error AYC__WrongCore(address expected, address actual);
    error AYC__WrongUsdc(address expected, address actual);
    error AYC__AsynchronousAdapter(address venue);
    error AYC__RoundingBoundTooHigh(address venue, uint256 bound);
    error AYC__GainCeilingOutOfRange(uint256 bps);
    error AYC__GainRateOutOfRange(uint256 bps);
    error AYC__MaxAgeOutOfRange(uint256 maxAge);
    error AYC__FreezeWindowOutOfRange(uint256 freezeWindow, uint256 pauseMax);
    error AYC__FreezeWindowBelowFloor(uint256 freezeWindow, uint256 minimum);
    error AYC__ExposureCapExceeded(address venue, uint256 principal, uint256 amount, uint256 cap);
    error AYC__BufferFloorBreached(uint256 idle, uint256 amount, uint256 floor);
    error AYC__DeprecatedSelector();
    error AYC__UnreadableVenue(address venue);
    error AYC__StaleVenue(address venue, uint256 updatedAt, uint256 maxAge);
    error AYC__VenueFrozen(uint256 held);
    error AYC__VenueNotEmpty(address venue, uint256 principal, uint256 marked, uint256 value);
    error AYC__RampOutOfRange(uint256 initialBps, uint256 stepBps, uint256 ceilingBps, uint256 window);
    error AYC__CapAboveInitial(address venue, uint256 cap, uint256 bound);
    error AYC__CapAboveCeiling(address venue, uint256 cap, uint256 bound);
    error AYC__CapStepTooLarge(address venue, uint256 raise, uint256 bound);
    error AYC__CapStepTooSoon(address venue, uint256 nextAt);
    error AYC__VenueClosed(address venue);
    error AYC__GasBelowFloor(uint256 available, uint256 required);
    error AYC__ReadGasOutOfRange(uint256 readGas);
    error AYC__WriteGasOutOfRange(uint256 writeGas);
    error AYC__GasCapLowered(address venue, uint256 readGas, uint256 writeGas, uint256 newReadGas, uint256 newWriteGas);
    error AYC__GasBudgetTooLarge(uint256 required, uint256 limit);
    error AYC__NothingToStep(address venue);
    error AYC__NoRaiseRoom(uint256 required, uint256 limit);
    error AYC__VenueLimitReached(uint256 limit);
    error AYC__SweepFailedSilently(address venue);
    error AYC__VenueRetired(address venue);
    error AYC__VenueNotSilent(address venue);
    error AYC__SilenceNotMarked(address venue);
    error AYC__FreezeNotOver(address venue, uint256 notBefore);
    error AYC__WriteDownNotBelowWatermark(address venue, uint256 w, uint256 watermark);
    error AYC__PauseMaxBelowFreezeFloor(uint256 pauseMax, uint256 floor);
    error AYC__WatermarkNotZero(address venue, uint256 watermark);
    error AYC__NotRetired(address venue);

    error AYCAdapter__NotMetaVifi();
    error AYCAdapter__ZeroMetaVifi();
    error AYCAdapter__ZeroUsdc();
    error AYCAdapter__PaymentMismatch(uint256 expected, uint256 received);
    error AYCAdapter__WithdrawFrictionExceeded(uint256 usdcOut, uint256 consumed);
    error AYCAdapter__DepositFrictionExceeded(uint256 usdcIn, uint256 friction);
    error AYCAdapter__SweepWithBasis(uint256 principal);

    error SusdsAdapter__ZeroSusds();
    error SusdsAdapter__ZeroPsm();
    error SusdsAdapter__PsmUsdcMismatch(address expected, address actual);
    error SusdsAdapter__PsmSusdsMismatch(address expected, address actual);

    error Factory__OracleGateRequired();
    error Factory__ProofRequestUnbound();
    error Factory__AmplificationMismatch(uint256 signed, uint256 hook);
    error Factory__CommitmentLockTooLong(uint256 commitmentLock);

    error ssAMM__ProtocolPaused(uint256 until);
    error ssAMM__CurrencyPaused(bytes32 id, uint256 until);
    error ssAMM__ZeroCore();
    error ssAMM__NotKeeper();
    error ssAMM__NothingEscrowed();
    error ssAMM__EscrowRefused();

    error vpAMM__ProtocolFeeSet(uint24 protocolFee);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Oracle errors                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    error Oracle__NotAuthorized(address caller, bytes4 selector);
    error Oracle__InvalidDependency(address dependency);
    error Oracle__ZeroCurrency();

    error OracleZk__OnlyGate(address caller);
    error OracleZk__ProofRequestUnbound(bytes32 currencyId);
    error OracleZk__InvalidProofRequest();
    error OracleZk__SourceAgeOutOfRange(uint64 maxSourceAge);
    error OracleZk__WrongProofRequest();
    error OracleZk__RateNotInProof();
    error OracleZk__ObservationDateNotInProof();
    error OracleZk__ObservationAfterClaim(uint256 observedAt, uint64 claimedAt);
    error OracleZk__SourceObservationTooOld(uint256 observedAt, uint256 oldestAllowed);
    error OracleZk__InvalidTimestamp();
    error OracleZk__ProofNotNewer(uint64 offered, uint64 stored);
    error OracleZk__ClaimEpochNotCurrent(uint32 claimEpoch, uint32 currentEpoch);

    error OracleGate__CurrencyAlreadyRegistered(bytes32 currencyId);
    error OracleGate__CurrencyNotRegistered(bytes32 currencyId);
    error OracleGate__BadGenesisRate();
    error OracleGate__ResetPrintOutsideAdmittedRates(uint256 printRate);
    error OracleGate__BandOutOfRange();
    error OracleGate__MoveBudgetOutOfRange();
    error OracleGate__TauOOutOfRange();
    error OracleGate__TauMOutOfRange();
    error OracleGate__TauStaleOutOfRange();
    error OracleGate__IncoherentTiming();
    error OracleGate__BandAboveMoveBudget();
    error OracleGate__ResetNoPrint(bytes32 currencyId);
    error OracleGate__ResetPrintNotNewer(uint64 publishedAt, uint64 lastAcceptedPublishedAt);
    error OracleGate__ResetPrintStale(uint64 publishedAt);
    error OracleGate__ResetPrintOutOfRange(uint256 printRate, uint256 minPrint, uint256 maxPrint);
    error OracleGate__ResetPrintInBand(uint256 printRate, uint256 liveRate);
    error OracleGate__ApprovalRangeInverted(uint256 minPrint, uint256 maxPrint);
    error OracleGate__ResetNotApproved(bytes32 currencyId);
    error OracleGate__ResetApprovalExpired(bytes32 currencyId, uint64 approvedAt);
    error OracleGate__ResetApprovalRangeMismatch(bytes32 currencyId, uint256 approvedMin, uint256 approvedMax);

    error ReclaimProofUtils__MalformedJson();
    error ReclaimProofUtils__MalformedRate();
    error ReclaimProofUtils__MalformedDate();
}
