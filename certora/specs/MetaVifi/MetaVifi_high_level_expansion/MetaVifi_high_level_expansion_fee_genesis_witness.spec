// The expansion fee row's reach at the swap-door witnesses' full point, in its own scene. Own file: a pinned witness.

import "MetaVifi_high_level_expansion_fee.spec";
import "../setup/core/MetaVifi_deployment_bounds.spec";

// At the config's 20 bps fee both sides of the assert are 2000 units of the one USDC; a pin after the call holds the
// model to the code's figures. SAT shows the assert reached; UNSAT decides nothing.
function mvHl12PinFullPoint(env e) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated, "SCOPE: one live currency");
    dbOneCurrencyDeploymentParameters(e);
    dbOneCurrencyRegistration(_MetaVifi.usdc(), pm);
    dbHookFlags(ghostMvOneCurrencyVpammKeyHooks, DB_VPAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencySsammKeyHooks, DB_SSAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencyVarqKeyHooks, DB_VARQ_HOOK_FLAGS());
    dbOneCurrencyClockState(e);
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "SCOPE: the vpAMM at the config's tick spacing, FT as currency1");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == 66450000000000000000000000
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 50000000000000000000000,
        "SCOPE: the supplies a registration with the deployment's genesis set mints, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyXR256 == 50000000000000000000000,
        "SCOPE: the escrow, hub and pooled redemption books such a registration leaves, its hub moved into escrow");
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110093601,
        "SCOPE: the core's full-range vpAMM position at the premium, holding the genesis legs");
    require(ghostMvOneCurrencyZF256 == 0 && ghostMvOneCurrencyZR256 == 0,
        "SCOPE: nothing parked, a chosen start: a registration parks 49,173,000 FT");
    require(ghostERC20Balances128[ft][_MetaVifi] == 0 && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: the core holds neither leg, nothing being parked");
    require(ghostERC20Balances128[rt][pm] == 50000000000000000000000
        && ghostERC20Balances128[ft][pm] == 3322500000000000000000000,
        "SCOPE: the PoolManager holds the core's full-range position's two legs");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 100000000000,
        "SCOPE: the core's idle USDC is its currency's escrow");
    require(ghostMvAResU256 == 0 && ghostMvAU256 == 0 && ghostMvTU256 == 0,
        "SCOPE: no vault float, reservation or vault USDC book yet");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneCosignedAtOf256 == 0 && ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no co-sign, no defend window and no defend spend yet");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
    require(ghostMvAycVenuesLength == 0, "SCOPE: no venue listed, as the Base deployment's approved list is empty");
    require(!ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycListed[ghostMvVenueTwo]
        && !ghostMvAycClosed[ghostMvVenueOne] && !ghostMvAycClosed[ghostMvVenueTwo]
        && ghostMvAycParamsExposureCap256[ghostMvVenueOne] == 0 && ghostMvAycParamsExposureCap256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxGainBps256[ghostMvVenueOne] == 0 && ghostMvAycParamsMaxGainBps256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxAge256[ghostMvVenueOne] == 0 && ghostMvAycParamsMaxAge256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueOne] == 0
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueTwo] == 0
        && ghostMvAycSilentSince256[ghostMvVenueOne] == 0 && ghostMvAycSilentSince256[ghostMvVenueTwo] == 0
        && ghostMvAycCapRaisedAt256[ghostMvVenueOne] == 0 && ghostMvAycCapRaisedAt256[ghostMvVenueTwo] == 0
        && ghostMvAycMarked256[ghostMvVenueOne] == 0 && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the two pinned venues' rows empty, neither ever listed");
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the venue ramp at the deployment's config");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
    require(ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0, "SCOPE: the OTC floors never set");
    require(_MetaVifi.thetaMinFloor() == 10000000000000000 && _MetaVifi.rrMax() == 1500000000000000000
        && _MetaVifi.pauseMax() == 604800,
        "SCOPE: the core's constructor values at the deployment's config");
    require(_MetaVifi.defendWindow(e) == 86400 && _MetaVifi.defendCapBps(e) == 2500,
        "SCOPE: the defend window and cap at the deployment's config");
    vpammPinLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, 50000000000000000000000, 3322500000000000000000000);
}

// MV-RC-274: at one point, an expansion of one USDC with the desk off can complete.
// NOTE: The example's start is not real: the least theta is 1 wei, under the core's 0.01 floor, and the ssAMM hook and
// the PoolManager hold more FT than exists. The claim needs neither.
rule hlMvExpansionWithTheDeskOffBooksItsFeeRoundedUpAtTheDeploymentGenesis(env e, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    SETUP_MV(e, e);
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the OTC desk off, so the mint takes the whole input");
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's one currency");
    require(amount == -1000000, "SCOPE: one USDC exact in (a negative amount is exact in)");
    require(data.length == 0, "SCOPE: no callback data");
    require(recipient != _MetaVifi && recipient != _MetaVifi.poolManager() && recipient != 0,
        "SCOPE: a recipient outside the core and the PoolManager");
    require(e.msg.sender != _MetaVifi, "SCOPE: a caller outside the core");
    mvHl12PinFullPoint(e);
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    mathint ftHeldBefore = ghostERC20Balances128[ft][recipient];
    mathint rtSupplyBefore = ghostERC20TotalSupply256[rt];

    mathint gamma = ghostMvOneCurrencyGamma256;
    mathint feeBooksBefore = ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256;

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, amount, recipient, data);

    require(ghostERC20TotalSupply256[rt] - rtSupplyBefore == 998000000000000000
        && ghostERC20Balances128[ft][recipient] == ftHeldBefore + 1392657776337104311397,
        "SCOPE: the code's redemption leg, and the FT out: the FT minted and the vpAMM's own at v4's value");
    satisfy(true, "the expansion fee row's assert is reached");
}
