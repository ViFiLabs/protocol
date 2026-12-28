// Entry file for the core's invariants; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_baseline_cuts.spec";

// UNSAFE: conf cuts addLiquidity, claimFiat, claimRent, drawFloat, collectManagerFee, delistAdapter from the USDC cover

// The ledger group.
// UNSAFE: conf cuts expansion, contraction from every property
use invariant reservationWithinFloat;
use invariant custodySlackNonNegative;
use invariant liveHeadroomNonNegative;
use invariant redemptionSupplyIsPositionPlusParked;
use invariant parkedFiatHeld;
use invariant redemptionHeldOnlyByCoreAndPool;
use invariant poolRedemptionIsPosition;

// The pause group.
use invariant globalPauseCopiesAgree;
use invariant globalPauseWithinLongestPause;
use invariant currencyPauseWithinLongestPause;
use invariant globalPauseAboveEnvFloor;
use invariant currencyPauseAboveEnvFloor;
use invariant cosignNotAfterNow;
use invariant cosignAboveEnvFloor;
use invariant defendWindowStartNotAfterNow;
use invariant defendWindowStartAboveEnvFloor;

// The ramp group.
use invariant rampInitialCapPositive;
use invariant rampInitialCapWithinCompiledMaximum;
use invariant rampStepPositive;
use invariant rampStepWithinCompiledMaximum;
use invariant rampCeilingAtLeastInitialCap;
use invariant rampCeilingWithinCompiledMaximum;
use invariant rampWindowAtLeastOneDay;

// The registry group.
use invariant listedCurrencyRegistered;
use invariant registeredCurrencyListed;
use invariant otcRetentionFloorWithinOne;
use invariant otcRedemptionFloorWithinOne;
use invariant thetaFloorIsPositive;
use invariant rrMaxAtLeastPar;

// The retired group.
use invariant unregisteredCurrencyNotPaused;
use invariant unregisteredCurrencyNotCosigned;
use invariant unregisteredCurrencyHasNoDefendSpend;
use invariant unregisteredCurrencyHasNoDefendWindow;
use invariant unregisteredCurrencyHasNoOtcLimit;
use invariant unregisteredCurrencyHasNoRetentionFloor;
use invariant unregisteredCurrencyHasNoRedemptionFloor;
use invariant unregisteredCurrencyHasNoRentIndex;
use invariant unregisteredCurrencyHasNoBreachRecord;

// The termination group.
use invariant terminatedHasLockedRate;
use invariant lockedRateImpliesTerminated;
use invariant terminatedHasNoParkedRedemption;
use invariant terminatedHasNoHub;
use invariant terminatedHasNoVaultFees;

// The theta group.
use invariant belowFloorImpliesOpenBreach;
use invariant noBreachRecordHasNoStretchStart;
use invariant noBreachRecordHasNoHeldStart;
use invariant noBreachRecordHasNoTimeBelow;
use invariant noBreachRecordHasNoPausedTime;
use invariant noBreachRecordHasNoPauseStart;
use invariant unsettledPauseStartIffBelowFloor;
use invariant breachStartNotAfterHeldStart;
use invariant heldStartNotAfterStretchStart;
use invariant stretchStartNotAfterNow;
use invariant pauseStartNotBeforeStretchStart;
use invariant pauseStartNotAfterNow;
use invariant breachRecordAboveEnvFloor;

// The venues group.
use invariant listVenuesAreListed;
use invariant listedVenueInList;
use invariant venueListUnique;
use invariant closedVenueStaysListed;
use invariant closedVenueHasNoCap;
use invariant unlistedVenueHasNoCap;
use invariant unlistedVenueHasNoGainCeiling;
use invariant unlistedVenueHasNoMaxAge;
use invariant unlistedVenueHasNoFreezeWindow;
use invariant unlistedVenueNotSilent;
use invariant unlistedVenueHasNoWatermark;
use invariant listedVenueMaxAgeAtLeastOneDay;
use invariant listedVenueMaxAgeAtMostThirtyDays;
use invariant listedVenueGainCeilingAtMostWhole;
use invariant listedVenueFreezeWithinLongestPause;
use invariant listedVenueRaiseStampAboveEnvFloor;
use invariant venueRaiseStampNotAfterNow;
use invariant venueSilenceNotAfterNow;
use invariant listedVenueImpliesExemptionSpent;

// The registry group, continued.
use invariant pauseMaxWithinOneWeek;
use invariant defendWindowAtLeastOneDay;
use invariant defendCapWithinCompiledMaximum;

// The retired group, continued.
use invariant retiredClockRecordsStayEmpty;

// The theta group, continued.
use invariant breachTimeWithinTheRecordsAge;
