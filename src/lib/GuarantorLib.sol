// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {BaseCustomAccounting} from "@uniswap-hooks/src/base/BaseCustomAccounting.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {IGuarantor} from "src/interfaces/core/IGuarantor.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The bodies of the core's four Guarantor liquidity doors (D115-D117): a subset of
/// `MetaVifi`'s own logic, split out so `MetaVifi` carries only one-line forwarders under EIP-170.
/// @dev IT IS LINKED TO `MetaVifi` AS AN EXTERNAL LIBRARY. Its functions are `external`, so solc
/// leaves a link placeholder in `MetaVifi`'s bytecode for each call site (four), and the deploy
/// links this library's address into them (`Deploy.checkLibraryLinks` checks it holds code). The
/// code runs as `MetaVifi`, on `MetaVifi`'s storage: `address(this)` is the core here, so the
/// approvals and the hook calls are the core's own. `external` IS THE LEVER, as in `AirlockLib`:
/// an `internal` library function is inlined into its caller and saves nothing.
/// @dev THE HOOK IS READ OFF THE ENTRY'S OWN `ssammKey`. `registerCurrency` refused a key whose
/// hook does not report that exact key as its own, so the address reached here is the hook that
/// prices this currency's ssAMM and nothing else.
/// @dev THE LEGS ARE NAMED `ft` AND `fiat` HERE AND `0` AND `1` ON THE HOOK. v4 sorts a key's
/// currencies by address, so which leg is `currency0` is a fact about the FT's address, read off
/// the key rather than assumed.
/// @dev EVERY ENTRY ASSUMES AN OPEN LOCK. VifiKeeper opens it (D104); the hook settles against the
/// PoolManager inline and never unlocks (D115).
library GuarantorLib {
    using SafeERC20 for IERC20;

    /// @notice `addLiquidity` minted fewer shares than the caller's floor.
    /// @param shares The shares the deposit minted.
    /// @param minShares The floor the caller named.
    error SharesBelowMinimum(uint256 shares, uint256 minShares);

    /// @dev The core approves the hook for exactly the two legs, since the hook settles each with
    /// `transferFrom` on the core, and the shares are measured off the owner's row because the
    /// base's `addLiquidity` returns a `BalanceDelta`, not a share count. The approvals are spent
    /// in full: the hook takes both amounts as offered.
    /// @dev A TERMINATED CURRENCY REFUSES THE DEPOSIT, with the core's own `CurrencyTerminated`: its
    /// book only pays out after Theorem 2, through `claimBook`. The check lives here rather than as
    /// a core modifier for EIP-170. A pause does NOT refuse it: a deposit adds depth and moves no
    /// custodied dollar, which is what the Guardian's stop is for.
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
    }

    /// @dev Moves no token: the request only re-labels shares on the hook.
    function requestRemoveLiquidity(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 id,
        address owner,
        uint256 shares
    ) external returns (uint256 unlockAt) {
        return ssAMMHook(address(CoreLib.currency(currencies, id).ssammKey.hooks)).requestRemoveLiquidity(owner, shares);
    }

    /// @dev The hook pays the owner directly, so nothing passes through the core. The floors are
    /// mapped to key order before the call and the payout back to `(ft, fiat)` after it.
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
    }

    /// @dev THE TERMINATION CHECK IS THE WHOLE REASON THIS DOOR IS SAFE. `claimBook` skips `tau`,
    /// so on a live currency it would be a way round the commitment lock; it opens only once
    /// Theorem 2 has run (D117), and it refuses with the core's own `NotTerminated`.
    function claimBook(mapping(bytes32 => DataTypes.Currency) storage currencies, bytes32 id, address owner)
        external
        returns (uint256 ftOut, uint256 fiatOut)
    {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        if (!c.terminated) revert MetaVifi.NotTerminated(id);
        PoolKey memory key = c.ssammKey;
        (uint256 out0, uint256 out1) = ssAMMHook(address(key.hooks)).claimBook(owner);
        (ftOut, fiatOut) = V4Currency.unwrap(key.currency0) == address(c.ft) ? (out0, out1) : (out1, out0);
    }

    /// @dev The sweep's legs land by kind, not by key order: the FT on the core, where it books
    /// into `Z_F`, and the rwaFiat on the Issuer, since the core keeps no rwaFiat book and the
    /// Issuer seeded the G-book (#81). Live and terminated currencies alike: the last exit that
    /// leaves the locked row as sole owner is usually a post-termination `claimBook`.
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
