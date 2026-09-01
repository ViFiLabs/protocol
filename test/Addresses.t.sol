// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";

interface IERC20Meta {
    function symbol() external view returns (string memory);
    function decimals() external view returns (uint8);
}

interface IPSM3Ids {
    function usdc() external view returns (address);
    function usds() external view returns (address);
    function susds() external view returns (address);
}

interface IFeed {
    function description() external view returns (string memory);
    function decimals() external view returns (uint8);
}

interface IPosm {
    function poolManager() external view returns (address);
}

/// @dev The rented-address table is only as good as the chain agrees. This suite is
/// what makes a wrong constant or a bad fork fail loudly and immediately.
contract AddressesTest is ForkFixture {
    function _eq(string memory a, string memory b) internal pure returns (bool) {
        return keccak256(bytes(a)) == keccak256(bytes(b));
    }

    function test_tokenIdentities() public view {
        assertTrue(_eq(IERC20Meta(Addresses.USDC).symbol(), "USDC"), "USDC");
        assertEq(IERC20Meta(Addresses.USDC).decimals(), 6, "USDC dp");
        assertTrue(_eq(IERC20Meta(Addresses.CNGN).symbol(), "cNGN"), "cNGN");
        assertEq(IERC20Meta(Addresses.CNGN).decimals(), 6, "cNGN dp");
        assertTrue(_eq(IERC20Meta(Addresses.SUSDS).symbol(), "sUSDS"), "sUSDS");
        assertEq(IERC20Meta(Addresses.SUSDS).decimals(), 18, "sUSDS dp");
    }

    function test_psm3BindsTheThreeAssets() public view {
        assertEq(IPSM3Ids(Addresses.PSM3).usdc(), Addresses.USDC, "psm usdc");
        assertEq(IPSM3Ids(Addresses.PSM3).usds(), Addresses.USDS, "psm usds");
        assertEq(IPSM3Ids(Addresses.PSM3).susds(), Addresses.SUSDS, "psm susds");
    }

    function test_positionManagerBindsOurPoolManager() public view {
        assertEq(IPosm(Addresses.POSITION_MANAGER).poolManager(), Addresses.POOL_MANAGER, "posm");
    }

    function test_feedIsNgnUsd() public view {
        assertTrue(_eq(IFeed(Addresses.NGN_USD_FEED).description(), "NGN / USD"), "feed");
        assertEq(IFeed(Addresses.NGN_USD_FEED).decimals(), 8, "feed dp");
    }
}
