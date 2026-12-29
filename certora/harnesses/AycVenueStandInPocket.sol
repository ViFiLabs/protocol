// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Errors} from "src/utils/Errors.sol"; // pocket twin

// Pocket twin of AycVenueStandIn, for the conf that lists this file: MetaVifi/venue_slice_fund_pocket.conf (lot
// RFC04). It declares the shared names AycVenueStandIn and AycVenueStandInB, as harnesses/AycVenueStandIn.sol does, so
// the shared venue setup binds it in that conf and nowhere else. It is the shared stand-in line for line, plus the
// lines marked «pocket twin»: one free flag per state, refusesPartOnFrictionAt, under which an ask below the venue's
// counted value reverts with the adapter's friction error, a free choice of the scene; its report of what it can pay
// now is the USDC it holds, its pocket; and a withdrawal pays exactly the amount asked out of that pocket or reverts,
// as an exact-out adapter does.
contract AycVenueStandIn {
    error VenueRefuses();

    // The USDC the venue pulls and pays; never written, so free until a scene binds it.
    address public token;

    // The venue's state counter.
    uint256 public stateCount;

    mapping(uint256 => uint256) public valuationAt;
    mapping(uint256 => uint256) public priceUpdatedAtAt;
    mapping(uint256 => uint256) public withdrawableAt;
    mapping(uint256 => uint256) public principalAt;
    mapping(uint256 => uint256) public deliveredAt;
    mapping(uint256 => uint256) public consumedAt;

    mapping(uint256 => bool) public refusesValuationAt;
    mapping(uint256 => bool) public refusesPriceUpdatedAtAt;
    mapping(uint256 => bool) public refusesWithdrawableAt;
    mapping(uint256 => bool) public refusesPrincipalAt;
    mapping(uint256 => bool) public refusesDepositAt;
    mapping(uint256 => bool) public refusesWithdrawAt;
    mapping(uint256 => bool) public refusesPartOnFrictionAt; // pocket twin

    // Call record; a refused call leaves none, as its revert undoes it.
    uint256 public depositCalls;
    uint256 public lastDeposited;
    uint256 public withdrawCalls;
    uint256 public lastAsked;
    address public lastReceiver;
    uint256 public lastDelivered;

    function valuationInUSDC() external view returns (uint256) {
        uint256 s = stateCount;
        if (refusesValuationAt[s]) revert VenueRefuses();
        return valuationAt[s];
    }

    function priceUpdatedAt() external view returns (uint256) {
        uint256 s = stateCount;
        if (refusesPriceUpdatedAtAt[s]) revert VenueRefuses();
        return priceUpdatedAtAt[s];
    }

    // The USDC it holds, its pocket, which pays its withdrawals. // pocket twin
    function withdrawableNow() external view returns (uint256) {
        return IERC20(token).balanceOf(address(this)); // pocket twin
    }

    function principal() external view returns (uint256) {
        uint256 s = stateCount;
        if (refusesPrincipalAt[s]) revert VenueRefuses();
        return principalAt[s];
    }

    // Pulls exactly usdcIn from the caller, or reverts where the token would.
    function deposit(uint256 usdcIn) external {
        uint256 s = stateCount;
        if (refusesDepositAt[s]) revert VenueRefuses();
        IERC20 usdc = IERC20(token);
        if (usdc.balanceOf(msg.sender) < usdcIn || usdc.allowance(msg.sender, address(this)) < usdcIn) {
            revert VenueRefuses();
        }
        if (!usdc.transferFrom(msg.sender, address(this), usdcIn)) revert VenueRefuses();
        unchecked {
            stateCount = s + 1;
            depositCalls = depositCalls + 1;
        }
        lastDeposited = usdcIn;
    }

    // Pays exactly usdcOut out of its pocket to the receiver, or reverts, and reports any consumption. // pocket twin
    function withdrawExact(uint256 usdcOut, address to) external returns (uint256 consumed) {
        uint256 s = stateCount;
        if (refusesWithdrawAt[s]) revert VenueRefuses();
        if (refusesPartOnFrictionAt[s] && usdcOut < valuationAt[s]) { // pocket twin
            revert Errors.AYCAdapter__WithdrawFrictionExceeded(usdcOut, valuationAt[s]); // pocket twin
        } // pocket twin
        consumed = consumedAt[s];
        IERC20 usdc = IERC20(token); // pocket twin
        if (usdc.balanceOf(address(this)) < usdcOut) revert VenueRefuses(); // pocket twin
        if (usdcOut != 0 && !usdc.transfer(to, usdcOut)) revert VenueRefuses(); // pocket twin
        unchecked {
            stateCount = s + 1;
            withdrawCalls = withdrawCalls + 1;
        }
        lastAsked = usdcOut;
        lastReceiver = to;
        lastDelivered = usdcOut; // pocket twin
    }

    // The sweep a delisting asks for (BaseAYCAdapter.sweep): pays the receiver the free amount of the state it starts
    // from, out of what it holds, and reports the payment; a refusal carries data, so the delisting stands.
    mapping(uint256 => uint256) public sweptAt;
    mapping(uint256 => bool) public refusesSweepAt;
    uint256 public sweepCalls;

    function sweep(address to) external returns (uint256 paid) {
        uint256 s = stateCount;
        if (refusesSweepAt[s]) revert VenueRefuses();
        paid = sweptAt[s];
        if (paid != 0) {
            IERC20 usdc = IERC20(token);
            if (usdc.balanceOf(address(this)) < paid) revert VenueRefuses();
            if (!usdc.transfer(to, paid)) revert VenueRefuses();
        }
        unchecked {
            stateCount = s + 1;
            sweepCalls = sweepCalls + 1;
        }
    }
}

// A second venue with storage of its own, so two listed venues are two contracts.
contract AycVenueStandInB is AycVenueStandIn {}
