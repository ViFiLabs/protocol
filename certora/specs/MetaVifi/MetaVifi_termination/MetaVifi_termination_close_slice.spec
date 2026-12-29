// What a termination's close keeps: the smaller of the escrow and the claim, and the float and books' sum. Own file: by topic only.

import "../../shared/math.spec";
import "../setup/termination/MetaVifi_termination_close_slice_definitions.spec";

// MV-HL-212: a termination's close keeps the smaller of the escrow and the holders' claim, rounded up.
// NOTE: Proved on a copy of the lines, checked by a script, not on the function.
// NOTE: The run that its emptiness check found releases nothing: the escrow, hub and vault fee there are 0.
rule hlMvTerminationCloseKeepsTheSmallerOfTheEscrowAndTheClaim(env e, bytes32 id, uint256 wF, uint256 aU,
    uint256 lockedD) {
    mathint escrowBefore = _Close.escrowOf(id);

    _Close.close(e, id, wF, aU, lockedD);

    mathint claim = mulDivRoundingCVL(wF, 1000000, lockedD, true);
    assert(_Close.escrowOf(id) == minMathint(escrowBefore, claim),
        "the escrow keeps the claim it covers, or all of itself");
}

// MV-HL-258: a termination's close keeps the sum of float, escrow, hub and vault fee book.
// NOTE: Proved on a copy of the lines, checked by a script, not on the function.
// NOTE: The mark the code makes before the close is left out; a loss or gain it books can move this sum.
// NOTE: The run that its emptiness check found moves nothing: the float and the books there are 0.
rule hlMvTerminationCloseKeepsTheFloatPlusTheBooks(env e, bytes32 id, uint256 wF, uint256 aU, uint256 lockedD) {
    mathint booksBefore = _Close.escrowOf(id) + _Close.hubOf(id) + _Close.vaultFeeOf(id);

    uint256 vaultTake;
    uint256 newAU;
    vaultTake, newAU = _Close.close(e, id, wF, aU, lockedD);

    mathint booksAfter = _Close.escrowOf(id) + _Close.hubOf(id) + _Close.vaultFeeOf(id);
    assert(newAU + booksAfter == aU + booksBefore, "what the books give up at the close is what the float takes");
}
