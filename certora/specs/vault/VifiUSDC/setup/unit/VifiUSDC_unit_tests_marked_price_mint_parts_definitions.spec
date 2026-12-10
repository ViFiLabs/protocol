// The mint price parts' records and formula: the holders' book and the supply as the mint's USDC reaches the core,
// the gross a mint of shares costs at a netted NAV and supply as the code rounds it, and the bound on that gross.

ghost bool ghostVuMpArrived;

ghost mathint ghostVuMpBookAtArrival;

ghost mathint ghostVuMpSupplyAtArrival;

// The gross USDC a mint of shares costs at netNav (WAD) over supply shares, entry fee included: _grossForShares's
// steps, each through the summary its library call takes (a ceil to WAD, a ceil to USDC units, the fee's gross-up).
function vuMpGrossForShares(mathint shares, mathint netNav, mathint supply, mathint entry) returns mathint {
    uint256 wad = mulDivRoundingCVL(shares, netNav + USDC_TO_WAD_VU_CVL(), supply + 10^DECIMALS_OFFSET_VU_CVL(), true);
    mathint net = ceilDivCVL(wad, require_uint256(USDC_TO_WAD_VU_CVL()));
    if (net == 0) {
        return 0;
    }
    return mulDivRoundingCVL(net - 1, BPS_VU_CVL(), BPS_VU_CVL() - entry, false) + 1;
}

// A gross that, less its entry fee, pays under one USDC unit above the worth of shares at netNav over supply shares.
definition VU_MP_PAYS_UNDER_ONE_UNIT_ABOVE(mathint gross, mathint shares, mathint netNav, mathint supply,
    mathint entry) returns bool =
    gross == 0 || ((gross - gross * entry / BPS_VU_CVL()) - 1) * USDC_TO_WAD_VU_CVL()
        * (supply + 10^DECIMALS_OFFSET_VU_CVL()) < shares * (netNav + USDC_TO_WAD_VU_CVL());
