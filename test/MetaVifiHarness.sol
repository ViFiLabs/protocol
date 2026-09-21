// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {VpammSwapLib} from "src/lib/VpammSwapLib.sol";

/// @notice Test-only subclass of `MetaVifi` exposing the internal VARQ mint leg (`_mint`) so
/// a test can drive it directly, unswapped -- production reaches `_mint` only through
/// `expansion`, which immediately swaps every minted R forward through the vpAMM and so is
/// parked-book-NEUTRAL: `zR` never rests at a nonzero value across a completed `expansion`
/// call. `Z_R`'s marking convention (`MetaVifi._marks`) needs a test that leaves R
/// parked to pin it at all, and `expansion` structurally cannot be that test.
/// @dev A wrapper over real production code, NOT a fabricated state -- `_mint` is exercised
/// exactly as written, only reached from a different caller than production uses.
contract MetaVifiHarness is MetaVifi {
    constructor(
        address usdc_,
        address poolManager_,
        address positionManager_,
        uint256 rrMax_,
        address governance_,
        uint256 pauseMax_,
        uint256 defendWindow_,
        uint256 defendCapBps_,
        uint256 thetaMinFloor_,
        uint256 thetaMinCeiling_,
        uint256 graceWindow_,
        uint256 graceWindowFloor_,
        uint256 graceWindowCeiling_
    )
        MetaVifi(
            usdc_,
            poolManager_,
            positionManager_,
            rrMax_,
            governance_,
            pauseMax_,
            defendWindow_,
            defendCapBps_,
            thetaMinFloor_,
            thetaMinCeiling_,
            graceWindow_,
            graceWindowFloor_,
            graceWindowCeiling_
        )
    {}

    /// @notice Test-only access to the VARQ mint leg, which production reaches only through
    /// `expansion`. Exposed because `expansion` is parked-book-NEUTRAL -- it swaps the minted
    /// R straight into the pool -- so it cannot exercise a non-trivial `Z_R`, and `Z_R`'s
    /// marking convention needs one.
    /// @dev Deliberately UNGATED, unlike `expansion`/`contraction`'s `onlyRouter`: this
    /// exists to reach `_mint`'s bare value math, not to stand in for the gated production
    /// route, and `onlyRouter`'s own behavior is already covered directly against
    /// `expansion`/`contraction` (`Expansion.t.sol`, `Contraction.t.sol`). `_mint` itself
    /// pulls USDC from `msg.sender`, so the caller here must hold and approve it, exactly as
    /// the router did for the `split` this supersedes.
    function exposed_mint(bytes32 id, uint256 usdcIn) external returns (uint256 ftOut, uint256 rtOut) {
        (ftOut, rtOut,) = _mint(id, usdcIn);
    }

    /// @notice Test-only read of I2's rounding tolerance `epsilon` (`core-maths.md:231`),
    /// which production keeps `internal` because no caller needs it: the budget it guards is
    /// enforced on the issuance path, never requested from anyone.
    /// @dev EXPOSED SO THE PAUSE TESTS STATE THE BOUNDARY RATHER THAN A FIXTURE CONSTANT.
    /// `epsilon` is relative to `S_R`, so the purse at which s4 arms moves with the book;
    /// a test that hardcoded raw units would silently stop straddling the boundary the
    /// first time the fixture's genesis size changed.
    /// @notice Test-only access to the bare vpAMM swap leg, which production reaches only from
    /// inside `expansion` and `contraction` with their mint and burn legs wrapped around it.
    /// @dev IT IS THE LIBRARY WRAPPER AGENTS SECTION 13 ASKS FOR. `VpammSwapLib` is `external`
    /// and delegatecalled, so `address(this)` inside it is this contract -- which is a
    /// `MetaVifi`, and therefore exactly the address `VpammHook` admits. Driving the leg from
    /// here exercises the real unlock, the real callback and the real settle-or-take, with the
    /// surrounding value math left out so a swap assertion is about the swap.
    /// @dev DELIBERATELY UNGATED, like `exposed_mint`: this reaches the leg, not the gated
    /// production route, whose `onlyRouter` is already covered against `expansion` and
    /// `contraction` directly.
    function exposed_swapVpamm(bytes32 id, bool zeroForOne, int256 amountSpecified)
        external
        returns (uint256 paid, uint256 received)
    {
        return VpammSwapLib.swapExactly(poolManager, _currency(id).vpammKey, zeroForOne, amountSpecified);
    }

    function exposed_epsilon() external pure returns (uint256) {
        return EPSILON;
    }
}
