// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi, EPSILON} from "src/MetaVifi.sol";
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
    ) MetaVifi(usdc_, poolManager_, rrMax_, governance_, pauseMax_, defendWindow_, defendCapBps_, _termination) {}

    /// @notice Test-only access to the VARQ mint leg, which production reaches only through
    /// `expansion`. Exposed because `expansion` is parked-book-NEUTRAL -- it swaps the minted
    /// R straight into the pool -- so it cannot exercise a non-trivial `Z_R`, and `Z_R`'s
    /// marking convention needs one.
    /// @dev It needs no lock and no callback: it exists to reach `_mint`'s bare value math, not
    /// to stand in for the production route. `_mint` moves no USDC (`expansion` collects it
    /// through its caller's callback), so this pulls the input from `msg.sender` itself, which
    /// must hold and approve it.
    function exposed_mint(bytes32 id, uint256 usdcIn) external returns (uint256 ftOut, uint256 rtOut) {
        (ftOut, rtOut,) = _mint(id, usdcIn);
        usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
    }

    /// @notice Test-only booking bug: `amount` of the core's fiat leaves custody with no `Z_F`
    /// write, which is the defect the fiat-location P step exists to catch (#81).
    /// @dev A SEEDED DEFECT, NOT A REACHABLE STATE. No production path moves FT out of the core
    /// without debiting `zF` beside it; this stands in for a future one that forgets to, so
    /// each door's P step can be shown to fire at its own call site.
    function exposed_leakFiat(bytes32 id, address to, uint256 amount) external {
        IERC20(address(currencies[id].ft)).safeTransfer(to, amount);
    }

    /// @notice Test-only read of I2's rounding tolerance `epsilon` (`core-maths.md:231`),
    /// which production keeps `internal` because no caller needs it: the budget it guards is
    /// enforced on the issuance path, never requested from anyone.
    /// @dev EXPOSED SO THE PAUSE TESTS STATE THE BOUNDARY RATHER THAN A FIXTURE CONSTANT.
    /// `epsilon` is relative to `S_R`, so the purse at which s4 arms moves with the book;
    /// a test that hardcoded raw units would silently stop straddling the boundary the
    /// first time the fixture's genesis size changed.
    function exposed_epsilon() external pure returns (uint256) {
        return EPSILON;
    }
}
