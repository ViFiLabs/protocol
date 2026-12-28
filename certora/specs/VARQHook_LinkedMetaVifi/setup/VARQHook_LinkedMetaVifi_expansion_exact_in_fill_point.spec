import "VARQHook_LinkedMetaVifi_expansion.spec";
import "VARQHook_LinkedMetaVifi_deployment_bounds.spec";

// One exact USDC input expansion where the OTC desk fills: the config's 20 bps fee, a fresh naira rate and the lowest
// forward price a desk can post at the opening street price. The books are a model's, not shown reachable.

methods {
    // SAFE: whether a newer print waits at the gate is a free answer per gate and currency (OracleGate.isPending)
    function _.isPending(bytes32 currencyId) external
        => ghostQmFillPointPrintPending[calledContract][currencyId] expect bool UNRESOLVED;
}

// Whether a newer accepted print waits at a gate for a currency.
persistent ghost mapping(address => mapping(bytes32 => bool)) ghostQmFillPointPrintPending;

// One listed venue, one USDC exact in, no hook data, the PoolManager forwarding the swap, a swapper outside the scene,
// and the pre-state below.
function requireVARQHookLinkedMetaVifiExactInputFillPoint(env e, address sender, Hooks.SwapParams params,
    bytes hookData)
{
    require(ghostMvAycVenuesLength == 1, "SCOPE: one listed AYC venue");
    require(params.amountSpecified == -1000000, "SCOPE: one USDC exact in (a negative amount is exact in)");
    require(hookData.length == 0, "SCOPE: no hook data");
    require(e.msg.sender == _VARQHook.poolManager(), "SCOPE: the PoolManager forwards the swap");
    require(sender != _MetaVifi && sender != _VARQHook && sender != _HelperCVL && sender != 0,
        "SCOPE: a swapper outside the scene");
    requireVARQHookLinkedMetaVifiFillPointState(e);
}

// The pre-state: one live currency, the config's fields, the posted desk, and the books the desk filled at.
// The reverse price is left free: an expansion never reads it.
function requireVARQHookLinkedMetaVifiFillPointState(env e) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated, "UNSAFE: one live currency");
    require(ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    require(ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: no fee or rent booked yet, as registration leaves them");
    // the setter's lower bound, half of 1329 plus the 66.45 premium (OtcLib._checkPost)
    require(ghostMvOneOtcPremiumLimit128 == 697725000000000000000,
        "SCOPE: the desk's forward price, half the street price a registration opens at");
    require(ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0, "SCOPE: the desk's floors never set");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer, currency.8453.premium,
    // zk_oracle.genesis_rate)
    require(ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000
        && ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000,
        "SCOPE: the genesis fields of the deployment's config (config/ngn.config.toml)");
    // (config: config/ngn.config.toml zk_oracle.genesis_rate, -, zk_oracle.tau_stale, -)
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1329000000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1794614400
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 259200
        && e.block.timestamp == 1794614401,
        "SCOPE: the config's naira rate, accepted one second before the swap, fresh in its window");
    requireVARQHookLinkedMetaVifiRegistrationBounds(_MetaVifi.usdc(), _MetaVifi.poolManager());
    requireVARQHookLinkedMetaVifiHookFlags(ghostMvOneCurrencyVpammKeyHooks, VQ_VPAMM_HOOK_FLAGS());
    requireVARQHookLinkedMetaVifiHookFlags(ghostMvOneCurrencySsammKeyHooks, VQ_SSAMM_HOOK_FLAGS());
    requireVARQHookLinkedMetaVifiClockState(e);
    require(ghostMvOneCurrencyZF256 == 1000000000000000000000 && ghostMvOneCurrencyHU256 == 0,
        "SCOPE: the model's books: a thousand FT parked, no hub");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == 1329000000000000000000000
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 1000000000000000000000,
        "SCOPE: the model's supplies, a protocol rate of 1329 FT per RT, the served rate");
    require(ghostSsCvlTotalShares256[ghostMvOneCurrencySsammKeyHooks] == 2000,
        "SCOPE: the model's ssAMM shares, 2000 in all, so 1000 live above the minimum liquidity");
}
