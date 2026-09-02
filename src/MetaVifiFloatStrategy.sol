// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BaseStrategy} from "@yearn/BaseStrategy.sol";
import {MetaVifi} from "./MetaVifi.sol";

/// @notice The float pair as a Yearn strategy: deposit is `putFloat`, withdraw is
/// `drawFloat`, and the report is the strategy's claim on `nav()`.
/// @dev Extends Yearn's own `BaseStrategy` rather than a hand-rolled ERC-4626. This is a
/// surface we IMPLEMENT, not one we call: if the shape were wrong the vault would simply
/// never drive us correctly, and nothing would revert to say so.
contract MetaVifiFloatStrategy is BaseStrategy {
    MetaVifi public immutable core;

    constructor(MetaVifi core_) BaseStrategy(address(core_.usdc()), "ViFi Core Float") {
        core = core_;
        asset.approve(address(core_), type(uint256).max);
    }

    function _deployFunds(uint256 amount) internal override {
        core.putFloat(amount);
    }

    function _freeFunds(uint256 amount) internal override {
        core.drawFloat(amount);
    }

    /// @dev The core's whole NAV, not just the float: `seedVpamm` and `registerCurrency`
    /// both move value out of A_U and into a NAV_LP term, so a claim on A_U alone would read
    /// a deployment as an outright loss of everything deployed and burn the depositors'
    /// shares for it. `nav()` is what makes a deployment value-conserving, which is the
    /// property Task 8 exists to establish. Loose `asset` is added because it is real and
    /// outside the core's books.
    /// @dev `nav()` books POSITIONS, and a genesis converts float into three claims of which
    /// only one is a position -- the `Z_F` fiat it parks on the core and the `W_F` it hands
    /// the Issuer are neither. So `createCurrency` still books a loss here, of exactly
    /// `V_F(Z_F) + V_F(W_F)`; what it no longer books is the position, which was the whole
    /// `X_R` draw. `test_report_booksTheRegistryPositionAsWellAsTheSingleton` measures both
    /// halves. Closing the remainder is D26's `navL()`/`navG()` split, M2c work.
    /// @dev PRECONDITION: `nav()` is the whole core's NAV and is taken here as THIS
    /// strategy's claim, which holds only while this strategy is the core's sole funder of
    /// equity. At milestone 1 it is: `setFloatStrategy` binds one address once, A_U has no
    /// other source, and every NAV_LP term is seeded out of A_U. Nothing enforces it beyond
    /// that, and no test pins it — a second float provider, or a NAV term funded from
    /// anywhere but the float, would make this over-mark the strategy by the other funder's
    /// share. Revisit at milestone 2 before adding either.
    function _harvestAndReport() internal view override returns (uint256) {
        return core.nav() + asset.balanceOf(address(this));
    }

    /// @dev The load-bearing override. Yearn's allocator consults this before withdrawing;
    /// without it the vault could pull float the core has committed to a live position and
    /// break solvency while behaving correctly by its own rules. Note `maxWithdraw` lives on
    /// the TokenizedStrategy singleton and is `external` — it cannot be overridden, so this
    /// is the only place the ceiling can be expressed.
    function availableWithdrawLimit(address) public view override returns (uint256) {
        return core.maxDraw() + asset.balanceOf(address(this));
    }
}
