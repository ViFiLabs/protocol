// The collect step returns only once the core holds its ask. Own file: it runs on the collect harness alone.

import "../../shared/models/VARQCallback_cvl.spec";

// MV-UT-26a: for any token, the collect step returns only once the core holds its ask above what it held before.
rule utMvTheCollectStepReturnsOnlyWithTheAskHeld(env e, address token, bytes32 id, uint256 owed, bytes data) {
    mathint heldBefore = ghostERC20Balances128[token][currentContract];

    collect(e, token, id, owed, data);

    assert(ghostERC20Balances128[token][currentContract] >= heldBefore + owed,
        "the step ends with owed tokens more than the core had");
}
