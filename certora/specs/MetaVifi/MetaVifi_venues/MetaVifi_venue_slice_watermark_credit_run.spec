// Entry file for the whole mark's watermark rule, the books' sums and splits left out. Own file: those answers.

import "MetaVifi_venue_slice.spec";

methods {
    // SAFE: a free total of the books covers every real one; the rule reads only a watermark
    function WaterfallLib._booked(
        mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256, uint256
    ) internal returns (uint256) => NONDET;

    // SAFE: any amount taken covers the real one, the mark subtracts it with a check; no book it writes is read again
    function WaterfallLib._absorbStage(
        mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256, MetaVifi.VaultStage
    ) internal returns (uint256) => NONDET;

    // SAFE: a free part of the gain covers every credit; no book the credit writes is read again
    function WaterfallLib._creditGain(
        mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256 gain
    ) internal returns (uint256) => mvCreditAtMostTheGainCVL(gain);

    // SAFE: a free allowance covers every value the real one takes
    function AycLib.gainAllowance(address, uint256, uint256, uint256, uint256) internal returns (uint256) => NONDET;
}

// The credit's answer: any amount up to the gain.
function mvCreditAtMostTheGainCVL(uint256 gain) returns uint256 {
    uint256 credited;
    require(credited <= gain, "PROVED: hlMvTheGainStepBooksNoMoreThanTheGainItSplits");
    return credited;
}

// NOTE: The rule as written; only how the mark sums and splits the books changes.
use rule hlMvTheMarkRaisesAWatermarkNoHigherThanTheValueRead;
