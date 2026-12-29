// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {USDC_TO_WAD} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {VARQMath} from "src/math/VARQMath.sol";
import {Errors} from "src/utils/Errors.sol";

// The two exits' book step of src/lib/VARQLib.sol, the only part of a contraction that writes the escrow or the
// redemption supply: a byte-equal copy of _book and exercisable, and per exit the source's own lines that size and book
// the redemption and exercise the redemption tokens, in the source's order, with the swap, the callback and the parking
// between them left out. Each entry line and the _book block are checked against the source by a script; a change to
// the source's lines is a rebuild.
library VARQLibBookStepCopy {
    /// @notice The most raw USDC units an exact-in exit may exercise under the amount its sizing buys back
    /// when the pool's rounding leaves the exercise short of fiat tokens. A larger gap reverts
    /// Core__ExerciseShortfall, so an exit that is mis-sized, rather than rounded, is never paid out short
    uint256 internal constant MAX_EXIT_UNDERPAY_UNITS = 10;

    // The exact-in exit's book step: _vpammExit's sizing and exercise cap lines, _bookExit's booking lines, then its
    // exercise burn. available is the fiat the left-out buy-back leaves, exitF - fIn in the source.
    function exitExactInBookStep(
        mapping(bytes32 => uint256) storage rentPerShare,
        DataTypes.Currency storage c,
        bytes32 id,
        uint256 optR,
        uint256 rate,
        uint256 available
    ) internal returns (uint256 usdcOut) {
        uint256 required = Math.mulDiv(optR, rate, 1e18); // the fiat tokens the exercise burns
        uint256 exercised = optR;
        // The pool rounds the buy-back up, in more than one step across a tick-bitmap word edge. When that
        // leaves the exercise short, it covers what the fiat allows and the redemption tokens left over park.
        if (available < required) {
            exercised = exercisable(optR, available, required, rate);
            required = Math.mulDiv(exercised, rate, 1e18);
        }
        uint256 redeemed = exercised / USDC_TO_WAD; // one redemption token redeems one dollar, floored to 6 dp
        uint256 fee = Math.mulDiv(redeemed, c.gamma, 1e18, Math.Rounding.Ceil); // the fee, rounded up
        usdcOut = redeemed - fee; // net of the fee
        _book(rentPerShare, c, id, redeemed, fee);
        CoreLib.burn(c, required, exercised); // only the exercised pair leaves supply
    }

    /// @dev The redemption tokens an exit exercises when the buy-back of optR left available fiat tokens, fewer
    /// than the exercise of optR requires: whole raw USDC units, rounded down, so the burn never exceeds
    /// available. Reverts Core__ExerciseShortfall when that is more than MAX_EXIT_UNDERPAY_UNITS units under optR.
    /// Callers pass available below required
    function exercisable(uint256 optR, uint256 available, uint256 required, uint256 rate)
        internal
        pure
        returns (uint256 exercised)
    {
        exercised = (Math.mulDiv(available, 1e18, rate) / USDC_TO_WAD) * USDC_TO_WAD;
        if (optR - exercised > MAX_EXIT_UNDERPAY_UNITS * USDC_TO_WAD) {
            revert Errors.Core__ExerciseShortfall(available, required);
        }
    }

    // The exact-out exit's book step: _vpammExitExactOut's sizing and booking lines, then its exercise burn.
    function exitExactOutBookStep(
        mapping(bytes32 => uint256) storage rentPerShare,
        DataTypes.Currency storage c,
        bytes32 id,
        uint256 usdcOut,
        uint256 rate
    ) internal {
        uint256 redeemed = VARQMath.grossUp(usdcOut, c.gamma); // the gross dollars redeemed, fee included
        uint256 optR = redeemed * USDC_TO_WAD; // one redemption token per dollar redeemed
        _book(rentPerShare, c, id, redeemed, redeemed - usdcOut);
        uint256 required = Math.mulDiv(optR, rate, 1e18); // burned as the exact-in exit burns
        CoreLib.burn(c, required, optR); // only the exercised pair leaves supply
    }

    /// @dev Books one exit: the escrow falls by the gross amount, and the fee splits between the vault
    /// and the Guarantors, whose share also accrues to the rent index
    function _book(
        mapping(bytes32 => uint256) storage rentPerShare,
        DataTypes.Currency storage c,
        bytes32 id,
        uint256 redeemed,
        uint256 fee
    ) private {
        c.sU -= redeemed; // the escrow falls by the gross, fee included
        (uint256 alphaShare, uint256 betaShare, uint256 liveShares) = CoreLib.splitFee(c, fee);
        c.qU += alphaShare; // the vault's share of the fee
        c.bU += betaShare; // the Guarantor's share
        CoreLib.accrueRent(rentPerShare, id, betaShare, liveShares); // the same dollars, per Guarantor share
    }
}
