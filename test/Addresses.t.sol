// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {ICurveNGFactory} from "src/interfaces/ICurveNGFactory.sol";
import {IYearnFactory} from "src/interfaces/IYearnFactory.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";

interface IERC20Meta {
    function symbol() external view returns (string memory);
    function decimals() external view returns (uint8);
}

interface IFeed {
    function description() external view returns (string memory);
    function decimals() external view returns (uint8);
}

interface IPosm {
    function poolManager() external view returns (address);
    function name() external view returns (string memory);
    function symbol() external view returns (string memory);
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

    /// @dev Read through Spark's own `IPSM3`, not a hand-written header, which is the
    /// rule DESIGN.md states for every vendor that ships Solidity. It costs nothing here —
    /// three accessors are hard to transpose — but it is what makes the spark-psm and
    /// erc20-helpers submodules compile-checked rather than merely declared, so the
    /// milestone-2 yield leg inherits a submodule this suite has already exercised.
    function test_psm3BindsTheThreeAssets() public view {
        assertEq(address(IPSM3(Addresses.PSM3).usdc()), Addresses.USDC, "psm usdc");
        assertEq(address(IPSM3(Addresses.PSM3).usds()), Addresses.USDS, "psm usds");
        assertEq(address(IPSM3(Addresses.PSM3).susds()), Addresses.SUSDS, "psm susds");
    }

    function test_positionManagerBindsOurPoolManager() public view {
        // Identity: a wrong-but-plausible NFT position manager sharing our PoolManager
        // would pass the poolManager() cross-check below vacuously, so both are needed.
        assertTrue(_eq(IPosm(Addresses.POSITION_MANAGER).name(), "Uniswap v4 Positions NFT"), "posm name");
        assertTrue(_eq(IPosm(Addresses.POSITION_MANAGER).symbol(), "UNI-V4-POSM"), "posm symbol");
        assertEq(IPosm(Addresses.POSITION_MANAGER).poolManager(), Addresses.POOL_MANAGER, "posm binding");
    }

    function test_feedIsNgnUsd() public view {
        assertTrue(_eq(IFeed(Addresses.NGN_USD_FEED).description(), "NGN / USD"), "feed");
        assertEq(IFeed(Addresses.NGN_USD_FEED).decimals(), 8, "feed dp");
    }

    function test_yearnFactoryIdentity() public view {
        assertTrue(_eq(IYearnFactory(Addresses.YEARN_FACTORY).name(), "Yearn v3.0.4 Vault Factory"), "yearn name");
        assertTrue(_eq(IYearnFactory(Addresses.YEARN_FACTORY).apiVersion(), "3.0.4"), "yearn apiVersion");
    }

    /// @dev `pool_count()` and `pool_list(i)` are the only identifying calls this
    /// factory answers - it has no `name()`. A bare "the call did not revert" check
    /// would pass for plenty of unrelated contracts (any registry with a matching
    /// selector), so this pins the exact deterministic state at the pinned fork
    /// block instead: the registry's exact pool count, and the exact pool address
    /// sitting at index 0. A wrong factory address could not coincidentally hold
    /// both the same count and the same pool at that index.
    function test_curveFactoryIdentity() public view {
        ICurveNGFactory factory = ICurveNGFactory(Addresses.CURVE_NG_FACTORY);
        assertEq(factory.pool_count(), 728, "curve pool_count");
        assertEq(factory.pool_list(0), 0x63Eb7846642630456707C3efBb50A03c79B89D81, "curve pool_list(0)");
    }

    /// @dev The deterministic-deployment proxy answers no call at all, so identity here is
    /// its runtime bytecode, compared against the canonical 69 bytes rather than against
    /// anything read back off this chain. That is what makes it a cross-check: the literal
    /// below is the same on every chain that carries this proxy, so a wrong address or a
    /// chain-local impostor fails. It matters to `SSAMMHook` because a mined hook (D28) is
    /// deployed THROUGH this contract, which makes it the constructor's `msg.sender`.
    function test_create2ProxyIsTheCanonicalOne() public view {
        assertEq(
            Addresses.CREATE2_PROXY.code,
            hex"7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe0"
            hex"3601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3",
            "canonical deterministic-deployment proxy runtime"
        );
    }
}
