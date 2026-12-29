// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice The setters' bounds on the OTC door prices and the desk's capacity, written out a second time from the
/// ruled numbers, so a campaign can post through the real setter exactly when the bounds allow it
/// @dev A handler that calls the setter when `allows` is true expects no revert, and one that finds the setter
/// accepting a post `allows` refuses has found a difference between the two
library OtcBoundsModel {
    uint256 internal constant MIN_GAMMA = 0.002e18; // 20 bps
    uint256 internal constant FEE_MULTIPLE = 4;
    uint256 internal constant CAP_BPS = 2_500;

    /// @dev Whether setOtcPrices(id, pFwd, pRev) is accepted in the core's state now; street is the live street
    /// price, WAD
    function allows(MetaVifi metaVifi, bytes32 id, uint256 pFwd, uint256 pRev, uint256 street)
        internal
        view
        returns (bool)
    {
        if (pFwd == 0 && pRev == 0) return true;
        DataTypes.Currency memory c = metaVifi.currency(id);
        if (c.gamma < MIN_GAMMA) return false;
        if (c.rateSource.isStale(id) || c.rateSource.isPending(id)) return false;
        uint256 cap = capOf(c);
        if (pFwd != 0) {
            if (pFwd < street / 2) return false;
            if (forwardCapacity(c, metaVifi.otc(id).floorZF) > cap) return false;
        }
        if (pRev != 0) {
            if (pRev < street / 2) return false;
            uint256 ref = c.rateSource.rate(id) + c.premium;
            if (pRev < Math.ceilDiv(ref * (1e18 - FEE_MULTIPLE * c.gamma), 1e18)) return false;
            if (c.hU > cap) return false;
        }
        return true;
    }

    /// @dev The lowest reverse price the setter accepts at the served rate, WAD
    function minReversePrice(MetaVifi metaVifi, bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        uint256 ref = c.rateSource.rate(id) + c.premium;
        return Math.ceilDiv(ref * (1e18 - FEE_MULTIPLE * c.gamma), 1e18);
    }

    /// @dev A quarter of the provision, USDC 6 dp
    function capOf(DataTypes.Currency memory c) internal pure returns (uint256) {
        return c.provision * CAP_BPS / 10_000;
    }

    /// @dev The USDC the forward door could sell above floorZF, the parked FT valued at the opening street price,
    /// rounded up
    function forwardCapacity(DataTypes.Currency memory c, uint256 floorZF) internal pure returns (uint256) {
        uint256 zF0 = GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer).zF;
        uint256 held = Math.mulDiv(floorZF, zF0, 1e18);
        uint256 backed = c.zF > held ? c.zF - held : 0;
        return Math.ceilDiv(backed * 1e18, (c.genesisOr + c.premium) * USDC_TO_WAD);
    }

    /// @dev The lowest floorZF at which the forward capacity is at most the cap
    function floorAtCap(MetaVifi metaVifi, bytes32 id) internal view returns (uint256 hi) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        uint256 cap = capOf(c);
        if (forwardCapacity(c, 0) <= cap) return 0;
        uint256 lo;
        hi = 1e18;
        while (hi - lo > 1) {
            uint256 mid = (lo + hi) / 2;
            if (forwardCapacity(c, mid) > cap) lo = mid;
            else hi = mid;
        }
    }
}
