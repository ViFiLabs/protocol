// The arguments fundedR takes from its one caller, CoreLib.fundedR, which the admitted run files of the funded rate
// rules import.

// USDC_TO_WAD, the scale from USDC's six decimals to WAD.
definition USDC_TO_WAD_FUNDED_CVL() returns mathint = 10^12;

// The amount is a USDC amount in WAD, and the budget is none at or below par, else the headroom in USDC, in WAD.
function requireMathSliceFundedRAsCalled(uint256 deltaU, uint256 lam, uint256 budget) {
    require(deltaU % USDC_TO_WAD_FUNDED_CVL() == 0,
        "SAFE: MetaVifi's _mintLegs passes deltaU as usdcIn times USDC_TO_WAD, the one road to fundedR");
    require(to_mathint(lam) <= 10^18 => budget == 0,
        "SAFE: CoreLib's fundingBudget passes no budget at or below par");
    require(to_mathint(lam) > 10^18 => budget % USDC_TO_WAD_FUNDED_CVL() == 0,
        "SAFE: CoreLib's fundingBudget passes the headroom, a USDC amount, times USDC_TO_WAD above par");
}
