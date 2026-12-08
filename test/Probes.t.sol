// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @notice The POC's assumptions about the rented stack, answered as assertions rather than
/// assumed.
/// A probe that starts failing means an external protocol changed under us.
/// @dev `test_curveAcceptsZeroFee`, the probe of Curve's stableswap-ng factory, was removed
/// here when the ssAMM moved off Curve onto a Uniswap v4 pool: the ssAMM's fee is fixed at
/// zero by ViFiFactory's own registration check now, not by a rented factory's acceptance
/// of the argument, so there is nothing left on that external protocol worth probing.
contract ProbesTest is ForkFixture {}
