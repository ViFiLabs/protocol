// An expansion's collect step asks only its own caller, once. Own file: it runs on the library's collect harness alone.

import "../../shared/models/VARQCallback_cvl.spec";

// MV-UT-146: the collect step an expansion runs asks only its own caller, once, for what the swap owes.
rule utMvTheCollectStepCallsBackOnlyItsCaller(env e, address token, bytes32 id, uint256 owed, bytes data) {
    mathint callsBefore = ghostVARQCallbackCalls;

    collect(e, token, id, owed, data);

    assert(ghostVARQCallbackCalls == callsBefore + 1 && ghostVARQCallbackLastPayer == e.msg.sender,
        "the collect step calls back its own caller, once");
}
