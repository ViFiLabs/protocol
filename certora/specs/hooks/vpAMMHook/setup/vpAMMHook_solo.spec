// The core as a model for the solo scene; a scene compiling the real core beside this hook never imports this file.

import "vpAMMHook_base.spec";
import "../../../MetaVifi/setup/core/MetaVifi_cvl.spec";

methods {
    // The PoolManager's raw storage read that StateLibrary.getSlot0 makes for the swap's protocol fee check; no
    // PoolManager code is in this scene, so the word is a free value per slot, the same at every read in a rule.
    function _.extsload(bytes32 slot) external => vpExtsloadCVL(calledContract, slot) expect bytes32;
}

// The storage word each PoolManager holds at each slot: free, fixed within a rule.
ghost mapping(address => mapping(bytes32 => bytes32)) ghostVpPoolManagerWord;

function vpExtsloadCVL(address pm, bytes32 slot) returns bytes32 {
    return ghostVpPoolManagerWord[pm][slot];
}

function setupvpAMMHookNeighbours() {
    setupMetaVifiCvl();
}
