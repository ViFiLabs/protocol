// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";

/// @notice `ViFiRouter`'s own guards. It is one `IVARQCallback` caller of the core's permissionless
/// doors (D105), so its routes are proven end to end in `Route.t.sol`, and the vpAMM legs it used to
/// execute are the core's now, proven in `VARQ.t.sol`.
contract RouterTest is ForkFixture {
    ViFiRouter internal router;

    function setUp() public override {
        super.setUp();
        router = new ViFiRouter(Addresses.POOL_MANAGER, address(_deployGovernedCore(RR_MAX)));
    }

    /// @notice `unlockCallback` is external, so a direct call from anywhere but the PoolManager must
    /// be refused by name rather than let an arbitrary caller drive a route on the router's balance.
    function test_unlockCallback_refusesANonPoolManagerCaller() public {
        vm.expectRevert(ViFiRouter.NotPoolManager.selector);
        router.unlockCallback("");
    }

    /// @notice `varqCallback` pays out of the router's own balance, so only the core may ask for it.
    function test_varqCallback_refusesANonCoreCaller() public {
        fundUSDC(address(router), 1e6);
        vm.expectRevert(ViFiRouter.NotMetaVifi.selector);
        router.varqCallback(bytes32(0), Addresses.USDC, 1e6, "");
    }

    /// @notice `metaVifi` is immutable and is the only address `varqCallback` pays, so a zero
    /// binding would make every route revert.
    function test_constructor_revertsOnZeroMetaVifi() public {
        vm.expectRevert(ViFiRouter.ZeroMetaVifi.selector);
        new ViFiRouter(Addresses.POOL_MANAGER, address(0));
    }
}
