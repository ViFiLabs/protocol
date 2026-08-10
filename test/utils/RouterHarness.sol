// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {LockHarness} from "test/utils/LockHarness.sol";

/// @notice Call recorder over the real router, for the composition flows.
/// @dev This began as a delta-injection seam for arms that had no core
/// primitive, and it models no maths now that all three have landed (#94, #35,
/// #41): every arm defers to `super`, so a plan runs the production path
/// exactly. What survives is `lastAmountIn`, which is how a composition test
/// observes what the second leg of a chained plan was actually handed - an
/// amount that is decided inside the session and is not visible from either
/// balances or the return value once the plan closes. Recording is not
/// modelling, so this no longer expires with a ticket; it retires when the
/// flows stop asserting on it.
contract RouterHarness is ViFiRouter {
    uint256 public lastAmountIn;

    constructor(LockHarness core, address usdc) ViFiRouter(IViFiCore(address(core)), usdc) {}

    function _expand(bytes32 ccy, uint256 amount) internal override returns (BalanceDelta) {
        lastAmountIn = amount;
        return super._expand(ccy, amount);
    }

    function _contract(bytes32 ccy, uint256 amount) internal override returns (BalanceDelta) {
        lastAmountIn = amount;
        return super._contract(ccy, amount);
    }

    function _swap(bytes32 ccy, bytes32 wrapper, bool synToRwa, uint256 amount)
        internal
        override
        returns (BalanceDelta)
    {
        lastAmountIn = amount;
        return super._swap(ccy, wrapper, synToRwa, amount);
    }
}
