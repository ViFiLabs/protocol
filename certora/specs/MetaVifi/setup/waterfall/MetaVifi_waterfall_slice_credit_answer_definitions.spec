// What a mark's gain rate rule leaves out: the books' total, what a loss stage takes and how a gain is split.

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
    ) internal returns (uint256) => wfCreditAtMostTheGainCVL(gain);
}

// The credit's answer: any amount up to the gain.
function wfCreditAtMostTheGainCVL(uint256 gain) returns uint256 {
    uint256 credited;
    require(credited <= gain, "PROVED: hlMvTheGainStepBooksNoMoreThanTheGainItSplits");
    return credited;
}
