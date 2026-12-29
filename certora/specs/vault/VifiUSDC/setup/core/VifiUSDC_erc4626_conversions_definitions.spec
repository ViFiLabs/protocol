// The conditions under which the two ERC-4626 conversions answer, each with its own revert rule.

// No ether rides on the call.
definition VU_NO_ETHER_SENT(env e) returns bool = e.msg.value == 0;

// The holders' NAV the conversions price on: the core's NAV less the senior claims, floored at zero, WAD (liveNav).
definition VU_NETTED_NAV_WAD() returns mathint =
    MV_CVL_NAV_WAD() > (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL()
        ? MV_CVL_NAV_WAD() - (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL()
        : 0;

// The NAV side of a conversion: the holders' NAV plus one virtual asset unit in WAD.
definition VU_NAV_UNITS() returns mathint = VU_NETTED_NAV_WAD() + USDC_TO_WAD_VU_CVL();

// The supply side of a conversion: the share supply plus the virtual shares.
definition VU_SUPPLY_UNITS() returns mathint = ghostERC20TotalSupply256[_VifiUSDC] + 10^DECIMALS_OFFSET_VU_CVL();

// The NAV side fits 256 bits.
definition VU_NAV_UNITS_FIT() returns bool = VU_NAV_UNITS() <= max_uint256;

// The supply side fits 256 bits.
definition VU_SUPPLY_UNITS_FIT() returns bool = VU_SUPPLY_UNITS() <= max_uint256;

// The assets a share amount converts to, in WAD before the cut to USDC, fit 256 bits.
definition VU_ASSETS_ANSWER_FITS(uint256 shares) returns bool =
    shares * VU_NAV_UNITS() / VU_SUPPLY_UNITS() <= max_uint256;

// An asset amount widened to WAD fits 256 bits.
definition VU_ASSETS_WIDENED_TO_WAD_FIT(uint256 assets) returns bool = assets * USDC_TO_WAD_VU_CVL() <= max_uint256;

// The shares an asset amount converts to fit 256 bits.
definition VU_SHARES_ANSWER_FITS(uint256 assets) returns bool =
    assets * USDC_TO_WAD_VU_CVL() * VU_SUPPLY_UNITS() / VU_NAV_UNITS() <= max_uint256;
