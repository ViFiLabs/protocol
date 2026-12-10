// The real-root test of the exit root and the amounts' widths, read by the root width spec, which imports this file.

// Whether the exit root's floored discriminant is non-negative: b squared over a WAD against 4ac, each term floored
// as ExitMath.optimalR floors it.
definition MV_EXIT_ROOT_IS_REAL(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) returns bool =
    (exitF + yF + pR * xR / 10^18) * (exitF + yF + pR * xR / 10^18) / 10^18
        >= 4 * ((pR * xR / 10^18) * exitF / 10^18);

// A fiat amount's width in WAD, 2^120: about 1.3e18 units, over ten times the rial's broad money, near 1e17 units.
definition MV_ROOT_FIAT_WIDTH() returns mathint = 2^120;

// A dollar or redemption-token amount's width in WAD, 2^100: about 1.3e12 dollars, above any one currency's book.
definition MV_ROOT_DOLLAR_WIDTH() returns mathint = 2^100;

// The funding rate's width in WAD, 2^66: about 74 times par, a fiat supply per token far off its reference rate.
definition MV_ROOT_FUNDING_WIDTH() returns mathint = 2^66;
