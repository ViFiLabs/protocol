// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency, CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";

// AirlockLib's four PoolManager traders on a scene of their own, over one free registry and PoolManager, so each runs
// its real body and settles against the PoolManager model; each function forwards its arguments unchanged.
contract AirlockLibDeltaHarness {
    using SafeERC20 for IERC20;

    mapping(bytes32 => DataTypes.Currency) internal currencies;
    IPoolManager internal poolManager;

    // AirlockLib keeps the genesis deposit private (_mintGenesis splits the two legs and calls _depositvpAMM), so this
    // runs a word-for-word copy of that split, _depositvpAMM, _fund and _pay in this contract's context, as the
    // library's ran by delegatecall in the core's; the copy holds only as long as it matches the library's text. The
    // key and the token order are the currency's own, as registerCurrency passes.
    function mintvpAMM(bytes32 id, uint256 ftLeg, uint256 rtLeg) external {
        DataTypes.Currency storage c = currencies[id];
        (uint256 amount0, uint256 amount1) = c.ftIsCurrency0 ? (ftLeg, rtLeg) : (rtLeg, ftLeg);
        _depositvpAMM(poolManager, c.vpammKey, amount0, amount1);
    }

    // AirlockLib._depositvpAMM, word for word.
    function _depositvpAMM(IPoolManager poolManager, PoolKey memory key, uint256 amount0, uint256 amount1) private {
        _fund(poolManager, address(key.hooks), key.currency0, amount0);
        _fund(poolManager, address(key.hooks), key.currency1, amount1);
        IvpAMMHook(address(key.hooks)).deposit(key, amount0, amount1);
    }

    // AirlockLib._fund, word for word.
    function _fund(IPoolManager poolManager, address hook, V4Currency leg, uint256 amount) private {
        if (amount == 0) return;
        _pay(poolManager, leg, amount);
        poolManager.mint(hook, CurrencyLibrary.toId(leg), amount);
    }

    // AirlockLib._pay, word for word.
    function _pay(IPoolManager poolManager, V4Currency leg, uint256 amount) private {
        if (amount == 0) return;
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), amount);
        poolManager.settle();
    }

    // AirlockLib.pushvpAMM is external; it runs by delegatecall on this contract's storage.
    function pushvpAMM(bytes32 id, uint256 rIn, uint256 fIn) external returns (uint256 rPaid, uint256 fPaid) {
        return AirlockLib.pushvpAMM(poolManager, currencies[id], rIn, fIn);
    }

    // AirlockLib.pullvpAMM is external; it runs by delegatecall on this contract's storage.
    function pullvpAMM(bytes32 id, uint256 rWanted) external returns (uint256 rGot, uint256 fGot) {
        return AirlockLib.pullvpAMM(poolManager, currencies[id], rWanted);
    }

    // AirlockLib.removeDepth is external; it runs by delegatecall on this contract's storage.
    function removeDepth(bytes32 id, uint256 rOut) external returns (uint256 rExercised, uint256 usdcToHub) {
        return AirlockLib.removeDepth(currencies, poolManager, id, rOut);
    }

    // Reads of what the PoolManager keys this contract's open balances by; no arithmetic.
    function poolManagerAddress() external view returns (address) {
        return address(poolManager);
    }

    function vpammLeg0Of(bytes32 id) external view returns (address) {
        return V4Currency.unwrap(currencies[id].vpammKey.currency0);
    }

    function vpammLeg1Of(bytes32 id) external view returns (address) {
        return V4Currency.unwrap(currencies[id].vpammKey.currency1);
    }
}
