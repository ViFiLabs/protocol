// The swap payer the core calls back: it may send any amount of the owed token, and other tokens besides.

import "../tokens/erc20.spec";

methods {
    // UNSAFE: the payer never refuses, so a swap is never undone by its payer
    // UNSAFE: the payer runs no code of its own; a callback that swaps or steps the theta clock is out of scene
    function _.varqCallback(bytes32 id, address token, uint256 amountOwed, bytes data) external with (env e)
        => payVARQCallbackCVL(calledContract, e.msg.sender, id, token, amountOwed) expect void UNRESOLVED;
}

// Declared by this model and by every floor that compiles a contract answering varqCallback, so this payer never
// stands in for one.
persistent ghost bool ghostVaPayerModeMarker;

// Call record: how many times the core asked, and the last ask and answer.
persistent ghost mathint ghostVARQCallbackCalls {
    init_state axiom ghostVARQCallbackCalls == 0;
    // SAFE: a count never falls below zero
    axiom ghostVARQCallbackCalls >= 0;
}

persistent ghost address ghostVARQCallbackLastPayer {
    init_state axiom ghostVARQCallbackLastPayer == 0;
}

persistent ghost bytes32 ghostVARQCallbackLastId {
    init_state axiom ghostVARQCallbackLastId == to_bytes32(0);
}

persistent ghost address ghostVARQCallbackLastToken {
    init_state axiom ghostVARQCallbackLastToken == 0;
}

persistent ghost mathint ghostVARQCallbackLastOwed256 {
    init_state axiom ghostVARQCallbackLastOwed256 == 0;
    // SAFE: the width of the uint256 ask
    axiom ghostVARQCallbackLastOwed256 >= 0 && ghostVARQCallbackLastOwed256 <= max_uint256;
}

persistent ghost mathint ghostVARQCallbackLastPaid256 {
    init_state axiom ghostVARQCallbackLastPaid256 == 0;
    // SAFE: the width of the uint256 payment
    axiom ghostVARQCallbackLastPaid256 >= 0 && ghostVARQCallbackLastPaid256 <= max_uint256;
}

// The payer sends `paid` of the owed token from its own balance, and `gift` of a free token besides.
function payVARQCallbackCVL(address payer, address core, bytes32 id, address token, uint256 owed) {
    uint256 paid;
    address giftToken;
    uint256 gift;
    ghostVARQCallbackCalls = ghostVARQCallbackCalls + 1;
    ghostVARQCallbackLastPayer = payer;
    ghostVARQCallbackLastId = id;
    ghostVARQCallbackLastToken = token;
    ghostVARQCallbackLastOwed256 = owed;
    ghostVARQCallbackLastPaid256 = paid;
    if (paid > 0) {
        require(transferERC20CVL(token, payer, core, paid), "ASSERT: the payer's transfer succeeds");
    }
    if (gift > 0) {
        require(transferERC20CVL(giftToken, payer, core, gift), "ASSERT: the payer's gift succeeds");
    }
}
