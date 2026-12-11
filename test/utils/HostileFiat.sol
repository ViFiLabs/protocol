// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Test-only rwaFiat that runs one stored call on its receiver's behalf from inside a transfer, as a
/// hostile token chosen by an Issuer would. It is the adversarial mock for the rwaFiat trust boundary
/// @dev A transfer to `trigger` fires it, or any transfer when armed with `armAny`. It fires once, after the
/// balances have moved, and a failed call is swallowed so the transfer still lands.
contract HostileFiat is ERC20 {
    address public target;
    address public trigger;
    bytes public data;
    bool public onAnyTransfer;
    uint256 public fired;

    constructor() ERC20("Hostile Fiat", "HF") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    /// @notice Fires `data_` at `target_` on the next transfer to `trigger_`
    function arm(address target_, bytes calldata data_, address trigger_) external {
        target = target_;
        data = data_;
        trigger = trigger_;
        onAnyTransfer = false;
        fired = 0;
    }

    /// @notice Fires `data_` at `target_` on the next transfer, whoever receives it
    function armAny(address target_, bytes calldata data_) external {
        target = target_;
        data = data_;
        trigger = address(0);
        onAnyTransfer = true;
        fired = 0;
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (target != address(0) && from != address(0) && (onAnyTransfer || to == trigger)) {
            address t = target;
            target = address(0);
            fired++;
            (bool ok,) = t.call(data);
            ok;
        }
    }
}

/// @notice Test-only callee for the hostile token: it makes the calls it is told to, as itself, and records what
/// each one returned
/// @dev It holds no role and no balance, so a door that admits only a role holder refuses it.
contract DoorProbe {
    struct Call {
        address target;
        bytes data;
    }

    uint256 public calls;
    bool public ok;
    bytes public ret;

    bytes32[] internal digests;

    /// @notice One call, outcome kept in `ok` and `ret`
    function attempt(address target, bytes calldata data) external {
        calls++;
        (ok, ret) = target.call(data);
    }

    /// @notice Every call in order, one digest of (success, returned bytes) kept per call
    /// @dev A digest is one storage slot, so a batch fits where a payout forwards a capped amount of gas to the
    /// token. It stores nothing else.
    function batch(Call[] calldata list) external {
        calls++;
        delete digests;
        for (uint256 i = 0; i < list.length; i++) {
            (bool success, bytes memory returned) = list[i].target.call(list[i].data);
            digests.push(keccak256(abi.encode(success, returned)));
        }
    }

    function batchLength() external view returns (uint256) {
        return digests.length;
    }

    function digestAt(uint256 i) external view returns (bytes32) {
        return digests[i];
    }
}

/// @notice Test-only seller of rwaFiat into a currency's ssAMM, either inside a lock that is already open (as a
/// hostile token does mid-door) or in a lock of its own (the control)
contract SsammSeller is IUnlockCallback {
    using SafeERC20 for IERC20;

    IPoolManager internal immutable poolManager;
    MetaVifi internal immutable metaVifi;

    uint256 public out;
    bool public ok;
    bytes public err;

    constructor(IPoolManager poolManager_, MetaVifi metaVifi_) {
        poolManager = poolManager_;
        metaVifi = metaVifi_;
    }

    function inOpenLock(bytes32 id, uint256 amountIn) external {
        try this.sell(id, amountIn) returns (uint256 o) {
            out = o;
            ok = true;
        } catch (bytes memory r) {
            err = r;
        }
    }

    function inOwnLock(bytes32 id, uint256 amountIn) external {
        out = abi.decode(poolManager.unlock(abi.encode(id, amountIn)), (uint256));
        ok = true;
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (bytes32 id, uint256 amountIn) = abi.decode(data, (bytes32, uint256));
        return abi.encode(sell(id, amountIn));
    }

    function sell(bytes32 id, uint256 amountIn) public returns (uint256 got) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        bool zeroForOne = V4Currency.unwrap(c.ssammKey.currency0) == c.rwaFiat;
        poolManager.sync(V4Currency.wrap(c.rwaFiat));
        IERC20(c.rwaFiat).safeTransfer(address(poolManager), amountIn);
        poolManager.settle();
        BalanceDelta d = poolManager.swap(
            c.ssammKey,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        int128 g = zeroForOne ? d.amount1() : d.amount0();
        // forge-lint: disable-next-line(unsafe-typecast) , an exact-in swap's output leg is positive
        got = uint256(uint128(g));
        poolManager.take(V4Currency.wrap(address(c.ft)), address(this), got);
    }
}
