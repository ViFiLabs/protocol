// Nav at exit value against the rent books and a terminated currency's books. Own file: a harness that writes them.

import "../../shared/math.spec";
import "../../shared/libraries/ExitMath.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_tokens.spec";

using WaterfallLibNavExitBooksHarness as _NavBooks;

methods {
    function _NavBooks.navAtExitWad() external returns (uint256) envfree;
    function _NavBooks.isTerminated(bytes32) external returns (bool) envfree;
    function _NavBooks.currencyCount() external returns (uint256) envfree;
    function _NavBooks.currencyAt(uint256) external returns (bytes32) envfree;

    // SAFE: the pool position's two legs answered by any pair, the code's among them
    function CoreLib.reserves(address poolManager, DataTypes.Currency storage c) internal returns (uint256, uint256)
        => navBooksReservesCVL();
    // SAFE: the curve's two reserves answered by any pair, the code's among them
    function CoreLib.curveReserves(address poolManager, DataTypes.Currency storage c) internal
        returns (uint256, uint256) => navBooksCurveReservesCVL();
}

// The pool's legs and the curve's reserves as the exit arm reads them: one answer each in a rule.
persistent ghost uint256 ghostNavBooksPoolRedemption;

persistent ghost uint256 ghostNavBooksPoolFiat;

persistent ghost uint256 ghostNavBooksCurveRedemption;

persistent ghost uint256 ghostNavBooksCurveFiat;

function navBooksReservesCVL() returns (uint256, uint256) {
    return (ghostNavBooksPoolRedemption, ghostNavBooksPoolFiat);
}

function navBooksCurveReservesCVL() returns (uint256, uint256) {
    return (ghostNavBooksCurveRedemption, ghostNavBooksCurveFiat);
}

// The currency is on the registry, at slot i.
function navBooksCurrencyOnTheRegistry(uint256 i, bytes32 id) returns bool {
    return i < _NavBooks.currencyCount() && _NavBooks.currencyAt(i) == id;
}

// --- high_level ---

// MV-HL-320: exit-value nav ignores every rent book and a terminated currency's books.
// NOTE: The Guarantors' fee book tU is no argument of navWad, so no nav read can see it.
rule hlMvNavIgnoresTheRentBooksAndATerminatedCurrencysBooks(env e, bytes32 id, uint256 sU, uint256 hU, uint256 qU,
    uint256 bU, uint256 zF, uint256 zR) {
    uint256 i;
    require(navBooksCurrencyOnTheRegistry(i, id), "SCOPE: a currency on the registry");
    bool terminated = _NavBooks.isTerminated(id);

    uint256 navBefore = _NavBooks.navAtExitWad();

    if (terminated) {
        _NavBooks.setTerminatedBooks(e, id, sU, hU, qU, bU, zF, zR);
    } else {
        _NavBooks.setRentBook(e, id, bU);
    }

    uint256 navAfter = _NavBooks.navAtExitWad@withrevert();

    assert(!lastReverted && navAfter == navBefore, "nav reads neither a rent book nor a terminated currency's books");
}
