// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {FT} from "src/tokens/FT.sol";
import {RT} from "src/tokens/RT.sol";
import {Errors} from "src/utils/Errors.sol";

contract TokensTest is Test {
    FT internal ft;
    RT internal rt;
    address internal metaVifi = makeAddr("metaVifi");
    address internal user = makeAddr("user");

    function setUp() public {
        ft = new FT("FT-NGN", "NGNV", metaVifi);
        rt = new RT("RT-NGN", "rNGNV", metaVifi);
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
        vm.expectRevert(Errors.Token__NotMetaVifi.selector);
        vm.prank(user);
        ft.mint(user, 1e18);
    }

    function test_burn_revertsForNonCore() public {
        vm.prank(metaVifi);
        ft.mint(user, 1e18);
        vm.expectRevert(Errors.Token__NotMetaVifi.selector);
        vm.prank(user);
        ft.burn(user, 1e18);
    }

    function test_rt_coreCanMintAndBurn() public {
        vm.prank(metaVifi);
        rt.mint(user, 1e18);
        assertEq(rt.balanceOf(user), 1e18, "minted");
        vm.prank(metaVifi);
        rt.burn(user, 4e17);
        assertEq(rt.balanceOf(user), 6e17, "burned");
    }

    function test_rt_mint_revertsForNonCore() public {
        vm.expectRevert(Errors.Token__NotMetaVifi.selector);
        vm.prank(user);
        rt.mint(user, 1e18);
    }

    function test_rt_burn_revertsForNonCore() public {
        vm.prank(metaVifi);
        rt.mint(user, 1e18);
        vm.expectRevert(Errors.Token__NotMetaVifi.selector);
        vm.prank(user);
        rt.burn(user, 1e18);
    }
}
