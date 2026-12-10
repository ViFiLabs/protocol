// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";

// The code-hash scene's stubs. From the amplification check on, createCurrency's calls can carry no resolved
// signature: the spec's dispatch list lands each such call on the stub function of its selector, whose body runs.
// No body reverts.

// The ssAMM hook's two reads, answered from the stub's storage, which the spec's start ties to that hook's ghosts.
contract ViFiFactoryHookReadStub {
    uint256 public amplificationAnswer;
    uint256 public wadScaleAnswer;

    function amplification() external view returns (uint256) {
        return amplificationAnswer;
    }

    function wadScale(address) external view returns (uint256) {
        return wadScaleAnswer;
    }
}

// The core's registration, which records nothing, as the core's stand-in. It hands the two new tokens and the
// addresses they must stay off to an internal function, which the spec's internal summary holds to its model.
contract ViFiFactoryCoreCallStub {
    function registerCurrency(bytes32, DataTypes.Currency memory c, GenesisMath.Genesis memory, uint256) external {
        _registration(
            address(c.ft),
            address(c.rt),
            address(c.ssammKey.hooks),
            address(c.varqKey.hooks),
            address(c.vpammKey.hooks),
            c.rwaFiat,
            c.issuer
        );
    }

    // Named parameters, so the spec's internal summary can name them; the empty body records nothing.
    function _registration(address ft, address rt, address ss, address varq, address vp, address fiat, address issuer)
        internal
    {}
}
