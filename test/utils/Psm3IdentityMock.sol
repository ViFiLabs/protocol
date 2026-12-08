// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice A mock PSM3 that answers only `usdc()` and `susds()`, with whatever tokens it was built with.
/// Test-only, never deployed on any chain.
/// @dev The adversarial side of the `SusdsAdapter` constructor boundary: the adapter takes a PSM3 address as an
/// argument, so a PSM3 that names other tokens than the ones the adapter was given must be refused.
contract Psm3IdentityMock {
    IERC20 internal immutable i_usdc;
    IERC20 internal immutable i_susds;

    constructor(address _usdc, address _susds) {
        i_usdc = IERC20(_usdc);
        i_susds = IERC20(_susds);
    }

    function usdc() external view returns (IERC20) {
        return i_usdc;
    }

    function susds() external view returns (IERC20) {
        return i_susds;
    }
}
