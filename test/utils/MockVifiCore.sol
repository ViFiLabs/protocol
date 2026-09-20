// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @notice The core, as `vifiUSDC` sees it: five selectors and a float.
/// @dev IT IS THE WHOLE FAR SIDE OF THE BOUNDARY, which is the point. `vifiUSDC` reaches the core
/// through `nav`, `isPaused`, `maxDraw`, `putFloat`, `drawFloat` and `accrueManagerFee` and
/// nothing else, so a stand-in implementing exactly those is not an approximation of the core --
/// it is a complete one, for every question the vault can ask. The real core's own guarantees
/// (the caller gate, reconciliation, the I1-I7 post-hook) live in its suite.
/// @dev THE MARK INJECTOR IS THE REASON THIS IS NOT JUST A LEDGER. NAV in production moves
/// through two channels that no vault action triggers -- dealer P&L and the signed collateral
/// mark -- and the vault's invariants are all claims about what happens WHILE that number moves
/// underneath it. `markNav` is how a test moves it, in both directions.
contract MockVifiCore {
    using SafeERC20 for IERC20;

    IERC20 public immutable usdc;

    /// @notice Canon's `A_U`, the float ledger. USDC-6.
    uint256 public aU;

    /// @notice Everything in `N` that is not the float: the per-VFE marks, summed. USDC-6.
    /// @dev HELD SEPARATELY SO A MARK CAN MOVE WITHOUT MOVING THE FLOAT, which is exactly the
    /// production shape -- a collateral mark changes what the protocol is worth without changing
    /// what it can pay out today. A test that moved them together could not tell the two apart.
    uint256 public bookValue;

    /// @notice Canon's `psi_U`, the manager purse. USDC-6.
    uint256 public purse;

    bool public paused;

    /// @notice When set, the float refuses to deliver more than this, whatever `aU` says.
    /// @dev THE DIFFERENCE BETWEEN CAPACITY AND DELIVERABILITY, which is what the delay rule is
    /// about. A float can be large and still undeliverable if the dollars are sitting in a venue
    /// that has not been unwound yet, and that is the state a short epoch is in.
    uint256 public deliverableCap;
    bool public capActive;

    uint256 public navAnchor;
    uint256 public navTarget;
    uint256 public settleTime;
    uint256 public unlockPeriod;

    constructor(IERC20 _usdc) {
        usdc = _usdc;
    }

    /*································· the vault boundary ······························*/

    function nav() external view returns (uint256) {
        return (aU + bookValue) * 1e12;
    }

    /// @notice The settled NAV. Flows move it exactly; marks reach it only through `resyncNav`.
    /// @dev THE DEFAULT IS AN INSTANT GLIDE (`unlockPeriod == 0`), so a test that does not care
    /// about smoothing sees the settled figure track a resync exactly and can ignore the
    /// machinery. A test that does care sets the period and drives the clock.
    function navSettled() external view returns (uint256) {
        if (unlockPeriod == 0) return navTarget;
        uint256 elapsed = block.timestamp - settleTime;
        if (elapsed >= unlockPeriod) return navTarget;
        if (navTarget >= navAnchor) return navAnchor + ((navTarget - navAnchor) * elapsed) / unlockPeriod;
        return navAnchor - ((navAnchor - navTarget) * elapsed) / unlockPeriod;
    }

    function resyncNav() external {
        navAnchor = this.navSettled();
        navTarget = (aU + bookValue) * 1e12;
        settleTime = block.timestamp;
    }

    function setUnlockPeriod(uint256 period) external {
        unlockPeriod = period;
    }

    /// @dev A flow moves the settled figure by exactly the dollars that moved, which is what
    /// removes the live read from the minting path entirely.
    function _settleFlow(uint256 amount, bool inward) internal {
        uint256 delta = amount * 1e12;
        if (inward) {
            navAnchor += delta;
            navTarget += delta;
        } else {
            navAnchor = delta > navAnchor ? 0 : navAnchor - delta;
            navTarget = delta > navTarget ? 0 : navTarget - delta;
        }
    }

    function isPaused() external view returns (bool) {
        return paused;
    }

    function maxDraw() external view returns (uint256) {
        if (capActive && deliverableCap < aU) return deliverableCap;
        return aU;
    }

    function putFloat(uint256 amount) external {
        aU += amount;
        _settleFlow(amount, true);
        usdc.safeTransferFrom(msg.sender, address(this), amount);
    }

    function drawFloat(uint256 amount) external {
        require(amount <= aU, "MockVifiCore: draw exceeds float");
        aU -= amount;
        _settleFlow(amount, false);
        usdc.safeTransfer(msg.sender, amount);
    }

    /// @dev An `A_U -> psi_U` reclassification, which is what canon's R-2 makes the time-based
    /// fees. It is a MOVE and not a mint: `N` falls by exactly what the purse gains, so holders
    /// pay the fee through the price rather than through dilution.
    function accrueManagerFee(uint256 amount) external {
        require(amount <= aU, "MockVifiCore: fee exceeds float");
        aU -= amount;
        purse += amount;
        _settleFlow(amount, false);
    }

    /*····································· test hooks ··································*/

    function setPaused(bool value) external {
        paused = value;
    }

    function setDeliverableCap(uint256 cap, bool active) external {
        deliverableCap = cap;
        capActive = active;
    }

    /// @notice Move the marked book by `delta`, in USDC-6, in either direction.
    function markNav(int256 delta) external {
        if (delta >= 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , the branch above admits only non-negative delta
            bookValue += uint256(delta);
        } else {
            // forge-lint: disable-next-line(unsafe-typecast) , delta is strictly negative here, so -delta is positive and checked arithmetic catches int256.min
            uint256 down = uint256(-delta);
            bookValue = down > bookValue ? 0 : bookValue - down;
        }
    }

    /// @notice Seed the book without routing dollars through the float.
    function seedBook(uint256 amount) external {
        bookValue += amount;
    }

    /// @notice Write the Vault claim down to nothing, book first and then the float.
    /// @dev THE FLOAT HAS TO BE REACHABLE FOR THIS TO BE THE REAL STATE. Canon's impairment
    /// ladder absorbs against `A_U` before it touches anything else, so a write-down that could
    /// only reduce the marked book would never reach the degenerate case the vault has to refuse
    /// -- a live supply with no equity behind it.
    function writeDownVaultClaim(uint256 amount) external {
        uint256 fromBook = amount > bookValue ? bookValue : amount;
        bookValue -= fromBook;
        uint256 rest = amount - fromBook;
        if (rest != 0) {
            aU = rest > aU ? 0 : aU - rest;
        }
    }
}
