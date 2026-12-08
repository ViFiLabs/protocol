// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Addresses} from "script/helpers/Addresses.sol";
import {aycValueOf} from "test/utils/AycViews.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The two sides of canon's singleton bound, `M_U = A_U + Sum_i E_U(i) <= value(USDC +
/// AYC)` (`core-maths.md:154`), each with exactly one definition for the whole suite.
/// @dev IT IS A LIBRARY BECAUSE TWO SUITES ON TWO DIFFERENT VENUES NEED THE SAME NUMBERS.
/// `Ayc.t.sol` asserts the bound after every path that moves money; `Impairment.t.sol` measures
/// the SLACK in it, `value(AUM) - M_U`, because that is what canon's impairment waterfall
/// absorbs into first (§5.5, `:429`). Written twice, the quantity a mark is allowed to absorb
/// and the quantity the suite checks the protocol against would drift apart without either file
/// changing — so they are written once and both files read them.
/// @dev `mU` IS THE FOUR-TERM ESCROW, `E_U = S_U + Q_U + B_U + H_U` (`:147`). A sum that stopped
/// at `sU + hU` would under-report by exactly the accrued fees and pass the bound for the one
/// reason it must never pass for: a bucket dropped from the left-hand side.
/// @dev The Sigma is taken over ids the caller names rather than off `currencyIds`, which
/// exposes no length — and passing them explicitly is what lets a two-currency journey assert a
/// real sum rather than a read of the first element.
library BackingBound {
    /// @dev The bound's LEFT side: every dollar the singleton is accountable for.
    function mU(MetaVifi meta, bytes32[] memory ids) internal view returns (uint256 total) {
        // `T_U` too: with the purse live the aggregate is `A_U + T_U + Sum_i E_U(i)` (Definition
        // 14), and a sum without it under-reports by exactly the accrued fees.
        total = meta.aU() + meta.tU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            total += c.sU + c.hU + c.qU + c.bU;
        }
    }

    /// @dev The bound's RIGHT side, canon's `value(AUM)`: idle USDC plus the venue's own
    /// realizable preview of the whole held position.
    function valueAum(MetaVifi meta) internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta)) + aycValueOf(meta);
    }
}
