// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

// Stands in for a listed AYC venue where the core reads it inside try and catch: a refusal raised in a summary is
// never seen by a catch, so these doors are code whose reverts the core's catch branches observe. Every answer and
// every refusal is a free value of this contract's storage, keyed by the venue's state counter, which deposit,
// withdrawExact and sweep move, so two reads with no move between them agree and the reads after a move are fresh.
// The answer a move gives (what it delivers, what it reports consumed, whether it refuses) is read at the state it
// starts from; the views after it answer at the next state.
// A copy of ../AycVenueStandIn.sol under the same contract name, so the core's setup binds it as it is. One change:
// a refused sweep is a bare revert() with no data, as a call that ran out of gas returns (MV-RV-256's conf).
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

    // Delivers any amount it holds to the receiver, whatever was asked, and reports any consumption.
    function withdrawExact(uint256 usdcOut, address to) external returns (uint256 consumed) {
        uint256 s = stateCount;
        if (refusesWithdrawAt[s]) revert VenueRefuses();
        uint256 delivered = deliveredAt[s];
        consumed = consumedAt[s];
        if (delivered != 0) {
            IERC20 usdc = IERC20(token);
            if (usdc.balanceOf(address(this)) < delivered) revert VenueRefuses();
            if (!usdc.transfer(to, delivered)) revert VenueRefuses();
        }
        unchecked {
            stateCount = s + 1;
            withdrawCalls = withdrawCalls + 1;
        }
        lastAsked = usdcOut;
        lastReceiver = to;
        lastDelivered = delivered;
    }

    // The sweep a delisting asks for (BaseAYCAdapter.sweep): pays the receiver the free amount of the state it starts
    // from, out of what it holds, and reports the payment; a refusal reverts the delisting.
    mapping(uint256 => uint256) public sweptAt;
    mapping(uint256 => bool) public refusesSweepAt;
    uint256 public sweepCalls;

    function sweep(address to) external returns (uint256 paid) {
        uint256 s = stateCount;
        // The copy's one change: the refusal carries no revert data
        if (refusesSweepAt[s]) revert();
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
