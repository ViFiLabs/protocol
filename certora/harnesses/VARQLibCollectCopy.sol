// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IVARQCallback} from "src/interfaces/IVARQCallback.sol";
import {Errors} from "src/utils/Errors.sol";

// A byte-equal copy of the collect step of src/lib/VARQLib.sol (_collect), with the imports it uses, so a rule can run
// the step alone (MV-UT-26a). Only the entry below is new. No script checks the copy against the source; a change to
// the source's lines is a rebuild.
library VARQLibCollectCopy {
    // The entry: the collect step for the whole owed amount, as the contraction's full fill runs it.
    function collectStep(IERC20 token, bytes32 id, uint256 owed, bytes calldata data) internal {
        _collect(token, id, owed, data);
    }

    function _collect(IERC20 token, bytes32 id, uint256 owed, bytes calldata data) private {
        uint256 before = token.balanceOf(address(this));
        IVARQCallback(msg.sender).varqCallback(id, address(token), owed, data);
        uint256 received = token.balanceOf(address(this)) - before;
        if (received < owed) revert Errors.Core__UnderPaid(address(token), received, owed);
    }
}
