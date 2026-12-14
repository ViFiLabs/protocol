// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The vpAMM's fee-free constant-product arithmetic: swap quotes, the balanced slices a deposit and a
/// withdrawal move, and the spot price read off a pair of reserves. Pure, in the reserves' own units
/// @dev Every division rounds in the pool's favour, so a swap never lowers the product of the reserves and a
/// slice never leaves the pool worse off than the ratio it priced at
library vpAMMMath {
    /// @dev The scale of the spot price, WAD
    uint256 internal constant WAD = 1e18;

    /// @dev 2^192: the ratio of two reserves times it is the square of their Q96 sqrt price
    uint256 private constant Q192 = 1 << 192;

    /// @notice Returns what an exact-input swap pays out of reserveOut
    /// @dev Rounds down, so the product of the reserves does not fall. A dust input can pay nothing. The result
    /// is always below reserveOut, so a swap never empties a leg. Reverts with vpAMM__InsufficientReserves when
    /// either reserve is zero
    /// @param reserveIn The reserve of the token the swapper pays in
    /// @param reserveOut The reserve of the token the swapper takes out
    /// @param inAmount The input, in reserveIn's units
    /// @return The output, in reserveOut's units
    function amountOut(uint256 reserveIn, uint256 reserveOut, uint256 inAmount) internal pure returns (uint256) {
        if (reserveIn == 0 || reserveOut == 0) revert Errors.vpAMM__InsufficientReserves();
        return Math.mulDiv(reserveOut, inAmount, reserveIn + inAmount);
    }

    /// @notice Returns what an exact-output swap charges in reserveIn
    /// @dev Rounds up, so the product of the reserves does not fall. Reverts with vpAMM__InsufficientReserves
    /// when the output is the whole of reserveOut or more, or when either reserve is zero
    /// @param reserveIn The reserve of the token the swapper pays in
    /// @param reserveOut The reserve of the token the swapper takes out
    /// @param outAmount The output, in reserveOut's units
    /// @return The input, in reserveIn's units
    function amountIn(uint256 reserveIn, uint256 reserveOut, uint256 outAmount) internal pure returns (uint256) {
        if (reserveIn == 0 || outAmount >= reserveOut) revert Errors.vpAMM__InsufficientReserves();
        return Math.mulDiv(reserveIn, outAmount, reserveOut - outAmount, Math.Rounding.Ceil);
    }

    /// @notice Returns the most of an offer a deposit can use at the pool's price, redemption tokens then fiat
    /// @dev The fiat leg rounds up, so the pair never carries less fiat than the price asks for. Whichever leg
    /// the offer cannot fill in full is the one that sizes the pair. A pair of zero means the offer is too small
    /// to price. The reserves are the price's reference pair, not necessarily the live reserves
    /// @param xR The reference redemption-token reserve
    /// @param yF The reference fiat reserve
    /// @param rIn The redemption tokens on offer
    /// @param fIn The fiat on offer
    /// @return r The redemption tokens to deposit, at most rIn
    /// @return f The fiat to deposit, at most fIn
    function depositSlice(uint256 xR, uint256 yF, uint256 rIn, uint256 fIn)
        internal
        pure
        returns (uint256 r, uint256 f)
    {
        uint256 fNeeded = Math.mulDiv(rIn, yF, xR, Math.Rounding.Ceil);
        if (fNeeded <= fIn) return (rIn, fNeeded);

        r = Math.mulDiv(fIn, xR, yF);
        if (r == 0) return (0, 0);
        f = Math.mulDiv(r, yF, xR, Math.Rounding.Ceil);
    }

    /// @notice Returns the pair a withdrawal of rWanted redemption tokens takes, at the pool's live ratio
    /// @dev The fiat leg rounds down, so the pool keeps the residue. Taking every redemption token takes every
    /// fiat token. Zero redemption tokens take nothing. Reverts with vpAMM__InsufficientReserves when rWanted
    /// is above the reserve
    /// @param xR The live redemption-token reserve
    /// @param yF The live fiat reserve
    /// @param rWanted The redemption tokens to take
    /// @return r The redemption tokens taken, rWanted
    /// @return f The fiat taken, at most yF
    function withdrawSlice(uint256 xR, uint256 yF, uint256 rWanted) internal pure returns (uint256 r, uint256 f) {
        if (rWanted == 0) return (0, 0);
        if (rWanted > xR) revert Errors.vpAMM__InsufficientReserves();
        return (rWanted, Math.mulDiv(yF, rWanted, xR));
    }

    /// @notice Returns the spot price of the redemption token, fiat per redemption token, WAD
    /// @dev Rounds up. Reverts when xR is zero
    /// @param xR The redemption-token reserve
    /// @param yF The fiat reserve
    /// @return The price, WAD
    function rhoOf(uint256 xR, uint256 yF) internal pure returns (uint256) {
        return Math.mulDiv(yF, WAD, xR, Math.Rounding.Ceil);
    }

    /// @notice Returns the sqrt price of currency1 per currency0, Q96, from the pair's two reserves in key
    /// order
    /// @dev Rounds down. Reverts when reserve0 is zero, and when the ratio reserve1 over reserve0 is 2^64 or
    /// more
    /// @param reserve0 The currency0 reserve
    /// @param reserve1 The currency1 reserve
    /// @return The sqrt price, Q96
    function sqrtPriceX96Of(uint256 reserve0, uint256 reserve1) internal pure returns (uint160) {
        // forge-lint: disable-next-line(unsafe-typecast) , the root of a 256-bit value is below 2^128, so it fits 160 bits
        return uint160(Math.sqrt(Math.mulDiv(reserve1, Q192, reserve0)));
    }
}
