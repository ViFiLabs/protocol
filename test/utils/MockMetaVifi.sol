// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @notice `MetaVifi`, as `vifiUSDC` sees it: five selectors and a float.
/// @dev IT IS THE WHOLE FAR SIDE OF THE BOUNDARY, which is the point. `vifiUSDC` reaches `MetaVifi`
/// through `nav`, `pausedUntil`, `maxDraw`, `putFloat`, `drawFloat` and `accrueManagerFee` and
/// nothing else, so a stand-in implementing exactly those is not an approximation of `MetaVifi` --
/// it is a complete one, for every question the vault can ask. The real MetaVifi's own guarantees
/// (the caller gate, reconciliation, the I1-I7 post-hook) live in its suite.
/// @dev THE MARK INJECTOR IS THE REASON THIS IS NOT JUST A LEDGER. NAV in production moves
/// through two channels that no vault action triggers -- dealer P&L and the signed collateral
/// mark -- and the vault's invariants are all claims about what happens WHILE that number moves
/// underneath it. `markNav` is how a test moves it, in both directions.
contract MockMetaVifi {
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

    uint256 public pausedUntil;

    /// @notice When set, the float refuses to deliver more than this, whatever `aU` says.
    /// @dev THE DIFFERENCE BETWEEN CAPACITY AND DELIVERABILITY, which is what the delay rule is
    /// about. A float can be large and still undeliverable if the dollars are sitting in a venue
    /// that has not been unwound yet, and that is the state a short epoch is in.
    uint256 public deliverableCap;
    bool public capActive;

    constructor(IERC20 _usdc) {
        usdc = _usdc;
    }

    /*································· the vault boundary ······························*/

    function nav() external view returns (uint256) {
        return (aU + bookValue) * 1e12;
    }

    /// @notice Whether the mock reports every contributing mark clean. Starts TRUE, which is the
    /// state of a fully migrated deployment, so the existing suite keeps exercising the
    /// synchronous path it was written against.
    bool public dirty;

    /// @notice Test lever: flip the observation gate.
    function setMarksDirty(bool dirty_) external {
        dirty = dirty_;
    }

    function marksClean() external view returns (bool) {
        return !dirty;
    }

    /// @notice Canon's `A^res_U`: float committed to fulfilled-but-uncollected redemptions.
    uint256 public aResU;

    /// @notice Ceiling-shaped, like the real one: it answers with what it could actually hold
    /// back, and a short float answers with less rather than reverting.
    /// @dev `deliverableCap` NARROWS WHAT CAN BE RESERVED, not what exists. That is the
    /// distinction the delay rule turns on -- a float can be large and still undeliverable while
    /// the dollars sit in a venue nobody has unwound yet, and that is exactly the state a short
    /// epoch is in.
    function reserveFloat(uint256 ceiling) external returns (uint256 reserved) {
        uint256 free = aU - aResU;
        if (capActive && deliverableCap < free) free = deliverableCap;
        reserved = ceiling < free ? ceiling : free;
        aResU += reserved;
    }

    /// @notice What a non-vault consumer may take: the unreserved float.
    function deployableFloat() external view returns (uint256) {
        return aU - aResU;
    }

    function putFloat(uint256 amount) external {
        aU += amount;
        usdc.safeTransferFrom(msg.sender, address(this), amount);
    }

    function drawFloat(uint256 amount) external {
        require(amount <= aU, "MockMetaVifi: draw exceeds float");
        aU -= amount;
        // The one consumer that may reach into the reserve, because the reserve is for it.
        uint256 release = amount < aResU ? amount : aResU;
        aResU -= release;
        usdc.safeTransfer(msg.sender, amount);
    }

    /// @dev An `A_U -> psi_U` reclassification, which is what canon's R-2 makes the fees. It is a
    /// MOVE and not a mint: `N` falls by exactly what the purse gains, so holders pay the fee
    /// through the price rather than through dilution.
    function accrueManagerFee(uint256 amount) external {
        require(amount <= aU - aResU, "MockMetaVifi: fee exceeds unreserved float");
        aU -= amount;
        purse += amount;
    }

    /*····································· test hooks ··································*/

    /// @dev A pause with no end, or none, which is all the vault's gate distinguishes.
    function setPaused(bool value) external {
        pausedUntil = value ? type(uint256).max : 0;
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
