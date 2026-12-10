// Invariants of the registry and the books through a second registration. Own file: the genesis run files bring these rules in.

import "../setup/currency/MetaVifi_currency_multi_genesis.spec";
import "../setup/currency/MetaVifi_currency_genesis_definitions.spec";

// MV-VS-93: every id the currency registry lists names a registered currency, the second registration included.
invariant listedCurrencyRegisteredForAnyId(env e)
    forall mathint i. 0 <= i && i < ghostMvCurrencyIdsLength
        => ghostMvCurrencyFt[ghostMvCurrencyIdsElements[i]] != 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
    }
}

// MV-VS-94: every registered currency is listed in the currency registry, the second registration included.
invariant registeredCurrencyListedForAnyId(env e)
    // PROVER: the registry holds at most two ids, so membership is written over its two positions.
    forall bytes32 id. ghostMvCurrencyFt[id] != 0
        => (ghostMvCurrencyIdsLength > 0 && ghostMvCurrencyIdsElements[0] == id)
            || (ghostMvCurrencyIdsLength > 1 && ghostMvCurrencyIdsElements[1] == id)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
    }
}

// MV-VS-95: every registered currency carries a nonzero theta floor, the second registration included.
invariant registeredCurrencyHasThetaFloorForAnyId(env e)
    forall bytes32 id. ghostMvCurrencyFt[id] != 0 => ghostMvThetaMinOf256[id] != 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant thetaFloorIsPositiveForAnyId();
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-96: a nonzero currency id still to be registered carries no pause deadline.
invariant unregisteredCurrencyNotPausedForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvPausedUntilOf256[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-97: a nonzero currency id still to be registered carries no termination cosign.
invariant unregisteredCurrencyNotCosignedForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvCosignedAtOf256[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-98: a nonzero currency id still to be registered has spent no defend budget.
invariant unregisteredCurrencyHasNoDefendSpendForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvDefendSpentOf256[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-99: a nonzero currency id still to be registered has no defend window started.
invariant unregisteredCurrencyHasNoDefendWindowForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvDefendWindowStartOf256[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-100: a nonzero currency id still to be registered carries no OTC premium limit.
invariant unregisteredCurrencyHasNoOtcLimitForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0
        => ghostMvOtcPremiumLimit128[id] == 0 && ghostMvOtcPRev128[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-101: a nonzero currency id still to be registered carries no OTC fiat retention floor.
invariant unregisteredCurrencyHasNoRetentionFloorForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvOtcFloorZF128[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-102: a nonzero currency id still to be registered carries no OTC redemption retention floor.
invariant unregisteredCurrencyHasNoRedemptionFloorForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvOtcFloorZR128[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-103: a nonzero currency id still to be registered carries no rent index.
invariant unregisteredCurrencyHasNoRentIndexForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvRentPerShare256[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-104: a nonzero currency id still to be registered carries no theta breach record.
invariant unregisteredCurrencyHasNoBreachRecordForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvThetaClockBreachedAt40[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-105: the currency registry never lists one id twice, the second registration included.
invariant currencyIdsUniqueForAnyId(env e)
    // PROVER: the registry holds at most two ids, so distinctness is written over its two positions.
    ghostMvCurrencyIdsLength == 2 => ghostMvCurrencyIdsElements[0] != ghostMvCurrencyIdsElements[1]
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
    }
}

// MV-VS-107: the theta floor every registration is checked against is positive, on the genesis lane.
invariant thetaFloorIsPositiveForAnyId()
    _MetaVifi.thetaMinFloor() > 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) }

// MV-VS-115: a currency id carries a theta floor only once it is registered, the second registration included.
invariant thetaFloorOnlyOnRegisteredForAnyId(env e)
    forall bytes32 id. ghostMvThetaMinOf256[id] != 0 => ghostMvCurrencyFt[id] != 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
    }
}

// MV-VS-116: every registered currency's theta floor is at least the protocol's lowest admitted floor.
invariant registeredThetaFloorAtLeastTheCoreBoundForAnyId(env e)
    // PROVER: no quantifier may hold a contract call, so the bound is written over the two pinned ids.
    (ghostMvCurrencyFt[ghostMvCurrencyIdOne] != 0
        => ghostMvThetaMinOf256[ghostMvCurrencyIdOne] >= _MetaVifi.thetaMinFloor())
    && (ghostMvCurrencyFt[ghostMvCurrencyIdTwo] != 0
        => ghostMvThetaMinOf256[ghostMvCurrencyIdTwo] >= _MetaVifi.thetaMinFloor())
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
    }
}
