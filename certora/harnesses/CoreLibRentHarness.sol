// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreLib} from "src/lib/CoreLib.sol";

// CoreLib's rent accrual on a scene of its own, over one free rent index per currency; the function forwards its
// arguments unchanged.
contract CoreLibRentHarness {
    mapping(bytes32 => uint256) public rentPerShare;

    // CoreLib.accrueRent is internal; it runs on this contract's index.
    function accrueRent(bytes32 id, uint256 betaShare, uint256 liveShares) external {
        CoreLib.accrueRent(rentPerShare, id, betaShare, liveShares);
    }
}
