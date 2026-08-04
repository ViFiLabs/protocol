// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {BalanceDelta, toBalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {LockHarness} from "test/utils/LockHarness.sol";

/// @notice Test-only primitive completion for ViFiRouter integration tests.
/// @dev The production router's primitive arms remain deliberate stubs. This
/// subclass is a delta-injection seam, not a math model: it supplies only the
/// delta and checkpoint effects the future settlement wrappers provide, so
/// settlement, composition, and quote rollback can run now against the real
/// LockHarness core. It retires arm-by-arm as the wrappers land (#94
/// expansion, #35 contraction, #41 swap) and is deleted once all three are
/// real; `DecodeRouterHarness` stays, since dispatch recording models nothing.
contract RouterHarness is ViFiRouter {
    LockHarness internal immutable i_harness;

    uint256 public lastAmountIn;

    constructor(LockHarness core, address usdc) ViFiRouter(IViFiCore(address(core)), usdc) {
        i_harness = core;
    }

    function _expand(bytes32 ccy, uint256 amount) internal override returns (BalanceDelta) {
        lastAmountIn = amount;
        i_harness.seedClearingCheckpoint(ccy, amount, amount, 0);
        i_harness.accountDelta(_externalKey(i_usdc), -_toInt128(amount), address(this));
        i_harness.accountDelta(ccy, _toInt128(amount), address(this));
        return toBalanceDelta(-_toInt128(amount), _toInt128(amount));
    }

    function _contract(bytes32 ccy, uint256 amount) internal override returns (BalanceDelta) {
        lastAmountIn = amount;
        i_harness.seedClearingCheckpoint(ccy, 0, 0, 0);
        i_harness.accountDelta(ccy, -_toInt128(amount), address(this));
        i_harness.accountDelta(_externalKey(i_usdc), _toInt128(amount), address(this));
        return toBalanceDelta(_toInt128(amount), -_toInt128(amount));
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
