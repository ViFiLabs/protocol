// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {IAYCRegistry, MIN_FREEZE_WINDOW} from "src/interfaces/core/IAYCRegistry.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {aycValueOf} from "test/utils/AycViews.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {Psm3IdentityMock} from "test/utils/Psm3IdentityMock.sol";

/// @dev Foundry cannot call `internal` library functions directly, so the deploy helper is reached through this
/// thin wrapper.
contract DeploySusdsWrapper {
    function susdsAdapter(MetaVifi meta, string memory toml, uint256 chainId) external returns (SusdsAdapter) {
        return Deploy.susdsAdapter(meta, toml, chainId);
    }

    function listedVenue(string memory toml, uint256 chainId, address adapter) external view returns (address) {
        return Deploy.listedVenue(toml, chainId, adapter);
    }

    function listingParams(MetaVifi meta, string memory toml, uint256 chainId, address adapter)
        external
        view
        returns (DataTypes.AdmissionParams memory)
    {
        return Deploy.listingParams(meta, toml, chainId, adapter);
    }
}

/// @dev A vault-less contract that approves PSM3 for one token only, the shape of an sUSDS adapter with half its
/// approvals
contract OneTokenApprover {
    constructor(address token) {
        IERC20(token).approve(Addresses.PSM3, type(uint256).max);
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
    // `[ayc.ramp].initial_bps` in the committed config
    uint256 internal constant INITIAL_BPS = 500;

    DeploySusdsWrapper internal wrapper;
    MetaVifi internal metaVifi;
    string internal shipped;

    function setUp() public override {
        super.setUp();
        wrapper = new DeploySusdsWrapper();
        metaVifi = _deployGovernedCore(RR_MAX);
        shipped = vm.readFile("config.toml");
    }

    function _bound(string memory bps) internal pure returns (string memory) {
        return string.concat(BOUND_KEY, bps, "\n");
    }

    function _liveRate() internal view returns (uint256) {
        return IRateProvider(IPSM3(Addresses.PSM3).rateProvider()).getConversionRate();
    }

    /// @dev Deposits through the adapter as the core and returns whether PSM3 took it, with the revert data if not
    function _tryDeposit(SusdsAdapter adapter) internal returns (bool ok, bytes memory ret) {
        deal(Addresses.USDC, address(metaVifi), DEPOSIT, true);
        vm.startPrank(address(metaVifi));
        IERC20(Addresses.USDC).approve(address(adapter), DEPOSIT);
        (ok, ret) = address(adapter).call(abi.encodeCall(adapter.deposit, (DEPOSIT)));
        vm.stopPrank();
    }

    function _deposit(SusdsAdapter adapter) internal {
        (bool ok,) = _tryDeposit(adapter);
        assertTrue(ok, "the deposit is taken");
    }

    /// @dev The core with Morpho Prime listed first, `float` USDC put in and `deployed` of it in Prime, as a core
    /// that has begun to run
    function _primeListedWithFloat(uint256 float, uint256 deployed) internal returns (ERC4626Adapter prime) {
        prime = new ERC4626Adapter(address(metaVifi), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        metaVifi.listAdapter(
            address(prime), Deploy.resolveAdmissionParams(shipped, Addresses.BASE, Addresses.MORPHO_PRIME_USDC)
        );
        metaVifi.setVault(address(this));
        fundUSDC(address(this), float);
        IERC20(Addresses.USDC).approve(address(metaVifi), float);
        metaVifi.putFloat(float);
        if (deployed != 0) metaVifi.deployIdle(address(prime), deployed);
    }

    /// @dev The core's own bound on a listing after the first: `initial_bps` of idle USDC plus the priced AYC total,
    /// rounded down. Restated here from the core's two reads, not taken from the helper
    function _coreBound() internal view returns (uint256) {
        return
            Math.mulDiv(IERC20(Addresses.USDC).balanceOf(address(metaVifi)) + aycValueOf(metaVifi), INITIAL_BPS, 10_000);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The deploy helper                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_susdsAdapter_deploysOverTheCoreAndItsUsdc() public {
        SusdsAdapter adapter = wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE);
        assertEq(adapter.metaVifi(), address(metaVifi), "bound to the core");
        assertEq(address(adapter.usdc()), Addresses.USDC, "over the core's USDC");
        assertTrue(adapter.isSynchronous(), "a synchronous venue");
        assertEq(adapter.principal(), 0, "empty");
    }

    /// @dev The configured bound is the one the adapter enforces. Both adapters are built while the live premium is
    /// inside both bounds, then the rate moves to 1,500 bps: only the wider bound still takes a deposit.
    function test_susdsAdapter_theConfiguredBoundReachesTheAdapter() public {
        uint256 liveBps = _liveRate() * 10_000 / 1e27 - 10_000;
        assertLt(liveBps, 1_100, "not vacuous: the live premium is inside the tight bound");
        SusdsAdapter tight = wrapper.susdsAdapter(metaVifi, _bound("1100"), Addresses.BASE);
        SusdsAdapter wide = wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE);

        vm.mockCall(
            IPSM3(Addresses.PSM3).rateProvider(),
            abi.encodeWithSignature("getConversionRate()"),
            abi.encode(RATE_1500_BPS)
        );
        (bool ok, bytes memory ret) = _tryDeposit(tight);
        assertFalse(ok, "a 1,100 bound refuses a 1,500 bps premium");
        assertEq(ret, abi.encodeWithSignature("Error(string)", "PSM3/amountOut-too-low"), "at PSM3's minimum out");
        _deposit(wide);
    }

    function test_susdsAdapter_refusesABoundTheLiveRateHasPassed() public {
        uint256 liveBps = _liveRate() * 10_000 / 1e27 - 10_000;
        assertGt(liveBps, 1_000, "not vacuous: the live premium is past 1,000 bps");
        vm.expectRevert(bytes("susds_max_premium_bps: below the live premium"));
        wrapper.susdsAdapter(metaVifi, _bound("1000"), Addresses.BASE);
        wrapper.susdsAdapter(metaVifi, _bound("1100"), Addresses.BASE);
    }

    function test_susdsAdapter_refusesAZeroAndATooLooseBound() public {
        vm.expectRevert(bytes("susds_max_premium_bps"));
        wrapper.susdsAdapter(metaVifi, _bound("0"), Addresses.BASE);
        vm.expectRevert(bytes("susds_max_premium_bps"));
        wrapper.susdsAdapter(metaVifi, _bound("5001"), Addresses.BASE);
        // A missing key is refused by the same label
        vm.expectRevert(bytes("susds_max_premium_bps"));
        wrapper.susdsAdapter(metaVifi, "[ayc]\nmax_gain_bps = 2000\n", Addresses.BASE);
        wrapper.susdsAdapter(metaVifi, _bound("5000"), Addresses.BASE);
    }

    /// @dev Sky has no Base Sepolia deployment, so the helper gives the adapter Base's three addresses and refuses any
    /// other chain
    function test_susdsAdapter_refusesAnyChainButBaseMainnet() public {
        vm.expectRevert(bytes("susds: Base mainnet only"));
        wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE_SEPOLIA);
        vm.expectRevert(bytes("susds: Base mainnet only"));
        wrapper.susdsAdapter(metaVifi, shipped, 1);
    }

    function test_susdsAdapter_refusesACoreOverAnotherUsdc() public {
        vm.mockCall(address(metaVifi), abi.encodeWithSignature("usdc()"), abi.encode(address(0xBAD)));
        vm.expectRevert(bytes("susds: core usdc"));
        wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The venue of an adapter                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_listedVenue_anErc4626AdapterIsItsVault() public {
        ERC4626Adapter prime = new ERC4626Adapter(address(metaVifi), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        assertEq(wrapper.listedVenue(shipped, Addresses.BASE, address(prime)), Addresses.MORPHO_PRIME_USDC);
    }

    function test_listedVenue_anErc4626AdapterOverAnUnapprovedVaultIsRefused() public {
        // A vault with USDC as its asset that neither the chain default nor the config approves
        address lookAlike = makeAddr("lookAlike");
        vm.mockCall(lookAlike, abi.encodeWithSignature("asset()"), abi.encode(Addresses.USDC));
        vm.etch(lookAlike, address(wrapper).code);
        ERC4626Adapter adapter = new ERC4626Adapter(address(metaVifi), Addresses.USDC, lookAlike);
        vm.expectRevert(bytes("venue: not approved for this chain"));
        wrapper.listedVenue(shipped, Addresses.BASE, address(adapter));
    }

    function test_listedVenue_aSusdsAdapterIsSusds() public {
        SusdsAdapter susds = wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE);
        assertEq(wrapper.listedVenue(shipped, Addresses.BASE, address(susds)), Addresses.SUSDS);
    }

    /// @dev The USDC allowance to PSM3 falls as the adapter spends it, and the adapter is still told as sUSDS's
    function test_listedVenue_aSusdsAdapterIsStillToldAfterItHasSpent() public {
        SusdsAdapter susds = wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE);
        _deposit(susds);
        assertLt(IERC20(Addresses.USDC).allowance(address(susds), Addresses.PSM3), type(uint256).max, "spent");
        assertEq(wrapper.listedVenue(shipped, Addresses.BASE, address(susds)), Addresses.SUSDS);
    }

    /// @dev An adapter with no vault that is not an sUSDS adapter has no venue to name, and is refused
    function test_listedVenue_anAdapterOfNeitherShapeIsRefused() public {
        FaultyAYCAdapter other = new FaultyAYCAdapter(address(metaVifi), Addresses.USDC);
        vm.expectRevert(bytes("adapter: no vault and not an sUSDS adapter"));
        wrapper.listedVenue(shipped, Addresses.BASE, address(other));
    }

    /// @dev Both PSM3 approvals are needed to be told as sUSDS's: an adapter with only one is refused
    function test_listedVenue_anAdapterWithOnlyOnePsm3ApprovalIsRefused() public {
        address usdcOnly = address(new OneTokenApprover(Addresses.USDC));
        address susdsOnly = address(new OneTokenApprover(Addresses.SUSDS));
        vm.expectRevert(bytes("adapter: no vault and not an sUSDS adapter"));
        wrapper.listedVenue(shipped, Addresses.BASE, usdcOnly);
        vm.expectRevert(bytes("adapter: no vault and not an sUSDS adapter"));
        wrapper.listedVenue(shipped, Addresses.BASE, susdsOnly);
    }

    /// @dev The adapter takes its PSM3 as an argument, so one built over the real tokens and another PSM3 passes its
    /// own constructor; it holds no approval for the real PSM3 and is refused here
    function test_listedVenue_anSusdsAdapterOverAnotherPsm3IsRefused() public {
        address otherPsm = address(new Psm3IdentityMock(Addresses.USDC, Addresses.SUSDS));
        SusdsAdapter adapter = new SusdsAdapter(
            address(metaVifi), Addresses.USDC, Addresses.SUSDS, otherPsm, Deploy.resolveSusdsMaxPremiumBps(shipped)
        );
        vm.expectRevert(bytes("adapter: no vault and not an sUSDS adapter"));
        wrapper.listedVenue(shipped, Addresses.BASE, address(adapter));
    }

    function test_listedVenue_aVaultlessAdapterIsRefusedOffBase() public {
        SusdsAdapter susds = wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE);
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
        ERC4626Adapter primeAdapter = new ERC4626Adapter(address(metaVifi), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        SusdsAdapter susdsAdapter = wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE);
        metaVifi.listAdapter(address(primeAdapter), prime);
        SafeBatch.Call[] memory call = Deploy.listAdapterCall(metaVifi, susdsAdapter, susds);
        assertEq(call.length, 1, "one call for the Safe batch");
        assertEq(call[0].to, address(metaVifi));
        assertEq(call[0].data, abi.encodeCall(IAYCRegistry.listAdapter, (address(susdsAdapter), susds)));
        _listAboveTheRamp(metaVifi, address(susdsAdapter), susds);
        assertEq(metaVifi.adapterCount(), 2);
        assertEq(metaVifi.adapters(0), address(primeAdapter), "Prime first");
        assertEq(metaVifi.adapters(1), address(susdsAdapter), "sUSDS second");
        assertEq(metaVifi.admissionParams(address(susdsAdapter)).freezeWindow, 4 days);
        assertEq(metaVifi.admissionParams(address(susdsAdapter)).maxAge, 30 days);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The proposal's parameters (second)           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A core under 10M USDC of AUM lists sUSDS second at the core's own bound, below the configured cap, and
    /// the core accepts it with no help from the ramp helper. Prime holds a position, so the bound counts its value.
    function test_listingParams_aSmallCoreListsSusdsSecondAtTheRampBound() public {
        _primeListedWithFloat(1_000_000e6, 100_000e6);
        SusdsAdapter susds = wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE);
        DataTypes.AdmissionParams memory params =
            wrapper.listingParams(metaVifi, shipped, Addresses.BASE, address(susds));
        DataTypes.AdmissionParams memory configured =
            Deploy.resolveAdmissionParams(shipped, Addresses.BASE, Addresses.SUSDS);

        assertEq(params.exposureCap, _coreBound(), "the core's bound");
        assertLt(params.exposureCap, configured.exposureCap, "not vacuous: the configured cap is above it");
        assertEq(params.maxAge, configured.maxAge, "the other values are the venue's");
        assertEq(params.freezeWindow, configured.freezeWindow);
        metaVifi.listAdapter(address(susds), params);
        assertEq(metaVifi.adapterCount(), 2);
        assertEq(metaVifi.admissionParams(address(susds)).exposureCap, params.exposureCap);
    }

    /// @dev From 10M USDC of AUM the configured cap is below the bound and is kept
    function test_listingParams_aLargeCoreKeepsTheConfiguredCap() public {
        _primeListedWithFloat(12_000_000e6, 0);
        SusdsAdapter susds = wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE);
        DataTypes.AdmissionParams memory params =
            wrapper.listingParams(metaVifi, shipped, Addresses.BASE, address(susds));
        uint256 configured = Deploy.resolveAdmissionParams(shipped, Addresses.BASE, Addresses.SUSDS).exposureCap;
        assertLe(configured, _coreBound(), "not vacuous: the bound is above the configured cap");
        assertEq(params.exposureCap, configured);
        metaVifi.listAdapter(address(susds), params);
    }

    /// @dev The first listing in the core's life skips the ramp and keeps the configured cap, on a core with no AUM
    function test_listingParams_theFirstListingKeepsTheConfiguredCap() public {
        ERC4626Adapter prime = new ERC4626Adapter(address(metaVifi), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        DataTypes.AdmissionParams memory params =
            wrapper.listingParams(metaVifi, shipped, Addresses.BASE, address(prime));
        assertEq(_coreBound(), 0, "not vacuous: the core has no AUM");
        assertEq(
            params.exposureCap,
            Deploy.resolveAdmissionParams(shipped, Addresses.BASE, Addresses.MORPHO_PRIME_USDC).exposureCap
        );
        assertGt(params.exposureCap, 0);
        metaVifi.listAdapter(address(prime), params);
    }

    /// @dev The cap is the core's bound to the unit, rounded down, and one unit more is refused by the core. The
    /// AUM is 7,777.777777 USDC, so the bound has a fraction that rounding down drops
    function test_listingParams_theCapIsTheCoresBoundToTheUnit() public {
        _primeListedWithFloat(7_777_777_777, 0);
        SusdsAdapter susds = wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE);
        DataTypes.AdmissionParams memory params =
            wrapper.listingParams(metaVifi, shipped, Addresses.BASE, address(susds));
        uint256 bound = _coreBound();
        assertEq(bound, 388_888_888, "7,777,777,777 x 500 / 10,000 rounded down");
        assertEq(params.exposureCap, bound);

        params.exposureCap = bound + 1;
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapAboveInitial.selector, address(susds), bound + 1, bound));
        metaVifi.listAdapter(address(susds), params);
        params.exposureCap = bound;
        metaVifi.listAdapter(address(susds), params);
    }

    /// @dev sUSDS lists second: while no venue is listed its proposal is refused, and it is accepted once Prime is
    function test_listingParams_susdsIsRefusedWhileNoVenueIsListed() public {
        SusdsAdapter susds = wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE);
        vm.expectRevert(bytes("sUSDS lists second: list Morpho Prime first"));
        wrapper.listingParams(metaVifi, shipped, Addresses.BASE, address(susds));
        _primeListedWithFloat(1_000_000e6, 0);
        wrapper.listingParams(metaVifi, shipped, Addresses.BASE, address(susds));
    }

    /// @dev A deployed sUSDS adapter whose premium bound is not the configured one is refused
    function test_listingParams_aSusdsAdapterWithAnotherBoundIsRefused() public {
        _primeListedWithFloat(1_000_000e6, 0);
        SusdsAdapter other = wrapper.susdsAdapter(metaVifi, _bound("1100"), Addresses.BASE);
        assertEq(other.maxPremiumBps(), 1_100);
        vm.expectRevert(bytes("adapter: premium bound differs from config"));
        wrapper.listingParams(metaVifi, shipped, Addresses.BASE, address(other));
        SusdsAdapter right = wrapper.susdsAdapter(metaVifi, shipped, Addresses.BASE);
        assertEq(right.maxPremiumBps(), Deploy.resolveSusdsMaxPremiumBps(shipped));
        wrapper.listingParams(metaVifi, shipped, Addresses.BASE, address(right));
    }
}

interface IRateProvider {
    function getConversionRate() external view returns (uint256);
}
