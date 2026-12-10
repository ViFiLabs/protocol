// The curve's WAD amount for a swap at the reserves given in WAD, at the first solve of the scene's own d and y and
// before any rounding: the output reserve's fall for an exact input, the input reserve's rise for an exact output.
function ssCurveWad(int256 amountSpecified, mathint rInWad, mathint rOutWad, mathint scaleIn, mathint scaleOut)
    returns mathint
{
    uint256 a = _ssAMMHook.amplification();
    uint256 dInvariant = dSsAMMMathCVL(require_uint256(rInWad), require_uint256(rOutWad), a);
    if (amountSpecified < 0) {
        uint256 newOut = ySsAMMMathCVL(require_uint256(rInWad - amountSpecified * scaleIn), dInvariant, a);
        return newOut < rOutWad ? rOutWad - newOut : 0;
    }
    uint256 newIn = ySsAMMMathCVL(require_uint256(rOutWad - amountSpecified * scaleOut), dInvariant, a);
    return newIn > rInWad ? newIn - rInWad : 0;
}
