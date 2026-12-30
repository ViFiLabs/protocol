// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

library Errors {
    error Vault__InvalidController(address controller);
    error Vault__ReceiverIsVault(address receiver);
    error Vault__LossNotMarked();
    error Vault__ReleaseExceedsReserve(uint256 requested, uint256 reserved);
    error Vault__TerminationPending();
    error Vault__EntryFeeBelowDepthFloor(uint256 fee, uint256 minimum);
    error Vault__ExitFeeBelowDepthFloor(uint256 fee, uint256 minimum);
    error Vault__NotGovernance(address caller, bytes4 selector);
    error Vault__ProtocolPaused();
    error Vault__NotAuthorized(address controller);
    error Vault__SelfOperator();
    error Vault__FeeAboveCap(uint16 given, uint16 cap);
    error Vault__ZeroAssets();
    /// @dev A claim lost more than `MAX_CLAIM_FRICTION` to venue rounding, so it is refused.
    error Vault__ClaimFrictionTooHigh(uint256 lost);
    error Vault__ZeroShares();
    error Vault__PriceUndefined();
    error Vault__FirstDepositTooSmall(uint256 given, uint256 floor);
    error Vault__AlreadyFulfilled(uint64 epoch);
    error Vault__EpochNotEligible(uint64 epoch, uint64 eligibleTime);
    error Vault__ExceedsClaimable(uint256 requested, uint256 claimable);
    error Vault__NothingToClaim();
    error Vault__AsyncFlowHasNoPreview();
    error Vault__ZeroMetaVifi();
    error Vault__ZeroAsset();
    error Vault__ZeroGovernance();
    error Vault__CooldownOutOfRange(uint64 cooldown);
    error Vault__EpochLengthOutOfRange(uint64 epochLength);
    error Vault__CooldownExceedsEpochLength(uint64 cooldown, uint64 epochLength);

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
    error Core__ManagerFeeWaitsForReservation(uint256 drawable, uint256 reserved);
    error Core__RentWaitsForWriteDown(uint256 pastVaultClaim);
    error Core__ClaimWaitsForFrozenVenue(uint256 frozenHeld);
    error Core__PendingLossWindowOutOfRange(uint256 window, uint256 floor, uint256 ceiling);
    error Core__AlphaBpsAboveMax(uint256 alphaBps, uint256 max);
    error Core__DrawExceedsMax(uint256 requested, uint256 max);
    /// @notice Governance does not admit the caller at selector now, or the caller is not the currency's ssAMM hook
    /// @dev A role with an execution delay gets this error too: it must schedule the call through VifiGovernance
    error Core__NotAuthorized(address caller, bytes4 selector);
    /// @notice The Guardian has paused the whole protocol until the given time
    error Core__ProtocolPaused(uint256 until);
    /// @notice The Guardian has paused this currency until the given time
    error Core__CurrencyPaused(bytes32 id, uint256 until);
    /// @notice pause was asked for longer than the configured maximum; it refuses rather than clamping
    error Core__PauseDurationExceedsMax(uint256 duration, uint256 max);
    /// @notice pause was called with isGlobal true and a currency named
    error Core__PauseScopeMismatch(bytes32 id);
    /// @notice The pauseMax_ constructor argument is zero or above the compiled ceiling
    error Core__PauseMaxOutOfRange(uint256 pauseMax);
    /// @notice The Allocator's defend spend would pass its cap for the current window
    error Core__DefendCapExceeded(uint256 requested, uint256 spent, uint256 cap);
    /// @notice The defendCapBps_ constructor argument is zero or above the compiled ceiling
    error Core__DefendCapBpsOutOfRange(uint256 defendCapBps);
    /// @notice The defendWindow_ constructor argument is below the compiled floor
    error Core__DefendWindowTooShort(uint256 defendWindow);
    /// @notice The governance_ constructor argument has no code
    error Core__GovernanceHasNoCode(address governance);
    error Core__UpgraderHasNoCode(address upgrader);
    error Core__UpgradeDuringLock();
    error Core__UpgraderChanged(address upgrader);
    error Core__FeeExceedsPurse(uint256 requested, uint256 purse);
    error Core__ZeroRecipient();
    error Core__VaultAlreadySet();
    error Core__ZeroVault();
    error Core__NotVault();
    error Core__NotFactory();
    error Core__FactoryAlreadySet();
    error Core__ZeroFactory();
    /// @notice The caller's varqCallback paid the core less of token than the swap owed
    error Core__UnderPaid(address token, uint256 received, uint256 owed);
    /// @notice A USDC payout needed the AYC venue to cover what idle USDC could not, and the venue did not pay
    error Core__VenueCannotPay(uint256 idle, uint256 owed, bytes reason);
    /// @notice A swap was asked for a zero amount
    error Core__ZeroAmount();
    /// @notice expansion or contraction was called outside a v4 lock; both run only inside the caller's lock
    error Core__NotInLock();
    error Core__NotKeeper();
    error Core__KeeperAlreadySet();
    error Core__ZeroKeeper();
    error Core__FrictionExceedsFloat(uint256 friction, uint256 float);
    error Core__UnknownCurrency(bytes32 id);
    error Core__CurrencyExists(bytes32 id);
    error Core__LiveCurrencyLimitReached(uint256 max);
    error Core__KeyMismatch(bytes32 id);
    /// @notice DEPRECATED: the vpAMM no longer mints tick liquidity, so genesis cannot mint none
    error Core__NoLiquidityMinted(bytes32 id);
    error Core__RLocationInvariantViolated(uint256 supply, uint256 located);
    /// @notice The core holds fewer fiat tokens than its parked books record
    error Core__FLocationInvariantViolated(uint256 held, uint256 parked);
    error Core__ExerciseShortfall(uint256 available, uint256 required);
    error Core__PullExceedsHub(uint256 requested, uint256 available);
    error Core__RemovalExceedsResidual(uint256 requested, uint256 residual);
    error Core__ParkedFiatShortfall(uint256 required, uint256 available);
    error Core__RrMaxBelowPar(uint256 rrMax);
    error Core__HeadroomWithinCap(uint256 rr, uint256 rrMax);
    error Core__HeadroomNegative(uint256 sU, uint256 sR);
    error Core__ReferenceRateZero();
    /// @notice The unbooked loss is within what the vault's books can absorb, so no depth may be realized
    error Core__ForcedRealizationNotRequired(uint256 residual, uint256 vaultClaim);
    /// @notice The loss passes what the vault's books can absorb, and no live currency has depth left to realize
    error Core__NoLiquidCapacity(uint256 unmet);
    /// @notice A holder's claim would be paid ahead of a loss that is past the rent and not written off yet; the
    /// raise has to close the live currencies and write it off first
    error Core__ForcedRealizationRequired(uint256 pastVaultClaim, uint256 rent);
    /// @notice declareTermination was called on a currency the Guardian has not co-signed
    error Core__NotCosigned(bytes32 id);
    /// @notice A claim was made on a currency that is not terminated; a live currency exits through contraction
    error Core__NotTerminated(bytes32 id);
    /// @notice A claim asks for more dollars than are left in the currency's escrow
    error Core__ClaimExceedsEscrow(uint256 requested, uint256 available);
    /// @notice A currency's theta floor is outside the configured bounds
    error Core__ThetaMinOutOfRange(uint256 thetaMin, uint256 floor, uint256 ceiling);
    /// @notice The configured theta bounds are not a range: the floor is zero or the ceiling is below it
    error Core__ThetaMinBoundsOutOfRange(uint256 floor, uint256 ceiling);
    /// @notice The configured grace window is outside its configured bounds
    error Core__GraceWindowOutOfRange(uint256 graceWindow);
    /// @notice The configured grace-window bounds are not a range: the floor is zero or the ceiling is below it
    error Core__GraceWindowBoundsOutOfRange(uint256 floor, uint256 ceiling);
    /// @notice The currency is terminated and no longer takes this call
    error Core__CurrencyTerminated(bytes32 id);
    /// @notice DEPRECATED: setOtcPremiumLimit is closed - see setOtcPrices
    error Core__OtcPremiumNotPositive();
    /// @notice DEPRECATED: setOtcPremiumLimit is closed - see setOtcPrices
    error Core__OtcPremiumTooLarge(uint256 premiumLimit);
    /// @notice setOtcFloors was passed a retention share above the compiled ceiling
    error Core__OtcFloorTooHigh(uint256 floor, uint256 max);
    /// @notice An OTC fill changed the fiat token's supply; a fill only moves books, so the supply must not change
    error Core__OtcFiatLocationInvariantViolated(bytes32 ccy);
    /// @notice addLiquidity minted fewer shares than the caller's floor
    /// @param shares The shares the deposit minted
    /// @param minShares The floor the caller named
    error Core__SharesBelowMinimum(uint256 shares, uint256 minShares);
    /// @notice DEPRECATED: the vpAMM hook fills every swap in full or reverts with vpAMM__InsufficientReserves
    error Core__IncompleteFill(uint256 filled, uint256 requested);
    error Core__MaxFInExceeded(uint256 fIn, uint256 maxFIn);
    /// @notice An exact-out expansion produced less FT than requested
    error Core__ExactOutShortfall(uint256 produced, uint256 requested);
    /// @notice amountSpecified was type(int256).min, which cannot be negated into an exact-in amount
    error Core__AmountSpecifiedOutOfRange();

    error Governance__CuratorDelayAboveMax(uint256 executionDelay, uint256 max);
    /// @notice The execution window is zero or above MAX_EXECUTION_WINDOW.
    /// @dev Zero is what a missing config key parses to, and at zero a scheduled operation expires as it
    /// becomes valid, so nothing the Curator scheduled could execute.
    error Governance__ExpirationOutOfRange(uint32 expiration);
    /// @notice One of the four roles below the Admin is appointed to the zero address.
    /// @dev AccessManager grants a role to address(0) without complaint, so a zero Guardian would mean no
    /// pause and no veto, and a zero Owner no way to appoint a Curator. The Admin needs no check here:
    /// AccessManager's own constructor refuses a zero initial admin.
    error Governance__ZeroAppointment();
    /// @notice A binder called a second time for the same target class.
    error Governance__AlreadyBound();
    /// @notice A target handed to one of the binders carries no code.
    error Governance__TargetHasNoCode(address target);

    error Keeper__PoolPriceOutOfBand(uint160 sqrtPriceX96, uint160 minSqrtPriceX96, uint160 maxSqrtPriceX96);
    error Keeper__ZeroGovernance();
    /// @notice unlockCallback was called by something other than the PoolManager.
    error Keeper__NotPoolManager();
    /// @notice VifiGovernance does not admit caller at selector right now.
    error Keeper__NotAuthorized(address caller, bytes4 selector);
    /// @notice declareTermination was called by an address that is not a Curator.
    error Keeper__NotCurator(address caller);
    /// @notice A genesis lowered navL by more than the rounding allows.
    error Keeper__GenesisDilutesVault(uint256 navBefore, uint256 navAfter);
    /// @notice The core's USDC rose by less than the Issuer's stake.
    error Keeper__IssuerStakeShort(uint256 expected, uint256 received);

    error AYC__ZeroAdapter();
    error AYC__AdapterHasNoCode(address venue);
    error AYC__AlreadyListed(address venue);
    error AYC__NotListed(address venue);
    error AYC__WrongMetaVifi(address expected, address actual);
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

    /// @dev The vault's asset is not USDC, so its valuations would not be in USDC
    error ERC4626Adapter__AssetMismatch(address expected, address actual);

    error SusdsAdapter__ZeroSusds();
    error SusdsAdapter__ZeroPsm();
    error SusdsAdapter__PsmUsdcMismatch(address expected, address actual);
    error SusdsAdapter__PsmSusdsMismatch(address expected, address actual);
    error SusdsAdapter__PremiumBoundTooLoose(uint256 bps);

    error Factory__OracleGateRequired();
    error Factory__ProofRequestUnbound();
    error Factory__AmplificationMismatch(uint256 signed, uint256 hook);
    error Factory__CommitmentLockTooLong(uint256 commitmentLock);
    /// @notice createCurrency was called by an address other than the core's bound keeper.
    error Factory__NotKeeper();
    /// @notice The ssAMM hook's commitment lock is under the one-day minimum.
    error Factory__CommitmentLockTooShort(uint256 commitmentLock);
    error Factory__HookPermissionsMismatch(address hook, uint160 flags, uint160 expected);
    error Factory__AmplificationOutOfRange(uint256 a);
    error Factory__ssAMMFeeUnsupported(uint256 fee);
    error Factory__vpAMMFeeUnsupported(uint24 fee);
    error Factory__FeeRateOutOfRange(uint256 gamma);
    /// @notice The maxGamma_ constructor argument is zero or above MAX_GAMMA.
    /// @dev A currency may charge no fee, but a factory with a zero ceiling could never admit one that does,
    /// and zero is what a missing config key parses to.
    error Factory__FeeCeilingOutOfRange(uint256 maxGamma);
    error Factory__AlphaShareOutOfRange(uint256 alphaBps);
    /// @notice The vpAMM door was built for a different core, so it would refuse this core's
    /// genesis depth and every vpAMM swap.
    error Factory__vpAMMHookMetaVifiMismatch(address hook, address hookMetaVifi, address metaVifi);
    /// @notice DEPRECATED: the factory admits only a proxy of its VARQ beacon - see Factory__HookNotProxy
    error Factory__VARQHookMetaVifiMismatch(address hook, address hookMetaVifi, address metaVifi);
    /// @notice DEPRECATED: the factory admits only a proxy of its VARQ beacon - see Factory__HookNotProxy
    error Factory__VARQHookUsdcMismatch(address hook, address hookUsdc, address usdc);
    /// @notice A hook beacon was built for a core other than this factory's.
    error Factory__BeaconMetaVifiMismatch(address beacon, address beaconMetaVifi, address metaVifi);
    /// @notice A hook beacon was built for another kind of contract than the hook it is meant to deploy.
    error Factory__BeaconKindMismatch(address beacon, DataTypes.UpgradeKind kind, DataTypes.UpgradeKind expected);
    /// @notice A hook beacon's v4 permission bits are not those of the hook it is meant to deploy.
    error Factory__BeaconFlagsMismatch(address beacon, uint160 flags, uint160 expected);
    /// @notice The hook was not deployed by the factory's beacon for that kind of hook.
    error Factory__HookNotProxy(address hook);

    error Lens__ZeroMetaVifi();

    error Token__NotMetaVifi();

    /// @notice An upgrade of a contract around the core was called by an account other than the core's upgrader
    error Upgrade__NotAuthorized(address caller, bytes4 selector);
    /// @notice An upgrade of a contract around the core was called inside an open v4 lock
    error Upgrade__DuringLock();
    /// @notice The new address answers with the identity of another address, as a proxy of logic does
    error Upgrade__DelegatedLogic(address logic);
    /// @notice The new logic is made for another kind of contract, or a logic contract is built with no kind
    error Upgrade__WrongKind(DataTypes.UpgradeKind kind);
    /// @notice The new logic was built with another core
    error Upgrade__WrongCore(address core);

    /// @notice A hook logic or a hook proxy address does not carry its beacon's v4 permission bits
    error HookBeacon__WrongFlags(address account);

    /// @notice varqCallback was called by an address other than the core
    error VARQ__NotMetaVifi();
    /// @notice bind or a pool initialization came from an address other than the core's bound factory
    error VARQ__NotFactory();
    /// @notice bind was called a second time
    error VARQ__AlreadyBound();
    /// @notice A second pool key named this hook
    error VARQ__AlreadyInitialized();
    /// @notice Someone tried to add liquidity; the hook prices every swap itself
    error VARQ__LiquidityNotAllowed();
    /// @notice The key has no USDC leg or charges a pool fee
    error VARQ__KeyNotVARQ();
    /// @notice initialize was given a config, and the hook takes none
    error VARQ__ConfigLength(uint256 length);

    error ssAMM__ProtocolPaused(uint256 until);
    error ssAMM__CurrencyPaused(bytes32 id, uint256 until);
    /// @notice DEPRECATED: the core is fixed in the hook's logic, so a bind names no core
    error ssAMM__ZeroMetaVifi();
    error ssAMM__NotKeeper();
    error ssAMM__NothingEscrowed();
    error ssAMM__EscrowRefused();
    error ssAMM__ZeroAmplification();
    /// @notice initialize was given a config that is not the hook's two parameters
    error ssAMM__ConfigLength(uint256 length);
    /// @notice A pool naming this hook was initialized, or the hook was bound, by an address other than the core's
    /// bound factory
    error ssAMM__NotFactory();
    error ssAMM__NoLiquidityToAdd();
    error ssAMM__InsufficientShares();
    error ssAMM__UnsupportedDecimals(address token, uint8 tokenDecimals);
    /// @notice bindCurrency was called a second time
    error ssAMM__AlreadyBound();
    /// @notice DEPRECATED: bindCurrency admits the core's bound factory - see ssAMM__NotFactory
    error ssAMM__NotInitializer();
    /// @notice A function only the core may call was called by someone else. An unbound hook refuses every
    /// caller, the core included
    error ssAMM__NotMetaVifi();
    /// @notice The hook was asked to run a PoolManager callback; it never opens a lock of its own
    error ssAMM__NoUnlock();
    /// @notice removeLiquidity was called before the owner's commitment lock ran out
    /// @param unlockAt The first timestamp at which the owner's pending shares can be withdrawn
    error ssAMM__CommitmentLocked(uint256 unlockAt);
    error ssAMM__InsufficientReserves();
    error ssAMM__SwapAmountTooLarge();
    error ssAMM__SwapAmountTooSmall();
    error ssAMM__InvariantNotRestored();
    error ssAMM__InsufficientInitialLiquidity();
    error ssAMM__ShareRecipientNotAnAddress(bytes32 userInputSalt);

    /// @notice DEPRECATED: the vpAMM hook consumes the whole swap amount, so v4 charges no protocol fee on it
    error vpAMM__ProtocolFeeSet(uint24 protocolFee);
    /// @notice An address other than the core's bound factory tried to initialize a pool naming this hook
    error vpAMM__UnauthorizedvpAMMInitialize(address sender);
    /// @notice An address other than the core tried to swap the vpAMM
    error vpAMM__UnauthorizedvpAMMSwap(address sender);
    /// @notice An address tried to add tick liquidity to the vpAMM, or an address other than the core tried to
    /// deposit or withdraw its reserves
    error vpAMM__UnauthorizedvpAMMLiquidity(address sender);
    /// @notice Someone tried to donate to the vpAMM; every sender is refused
    error vpAMM__UnauthorizedvpAMMDonation(address sender);
    /// @notice The vpAMM was asked for at least a whole reserve, or one of its reserves is empty
    error vpAMM__InsufficientReserves();
    /// @notice A deposit or withdrawal's two amounts do not sit on the pool's price
    /// @param skew The gap between the two cross products of the amounts and the reference reserves
    /// @param allowed The most the gap may be, the larger of the two reference reserves
    error vpAMM__SliceOffPrice(uint256 skew, uint256 allowed);
    /// @notice A deposit or withdrawal would leave one reserve at zero and the other not
    /// @param reserve0 The currency0 reserve it would leave
    /// @param reserve1 The currency1 reserve it would leave
    error vpAMM__ReservesUnbalanced(uint256 reserve0, uint256 reserve1);
    /// @notice The hook holds fewer ERC-6909 claims on a currency than its reserve of it
    /// @param claims The claims the hook holds
    /// @param reserve The reserve the claims must cover
    error vpAMM__ClaimsShort(uint256 claims, uint256 reserve);
    /// @notice A deposit or withdrawal named a pool key whose hook is another contract
    error vpAMM__KeyNotThisHook();

    /// @notice The protocol rate is zero, so the exit cannot be sized
    error ExitMath__ZeroRate();

    /// @notice The premium is zero, so the vpAMM would open with no fiat and could not quote
    error GenesisMath__ZeroPremium();
    /// @notice The vpAMM's fiat seed rounds to zero, so the pool could not quote
    /// @dev Caught here so the factory refuses the currency before it deploys anything
    error GenesisMath__ZeroPoolLeg();
    /// @notice The premium is too large for the fiat mint to cover the vpAMM seed and the Issuer's share
    /// @param fmr The reference rate plus the premium, WAD
    /// @param ceiling The most that sum may be, WAD
    error GenesisMath__Infeasible(uint256 fmr, uint256 ceiling);

    /// @notice Newton's method did not settle to within 1 wei in MAX_ITERATIONS steps
    /// @dev Reverts rather than return an unsettled value
    error ssAMMMath__DidNotConverge();
    /// @notice The inputs to y are too large to compute with: an intermediate value would overflow
    /// @dev y takes the invariant as a free input, so this is how it refuses a pair that no reserves produce
    error ssAMMMath__OutOfDomain();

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
