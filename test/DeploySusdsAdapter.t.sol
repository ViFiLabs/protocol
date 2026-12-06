// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {IAYCRegistry, MIN_FREEZE_WINDOW} from "src/interfaces/core/IAYCRegistry.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

/// @dev Foundry cannot call `internal` library functions directly, so the deploy helper is reached through this
/// thin wrapper.
contract DeploySusdsWrapper {
    function susdsAdapter(MetaVifi meta, string memory toml, uint256 chainId) external returns (SusdsAdapter) {
        return Deploy.susdsAdapter(meta, toml, chainId);
    }

    function listedVenue(string memory toml, uint256 chainId, address adapter) external view returns (address) {
        return Deploy.listedVenue(toml, chainId, adapter);
    }
}

/// @notice The sUSDS venue's deploy helper and the listing path it feeds, on the pinned Base fork: the adapter takes
/// its premium bound from the config and refuses a deploy that could never take a deposit, the proposal names the
/// venue behind either adapter, and the committed config lists both launch venues with their own values.
contract DeploySusdsAdapterTest is ForkFixture {
    string internal constant BOUND_KEY = "[ayc]\nsusds_max_premium_bps = ";
    // The rate that prices sUSDS 1,500 bps above par: past a 1,100 bound and inside the shipped 2,000
    uint256 internal constant RATE_1500_BPS = 1.15e27;
    uint256 internal constant DEPOSIT = 1_000e6;

    DeploySusdsWrapper internal wrapper;
    MetaVifi internal core;
    string internal shipped;

    function setUp() public override {
        super.setUp();
        wrapper = new DeploySusdsWrapper();
        core = _deployGovernedCore(RR_MAX);
        shipped = vm.readFile("config.toml");
    }

    function _bound(string memory bps) internal pure returns (string memory) {
        return string.concat(BOUND_KEY, bps, "\n");
    }

    function _liveRate() internal view returns (uint256) {
        return IRateProvider(IPSM3(Addresses.PSM3).rateProvider()).getConversionRate();
    }

    /// @dev Deposits through the adapter as the core and returns whether PSM3 took it
    function _deposit(SusdsAdapter adapter) internal returns (bool ok) {
        deal(Addresses.USDC, address(core), DEPOSIT, true);
        vm.startPrank(address(core));
        IERC20(Addresses.USDC).approve(address(adapter), DEPOSIT);
        try adapter.deposit(DEPOSIT) {
            ok = true;
        } catch {}
        vm.stopPrank();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The deploy helper                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_susdsAdapter_deploysOverTheCoreAndItsUsdc() public {
        SusdsAdapter adapter = wrapper.susdsAdapter(core, shipped, Addresses.BASE);
        assertEq(adapter.metaVifi(), address(core), "bound to the core");
        assertEq(address(adapter.usdc()), Addresses.USDC, "over the core's USDC");
        assertTrue(adapter.isSynchronous(), "a synchronous venue");
        assertEq(adapter.principal(), 0, "empty");
    }

    /// @dev The configured bound is the one the adapter enforces. Both adapters are built while the live premium is
    /// inside both bounds, then the rate moves to 1,500 bps: only the wider bound still takes a deposit.
    function test_susdsAdapter_theConfiguredBoundReachesTheAdapter() public {
        uint256 liveBps = _liveRate() * 10_000 / 1e27 - 10_000;
        assertLt(liveBps, 1_100, "not vacuous: the live premium is inside the tight bound");
        SusdsAdapter tight = wrapper.susdsAdapter(core, _bound("1100"), Addresses.BASE);
        SusdsAdapter wide = wrapper.susdsAdapter(core, shipped, Addresses.BASE);

        vm.mockCall(
            IPSM3(Addresses.PSM3).rateProvider(),
            abi.encodeWithSignature("getConversionRate()"),
            abi.encode(RATE_1500_BPS)
        );
        assertFalse(_deposit(tight), "a 1,100 bound refuses a 1,500 bps premium");
        assertTrue(_deposit(wide), "the shipped bound takes it");
    }

    function test_susdsAdapter_refusesABoundTheLiveRateHasPassed() public {
        uint256 liveBps = _liveRate() * 10_000 / 1e27 - 10_000;
        assertGt(liveBps, 1_000, "not vacuous: the live premium is past 1,000 bps");
        vm.expectRevert(bytes("susds_max_premium_bps: below the live premium"));
        wrapper.susdsAdapter(core, _bound("1000"), Addresses.BASE);
        wrapper.susdsAdapter(core, _bound("1100"), Addresses.BASE);
    }

    function test_susdsAdapter_refusesAZeroAndATooLooseBound() public {
        vm.expectRevert(bytes("susds_max_premium_bps"));
        wrapper.susdsAdapter(core, _bound("0"), Addresses.BASE);
        vm.expectRevert(bytes("susds_max_premium_bps"));
        wrapper.susdsAdapter(core, _bound("5001"), Addresses.BASE);
        vm.expectRevert();
        wrapper.susdsAdapter(core, "[ayc]\nmax_gain_bps = 2000\n", Addresses.BASE);
        wrapper.susdsAdapter(core, _bound("5000"), Addresses.BASE);
    }

    /// @dev Sky has no Base Sepolia deployment and the adapter's addresses are compile-time constants
    function test_susdsAdapter_refusesAnyChainButBaseMainnet() public {
        vm.expectRevert(bytes("susds: Base mainnet only"));
        wrapper.susdsAdapter(core, shipped, Addresses.BASE_SEPOLIA);
        vm.expectRevert(bytes("susds: Base mainnet only"));
        wrapper.susdsAdapter(core, shipped, 1);
    }

    function test_susdsAdapter_refusesACoreOverAnotherUsdc() public {
        vm.mockCall(address(core), abi.encodeWithSignature("usdc()"), abi.encode(address(0xBAD)));
        vm.expectRevert(bytes("susds: core usdc"));
        wrapper.susdsAdapter(core, shipped, Addresses.BASE);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The venue of an adapter                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_listedVenue_anErc4626AdapterIsItsVault() public {
        ERC4626Adapter prime = new ERC4626Adapter(address(core), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        assertEq(wrapper.listedVenue(shipped, Addresses.BASE, address(prime)), Addresses.MORPHO_PRIME_USDC);
    }

    function test_listedVenue_anErc4626AdapterOverAnUnapprovedVaultIsRefused() public {
        // A vault with USDC as its asset that neither the chain default nor the config approves
        address lookAlike = makeAddr("lookAlike");
        vm.mockCall(lookAlike, abi.encodeWithSignature("asset()"), abi.encode(Addresses.USDC));
        vm.etch(lookAlike, address(wrapper).code);
        ERC4626Adapter adapter = new ERC4626Adapter(address(core), Addresses.USDC, lookAlike);
        vm.expectRevert(bytes("venue: not approved for this chain"));
        wrapper.listedVenue(shipped, Addresses.BASE, address(adapter));
    }

    function test_listedVenue_aSusdsAdapterIsSusds() public {
        SusdsAdapter susds = wrapper.susdsAdapter(core, shipped, Addresses.BASE);
        assertEq(wrapper.listedVenue(shipped, Addresses.BASE, address(susds)), Addresses.SUSDS);
    }

    /// @dev The USDC allowance to PSM3 falls as the adapter spends it, and the adapter is still told as sUSDS's
    function test_listedVenue_aSusdsAdapterIsStillToldAfterItHasSpent() public {
        SusdsAdapter susds = wrapper.susdsAdapter(core, shipped, Addresses.BASE);
        assertTrue(_deposit(susds));
        assertLt(IERC20(Addresses.USDC).allowance(address(susds), Addresses.PSM3), type(uint256).max, "spent");
        assertEq(wrapper.listedVenue(shipped, Addresses.BASE, address(susds)), Addresses.SUSDS);
    }

    /// @dev An adapter with no vault that is not an sUSDS adapter has no venue to name, and is refused
    function test_listedVenue_anAdapterOfNeitherShapeIsRefused() public {
        FaultyAYCAdapter other = new FaultyAYCAdapter(address(core), Addresses.USDC);
        vm.expectRevert(bytes("adapter: no vault and not an sUSDS adapter"));
        wrapper.listedVenue(shipped, Addresses.BASE, address(other));
    }

    function test_listedVenue_aVaultlessAdapterIsRefusedOffBase() public {
        SusdsAdapter susds = wrapper.susdsAdapter(core, shipped, Addresses.BASE);
        vm.expectRevert(bytes("adapter: no vault and not sUSDS on this chain"));
        wrapper.listedVenue(shipped, Addresses.BASE_SEPOLIA, address(susds));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The committed listing rows               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Morpho Prime lists on the shared `[ayc]` values, sUSDS on its own row. Both pass the core's listing
    /// range, so the Curator batch the proposal writes is one the core accepts.
    function test_configToml_listsEachLaunchVenueWithItsOwnValues() public {
        DataTypes.AdmissionParams memory prime =
            Deploy.resolveAdmissionParams(shipped, Addresses.BASE, Addresses.MORPHO_PRIME_USDC);
        DataTypes.AdmissionParams memory susds = Deploy.resolveAdmissionParams(shipped, Addresses.BASE, Addresses.SUSDS);
        assertEq(prime.maxAge, 30 days, "Prime: the longest age");
        assertEq(prime.freezeWindow, 7 days, "Prime: a lending venue freezes for the full window");
        assertEq(susds.maxAge, 30 days, "sUSDS: the longest age the core admits");
        assertEq(susds.freezeWindow, 4 days, "sUSDS: the shortest window the core admits");
        assertEq(susds.freezeWindow, MIN_FREEZE_WINDOW, "which is the compiled floor");
        assertEq(susds.maxGainBps, prime.maxGainBps, "the gain ceiling stays shared");
        assertEq(susds.exposureCap, prime.exposureCap, "and so does the cap");

        // The core admits both, Prime first and sUSDS second, from this config. The first listing skips the ramp,
        // so Prime lists at its shipped cap. The suite's AUM is too small for the second listing's ramp bound, so
        // sUSDS lists through the ramp helper.
        ERC4626Adapter primeAdapter = new ERC4626Adapter(address(core), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        SusdsAdapter susdsAdapter = wrapper.susdsAdapter(core, shipped, Addresses.BASE);
        core.listAdapter(address(primeAdapter), prime);
        SafeBatch.Call[] memory call = Deploy.listAdapterCall(core, susdsAdapter, susds);
        assertEq(call.length, 1, "one call for the Safe batch");
        assertEq(call[0].to, address(core));
        assertEq(call[0].data, abi.encodeCall(IAYCRegistry.listAdapter, (address(susdsAdapter), susds)));
        _listAboveTheRamp(core, address(susdsAdapter), susds);
        assertEq(core.adapterCount(), 2);
        assertEq(core.adapters(0), address(primeAdapter), "Prime first");
        assertEq(core.adapters(1), address(susdsAdapter), "sUSDS second");
        assertEq(core.admissionParams(address(susdsAdapter)).freezeWindow, 4 days);
        assertEq(core.admissionParams(address(susdsAdapter)).maxAge, 30 days);
    }
}

interface IRateProvider {
    function getConversionRate() external view returns (uint256);
}
