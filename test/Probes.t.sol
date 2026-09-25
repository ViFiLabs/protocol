// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {IYearnFactory} from "src/interfaces/IYearnFactory.sol";

/// @notice The POC's assumptions about the rented stack, answered as assertions rather than
/// assumed.
/// A probe that starts failing means an external protocol changed under us.
/// @dev `test_curveAcceptsZeroFee`, the probe of Curve's stableswap-ng factory, was removed
/// here when the ssAMM moved off Curve onto a Uniswap v4 pool: the ssAMM's fee is fixed at
/// zero by ViFiFactory's own registration check now, not by a rented factory's acceptance
/// of the argument, so there is nothing left on that external protocol worth probing.
contract ProbesTest is ForkFixture {
    function test_yearnDeployNewVaultIsPermissionless() public {
        vm.prank(lp); // a nobody address
        address vault =
            IYearnFactory(Addresses.YEARN_FACTORY).deploy_new_vault(Addresses.USDC, "POC USDC", "pocUSDC", lp, 7 days);
        assertTrue(vault != address(0), "vault deployed by a nobody");
    }
}
