// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {Errors} from "src/utils/Errors.sol";

// Rent and owner facts the rules bind, which no external getter of the hook returns.
contract ssAMMHookHarness is ssAMMHook {
    // The state of a proxy the beacon deployed. The logic's constructor disables initialize, so initialize's own lines
    // are repeated here, its refusal of a zero amplification included.
    constructor(address _core, uint64 _a, uint64 _commitmentLock) ssAMMHook(_core) {
        if (_a == 0) revert Errors.ssAMM__ZeroAmplification();
        amplification = _a;
        commitmentLock = _commitmentLock;
    }

    // The core fixed in the logic, for which the hook has no getter.
    function metaVifi() external view returns (address) {
        return i_core;
    }

    // What a holder's active shares earned at index since their debt was last re based, as every rent path computes it.
    function earnedSinceExt(address holder, uint256 index) external view returns (uint256) {
        return _earnedSince(holder, index);
    }

    // The core's rent accumulator as this hook reads it, so a rule compares against the index the hook used.
    function rentIndexExt() external view returns (uint256) {
        return _rentIndex();
    }

    // The salt that names owner. The decoding itself is private to the hook, so a rule builds the salt from the owner
    // and the liquidity entries decode it with their own code.
    function saltOf(address owner) external pure returns (bytes32) {
        return bytes32(uint256(uint160(owner)));
    }
}
