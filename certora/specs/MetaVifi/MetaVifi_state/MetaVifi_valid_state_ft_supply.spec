// The fiat token supply covers the PoolManager's and the parked fiat tokens. Own file: it runs apart from the pack.

import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_baseline_cuts.spec";

// The core and the PoolManager are among the fiat token's bounded holders, as every call moving it needs.
function requireFiatHoldersBoundedMV() {
    address pm = _MetaVifi.poolManager();
    require(pm != _MetaVifi
        && ERC20_ACCOUNT_BOUNDS(ghostMvOneCurrencyFt, _MetaVifi)
        && ERC20_ACCOUNT_BOUNDS(ghostMvOneCurrencyFt, pm),
        "UNSAFE: the core and the PoolManager hold the fiat token inside the token model's bounded holders");
}

// MV-VS-122: a registered currency's fiat token supply covers the PoolManager's fiat tokens and the parked fiat.
// NOTE: The core's vpAMM position keeps its fiat tokens in the PoolManager, so the circulating fiat is never negative.
// UNSAFE: no registration, mark, write-down, raise or termination; the keeper sends the fiat before addLiquidity
invariant fiatSupplyCoversPoolAndParked(env e)
    ghostMvOneCurrencyFt != 0
        => ghostERC20TotalSupply256[ghostMvOneCurrencyFt]
            >= ghostERC20Balances128[ghostMvOneCurrencyFt][_MetaVifi.poolManager()] + ghostMvOneCurrencyZF256
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    preserved with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
        requireInvariant parkedFiatHeld(e);
        requireFiatHoldersBoundedMV();
    }
    preserved addLiquidity(bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
        with (env eFunc) {
        SETUP_CORE_MV(e, eFunc);
        requireInvariant listedCurrencyRegistered(e);
        requireInvariant registeredCurrencyListed(e);
        requireFiatHoldersBoundedMV();
        require(ghostERC20Balances128[ghostMvOneCurrencyFt][_MetaVifi] >= ghostMvOneCurrencyZF256 + ftAmount,
            "UNSAFE: the keeper moves the FT leg into the core before addLiquidity (VifiKeeper.addLiquidity)");
    }
}
