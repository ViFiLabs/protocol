// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {IYearnFactory} from "src/interfaces/IYearnFactory.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";

interface IERC20Meta {
    function symbol() external view returns (string memory);
    function decimals() external view returns (uint8);
}

interface ITokenizedStrategySingleton {
    function apiVersion() external view returns (string memory);
    function FACTORY() external view returns (address);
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

    /// @dev Read through Spark's own `IPSM3`, not a hand-written header, which is the rule
    /// for every vendor that ships Solidity. It costs nothing here —
    /// three accessors are hard to transpose — but it is what makes the spark-psm and
    /// erc20-helpers submodules compile-checked rather than merely declared, so the
    /// yield leg inherits a submodule this suite has already exercised.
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

    function test_yearnFactoryIdentity() public view {
        assertTrue(_eq(IYearnFactory(Addresses.YEARN_FACTORY).name(), "Yearn v3.0.4 Vault Factory"), "yearn name");
        assertTrue(_eq(IYearnFactory(Addresses.YEARN_FACTORY).apiVersion(), "3.0.4"), "yearn apiVersion");
    }

    /// @dev The singleton is the one rented address that is not merely CALLED but
    /// DELEGATECALLED, by every strategy built on Yearn's `BaseStrategy` — so it supplies
    /// `MetaVifiFloatStrategy`'s entire ERC-4626 surface and runs in that strategy's own
    /// storage. `code.length` is asserted first and separately because a delegatecall to a
    /// codeless address SUCCEEDS with empty returndata: without this, a wrong constant shows
    /// up as a vault that silently answers nothing rather than as a revert.
    /// @dev `FACTORY()` is the cross-check that matters. It proves the singleton and
    /// `YEARN_FACTORY` are halves of ONE Yearn 3.0.4 deployment, which is what makes it
    /// sound for `Genesis.t.sol` to drive a vault from that factory against a strategy
    /// implemented by this singleton.
    function test_yearnTokenizedStrategySingletonIdentity() public view {
        assertGt(Addresses.YEARN_TOKENIZED_STRATEGY.code.length, 0, "singleton is deployed on this fork");
        ITokenizedStrategySingleton singleton = ITokenizedStrategySingleton(Addresses.YEARN_TOKENIZED_STRATEGY);
        assertTrue(_eq(singleton.apiVersion(), "3.0.4"), "singleton apiVersion");
        assertEq(singleton.FACTORY(), Addresses.YEARN_FACTORY, "singleton and vault factory are one deployment");
    }

    /// @dev The deterministic-deployment proxy answers no call at all, so identity here is
    /// its runtime bytecode, compared against the canonical 69 bytes rather than against
    /// anything read back off this chain. That is what makes it a cross-check: the literal
    /// below is the same on every chain that carries this proxy, so a wrong address or a
    /// chain-local impostor fails. It matters to `SSAMMHook` because a mined hook is
    /// deployed THROUGH this contract, which makes it the constructor's `msg.sender`.
    function test_create2ProxyIsTheCanonicalOne() public view {
        assertEq(
            Addresses.CREATE2_PROXY.code,
            hex"7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe0"
            hex"3601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3",
            "canonical deterministic-deployment proxy runtime"
        );
    }

    /// @dev The verifier is an ERC1967 proxy, so its evidence is a live implementation slot.
    function test_reclaimVerifierIsAnUpgradeableProxy() public view {
        bytes32 implementationSlot = bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1);
        assertGt(Addresses.RECLAIM_VERIFIER.code.length, 0, "verifier has code");
        assertTrue(vm.load(Addresses.RECLAIM_VERIFIER, implementationSlot) != bytes32(0), "implementation set");
    }
}
