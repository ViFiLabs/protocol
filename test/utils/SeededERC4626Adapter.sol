// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";

/// @notice An ERC-4626 adapter that can take a position without the deposit bound, for tests of a coarse position.
/// @dev `deposit` refuses a venue that credits too little, so a coarse position cannot be built through it. This
/// seeds one directly, the way a position that coarsened after the deposit looks: the same basis and the same venue
/// deposit as `deposit`, with no check on what the venue credits. It is a test-only bypass of the deposit bound. It
/// builds coarse positions that the real adapter cannot reach once that bound holds.
contract SeededERC4626Adapter is ERC4626Adapter {
    constructor(address _metaVifi, address _usdc, address _vault) ERC4626Adapter(_metaVifi, _usdc, _vault) {}

    function seedPosition(uint256 usdcIn) external {
        principal += usdcIn;
        i_usdc.transferFrom(msg.sender, address(this), usdcIn);
        _deploy(usdcIn);
    }
}
