// Hook invariants with the core: rent debt, theta clock and breach, allowances, share sums, locked minimum. Own file: the others import it.

import "setup/MetaVifi_LinkedssAMMHook_base.spec";
import "setup/MetaVifi_LinkedssAMMHook_definitions.spec";

// MS-VS-01: a Guarantor's rent debt never exceeds its active shares' earnings at the rent index.
invariant rentDebtWithinEarnedAtTheCoreIndex(env e)
    forall address h. h != 0
        => ghostSsRentDebtOf256[h] * WAD_SS_CVL() <= ghostSsShares256[h] * ghostMvOneRentPerShare256
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } { preserved with (env eFunc) { SETUP_MS(e, eFunc); } }

// MS-VS-02: a live currency's theta clock reads below the floor exactly while theta is below it.
invariant thetaClockReadsTheLiveTheta(env e)
    ghostMvOneCurrencyFt != 0 && !ghostMvOneCurrencyTerminated
        => (ghostMvOneThetaClockBelow <=> _MetaVifi.theta(ghostMvCurrencyIdOne) < ghostMvOneThetaMinOf256)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    preserved with (env eFunc) {
        SETUP_MS(e, eFunc);
        requireInvariant belowFloorImpliesOpenBreachWithTheRealHook(e);
    }
}

// MS-VS-04: the protocol never leaves the stable pool's hook an allowance over its FT.
// NOTE: The expansion swap step and its reach at a pinned point read on separate jobs; the join is not prover-checked.
invariant coreLeavesTheHookNoFtAllowance(env e)
    ghostERC20Allowances256[ghostMvOneCurrencyFt][_MetaVifi][_ssAMMHook] == 0
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } { preserved with (env eFunc) { SETUP_MS(e, eFunc); } }

// MS-VS-05: the protocol never leaves the stable pool's hook an allowance over its rwaFiat.
// NOTE: The expansion swap step and its reach at a pinned point read on separate jobs; the join is not prover-checked.
invariant coreLeavesTheHookNoFiatAllowance(env e)
    ghostERC20Allowances256[ghostMvOneCurrencyRwaFiat][_MetaVifi][_ssAMMHook] == 0
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } { preserved with (env eFunc) { SETUP_MS(e, eFunc); } }

// MS-VS-06: every owner's active shares, the locked minimum included, sum to the pool's active total.
// NOTE: The expansion swap step and its reach at a pinned point read on separate jobs; the join is not prover-checked.
invariant activeSharesSumToTheTotalWithTheRealCore(env e)
    ghostSsTotalShares256 == SS_SHARES_SUM()
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    preserved with (env eFunc) {
        SETUP_MS(e, eFunc);
        requireInvariant lockedRowHeldExactlyWhileThePoolHasSharesWithTheRealCore(e);
    }
}

// MS-VS-07: under the protocol, the pool locks the minimum exactly while it has active shares.
// NOTE: The expansion swap step and its reach at a pinned point read on separate jobs; the join is not prover-checked.
invariant lockedRowHeldExactlyWhileThePoolHasSharesWithTheRealCore(env e)
    ghostSsShares256[0] == (ghostSsTotalShares256 != 0 ? MINIMUM_LIQUIDITY_SS_CVL() : 0)
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    preserved requestRemoveLiquidity(bytes32 id, address owner, uint256 shares) with (env eFunc) {
        SETUP_MS(e, eFunc);
        requireMsOwnerExitStart(e, owner);
    }
    preserved claimBook(bytes32 id, address owner) with (env eFunc) {
        SETUP_MS(e, eFunc);
        requireMsOwnerExitStart(e, owner);
    }
    preserved with (env eFunc) { SETUP_MS(e, eFunc); }
}

// MS-VS-08: with the real pool, a theta clock below its floor has an open breach record.
// NOTE: The expansion swap step and its reach at a pinned point read on separate jobs; the join is not prover-checked.
invariant belowFloorImpliesOpenBreachWithTheRealHook(env e)
    ghostMvOneThetaClockBelow => ghostMvOneThetaClockBreachedAt40 != 0
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } { preserved with (env eFunc) { SETUP_MS(e, eFunc); } }
