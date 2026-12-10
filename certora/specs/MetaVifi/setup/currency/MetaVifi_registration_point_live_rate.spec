// The registration point with its hub and its oracle rate left to the rule: the point's pins but those two.
import "../core/MetaVifi_deployment_bounds.spec";

// mvPinContractionPointState's pins in its order, the deployment parameters' four other requires written out, without
// the hub at zero and without the rate accepted past the client's window, for a row that needs a hub and a fresh rate.
function mvPinRegistrationPointLiveRate(env e) {
    address pm = _MetaVifi.poolManager();
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated, "UNSAFE: one live currency");
    require(ghostMvOneCurrencyGamma256 == 0 && ghostMvOneCurrencyAlphaBps256 == 10000,
        "UNSAFE: no fee, as the deployment's config sets, and the fee split at its ceiling");
    require(ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "UNSAFE: no fee or rent book, as a currency with no fee always holds them (registration zeroes both)");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "UNSAFE: the OTC desk never set, so no fill");
    require(ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000
        && ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000,
        "UNSAFE: the deployment's genesis fields, which GenesisMath.construct and the registration's draw admit");
    dbOneCurrencyRegistration(_MetaVifi.usdc(), pm);
    dbHookFlags(ghostMvOneCurrencyVpammKeyHooks, DB_VPAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencySsammKeyHooks, DB_SSAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencyVarqKeyHooks, DB_VARQ_HOOK_FLAGS());
    dbOneCurrencyClockState(e);
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "UNSAFE: the vpAMM at the config's tick spacing, FT as currency1");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == 66450000000000000000000000
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 50000000000000000000000,
        "UNSAFE: the supplies a registration with the deployment's genesis set mints, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyXR256 == 50000000000000000000000,
        "UNSAFE: the escrow and pooled redemption books such a registration leaves, the hub left to the rule");
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110093601,
        "UNSAFE: the core's full-range vpAMM position at the premium, holding the genesis legs");
}
