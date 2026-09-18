// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {FT} from "src/FT.sol";
import {RT} from "src/RT.sol";

/// @notice The two addresses `RT` reads off the core in its constructor, and nothing else.
/// @dev A stand-in rather than the real `MetaVifi`: this suite is about the legs, and the core
/// needs a fork to construct.
contract CoreStub {
    address public immutable poolManager;
    address public immutable positionManager;

    constructor(address poolManager_, address positionManager_) {
        poolManager = poolManager_;
        positionManager = positionManager_;
    }
}

contract TokensTest is Test {
    FT internal ft;
    RT internal rt;
    address internal metaVifi;
    address internal poolManager = makeAddr("poolManager");
    address internal positionManager = makeAddr("positionManager");
    address internal user = makeAddr("user");

    function setUp() public {
        metaVifi = address(new CoreStub(poolManager, positionManager));
        ft = new FT("ViFi NGN", "vNGN", metaVifi);
        rt = new RT("ViFi Reserve", "vRT", metaVifi);
    }

    function test_coreCanMintAndBurn() public {
        vm.prank(metaVifi);
        ft.mint(user, 1e18);
        assertEq(ft.balanceOf(user), 1e18, "minted");
        vm.prank(metaVifi);
        ft.burn(user, 4e17);
        assertEq(ft.balanceOf(user), 6e17, "burned");
    }

    function test_mint_revertsForNonCore() public {
        vm.expectRevert(FT.NotMetaVifi.selector);
        vm.prank(user);
        ft.mint(user, 1e18);
    }

    function test_burn_revertsForNonCore() public {
        vm.prank(metaVifi);
        ft.mint(user, 1e18);
        vm.expectRevert(FT.NotMetaVifi.selector);
        vm.prank(user);
        ft.burn(user, 1e18);
    }

    /// @dev The fiat leg is the user-facing one and its transfers stay open -- the custody rule
    /// below is the reserve leg's alone.
    function test_ft_transfersToAnyoneAreOpen() public {
        vm.prank(metaVifi);
        ft.mint(user, 1e18);
        vm.prank(user);
        ft.transfer(makeAddr("anyone"), 1e18);
        assertEq(ft.balanceOf(makeAddr("anyone")), 1e18, "the fiat leg moves freely");
    }

    function test_rt_coreCanMintAndBurn() public {
        vm.prank(metaVifi);
        rt.mint(metaVifi, 1e18);
        assertEq(rt.balanceOf(metaVifi), 1e18, "minted");
        vm.prank(metaVifi);
        rt.burn(metaVifi, 4e17);
        assertEq(rt.balanceOf(metaVifi), 6e17, "burned");
    }

    function test_rt_mint_revertsForNonCore() public {
        vm.expectRevert(RT.NotMetaVifi.selector);
        vm.prank(user);
        rt.mint(metaVifi, 1e18);
    }

    function test_rt_burn_revertsForNonCore() public {
        vm.prank(metaVifi);
        rt.mint(metaVifi, 1e18);
        vm.expectRevert(RT.NotMetaVifi.selector);
        vm.prank(user);
        rt.burn(metaVifi, 1e18);
    }

    function test_rt_mint_revertsForANonCustodyRecipient() public {
        vm.expectRevert(abi.encodeWithSelector(RT.NotProtocolCustody.selector, user));
        vm.prank(metaVifi);
        rt.mint(user, 1e18);
    }

    function test_rt_transfer_revertsForANonCustodyRecipient() public {
        vm.prank(metaVifi);
        rt.mint(metaVifi, 1e18);
        vm.expectRevert(abi.encodeWithSelector(RT.NotProtocolCustody.selector, user));
        vm.prank(metaVifi);
        rt.transfer(user, 1e18);
    }

    /// @dev The three addresses canon's R lives at: the core's parked book, the pool, and the
    /// periphery that holds both legs mid-mint.
    function test_rt_transfersBetweenCustodyAddressesAreAllowed() public {
        vm.prank(metaVifi);
        rt.mint(metaVifi, 1e18);

        vm.prank(metaVifi);
        rt.transfer(poolManager, 1e18);
        assertEq(rt.balanceOf(poolManager), 1e18, "the pool may hold X_R");

        vm.prank(poolManager);
        rt.transfer(positionManager, 1e18);
        assertEq(rt.balanceOf(positionManager), 1e18, "the position manager may hold a leg in flight");

        vm.prank(positionManager);
        rt.transfer(metaVifi, 1e18);
        assertEq(rt.balanceOf(metaVifi), 1e18, "the core may hold Z_R");
    }
}
