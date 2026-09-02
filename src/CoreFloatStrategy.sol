// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BaseStrategy} from "@yearn/BaseStrategy.sol";
import {Core} from "./Core.sol";

/// @notice The float pair as a Yearn strategy: deposit is `putFloat`, withdraw is
/// `drawFloat`, and the report is the strategy's claim on `nav()`.
/// @dev Extends Yearn's own `BaseStrategy` rather than a hand-rolled ERC-4626. This is a
/// surface we IMPLEMENT, not one we call: if the shape were wrong the vault would simply
/// never drive us correctly, and nothing would revert to say so.
contract CoreFloatStrategy is BaseStrategy {
    Core public immutable core;

    constructor(Core core_) BaseStrategy(address(core_.usdc()), "ViFi Core Float") {
        core = core_;
        asset.approve(address(core_), type(uint256).max);
    }

    function _deployFunds(uint256 amount) internal override {
        core.putFloat(amount);
    }

    function _freeFunds(uint256 amount) internal override {
        core.drawFloat(amount);
    }

    /// @dev The core's whole NAV, not just the float: `seedVpamm` moves value out of A_U
    /// and into NAV_LP, so a claim on A_U alone would read a deployment as an outright
    /// loss of everything deployed and burn the depositors' shares for it. `nav()` is what
    /// makes a deployment value-conserving, which is the property Task 8 exists to
    /// establish. Loose `asset` is added because it is real and outside the core's books.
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
