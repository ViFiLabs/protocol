// The keeper's two calls the core model does not answer: the core's writeDown, and the ssAMM hook's claimEscrow.
// Own file: the genesis specs reach neither call, so they do not import it.

import "VifiKeeper_solo.spec";
import "VifiKeeper_properties_definitions.spec";

// SCOPE: the keeper's own writeDown shares the selector and is compiled here, so its entry answers only the core's
methods {
    // UNSAFE: drops the core's refusals of a write down: NotKeeper, the reentrancy guard, the venue and loss checks
    function _.writeDown(address venue, uint256 w, bytes32 evidence) external
        => vkCoreWriteDownCVL(venue, w) expect void UNRESOLVED;

    // UNSAFE: drops the hook's refusals (NotKeeper, NothingEscrowed, EscrowRefused) and its payment: no token moves
    function _.claimEscrow(address owner) external
        => vkHookClaimEscrowCVL(owner) expect (uint256, uint256) UNRESOLVED;
}

// How often the keeper asked a hook to pay a held leg, and the owner the last claim named.
persistent ghost mathint ghostVkEscrowClaims {
    init_state axiom ghostVkEscrowClaims == 0;
    // SAFE: a count of calls is never negative
    axiom ghostVkEscrowClaims >= 0;
}

persistent ghost address ghostVkEscrowClaimOwner;

// The core's writeDown (MetaVifi.writeDown): it states the venue's worth and books the fall, so the float, the unbooked
// loss, the rest of the NAV and the venue marks take fresh values, the float never below the reservation, as at a mark.
function vkCoreWriteDownCVL(address venue, uint256 w) {
    mvRecordDoorCVL(WRITE_DOWN_VK_CVL(), to_bytes32(0), 0, w, 0, 0);
    mvMarkYieldEffectCVL();
    ghostMvCvlAycMarked256[venue] = w;
}

// The hook's claimEscrow (ssAMMHook.claimEscrow): it records the claim and answers any two paid legs, as the core
// model answers a removal or a book claim. No token moves here.
function vkHookClaimEscrowCVL(address owner) returns (uint256, uint256) {
    uint256 paid0;
    uint256 paid1;
    ghostVkEscrowClaims = ghostVkEscrowClaims + 1;
    ghostVkEscrowClaimOwner = owner;
    return (paid0, paid1);
}
