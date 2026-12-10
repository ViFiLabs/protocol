import "VifiUSDC_unit_tests_marked_price_mint_parts_definitions.spec";
import "../pricing/VifiUSDC_fees_rounded_up_definitions.spec";

// The mint price parts on the fixed code: the gross a mint of shares costs as the fixed _grossForShares rounds it, and
// the bound on that gross with the entry fee rounded up; the arrival records are the mint parts' own.

// The gross USDC a mint of shares costs at netNav (WAD) over supply shares, entry fee included: the fixed
// _grossForShares's steps through their summaries (a ceil to WAD, a ceil to USDC units, the gross-up rounded up).
function vuMpGrossForSharesFeeUp(mathint shares, mathint netNav, mathint supply, mathint entry) returns mathint {
    uint256 wad = mulDivRoundingCVL(shares, netNav + USDC_TO_WAD_VU_CVL(), supply + 10^DECIMALS_OFFSET_VU_CVL(), true);
    mathint net = ceilDivCVL(wad, require_uint256(USDC_TO_WAD_VU_CVL()));
    return mulDivRoundingCVL(net, BPS_VU_CVL(), BPS_VU_CVL() - entry, true);
}

// A gross that, less its entry fee rounded up, pays under one USDC unit above the worth of shares at netNav over
// supply shares.
definition VU_MP_PAYS_UNDER_ONE_UNIT_ABOVE_FEE_UP(mathint gross, mathint shares, mathint netNav, mathint supply,
    mathint entry) returns bool =
    gross == 0 || ((gross - VU_ENTRY_FEE_ROUNDED_UP(gross, entry)) - 1) * USDC_TO_WAD_VU_CVL()
        * (supply + 10^DECIMALS_OFFSET_VU_CVL()) < shares * (netNav + USDC_TO_WAD_VU_CVL());
