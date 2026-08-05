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
/// Expansion no longer needs it (#94 landed the wrapper) and this arm only
/// records the input before deferring to the core. Contraction and swap retire
/// the same way with #35 and #41, at which point this harness is deleted;
/// `DecodeRouterHarness` stays, since dispatch recording models nothing.
contract RouterHarness is ViFiRouter {
    LockHarness internal immutable i_harness;

    /// @dev USDC's native scale. The placeholder arms below book the external
    /// leg natively, as the real primitives do, so a plan can chain one into
    /// the next without a unit mismatch.
    uint256 internal constant USDC_SCALE = 1e12;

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

    function _contract(bytes32 ccy, uint256 amount) internal override returns (BalanceDelta) {
        lastAmountIn = amount;
        uint256 nativeOut = amount / USDC_SCALE;
        i_harness.seedClearingCheckpoint(ccy, 0, 0, 0);
        i_harness.accountDelta(ccy, -_toInt128(amount), address(this));
        i_harness.accountDelta(_externalKey(i_usdc), _toInt128(nativeOut), address(this));
        return toBalanceDelta(_toInt128(nativeOut), -_toInt128(amount));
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

    function _externalKey(address token) private pure returns (bytes32) {
        return bytes32(uint256(uint160(token)));
    }

    function _toInt128(uint256 amount) private pure returns (int128) {
        return SafeCast.toInt128(SafeCast.toInt256(amount));
    }
}
