// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiCore} from "src/ViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {Dollars} from "src/utils/Money.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MockToken} from "test/utils/TokenMocks.sol";

/// @notice Covers the shared deploy library: configuration resolution and
/// construction for every deployable.
/// @dev Exercises the library directly - never a script entry point, which
/// stays a thin untested shell around broadcast and logging. Guards live only
/// where inputs are free (config strings, the operator-supplied core), and
/// this suite is what proves each of them fires.
contract DeployTest is Test {
    string internal constant GOVERNANCE_ADDR = "0x00000000000000000000000000000000000000A1";

    function _configWithOwner(string memory owner) internal pure returns (string memory) {
        return string.concat("[owner]\naddress = \"", owner, "\"\n");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Configuration                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_resolveGovernance_readsOwnerAddress() public pure {
        address governance = Deploy.resolveGovernance(_configWithOwner(GOVERNANCE_ADDR));

        assertEq(governance, vm.parseAddress(GOVERNANCE_ADDR));
    }

    function test_resolveGovernance_revertsIfOwnerIsZero() public {
        string memory toml = _configWithOwner("0x0000000000000000000000000000000000000000");

        vm.expectRevert(bytes("config: owner.address unset"));
        this.resolveGovernanceExternal(toml);
    }

    function test_resolveUsdc_readsCanonicalChainAddress() public pure {
        assertEq(Deploy.resolveUsdc(8453), Addresses.USDC_BASE);
        assertEq(Deploy.resolveUsdc(84532), Addresses.USDC_BASE_SEPOLIA);
    }

    function test_resolveUsdc_revertsOnUnsupportedChain() public {
        vm.expectRevert(bytes("deploy: unsupported chain"));
        this.resolveUsdcExternal(31337);
    }

    /// @dev The standalone guard for deployables with no chain-keyed dependency
    /// to resolve: it is the only thing that refuses a chain for them, so both
    /// directions are proven here rather than inherited from `resolveUsdc`.
    function test_requireSupportedChain_acceptsCanonicalChains() public pure {
        Deploy.requireSupportedChain(8453);
        Deploy.requireSupportedChain(84532);
    }

    function test_requireSupportedChain_revertsOnUnsupportedChain() public {
        vm.expectRevert(bytes("deploy: unsupported chain"));
        this.requireSupportedChainExternal(31337);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          ViFiCore                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_core_bindsGovernanceAndUsdc() public {
        address governance = vm.parseAddress(GOVERNANCE_ADDR);

        ViFiCore core = Deploy.core(governance, Addresses.USDC_BASE_SEPOLIA);

        assertEq(core.governance(), governance);
        assertEq(core.usdc(), Addresses.USDC_BASE_SEPOLIA);
        assertGt(address(core).code.length, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         ViFiRouter                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_router_bindsCoreAndUsdc() public {
        ViFiCore core = new ViFiCore(address(0xBEEF), Addresses.USDC_BASE_SEPOLIA);
        ViFiRouter router = Deploy.router(IViFiCore(address(core)), Addresses.USDC_BASE_SEPOLIA);

        assertEq(address(router.core()), address(core));
        assertEq(router.usdc(), Addresses.USDC_BASE_SEPOLIA);
    }

    /// @dev The constructor only zero-checks the core, so the deploy function's
    /// liveness require is what rejects a fat-fingered or stale core address.
    function test_router_revertsOnCoreWithNoCode() public {
        vm.expectRevert(bytes("router: core code"));
        this.routerExternal(IViFiCore(address(0xDEAD)), Addresses.USDC_BASE_SEPOLIA);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          ViFiLens                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_lens_deploysAgainstLiveCore() public {
        ViFiCore core = Deploy.core(address(this), address(new MockToken("USD Coin", "USDC", 6)));
        ViFiLens lens = Deploy.lens(IViFiCore(address(core)));

        assertEq(address(lens.core()), address(core), "binding");
        assertEq(Dollars.unwrap(lens.float()), 0, "live read succeeds on fresh core");
    }

    /// @dev The constructor only zero-checks the core, so the deploy function's
    /// liveness require is what rejects a fat-fingered or stale core address.
    function test_lens_revertsOnCodelessCore() public {
        vm.expectRevert(bytes("lens: core code"));
        this.lensExternal(IViFiCore(address(0xDEAD)));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    External trampolines                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // Library functions are internal; external trampolines give `expectRevert` a call frame.
    function resolveGovernanceExternal(string memory toml) external pure returns (address) {
        return Deploy.resolveGovernance(toml);
    }

    function resolveUsdcExternal(uint256 chainId) external pure returns (address) {
        return Deploy.resolveUsdc(chainId);
    }

    function requireSupportedChainExternal(uint256 chainId) external pure {
        Deploy.requireSupportedChain(chainId);
    }

    function routerExternal(IViFiCore core, address usdc) external returns (ViFiRouter) {
        return Deploy.router(core, usdc);
    }

    function lensExternal(IViFiCore core) external returns (ViFiLens) {
        return Deploy.lens(core);
    }
}
