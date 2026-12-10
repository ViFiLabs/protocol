// What a termination's close keeps. Own file: by topic only; it could join termination_close_slice_float.

import "../../shared/math.spec";
import "../setup/termination/MetaVifi_termination_close_slice_definitions.spec";

// MV-UT-84: a termination's close keeps the smaller of the escrow and the holders' claim, rounded up.
// NOTE: Proved on a copy of the lines, checked by a script, not on the function.
rule utMvTerminationCloseKeepsTheSmallerOfTheEscrowAndTheClaim(env e, bytes32 id, uint256 wF, uint256 aU,
    uint256 lockedD) {
    mathint escrowBefore = _Close.escrowOf(id);

    _Close.close(e, id, wF, aU, lockedD);

    mathint claim = mulDivRoundingCVL(wF, 1000000, lockedD, true);
    assert(_Close.escrowOf(id) == minMathint(escrowBefore, claim),
        "the escrow keeps the claim it covers, or all of itself");
}
