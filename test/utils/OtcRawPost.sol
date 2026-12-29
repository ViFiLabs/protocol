// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Vm} from "@forge-std/Vm.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice Writes the core's two door prices straight into its storage, past the setter's bounds
/// @dev For the suites that test how the desk fills at a given door price. The setter now refuses a reverse price
/// under its reference, and a door while the parked FT above the floor or the hub is past a quarter of the
/// provision, so a fill test that needs a lower price or a wider desk writes the state the setter would refuse. A
/// price a later oracle move leaves below the reference, and a hub that fills have grown, are reachable states.
/// OtcDoorBounds.t.sol checks that this write lays the struct out as the setter does
library OtcRawPost {
    Vm private constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    /// @dev The slot of MetaVifi's `otcOf` mapping
    uint256 internal constant OTC_OF_SLOT = 14;

    /// @dev Sets both prices of ccy on core, keeping its floors
    function post(address metaVifi, bytes32 ccy, uint256 pFwd, uint256 pRev) internal {
        require(pFwd <= type(uint128).max && pRev <= type(uint128).max, "OtcRawPost: price past uint128");
        DataTypes.OtcState memory o = MetaVifi(metaVifi).otc(ccy);
        bytes32 base = keccak256(abi.encode(ccy, OTC_OF_SLOT));
        VM.store(metaVifi, base, bytes32(pFwd | (uint256(o.floorZF) << 128)));
        VM.store(metaVifi, bytes32(uint256(base) + 1), bytes32(uint256(o.floorZR) | (pRev << 128)));
    }

    /// @dev Sets the forward floor of ccy on core, keeping its prices and its redemption floor
    function floors(address metaVifi, bytes32 ccy, uint256 floorZF) internal {
        require(floorZF <= type(uint128).max, "OtcRawPost: floor past uint128");
        DataTypes.OtcState memory o = MetaVifi(metaVifi).otc(ccy);
        bytes32 base = keccak256(abi.encode(ccy, OTC_OF_SLOT));
        VM.store(metaVifi, base, bytes32(uint256(o.pFwd) | (floorZF << 128)));
    }
}
