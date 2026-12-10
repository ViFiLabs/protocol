// The registration point of the single-currency lanes, pinned for their point witnesses and full point rows.

import "../../MetaVifi_state/MetaVifi_valid_state.spec";
import "../core/MetaVifi_solo.spec";
import "../core/MetaVifi_cw3.spec";
import "../core/MetaVifi_baseline_cuts.spec";
import "../core/MetaVifi_deployment_bounds.spec";

// One live currency at the deployment's parameters, registration and clock, its genesis books and pool.
function mvPinContractionPointState(env e) {
    address pm = _MetaVifi.poolManager();
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated, "UNSAFE: one live currency");
    dbOneCurrencyDeploymentParameters(e);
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
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyXR256 == 50000000000000000000000,
        "UNSAFE: the escrow, hub and pooled redemption books such a registration leaves, its hub moved into escrow");
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110093601,
        "UNSAFE: the core's full-range vpAMM position at the premium, holding the genesis legs");
}
