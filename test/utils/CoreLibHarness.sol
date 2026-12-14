// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {PoolId} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {CoreLib} from "src/lib/CoreLib.sol";

/// @dev Exposes the internal vpAMM reads of `CoreLib`, which a test cannot call directly.
contract CoreLibHarness {
    function rhoAt(PoolKey memory key, bool ftIsCurrency0) external view returns (uint256) {
        return CoreLib.rhoAt(key, ftIsCurrency0);
    }

    function reservesAt(PoolKey memory key, bool ftIsCurrency0) external view returns (uint256 xR, uint256 yF) {
        return CoreLib.reservesAt(key, ftIsCurrency0);
    }
}

/// @dev A stand-in for the vpAMM hook's two reads, with a settable live pair and a settable price pair, the same
/// for every pool id. It holds nothing else, so a test sees exactly what `CoreLib` does with what a hook reports.
contract StubvpAMMReads {
    uint256 internal live0;
    uint256 internal live1;
    uint256 internal price0;
    uint256 internal price1;

    function set(uint256 _live0, uint256 _live1, uint256 _price0, uint256 _price1) external {
        live0 = _live0;
        live1 = _live1;
        price0 = _price0;
        price1 = _price1;
    }

    function reserves(PoolId) external view returns (uint256, uint256) {
        return (live0, live1);
    }

    function priceReserves(PoolId) external view returns (uint256, uint256) {
        return (price0, price1);
    }
}
