// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {MintLib} from "src/lib/MintLib.sol";

// MintLib.mintLegs on a scene of its own, over one free currency mapping, so it runs its real body; the rate it reads
// answers from the oracle model and the two legs it mints from the ERC20 model; each function forwards unchanged.
contract MintLibLegsHarness {
    mapping(bytes32 => DataTypes.Currency) internal currencies;

    // MintLib.mintLegs is internal: the mint's two legs, which expansion and addDepth run, looked up as the core does.
    function mintLegsStep(bytes32 id, uint256 usdcIn) external returns (uint256 ftOut, uint256 rtOut) {
        return MintLib.mintLegs(CoreLib.currency(currencies, id), id, usdcIn);
    }

    // Reads of the two tokens and the rate source mintLegs reads, with no arithmetic.
    function ftOf(bytes32 id) external view returns (address) {
        return address(currencies[id].ft);
    }

    function rtOf(bytes32 id) external view returns (address) {
        return address(currencies[id].rt);
    }

    function rateSourceOf(bytes32 id) external view returns (address) {
        return address(currencies[id].rateSource);
    }
}
