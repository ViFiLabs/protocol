// The definitions of the MetaVifi high level spec, which imports this file.

// The registered currency's headroom: its escrow less its redemption token supply at the USDC scale.
definition MV_HEADROOM() returns mathint =
    ghostMvOneCurrencySU256 - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();
