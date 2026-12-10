// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// Stands in for a listed AYC venue whose value read returns 16 bytes, under the 32 a uint256 takes: the call succeeds
// and leaves the decoding of its return to the caller. Its price-time read answers 0. No storage, so a scene that
// lists it reads the same answers at every state.
contract AycVenueShortReturn {
    function valuationInUSDC() external pure returns (uint256) {
        assembly {
            mstore(0, 1)
            return(0, 16)
        }
    }

    function priceUpdatedAt() external pure returns (uint256) {
        return 0;
    }
}
