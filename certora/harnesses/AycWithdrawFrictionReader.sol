// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AYC_WITHDRAW_FRICTION_MAX} from "src/interfaces/IBaseAYCAdapter.sol";

// Scene helper, never deployed: returns the code's own bound on a pull's withdrawal friction, so a rule reads the
// constant from the source and does not restate it. It holds no state.
contract AycWithdrawFrictionReader {
    function withdrawFrictionMax() external pure returns (uint256) {
        return AYC_WITHDRAW_FRICTION_MAX;
    }
}
