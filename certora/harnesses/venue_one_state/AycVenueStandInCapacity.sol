// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

// A one-state copy of ../AycVenueStandInCapacity.sol for the payout rule (MV-RV-155): the same contracts, calls and
// getters, but every answer is one free value of storage that no call writes, so a read after a call answers as one
// before it. AycLib.fund reads a venue only before that venue's one paying pull (_tryVenue reads the value and the
// report, then pulls; _settlePull calls no venue; a refused pull reverts, so a retry reads the state it read first),
// so fund sees the same answers here as on the stand-in it copies. The getters keep their state argument and ignore it.
contract AycVenueStandInCapacity {
    error VenueRefuses();

    // The USDC the venue pulls and pays; never written, so free until a scene binds it.
    address public token;

    // The venue's call counter; it counts the calls and keys no answer.
    uint256 public stateCount;

    uint256 internal valuation;
    uint256 internal priceUpdated;
    uint256 internal withdrawable;
    uint256 internal principalValue;
    uint256 internal payable_;

    bool internal refusesValuation;
    bool internal refusesPriceUpdated;
    bool internal refusesWithdrawable;
    bool internal refusesPrincipal;
    bool internal refusesDeposit;

    // Call record; a refused call leaves none, as its revert undoes it.
    uint256 public depositCalls;
    uint256 public lastDeposited;
    uint256 public withdrawCalls;
    uint256 public lastAsked;
    address public lastReceiver;

    function valuationAt(uint256) external view returns (uint256) {
        return valuation;
    }

    function priceUpdatedAtAt(uint256) external view returns (uint256) {
        return priceUpdated;
    }

    function withdrawableAt(uint256) external view returns (uint256) {
        return withdrawable;
    }

    function principalAt(uint256) external view returns (uint256) {
        return principalValue;
    }

    function payableAt(uint256) external view returns (uint256) {
        return payable_;
    }

    function refusesValuationAt(uint256) external view returns (bool) {
        return refusesValuation;
    }

    function refusesPriceUpdatedAtAt(uint256) external view returns (bool) {
        return refusesPriceUpdated;
    }

    function refusesWithdrawableAt(uint256) external view returns (bool) {
        return refusesWithdrawable;
    }

    function refusesPrincipalAt(uint256) external view returns (bool) {
        return refusesPrincipal;
    }

    function refusesDepositAt(uint256) external view returns (bool) {
        return refusesDeposit;
    }

    function valuationInUSDC() external view returns (uint256) {
        if (refusesValuation) revert VenueRefuses();
        return valuation;
    }

    function priceUpdatedAt() external view returns (uint256) {
        if (refusesPriceUpdated) revert VenueRefuses();
        return priceUpdated;
    }

    function withdrawableNow() external view returns (uint256) {
        if (refusesWithdrawable) revert VenueRefuses();
        return withdrawable;
    }

    function principal() external view returns (uint256) {
        if (refusesPrincipal) revert VenueRefuses();
        return principalValue;
    }

    // Pulls exactly usdcIn from the caller, or reverts where the token would.
    function deposit(uint256 usdcIn) external {
        if (refusesDeposit) revert VenueRefuses();
        IERC20 usdc = IERC20(token);
        if (usdc.balanceOf(msg.sender) < usdcIn || usdc.allowance(msg.sender, address(this)) < usdcIn) {
            revert VenueRefuses();
        }
        if (!usdc.transferFrom(msg.sender, address(this), usdcIn)) revert VenueRefuses();
        unchecked {
            stateCount = stateCount + 1;
            depositCalls = depositCalls + 1;
        }
        lastDeposited = usdcIn;
    }

    // Pays the ask and reports it consumed when the ask is within the payable capacity, else refuses; a venue that
    // holds less USDC than the ask refuses too, which a scene that binds the capacity to the venue's balance rules out.
    function withdrawExact(uint256 usdcOut, address to) external returns (uint256 consumed) {
        if (usdcOut > payable_) revert VenueRefuses();
        if (usdcOut != 0) {
            IERC20 usdc = IERC20(token);
            if (usdc.balanceOf(address(this)) < usdcOut) revert VenueRefuses();
            if (!usdc.transfer(to, usdcOut)) revert VenueRefuses();
        }
        unchecked {
            stateCount = stateCount + 1;
            withdrawCalls = withdrawCalls + 1;
        }
        lastAsked = usdcOut;
        lastReceiver = to;
        consumed = usdcOut;
    }

    // The sweep a delisting asks for (BaseAYCAdapter.sweep), as in the stand-in it copies, from one free amount.
    uint256 internal swept;
    bool internal refusesSweep;
    uint256 public sweepCalls;

    function sweptAt(uint256) external view returns (uint256) {
        return swept;
    }

    function refusesSweepAt(uint256) external view returns (bool) {
        return refusesSweep;
    }

    function sweep(address to) external returns (uint256 paid) {
        if (refusesSweep) revert VenueRefuses();
        paid = swept;
        if (paid != 0) {
            IERC20 usdc = IERC20(token);
            if (usdc.balanceOf(address(this)) < paid) revert VenueRefuses();
            if (!usdc.transfer(to, paid)) revert VenueRefuses();
        }
        unchecked {
            stateCount = stateCount + 1;
            sweepCalls = sweepCalls + 1;
        }
    }
}

// A second capacity venue with storage of its own, so two listed venues are two contracts.
contract AycVenueStandInCapacityB is AycVenueStandInCapacity {}
