// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the VARQ swap entrypoints on the core
interface IVARQ {
    /// @notice Emitted when the VARQ leg of an expansion runs
    /// @dev Covers the VARQ leg only; any OTC share of the same swap is emitted as OtcFilled
    /// @param ccy The currency expanded
    /// @param to The FT recipient
    /// @param amountIn The USDC paid in, gross of fees, in USDC 6 dp
    /// @param amountOut The FT delivered, in WAD
    event Expansion(bytes32 indexed ccy, address indexed to, uint256 amountIn, uint256 amountOut);

    /// @notice Emitted when the VARQ leg of a contraction runs
    /// @dev Covers the VARQ leg only; any OTC share of the same swap is emitted as OtcFilled
    /// @param ccy The currency contracted
    /// @param from The caller that paid the FT
    /// @param amountIn The FT paid in, in WAD
    /// @param amountOut The USDC paid out, net of fees, in USDC 6 dp
    event Contraction(bytes32 indexed ccy, address indexed from, uint256 amountIn, uint256 amountOut);

    /// @notice Swaps USDC for the currency's FT
    /// @dev Must be called inside an open PoolManager lock. The caller pays the USDC in
    /// IVARQCallback.varqCallback. There is no slippage bound; the caller must enforce its own. The part
    /// the OTC desk does not fill pays the mint at the oracle rate plus a vpAMM swap at spot, which an
    /// earlier trade through the core in the same block can move, so an oracle-rate bound does not protect
    /// it. Set the bound from a quote read before the trade. Reverts, wrapped in the PoolManager's hook
    /// error, with vpAMM__ProtocolFeeSet while a Uniswap protocol fee is set on the currency's vpAMM, which
    /// a third party controls; a trade that never reaches the vpAMM, such as one the OTC desk fills
    /// entirely, is not refused. A recipient that is the PoolManager is paid by a sync of the FT and a transfer,
    /// which leaves the FT in the PoolManager as a synced balance: the next settle in the same transaction claims it
    /// for whoever calls settle, in this lock or a later one. A direct caller that passes the PoolManager must call
    /// settle itself in the same lock, straight after this call, before anything else syncs or settles the FT;
    /// otherwise another account can claim the FT, or it stays in the PoolManager
    /// @param id The currency to expand
    /// @param amount Negative for an exact USDC input, positive for an exact FT output
    /// @param recipient The address that receives the FT
    /// @param data Arbitrary data passed back to the caller in varqCallback
    /// @return usdcIn The USDC paid in, in USDC 6 dp
    /// @return ftOut The FT delivered, in WAD
    function expansion(bytes32 id, int256 amount, address recipient, bytes calldata data)
        external
        returns (uint256 usdcIn, uint256 ftOut);

    /// @notice Swaps the currency's FT for USDC
    /// @dev Must be called inside an open PoolManager lock. The caller pays the FT in
    /// IVARQCallback.varqCallback. There is no slippage bound; the caller must enforce its own. The USDC
    /// out is priced on the supply ratio and the vpAMM spot price, not on the oracle rate, and an earlier
    /// trade through the core in the same block can move the spot price. Set the bound from a quote read
    /// before the trade. An exact FT input redeems whole dollars of redemption token, and the FT it does
    /// not use stays in the core instead of coming back to the caller. An exact FT input pays up to 10 raw
    /// USDC units (0.00001 USDC) under what the same exit would pay if the vpAMM's rounding left the exercise
    /// enough fiat, instead of reverting, so the caller's own minimum output is the protection against it; a
    /// larger gap reverts. When idle USDC does not cover the payment, the venues pay the rest, and before each
    /// venue it asks the call reverts as a whole if the gas left is below what that venue's capped calls can
    /// use. A venue's rounding on the payout is borne by the Vault, not the caller; the call reverts with
    /// Core__FrictionExceedsFloat when the Vault's books cannot bear it. Reverts, wrapped in the PoolManager's hook
    /// error, with vpAMM__ProtocolFeeSet while a Uniswap protocol fee is set on the currency's vpAMM, which
    /// a third party controls; a trade that never reaches the vpAMM, such as one the OTC desk fills
    /// entirely, is not refused. A recipient that is the PoolManager is paid by a sync of USDC and a transfer,
    /// which leaves the USDC in the PoolManager as a synced balance: the next settle in the same transaction claims it
    /// for whoever calls settle, in this lock or a later one. A direct caller that passes the PoolManager must call
    /// settle itself in the same lock, straight after this call, before anything else syncs or settles the USDC;
    /// otherwise another account can claim the USDC, or it stays in the PoolManager
    /// @param id The currency to contract
    /// @param amount Negative for an exact FT input, positive for an exact USDC output
    /// @param recipient The address that receives the USDC
    /// @param data Arbitrary data passed back to the caller in varqCallback
    /// @return ftIn The FT paid in, in WAD
    /// @return usdcOut The USDC paid out, in USDC 6 dp
    function contraction(bytes32 id, int256 amount, address recipient, bytes calldata data)
        external
        returns (uint256 ftIn, uint256 usdcOut);
}
