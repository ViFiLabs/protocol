// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {BaseCustomAccounting} from "@uniswap-hooks/src/base/BaseCustomAccounting.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {IGuarantor} from "src/interfaces/core/IGuarantor.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The bodies of the core's Guarantor liquidity functions, split out to keep MetaVifi under the
/// contract size limit
/// @dev An external library, so its code runs as the core and on the core's storage: the approvals and hook
/// calls are the core's own. Every function runs inside a PoolManager lock VifiKeeper opens; the hook
/// settles inline and does not unlock. The hook is read off the currency's own ssammKey, which
/// registration checked. Legs are named ft and fiat here and mapped to the key's currency order, which
/// depends on the FT's address
library GuarantorLib {
    using SafeERC20 for IERC20;
    using SafeCast for uint256;

    /// @notice addLiquidity minted fewer shares than the caller's floor
    /// @param shares The shares the deposit minted
    /// @param minShares The floor the caller named
    error SharesBelowMinimum(uint256 shares, uint256 minShares);

    /// @dev Deposits both legs into the ssAMM for owner and returns the shares minted, measured off the
    /// owner's row. The core approves the hook for exactly the two amounts, which the hook takes in full.
    /// Reverts with CurrencyTerminated on a terminated currency. The core's own pause gates do not apply;
    /// VifiKeeper refuses a user deposit while the protocol or the currency is paused, and the genesis deposit
    /// is not refused
    function addLiquidity(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 id,
        address owner,
        uint256 ftAmount,
        uint256 fiatAmount,
        uint256 minShares
    ) external returns (uint256 shares) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        if (c.terminated) revert MetaVifi.CurrencyTerminated(id);
        PoolKey memory key = c.ssammKey;
        ssAMMHook hook = ssAMMHook(address(key.hooks));
        bool ftIs0 = V4Currency.unwrap(key.currency0) == address(c.ft);

        IERC20(address(c.ft)).forceApprove(address(hook), ftAmount);
        IERC20(c.rwaFiat).forceApprove(address(hook), fiatAmount);

        uint256 held = hook.shares(owner);
        hook.addLiquidity(
            BaseCustomAccounting.AddLiquidityParams({
                amount0Desired: ftIs0 ? ftAmount : fiatAmount,
                amount1Desired: ftIs0 ? fiatAmount : ftAmount,
                amount0Min: 0,
                amount1Min: 0,
                deadline: block.timestamp,
                tickLower: 0,
                tickUpper: 0,
                userInputSalt: _salt(owner)
            })
        );
        shares = hook.shares(owner) - held;
        if (shares < minShares) revert SharesBelowMinimum(shares, minShares);
        emit IGuarantor.LiquidityModified(id, owner, shares.toInt256(), ftAmount, fiatAmount);
    }

    /// @dev Moves owner's shares to pending and starts the commitment lock. Moves no token
    function requestRemoveLiquidity(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 id,
        address owner,
        uint256 shares
    ) external returns (uint256 unlockAt) {
        unlockAt = ssAMMHook(address(CoreLib.currency(currencies, id).ssammKey.hooks))
            .requestRemoveLiquidity(owner, shares);
        emit IGuarantor.CooldownInitiated(id, owner, shares, unlockAt);
    }

    /// @dev Pays out owner's pending shares once the commitment lock has run. The hook pays the owner
    /// directly, so nothing passes through the core
    function removeLiquidity(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 id,
        address owner,
        uint256 minFt,
        uint256 minFiat
    ) external returns (uint256 ftOut, uint256 fiatOut) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        PoolKey memory key = c.ssammKey;
        bool ftIs0 = V4Currency.unwrap(key.currency0) == address(c.ft);
        // The hook pays out the whole pending balance, so that balance is what is burned.
        uint256 burnt = ssAMMHook(address(key.hooks)).pendingShares(owner);
        BalanceDelta delta = ssAMMHook(address(key.hooks))
            .removeLiquidity(
                BaseCustomAccounting.RemoveLiquidityParams({
                    liquidity: 0,
                    amount0Min: ftIs0 ? minFt : minFiat,
                    amount1Min: ftIs0 ? minFiat : minFt,
                    deadline: block.timestamp,
                    tickLower: 0,
                    tickUpper: 0,
                    userInputSalt: _salt(owner)
                })
            );
        // forge-lint: disable-next-line(unsafe-typecast) , ssAMMHook.removeLiquidity's own documented contract is "positive received" (ssAMMHook.sol _moveLegs), so both legs are non-negative here
        (uint256 out0, uint256 out1) = (uint256(uint128(delta.amount0())), uint256(uint128(delta.amount1())));
        (ftOut, fiatOut) = ftIs0 ? (out0, out1) : (out1, out0);
        emit IGuarantor.LiquidityModified(id, owner, -burnt.toInt256(), ftOut, fiatOut);
    }

    /// @dev Pays owner's share of a terminated currency's ssAMM book. Reverts with NotTerminated on a live
    /// currency: the claim skips the commitment lock, so the termination check is what keeps it safe
    function claimBook(mapping(bytes32 => DataTypes.Currency) storage currencies, bytes32 id, address owner)
        external
        returns (uint256 ftOut, uint256 fiatOut)
    {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        if (!c.terminated) revert MetaVifi.NotTerminated(id);
        PoolKey memory key = c.ssammKey;
        ssAMMHook hook = ssAMMHook(address(key.hooks));
        // The claim burns the owner's active and pending shares together.
        uint256 burnt = hook.shares(owner) + hook.pendingShares(owner);
        (uint256 out0, uint256 out1) = hook.claimBook(owner);
        (ftOut, fiatOut) = V4Currency.unwrap(key.currency0) == address(c.ft) ? (out0, out1) : (out1, out0);
        emit IGuarantor.LiquidityModified(id, owner, -burnt.toInt256(), ftOut, fiatOut);
    }

    /// @dev Sweeps the ssAMM value no Guarantor share owns: the fiat tokens to the core's parked fiat, and
    /// the rwaFiat to the Issuer, who seeded the book. Runs on live and terminated currencies alike
    function sweep(mapping(bytes32 => DataTypes.Currency) storage currencies, bytes32 id)
        external
        returns (uint256 ftToZF, uint256 fiatToIssuer)
    {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        PoolKey memory key = c.ssammKey;
        bool ftIs0 = V4Currency.unwrap(key.currency0) == address(c.ft);
        (uint256 out0, uint256 out1) =
            ssAMMHook(address(key.hooks)).sweep(ftIs0 ? address(this) : c.issuer, ftIs0 ? c.issuer : address(this));
        (ftToZF, fiatToIssuer) = ftIs0 ? (out0, out1) : (out1, out0);
        c.zF += ftToZF;
        emit IGuarantor.ssAMMSwept(id, ftToZF, fiatToIssuer);
    }

    function _salt(address owner) private pure returns (bytes32) {
        return bytes32(uint256(uint160(owner)));
    }
}
