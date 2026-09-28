// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BaseStrategy} from "@yearn/BaseStrategy.sol";
import {MetaVifi} from "src/MetaVifi.sol";

/// @notice The float pair as a Yearn strategy: deposit is `putFloat`, withdraw is
/// `drawFloat`, and the report is the strategy's claim on `navL()`.
/// @dev Extends Yearn's own `BaseStrategy` rather than a hand-rolled ERC-4626. This is a
/// surface we IMPLEMENT, not one we call: if the shape were wrong the vault would simply
/// never drive us correctly, and nothing would revert to say so.
contract MetaVifiFloatStrategy is BaseStrategy {
    MetaVifi internal immutable metaVifi;

    constructor(MetaVifi metaVifi_) BaseStrategy(address(metaVifi_.usdc()), "ViFi Core Float") {
        metaVifi = metaVifi_;
        asset.approve(address(metaVifi_), type(uint256).max);
    }

    function _deployFunds(uint256 amount) internal override {
        metaVifi.putFloat(amount);
    }

    function _freeFunds(uint256 amount) internal override {
        metaVifi.drawFloat(amount);
    }

    /// @dev The core's whole NAV, not just the float: `registerCurrency` moves value out of
    /// A_U and into a NAV_LP term, so a claim on A_U alone would read a deployment as an
    /// outright loss of everything deployed and burn the depositors' shares for it. `navL()`
    /// is what makes a deployment value-conserving. Loose `asset` is added because it is
    /// real and outside the core's books.
    /// @dev `navL()` books the L-BOOK: the float, each currency's vpAMM position, and both
    /// of its parked books. A genesis converts float into three claims and navL keeps two
    /// of them -- the position and the `Z_F` parked on the core, which is fiat nobody
    /// outside the protocol has a claim on. The third, the `W_F` that seeds the ssAMM for the
    /// Issuer's genesis shares (D116), is canon's `NAV_U` and is not vault equity, so
    /// `createCurrency` still books a loss
    /// here, and that loss is now exactly `V_F(W_F)` -- a tenth of the provision, in
    /// dollars. `test_report_marksTheStrategyAtCoreNav` measures it.
    /// @dev What is still NOT in the report is the G-book: `S_G` is the Issuer's row on the
    /// ssAMM hook, valued by `navG`, and it is owed to Guarantors rather than to this
    /// strategy's depositors. Only the L-book is this strategy's claim.
    /// @dev PRECONDITION: `navL()` is the WHOLE L-book and is taken here as THIS strategy's
    /// claim, which holds only while this strategy is the core's sole funder of it. Today it
    /// is: `setFloatStrategy` binds one address once, A_U has no other source, and every
    /// term navL sums is seeded out of A_U -- the positions and the parked books alike, the
    /// latter through a mint whose dollars are themselves escrowed from the same USDC.
    /// Nothing enforces it beyond that, and no test pins it — a second float provider, or a
    /// navL term funded from anywhere but the float, would make this over-mark the strategy
    /// by the other funder's share. Revisit before adding either.
    function _harvestAndReport() internal view override returns (uint256) {
        return metaVifi.navL() + asset.balanceOf(address(this));
    }

    /// @dev The load-bearing override. Yearn's allocator consults this before withdrawing;
    /// without it the vault could pull float the core has committed to a live position and
    /// break solvency while behaving correctly by its own rules. Note `maxWithdraw` lives on
    /// the TokenizedStrategy singleton and is `external` — it cannot be overridden, so this
    /// is the only place the ceiling can be expressed.
    function availableWithdrawLimit(address) public view override returns (uint256) {
        return metaVifi.maxDraw() + asset.balanceOf(address(this));
    }
}
