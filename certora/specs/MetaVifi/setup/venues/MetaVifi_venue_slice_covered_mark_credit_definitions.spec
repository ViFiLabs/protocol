// The covered mark's books kept as one total, for the two run files that import this file with the mark backing setup.

import "MetaVifi_venue_slice_mark_backing_definitions.spec";

methods {
    // SAFE: the books' total before the mark plus the credits so far; a loss stage sets the flag the rules refuse
    function WaterfallLib._booked(
        mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256 aU, uint256 tU
    ) internal returns (uint256) => mvCoveredMarkBookedCVL(aU, tU);

    // SAFE: any amount taken covers the real one; a stage asked for anything sets the flag the rules refuse
    function WaterfallLib._absorbStage(
        mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256 need, MetaVifi.VaultStage
    ) internal returns (uint256) => mvCoveredMarkStageCVL(need);

    // SAFE: any part of the gain covers every credit; it only raises escrows, by what it returns in all
    function WaterfallLib._creditGain(
        mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256 gain
    ) internal returns (uint256) => mvCoveredMarkCreditCVL(gain);

    // SAFE: a free allowance covers every value the real one takes
    function AycLib.gainAllowance(address, uint256, uint256, uint256, uint256) internal returns (uint256) => NONDET;
}

// The four books summed over the listed currencies before the mark, and what the mark credited to them so far.
persistent ghost mathint ghostMvCoveredMarkBooks;
persistent ghost mathint ghostMvCoveredMarkCredited;

// A loss stage was asked to take something from a currency's books.
persistent ghost bool ghostMvCoveredMarkStageAsked;

// Before the mark: the total is the books', nothing is credited, no stage is asked.
function setupMvCoveredMarkTotals() {
    uint256 n = _WaterfallMark.currencyCount();
    mathint books = (n > 0 ? mvVenueSliceBooks(_WaterfallMark.currencyAt(0)) : 0)
        + (n > 1 ? mvVenueSliceBooks(_WaterfallMark.currencyAt(1)) : 0)
        + (n > 2 ? mvVenueSliceBooks(_WaterfallMark.currencyAt(2)) : 0);
    require(ghostMvCoveredMarkBooks == books && ghostMvCoveredMarkCredited == 0 && !ghostMvCoveredMarkStageAsked,
        "SAFE: totals of this file, no contract reads them");
}

// The booked total: the float, the senior claims and every currency's books.
function mvCoveredMarkBookedCVL(uint256 aU, uint256 tU) returns uint256 {
    return require_uint256(aU + tU + ghostMvCoveredMarkBooks + ghostMvCoveredMarkCredited);
}

// A loss stage's answer: any amount, and the flag up when the stage is asked for anything.
function mvCoveredMarkStageCVL(uint256 need) returns uint256 {
    uint256 taken;
    ghostMvCoveredMarkStageAsked = ghostMvCoveredMarkStageAsked || need != 0;
    return taken;
}

// The credit's answer: any amount up to the gain, added to the books' total.
// PROVED: hlMvTheGainStepMovesWatermarksByExactlyWhatItBooks, hlMvThePendingCreditBooksWhatItTakesOffThePendingGain
// PROVED: hlMvTheGainStepLowersNoEscrow, hlMvThePendingCreditLowersNoEscrowAndLiftsNoTerminatedOne
function mvCoveredMarkCreditCVL(uint256 gain) returns uint256 {
    uint256 credited;
    require(credited <= gain, "PROVED: hlMvTheGainStepBooksNoMoreThanTheGainItSplits");
    ghostMvCoveredMarkCredited = ghostMvCoveredMarkCredited + credited;
    return credited;
}
