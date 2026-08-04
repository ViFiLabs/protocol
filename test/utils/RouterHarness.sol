// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {BalanceDelta, toBalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {LockHarness} from "test/utils/LockHarness.sol";

/// @notice Test-only primitive completion for ViFiRouter integration tests.
/// @dev A delta-injection seam for the arms that have no core primitive yet,
/// not a math model: it supplies the delta and checkpoint effects their future
/// wrappers will, so settlement, composition, and quote rollback can run now.
/// Expansion and contraction no longer need it (#94 and #35 landed the
/// wrappers) and those arms only record the input before deferring to the core.
/// Swap retires the same way with #41, at which point this harness is deleted;
/// `DecodeRouterHarness` stays, since dispatch recording models nothing.
contract RouterHarness is ViFiRouter {
    LockHarness internal immutable i_harness;

    uint256 public lastAmountIn;

    constructor(LockHarness core, address usdc) ViFiRouter(IViFiCore(address(core)), usdc) {
        i_harness = core;
    }

    /// @dev Expansion is real (#94): the arm only records what the plan asked
    /// for and defers to the core primitive for the row and the deltas.
    function _expand(bytes32 ccy, uint256 amount) internal override returns (BalanceDelta) {
        lastAmountIn = amount;
        return super._expand(ccy, amount);
    }

    /// @dev Contraction is real (#35): the arm only records what the plan asked
    /// for and defers to the core primitive for the row and the deltas.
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
        bytes32 externalKey = _toKey(_toAddress(wrapper));
        if (synToRwa) {
            i_harness.seedClearingCheckpoint(ccy, 0, 0, 0);
            i_harness.accountDelta(ccy, -_toInt128(amount), address(this));
            i_harness.accountDelta(externalKey, _toInt128(amount), address(this));
            return toBalanceDelta(_toInt128(amount), -_toInt128(amount));
        }

        i_harness.seedClearingCheckpoint(ccy, amount, amount, 0);
        i_harness.accountDelta(externalKey, -_toInt128(amount), address(this));
        i_harness.accountDelta(ccy, _toInt128(amount), address(this));
        return toBalanceDelta(-_toInt128(amount), _toInt128(amount));
    }

    function _toInt128(uint256 amount) private pure returns (int128) {
        return SafeCast.toInt128(SafeCast.toInt256(amount));
    }
}
