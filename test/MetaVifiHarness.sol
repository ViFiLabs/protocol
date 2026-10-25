// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @notice Test-only subclass of `MetaVifi` exposing the internal VARQ mint leg (`_mint`) so
/// a test can drive it directly, unswapped -- production reaches `_mint` only through
/// `expansion`, which immediately swaps every minted R forward through the vpAMM and so is
/// parked-book-NEUTRAL: `zR` never rests at a nonzero value across a completed `expansion`
/// call. `Z_R`'s marking convention (`MetaVifi._marks`) needs a test that leaves R
/// parked to pin it at all, and `expansion` structurally cannot be that test.
/// @dev A wrapper over real production code, NOT a fabricated state -- `_mint` is exercised
/// exactly as written, only reached from a different caller than production uses.
contract MetaVifiHarness is MetaVifi {
    using SafeERC20 for IERC20;

    constructor(
        address usdc_,
        address poolManager_,
        uint256 rrMax_,
        address governance_,
        uint256 pauseMax_,
        uint256 defendWindow_,
        uint256 defendCapBps_,
        TerminationParams memory _termination
    )
        // The committed ramp is fixed here: a ninth argument puts `test/Mint.t.sol` over the Yul stack limit.
        MetaVifi(
            usdc_,
            poolManager_,
            rrMax_,
            governance_,
            pauseMax_,
            defendWindow_,
            defendCapBps_,
            _termination,
            DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days})
        )
    {}

    /// @notice Test-only access to the VARQ mint leg, which production reaches only through
    /// `expansion`. Exposed because `expansion` is parked-book-NEUTRAL -- it swaps the minted
    /// R straight into the pool -- so it cannot exercise a non-trivial `Z_R`, and `Z_R`'s
    /// marking convention needs one.
    /// @dev It needs no lock and no callback: it exists to reach `_mint`'s bare value math, not
    /// to stand in for the production route. `_mint` moves no USDC (`expansion` collects it
    /// through its caller's callback), so this pulls the input from `msg.sender` itself, which
    /// must hold and approve it. It is `payable` only to save the call-value check, which keeps the
    /// harness under EIP-170.
    function exposed_mint(bytes32 id, uint256 usdcIn) external payable returns (uint256 ftOut, uint256 rtOut) {
        usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
        (ftOut, rtOut,) = _mint(id, usdcIn);
    }
}
