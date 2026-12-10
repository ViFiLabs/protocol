// The gate's rate is no newer than OracleZk's, a bound currency is registered, and the gate's limits hold. Own file: the others import it.

import "setup/OracleGate_LinkedOracleZk_base.spec";
import "../OracleGate/OracleGate_valid_state.spec";
import "../OracleZk/OracleZk_valid_state.spec";
import "setup/OracleGate_LinkedOracleZk_definitions.spec";

// GZ-VS-01: the gate's accepted rate is never newer than the latest rate its OracleZk holds for the currency.
invariant acceptedPublicationNotAheadOfLatestPrint(env e)
    ghostOgAcceptedPublishedAt64 <= ghostOzPrintPublishedAt64
filtered { f -> !EXCLUDED_FUNCTION_GZ(f) } { preserved with (env eFunc) { SETUP_CORE_GZ(e, eFunc); } }

// GZ-VS-28: a currency whose proof request OracleZk holds bound is a currency the gate has registered.
invariant boundRequestOnlyForRegisteredCurrency(env e)
    ghostOzProofRequestVerifier != 0 => ghostOgAcceptedRate128 != 0
filtered { f -> !EXCLUDED_FUNCTION_GZ(f) } { preserved with (env eFunc) { SETUP_CORE_GZ(e, eFunc); } }

// GZ-VS-02: a registered currency's band is never below the smallest band the gate allows.
use invariant registeredBandAtLeastMinimum;

// GZ-VS-03: a registered currency's band never exceeds the widest band the gate allows.
use invariant registeredBandAtMostMaximum;

// GZ-VS-04: a registered currency's move budget per window is never below the smallest budget the gate allows.
use invariant registeredMoveBudgetAtLeastMinimum;

// GZ-VS-05: a registered currency's move budget per window never exceeds the largest budget the gate allows.
use invariant registeredMoveBudgetAtMostMaximum;

// GZ-VS-06: a registered currency's allowed age is never below the shortest age the gate allows.
use invariant registeredObservationAgeAtLeastMinimum;

// GZ-VS-07: a registered currency's allowed age never exceeds the longest age the gate allows.
use invariant registeredObservationAgeAtMostMaximum;

// GZ-VS-08: a registered currency's move window is never shorter than the shortest window the gate allows.
use invariant registeredMoveWindowAtLeastMinimum;

// GZ-VS-09: a registered currency's move window is never longer than the longest window the gate allows.
use invariant registeredMoveWindowAtMostMaximum;

// GZ-VS-10: a registered currency's staleness age is never below the shortest age the gate allows.
use invariant registeredStalenessAgeAtLeastMinimum;

// GZ-VS-11: a registered currency's staleness age never exceeds the longest age the gate allows.
use invariant registeredStalenessAgeAtMostMaximum;

// GZ-VS-12: a registered currency's staleness age is always longer than its allowed age.
use invariant registeredStalenessAgeExceedsObservationAge;

// GZ-VS-13: a currency whose move window has started has a positive accepted rate.
use invariant startedWindowImpliesPositiveRate;

// GZ-VS-14: the gate never records an acceptance later than the current block.
use invariant acceptanceNotAfterNow;

// GZ-VS-15: a registered currency's last acceptance is never earlier than the assumed earliest block time.
use invariant registeredAcceptanceAboveEnvFloor;

// GZ-VS-16: the signed time behind the accepted rate is never later than the acceptance itself.
use invariant acceptedPublicationNotAfterAcceptance;

// GZ-VS-17: a price update is accepted no later than the gate's longest allowed age after its signed time.
use invariant acceptedPrintObservedWithinLongestAgeOfAcceptance;

// GZ-VS-19: a registered currency's move window ends at most the longest window the gate allows after now.
use invariant registeredWindowEndWithinLongestWindowOfNow;

// GZ-VS-20: the moves spent in a window never exceed the largest move budget the gate allows.
use invariant spentMoveBudgetAtMostLargestBudget;

// GZ-VS-21: a window's moves are spent only after a price update has been accepted.
use invariant spentMoveBudgetImpliesAnAcceptedPrint;
