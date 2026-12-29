// The collect step returns only once the core holds its ask. Own file: it runs on the collect harness alone.

import "../../shared/models/VARQCallback_cvl.spec";

// MV-HL-171a: a collect returns only once the core's token balance rose by at least its ask.
// NOTE: The example's start is not real: the step asks for 0 tokens and is paid nothing, which no swap does. The claim
// holds for every ask.
// UNSAFE: a byte-equal harness copy of VARQLib's private _collect stands in for the library's
rule hlMvTheCollectStepReturnsOnlyWithTheAskHeld(env e, address token, bytes32 id, uint256 owed, bytes data) {
    mathint heldBefore = ghostERC20Balances128[token][currentContract];

    collect(e, token, id, owed, data);

    assert(ghostERC20Balances128[token][currentContract] >= heldBefore + owed,
        "the step ends with owed tokens more than the core had");
}
