// The definitions and helper function of the MetaVifi LinkedssAMMHook variable transitions spec, which imports this
// file.

// The Guarantors' rent debts, summed over every row, the locked row included.
definition MS_RENT_DEBT_SUM() returns mathint = (usum address o. ghostSsRentDebtOf256[o]);

// The rent the Guarantors can claim, in WAD dollars scaled by WAD once more: what they banked, plus what their active
// shares earned at the core's index since their debts were re-based, over every row but the locked one.
definition MS_RENT_POTENTIAL() returns mathint =
    WAD_SS_CVL() * (SS_RENT_PENDING_SUM() - ghostSsRentPendingOf256[0])
    + ghostMvOneRentPerShare256 * (SS_SHARES_SUM() - ghostSsShares256[0])
    - WAD_SS_CVL() * (MS_RENT_DEBT_SUM() - ghostSsRentDebtOf256[0]);

// The Guarantors' fee book in the same scale: USDC 6 dp to WAD dollars, then WAD once more.
definition MS_RENT_BOOK_SCALED() returns mathint = ghostMvOneCurrencyBU256 * 10^12 * WAD_SS_CVL();

// Runs f; each door that re-bases one holder's rent (a deposit, a withdrawal request, a book closure, a rent claim)
// runs on the holder h, so a rule can take that holder's debt bound. Every other door runs on free arguments.
function msRunDoorOnHolder(env e, method f, address h) {
    bytes32 id;
    if (MS_DEPOSIT(f)) {
        uint256 ftAmount;
        uint256 fiatAmount;
        uint256 minShares;
        _MetaVifi.addLiquidity(e, id, h, ftAmount, fiatAmount, minShares);
    } else if (MS_REQUEST(f)) {
        uint256 sharesOut;
        _MetaVifi.requestRemoveLiquidity(e, id, h, sharesOut);
    } else if (MS_BOOK_CLOSURE(f)) {
        _MetaVifi.claimBook(e, id, h);
    } else if (MS_RENT_CLAIM(f)) {
        _MetaVifi.claimRent(e, id, h);
    } else {
        calldataarg args;
        f(e, args);
    }
}
