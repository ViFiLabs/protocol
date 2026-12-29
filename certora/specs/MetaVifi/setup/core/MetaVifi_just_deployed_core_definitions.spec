// The start of the three second-binding examples: the core as its constructor leaves it, and two calls that bind.

import "MetaVifi_real_unread_limits_definitions.spec";

methods {
    function MetaVifiHarness.pauseMax() external returns (uint256) envfree;
    function MetaVifiHarness.rrMax() external returns (uint256) envfree;
}

// The core's storage before its first call: no pointer, no venue, no currency and no money, on the config's limits.
function mvCoreJustDeployed(env e) {
    require(ghostMvVault == 0 && ghostMvFactory == 0 && ghostMvKeeper == 0 && ghostMvAdapter == 0,
        "SCOPE: no vault, factory, keeper or old adapter, as the constructor leaves the core");
    require(ghostMvCurrencyIdsLength == 0 && ghostMvAycVenuesLength == 0 && !ghostMvAycExemptionSpent,
        "SCOPE: no currency registered, and no venue ever listed");
    require(ghostMvAU256 == 0 && ghostMvTU256 == 0 && ghostMvAResU256 == 0, "SCOPE: the vault's books at zero");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvPausedForOf256 == 0
        && ghostMvPauseStartedAtOf256 == 0 && ghostMvRetiredThetaBreachedAtOf256 == 0,
        "SCOPE: no pause ever set, and nothing in the old theta fields");
    mvFirstCurrencySlotIsEmpty();
    mvRealDeploymentLimits(e);
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
}

// Every field the scene keeps of its first currency, all zero until a registration writes them.
function mvFirstCurrencySlotIsEmpty() {
    require(ghostMvOneCurrencyFt == 0 && ghostMvOneCurrencyRt == 0 && ghostMvOneCurrencyRwaFiat == 0
        && ghostMvOneCurrencyIssuer == 0 && ghostMvOneCurrencyRateSource == 0
        && !ghostMvOneCurrencyFtIsCurrency0 && !ghostMvOneCurrencyTerminated,
        "SCOPE: the currency slot not written yet, its tokens and roles");
    require(ghostMvOneCurrencyVpammKeyCurrency0 == 0 && ghostMvOneCurrencyVpammKeyCurrency1 == 0
        && ghostMvOneCurrencyVpammKeyHooks == 0 && ghostMvOneCurrencyVpammKeyFee24 == 0
        && ghostMvOneCurrencyVpammKeyTickSpacing24 == 0
        && ghostMvOneCurrencySsammKeyCurrency0 == 0 && ghostMvOneCurrencySsammKeyCurrency1 == 0
        && ghostMvOneCurrencySsammKeyHooks == 0 && ghostMvOneCurrencySsammKeyFee24 == 0
        && ghostMvOneCurrencySsammKeyTickSpacing24 == 0
        && ghostMvOneCurrencyVarqKeyCurrency0 == 0 && ghostMvOneCurrencyVarqKeyCurrency1 == 0
        && ghostMvOneCurrencyVarqKeyHooks == 0 && ghostMvOneCurrencyVarqKeyFee24 == 0
        && ghostMvOneCurrencyVarqKeyTickSpacing24 == 0,
        "SCOPE: the currency slot not written yet, its three pool keys");
    require(ghostMvOneCurrencyGamma256 == 0 && ghostMvOneCurrencyAlphaBps256 == 0
        && ghostMvOneCurrencyProvision256 == 0 && ghostMvOneCurrencyBuffer256 == 0
        && ghostMvOneCurrencyPremium256 == 0 && ghostMvOneCurrencyGenesisOr256 == 0
        && ghostMvOneThetaMinOf256 == 0,
        "SCOPE: the currency slot not written yet, its settings");
    require(ghostMvOneCurrencyXR256 == 0 && ghostMvOneCurrencyHU256 == 0 && ghostMvOneCurrencyZF256 == 0
        && ghostMvOneCurrencyZR256 == 0 && ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0
        && ghostMvOneCurrencySU256 == 0 && ghostMvOneCurrencyLockedD256 == 0 && ghostMvOneRentPerShare256 == 0
        && currentContract.currencies[ghostMvCurrencyIdOne].sLossU == 0
        && currentContract.currencies[ghostMvCurrencyIdOne].bLossU == 0,
        "SCOPE: the currency slot not written yet, its books");
    require(ghostMvOneOtcPRev128 == 0 && ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcFloorZF128 == 0
        && ghostMvOneOtcFloorZR128 == 0 && ghostMvOneDefendSpentOf256 == 0 && ghostMvOneDefendWindowStartOf256 == 0
        && ghostMvOnePausedUntilOf256 == 0 && ghostMvOneCosignedAtOf256 == 0,
        "SCOPE: the currency slot not written yet, its OTC desk, defend window, pause and cosign");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockHeldSince40 == 0
        && ghostMvOneThetaClockPauseStartedAt40 == 0 && ghostMvOneThetaClockPausedFor40 == 0
        && ghostMvOneThetaClockSince40 == 0,
        "SCOPE: the currency slot not written yet, its theta clock");
}

// Two calls to one binder, both let through by governance, so only the pointer the first one sets can stop the second.
function setupMvTwoBindings(env e1, env e2, address first, address second, uint32 binder) {
    mvCoreJustDeployed(e1);
    require(to_mathint(e1.block.timestamp) == 1794787200 && to_mathint(e2.block.timestamp) == 1794790800,
        "SCOPE: the first binding a day before the first registration, the second an hour later");
    require(e1.msg.value == 0 && e2.msg.value == 0, "SCOPE: neither call carries ether, which a binder refuses");
    require(mvGovernanceAllows(e1.msg.sender, binder) && mvGovernanceAllows(e2.msg.sender, binder),
        "SCOPE: governance lets both callers bind at once, so the second is not refused for its caller");
    require(mvRealIsAPlainAddress(e1.msg.sender) && mvRealIsAPlainAddress(e2.msg.sender)
        && e1.msg.sender != _MetaVifi && e2.msg.sender != _MetaVifi,
        "SCOPE: each caller is an address of its own, not the core, a library of it or a precompile");
    require(mvRealIsAPlainAddress(first) && mvRealIsAPlainAddress(second) && first != second
        && first != _MetaVifi && second != _MetaVifi,
        "SCOPE: the two contracts to bind are two addresses of their own, neither the core nor zero");
}
