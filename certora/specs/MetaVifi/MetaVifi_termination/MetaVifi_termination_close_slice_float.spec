// A termination's close keeps the float and books' sum. Own file: by topic only; it could join termination_close_slice.

import "../../shared/math.spec";
import "../setup/termination/MetaVifi_termination_close_slice_definitions.spec";

// MV-UT-149: a termination's close leaves the float plus the escrow, the hub and the fee book unchanged.
// NOTE: Proved on a copy of the lines, checked by a script, not on the function.
rule utMvTerminationCloseKeepsTheFloatPlusTheBooks(env e, bytes32 id, uint256 wF, uint256 aU, uint256 lockedD) {
    mathint booksBefore = _Close.escrowOf(id) + _Close.hubOf(id) + _Close.vaultFeeOf(id);

    uint256 vaultTake;
    uint256 newAU;
    vaultTake, newAU = _Close.close(e, id, wF, aU, lockedD);

    mathint booksAfter = _Close.escrowOf(id) + _Close.hubOf(id) + _Close.vaultFeeOf(id);
    assert(newAU + booksAfter == aU + booksBefore, "what the books give up at the close is what the float takes");
}
