// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";

// Rent and owner facts the rules bind, which no external getter of the hook returns.
contract ssAMMHookHarness is ssAMMHook {
    constructor(IPoolManager _poolManager, address _metaVifi, uint256 _a, uint256 _commitmentLock)
        ssAMMHook(_poolManager, _metaVifi, _a, _commitmentLock)
    {}

    // What a holder's active shares earned at index since their debt was last re based, as every rent path computes it.
    function earnedSinceExt(address holder, uint256 index) external view returns (uint256) {
        return _earnedSince(holder, index);
    }

    // The core the hook was deployed for, whose bound factory alone may open its pool; an immutable with no getter.
    function metaVifiAtDeployExt() external view returns (address) {
        return i_metaVifi;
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
