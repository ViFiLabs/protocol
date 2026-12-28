// The exact-out point with one FT minted and donated to the core: the point's state but its FT supply and the core's
// FT balance, both one FT higher (the core's fiat check is an inequality, so a donation is unowned surplus).

function requireVARQHookLinkedMetaVifiPointStateWithDonatedFt(env e) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated, "UNSAFE: one live currency");
    require(ghostMvOneCurrencyGamma256 == 2000000000000000,
        "UNSAFE: only the client's 20 bps swap fee is checked");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: no OTC desk, so the whole output is minted and swapped");
    require(ghostMvOneCurrencySU256 == 2 && ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0
        && ghostMvOneCurrencyHU256 == 0, "SCOPE: the point's escrow and hub books, and no fee or rent booked yet");
    require(ghostMvOneCurrencyZF256 == 1 && ghostMvOneCurrencyZR256 == 1 && ghostMvOneCurrencyXR256 == 11000100,
        "SCOPE: the point's parked and pooled books");
    require(ghostMvOneCurrencyBuffer256 == 500000000000000000 && ghostMvOneCurrencyProvision256 == 100000000000
        && ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000,
        "SCOPE: the deployment's genesis fields, which GenesisMath.construct admits, and the point's fee split");
    require(!ghostMvOneCurrencyFtIsCurrency0, "SCOPE: the point's vpAMM orientation, FT as currency1");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == 1000000000011000100
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 11000101,
        "SCOPE: the point's FT and RT supplies, with one FT more minted and donated to the core");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][_MetaVifi] == 1000000000002000020,
        "SCOPE: the point's core FT balance, one donated FT on top");
    // (config: config/ngn.config.toml zk_oracle.genesis_rate, -, zk_oracle.tau_stale, -)
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1329000000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1794614400
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 259200
        && e.block.timestamp == 1794873601,
        "SCOPE: the rate accepted 259201 s before the swap, past the client's 259200 s window");
    requireVARQHookLinkedMetaVifiRegistrationBounds(_MetaVifi.usdc(), _MetaVifi.poolManager());
    requireVARQHookLinkedMetaVifiHookFlags(ghostMvOneCurrencyVpammKeyHooks, VQ_VPAMM_HOOK_FLAGS());
    requireVARQHookLinkedMetaVifiHookFlags(ghostMvOneCurrencySsammKeyHooks, VQ_SSAMM_HOOK_FLAGS());
    requireVARQHookLinkedMetaVifiClockState(e);
}

// The exact-out point's swap with that state: one listed venue, one FT exact out, no hook data, the PoolManager
// forwarding, a swapper outside the scene.
function requireVARQHookLinkedMetaVifiExactOutputPointWithDonatedFt(env e, address sender, Hooks.SwapParams params,
    bytes hookData)
{
    require(ghostMvAycVenuesLength == 1, "SCOPE: one listed AYC venue");
    require(params.amountSpecified == 1000000000000000000, "SCOPE: one FT (18 decimals) exact out");
    require(hookData.length == 0, "SCOPE: no hook data");
    require(e.msg.sender == _VARQHook.poolManager(), "SCOPE: the PoolManager forwards the swap");
    require(sender != _MetaVifi && sender != _VARQHook && sender != _HelperCVL && sender != 0,
        "SCOPE: a swapper outside the scene");
    requireVARQHookLinkedMetaVifiPointStateWithDonatedFt(e);
}
