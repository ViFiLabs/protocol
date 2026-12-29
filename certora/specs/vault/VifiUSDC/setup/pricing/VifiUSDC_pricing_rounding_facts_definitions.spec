import "VifiUSDC_pricing_parity_split_definitions.spec";
import "../core/VifiUSDC_two_run_claims_table_definitions.spec";

// The rounding facts of the vault's price steps, each stated once: the soundness file proves it on the exact integers,
// and a rule on the vault's own calls takes it for the figures those calls priced at.

// A mint of the shares a net of USDC buys at a NAV of n (WAD) over s shares needs, before the fee, at most that net.
function vuRfAMintNeedsAtMostTheNet(mathint net, mathint n, mathint s) returns bool {
    return vuRfNetForShares(vuPpShares(net, n, s), n, s) <= net;
}

// The net USDC shares cost at a NAV of n over s shares: the ceil to WAD, then the ceil to USDC units
// (VifiUSDC._toAssets, rounded up).
function vuRfNetForShares(mathint shares, mathint n, mathint s) returns mathint {
    uint256 wad = mulDivRoundingCVL(shares, n + USDC_TO_WAD_VU_CVL(), s + 10^DECIMALS_OFFSET_VU_CVL(), true);
    return ceilDivCVL(wad, require_uint256(USDC_TO_WAD_VU_CVL()));
}

// The gross that leaves a net after the entry fee (VifiUSDC._grossForShares's last step).
function vuRfGrossForNet(mathint net, mathint fee) returns mathint {
    return mulDivRoundingCVL(net, BPS_VU_CVL(), BPS_VU_CVL() - fee, true);
}

// A net within what a deposit leaves after its fee is grossed up to at most that deposit.
function vuRfTheGrossFitsTheDeposit(mathint net, mathint assets, mathint fee) returns bool {
    mathint left = assets - vuPpEntryFee(assets, fee);
    mathint gross = vuRfGrossForNet(net, fee);
    return net <= left => gross <= assets;
}

// The gross charged for a net, less the entry fee on that gross, is the net again, to the unit.
function vuRfTheGrossLessItsFeeIsTheNet(mathint net, mathint fee) returns bool {
    mathint gross = vuRfGrossForNet(net, fee);
    return gross - vuPpEntryFee(gross, fee) == net;
}

// The share price before (a book over a supply) against the price after, by cross products: never lower, and higher by
// under one raw USDC unit and one wei spread over the supply after.
definition VU_RF_PRICE_KEPT_UP_ONLY_BY_ROUNDING(mathint book, mathint supply, mathint navAfter, mathint supplyAfter)
    returns bool =
    (navAfter + USDC_TO_WAD_VU_CVL()) * (supply + 10^DECIMALS_OFFSET_VU_CVL())
        >= (book + USDC_TO_WAD_VU_CVL()) * (supplyAfter + 10^DECIMALS_OFFSET_VU_CVL())
    && (navAfter + USDC_TO_WAD_VU_CVL()) * (supply + 10^DECIMALS_OFFSET_VU_CVL())
        < (book + USDC_TO_WAD_VU_CVL()) * (supplyAfter + 10^DECIMALS_OFFSET_VU_CVL())
            + (USDC_TO_WAD_VU_CVL() + 1) * (supply + 10^DECIMALS_OFFSET_VU_CVL());

// Where the shares' net joins the book as the shares join the supply, the share price is kept, up only by rounding.
function vuRfTheNetKeepsThePrice(mathint shares, mathint book, mathint supply, mathint navAfter, mathint supplyAfter)
    returns bool
{
    mathint net = vuRfNetForShares(shares, book, supply);
    return navAfter == book + net * USDC_TO_WAD_VU_CVL() && supplyAfter == supply + shares
        => VU_RF_PRICE_KEPT_UP_ONLY_BY_ROUNDING(book, supply, navAfter, supplyAfter);
}
