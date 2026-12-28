// An expansion's collect step asks only its own caller, once. Own file: it runs on the library's collect harness alone.

import "../../shared/models/VARQCallback_cvl.spec";

// MV-HL-255: the collect step an expansion runs calls back its own caller, once.
// NOTE: The example's start is not real: the step asks for 0 tokens and the core is its own caller, which no swap
// does. The claim holds for every ask.
// UNSAFE: the example asks for 0 tokens, the core its own caller; we lose real calls
rule hlMvTheCollectStepCallsBackOnlyItsCaller(env e, address token, bytes32 id, uint256 owed, bytes data) {
    mathint callsBefore = ghostVARQCallbackCalls;

    collect(e, token, id, owed, data);

    assert(ghostVARQCallbackCalls == callsBefore + 1 && ghostVARQCallbackLastPayer == e.msg.sender,
        "the collect step calls back its own caller, once");
}
