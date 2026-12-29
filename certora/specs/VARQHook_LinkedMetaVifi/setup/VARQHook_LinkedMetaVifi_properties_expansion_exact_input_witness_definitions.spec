// The witness's state beyond the point's pins: every further value one satisfying model of the exact-in point gave,
// the theta clock, pause, defend, desk and key fields, the vpAMM pool, the core's position and the range's prices.
function requireQmExactInputWitnessFullPoint() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -884709, 884709, to_bytes32(0));
    require(ghostMvOneThetaMinOf256 == 15048909, "SCOPE: the witness's theta floor");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBelowFor40 == 2 && ghostMvOneThetaClockPausedFor40 == 1,
        "SCOPE: the witness's theta clock, above the floor, and its two durations");
    require(ghostMvOneThetaClockSince40 == 1794873601 && ghostMvOneThetaClockBreachedAt40 == 1767225600
        && ghostMvOneThetaClockHeldSince40 == 1767225600 && ghostMvOneThetaClockPauseStartedAt40 == 1767225600,
        "SCOPE: the witness's theta clock times, its since at the swap's block");
    require(ghostMvOnePausedUntilOf256 == 1767225601 && ghostMvPausedUntilOfZero256 == 1767225600
        && ghostMvPausedUntil256 == 0,
        "SCOPE: the witness's pause deadlines, the currency's and the clocks' global one long past, the gate's unset");
    require(ghostMvOneCosignedAtOf256 == 1767225600 && ghostMvOneDefendWindowStartOf256 == 1767225600
        && ghostMvOneDefendSpentOf256 == 0, "SCOPE: the witness's co-sign and defend window, nothing defended");
    require(ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0, "SCOPE: the witness's OTC floors");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt
        && ghostMvOneCurrencyVarqKeyCurrency1 == ghostMvOneCurrencyFt,
        "SCOPE: the witness's key orders, the FT first in the ssAMM key and second in the VARQ key");
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 32767, "SCOPE: the witness's vpAMM tick spacing");
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 1461446703485210103287273052203988822378723970341
        && ghostPoolManagerTick[pm][pid] == -1 && ghostPoolManagerLiquidity128[pm][pid] == 12
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 12,
        "SCOPE: the witness's vpAMM pool, one below v4's top price at tick -1, the core's position its liquidity");
    require(ghostSqrtPriceAtTick(-884709) == 79228162514264337593543950334
        && ghostSqrtPriceAtTick(884709) == 79228162514264337593543950338,
        "SCOPE: the TickMath summary's prices at the ends of the core's range, the witness's");
}
