// A raise leaves a terminated currency's books. Own file: by topic only; it could join raise_slice_hub_writedown.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

methods {
    function _MetaVifiRaise.currency(bytes32) external returns (DataTypes.Currency) envfree;
}

// MV-HL-247: a raise leaves an already terminated currency's dollar books unmoved.
// NOTE: The hub stage's own rule pins a terminated hub, and this adds the call.
// UNSAFE: the claim on closed currencies' books is false at write-offs; by reading, no code fault; we lose it there
rule hlMvARaiseLeavesATerminatedCurrencysBooksAlone(env e, bytes32 id) {
    setupMvRaiseSlice(id);
    bool terminated = _MetaVifiRaise.isTerminated(id);
    mathint escrowBefore = _MetaVifiRaise.currency(id).sU;
    mathint hubBefore = _MetaVifiRaise.currency(id).hU;
    mathint feeBefore = _MetaVifiRaise.currency(id).qU;
    mathint rentBefore = _MetaVifiRaise.currency(id).bU;

    _MetaVifiRaise.raise(e);

    assert(terminated => _MetaVifiRaise.currency(id).sU == escrowBefore && _MetaVifiRaise.currency(id).hU == hubBefore
        && _MetaVifiRaise.currency(id).qU == feeBefore && _MetaVifiRaise.currency(id).bU == rentBefore,
        "a raise leaves a terminated currency's books as they were");
}
