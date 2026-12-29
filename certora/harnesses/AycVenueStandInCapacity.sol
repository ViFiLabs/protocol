// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

// The listed-venue stand-in of AycVenueStandIn.sol with a payable capacity: withdrawExact refuses an ask above what the
// venue can pay at the state it starts from, and otherwise delivers the ask and reports it consumed. Every other answer
// is a free value of storage keyed by the venue's state counter, as in the shared stand-in, so the withdrawable report
// stays free: a venue can report zero while it can pay part.
contract AycVenueStandInCapacity {
    error VenueRefuses();

    // The USDC the venue pulls and pays; never written, so free until a scene binds it.
    address public token;

    // The venue's state counter.
    uint256 public stateCount;

    mapping(uint256 => uint256) public valuationAt;
    mapping(uint256 => uint256) public priceUpdatedAtAt;
    mapping(uint256 => uint256) public withdrawableAt;
    mapping(uint256 => uint256) public principalAt;
    mapping(uint256 => uint256) public payableAt;

    mapping(uint256 => bool) public refusesValuationAt;
    mapping(uint256 => bool) public refusesPriceUpdatedAtAt;
    mapping(uint256 => bool) public refusesWithdrawableAt;
    mapping(uint256 => bool) public refusesPrincipalAt;
    mapping(uint256 => bool) public refusesDepositAt;

    // Call record; a refused call leaves none, as its revert undoes it.
    uint256 public depositCalls;
    uint256 public lastDeposited;
    uint256 public withdrawCalls;
    uint256 public lastAsked;
    address public lastReceiver;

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

    function withdrawableNow() external view returns (uint256) {
        uint256 s = stateCount;
        if (refusesWithdrawableAt[s]) revert VenueRefuses();
        return withdrawableAt[s];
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

    // Pays the ask and reports it consumed when the ask is within the payable capacity, else refuses; a venue that
    // holds less USDC than the ask refuses too, which a scene that binds the capacity to the venue's balance rules out.
    function withdrawExact(uint256 usdcOut, address to) external returns (uint256 consumed) {
        uint256 s = stateCount;
        if (usdcOut > payableAt[s]) revert VenueRefuses();
        if (usdcOut != 0) {
            IERC20 usdc = IERC20(token);
            if (usdc.balanceOf(address(this)) < usdcOut) revert VenueRefuses();
            if (!usdc.transfer(to, usdcOut)) revert VenueRefuses();
        }
        unchecked {
            stateCount = s + 1;
            withdrawCalls = withdrawCalls + 1;
        }
        lastAsked = usdcOut;
        lastReceiver = to;
        consumed = usdcOut;
    }

    // The sweep a delisting asks for (BaseAYCAdapter.sweep), as in the shared stand-in: pays the receiver the free
    // amount of the state it starts from, out of what it holds, and reports the payment; a refusal carries data, so
    // the delisting stands.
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

// A second capacity venue with storage of its own, so two listed venues are two contracts.
contract AycVenueStandInCapacityB is AycVenueStandInCapacity {}
