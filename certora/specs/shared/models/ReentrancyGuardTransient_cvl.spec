// OpenZeppelin ReentrancyGuardTransient: its transient slot as a ghost row per contract; the guard's own code runs.

import "setup/ReentrancyGuardTransient_slot.spec";

methods {
    // SAFE: tload is a read of the slot; the row is the slot.
    function TransientSlot.tload(TransientSlot.BooleanSlot slot) internal returns (bool)
        => tloadReentrancyGuardTransientCVL(executingContract, slot);

    // SAFE: tstore is a write of the slot; the row is the slot.
    function TransientSlot.tstore(TransientSlot.BooleanSlot slot, bool value) internal
        => tstoreReentrancyGuardTransientCVL(executingContract, slot, value);
}

// The boolean each contract holds at each transient slot it reaches through TransientSlot; at the guard's slot,
// whether a nonReentrant function of the contract is on the call stack.
ghost mapping(address => mapping(bytes32 => bool)) ghostReentrancyGuardTransientValue {
    init_state axiom forall address guarded. forall bytes32 slot. !ghostReentrancyGuardTransientValue[guarded][slot];
}

// How often each contract read and wrote its transient booleans: the witnesses that the helpers are answered here.
persistent ghost mapping(address => mathint) ghostReentrancyGuardTransientReads {
    init_state axiom forall address guarded. ghostReentrancyGuardTransientReads[guarded] == 0;
    // SAFE: a count of reads is never negative
    axiom forall address guarded. ghostReentrancyGuardTransientReads[guarded] >= 0;
}

persistent ghost mapping(address => mathint) ghostReentrancyGuardTransientWrites {
    init_state axiom forall address guarded. ghostReentrancyGuardTransientWrites[guarded] == 0;
    // SAFE: a count of writes is never negative
    axiom forall address guarded. ghostReentrancyGuardTransientWrites[guarded] >= 0;
}

function tloadReentrancyGuardTransientCVL(address guarded, bytes32 slot) returns bool {
    ghostReentrancyGuardTransientReads[guarded] = ghostReentrancyGuardTransientReads[guarded] + 1;
    return ghostReentrancyGuardTransientValue[guarded][slot];
}

function tstoreReentrancyGuardTransientCVL(address guarded, bytes32 slot, bool value) {
    ghostReentrancyGuardTransientWrites[guarded] = ghostReentrancyGuardTransientWrites[guarded] + 1;
    ghostReentrancyGuardTransientValue[guarded][slot] = value;
}

// Whether the contract's guard is held: a nonReentrant function of it is on the call stack.
definition REENTRANCY_GUARD_TRANSIENT_ENTERED(address guarded) returns bool =
    ghostReentrancyGuardTransientValue[guarded][REENTRANCY_GUARD_TRANSIENT_SLOT()];

// A transaction begins with no guarded function of the contract on the stack.
function setupReentrancyGuardTransient(address guarded) {
    require(!REENTRANCY_GUARD_TRANSIENT_ENTERED(guarded),
        "SCOPE: transient storage is clear as a transaction begins, and a guarded door that returns clears its guard");
}
