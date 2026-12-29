// Invariants of the registry and the books through a second registration. Own file: the genesis run files bring these rules in.

import "../setup/currency/MetaVifi_currency_multi_genesis.spec";
import "../setup/currency/MetaVifi_currency_genesis_definitions.spec";

// MV-VS-93: with at most two currencies registered, every id the registry lists names a registered currency.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
invariant listedCurrencyRegisteredForAnyId(env e)
    forall mathint i. 0 <= i && i < ghostMvCurrencyIdsLength
        => ghostMvCurrencyFt[ghostMvCurrencyIdsElements[i]] != 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
    }
}

// MV-VS-94: with at most two currencies registered, every registered currency is listed in the registry.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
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

// MV-VS-95: with at most two currencies registered, every registered currency carries a nonzero theta floor.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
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

// MV-VS-96: with at most two currencies registered, an unregistered nonzero id carries no pause deadline.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
invariant unregisteredCurrencyNotPausedForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvPausedUntilOf256[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-97: with at most two currencies registered, an unregistered nonzero id carries no termination cosign.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
invariant unregisteredCurrencyNotCosignedForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvCosignedAtOf256[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-98: with at most two currencies registered, an unregistered nonzero id has spent no defend budget.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
invariant unregisteredCurrencyHasNoDefendSpendForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvDefendSpentOf256[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-99: with at most two currencies registered, an unregistered nonzero id has no defend window started.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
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

// MV-VS-101: with two currencies at most, an unregistered nonzero id carries no OTC fiat retention floor.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
invariant unregisteredCurrencyHasNoRetentionFloorForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvOtcFloorZF128[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-102: with two currencies at most, an unregistered nonzero id carries no OTC redemption retention floor.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
invariant unregisteredCurrencyHasNoRedemptionFloorForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvOtcFloorZR128[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-103: with at most two currencies registered, an unregistered nonzero id carries no rent index.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
invariant unregisteredCurrencyHasNoRentIndexForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvRentPerShare256[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-104: with at most two currencies registered, an unregistered nonzero id carries no theta breach record.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
invariant unregisteredCurrencyHasNoBreachRecordForAnyId(env e)
    forall bytes32 id. id != to_bytes32(0) && ghostMvCurrencyFt[id] == 0 => ghostMvThetaClockBreachedAt40[id] == 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
        requireInvariant listedCurrencyRegisteredForAnyId(e);
        requireInvariant registeredCurrencyListedForAnyId(e);
    }
}

// MV-VS-105: with at most two currencies registered, the registry never lists one id twice.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
invariant currencyIdsUniqueForAnyId(env e)
    // PROVER: the registry holds at most two ids, so distinctness is written over its two positions.
    ghostMvCurrencyIdsLength == 2 => ghostMvCurrencyIdsElements[0] != ghostMvCurrencyIdsElements[1]
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
    }
}

// MV-VS-107: the lowest theta floor the core admits is positive.
invariant thetaFloorIsPositiveForAnyId()
    _MetaVifi.thetaMinFloor() > 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) }

// MV-VS-115: with at most two currencies registered, only a registered id carries a theta floor.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
invariant thetaFloorOnlyOnRegisteredForAnyId(env e)
    forall bytes32 id. ghostMvThetaMinOf256[id] != 0 => ghostMvCurrencyFt[id] != 0
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    preserved with (env eFunc) {
        SETUP_MV(e, eFunc);
    }
}

// MV-VS-116: with two currencies at most, every registered theta floor is at least the lowest admitted.
// UNSAFE: mark, loss and termination calls are cut; we lose a break inside them and a third registration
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
