// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {AdapterRegistryMock} from "test/utils/AdapterRegistryMock.sol";
import {ClassicERC4626} from "test/utils/AdversarialVaults.sol";

/// @notice The real core and USDC on a Base fork. A donation to a low-supply ERC-4626 venue before the core's
/// first deployment into it makes `deployIdle` refuse, where it used to book the shortfall against the float. The
/// launch venue and the undonated vault are the controls and still deploy.
contract AYCDepositFrictionForkTest is ForkFixture {
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant INITIAL_BPS = 500; // config.toml [ayc.ramp] initial_bps
    bytes4 internal constant REFUSED = bytes4(keccak256("AYCAdapter__DepositFrictionExceeded(uint256,uint256)"));

    MetaVifi internal meta;
    address internal attacker = makeAddr("attacker");

    function setUp() public override {
        super.setUp();
        // One address holds every role, as in the suite's fixture; the core's vault is this contract
        _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        meta.setVault(address(this));
        fundUSDC(address(this), 1_000_000e6);
        IERC20(Addresses.USDC).approve(address(meta), type(uint256).max);
        meta.putFloat(1_000_000e6);
    }

    /// @dev The Curator's listing of a venue (a delayed, scheduled call in production)
    function _list(address venue) internal returns (ERC4626Adapter adapter) {
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, venue);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    /// @dev Lists Morpho Steakhouse Prime first, as at launch, then venue at the ramp's initial cap, 5% of AUM
    function _listSecond(address venue) internal returns (ERC4626Adapter adapter, uint256 cap) {
        _list(Addresses.MORPHO_PRIME_USDC);
        cap = IERC20(Addresses.USDC).balanceOf(address(meta)) * INITIAL_BPS / 10_000;
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, venue);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                cap, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    /// @dev The attacker deposits seed raw units (0 for none) and donates donation USDC to the venue
    function _prePosition(address venue, uint256 seed, uint256 donation) internal {
        fundUSDC(attacker, seed + donation);
        vm.startPrank(attacker);
        IERC20(Addresses.USDC).approve(venue, type(uint256).max);
        if (seed != 0) ERC4626(venue).deposit(seed, attacker);
        IERC20(Addresses.USDC).transfer(venue, donation);
        vm.stopPrank();
    }

    /// @dev The Allocator's deployIdle; returns the float charged, USDC 6 dp
    function _deploy(ERC4626Adapter adapter, uint256 amount) internal returns (uint256 charged) {
        uint256 aUBefore = meta.aU();
        meta.deployIdle(address(adapter), amount);
        charged = aUBefore - meta.aU();
    }

    function _expectRefusal(uint256 amount, uint256 friction) internal {
        vm.expectRevert(abi.encodeWithSelector(REFUSED, amount, friction));
    }

    /// Control: the launch venue, Morpho Steakhouse Prime, takes a 100,000 USDC deployment at par
    function test_control_MorphoPrimeDeployIsAtPar() public {
        ERC4626Adapter adapter = _list(Addresses.MORPHO_PRIME_USDC);
        uint256 charged = _deploy(adapter, 100_000e6);
        assertLe(charged, 1, "the launch venue rounds by at most one raw unit");
        assertEq(adapter.principal(), 100_000e6);
    }

    /// Control: the same empty OpenZeppelin vault without a donation takes the deployment at par
    function test_control_UndonatedEmptyVaultIsAtPar() public {
        MockERC4626 venue = new MockERC4626(IERC20(Addresses.USDC), "m", "m");
        ERC4626Adapter adapter = _list(address(venue));
        assertEq(_deploy(adapter, 100e6), 0, "no donation, no friction");
        assertEq(venue.balanceOf(address(adapter)), 100e6, "shares at par");
    }

    /// An empty OpenZeppelin vault (zero decimals offset). 500 USDC donated before the deployment would make a
    /// 100 USDC deployIdle mint zero shares and strand a 100 USDC principal. The deployment is refused instead,
    /// the float is whole and the venue delists.
    function test_PoC_DonationCannotMakeDeployMintZeroShares() public {
        MockERC4626 venue = new MockERC4626(IERC20(Addresses.USDC), "m", "m");
        ERC4626Adapter adapter = _list(address(venue));
        _prePosition(address(venue), 0, 500e6);
        uint256 aUBefore = meta.aU();
        uint256 navBefore = meta.nav();

        _expectRefusal(100e6, 100e6);
        meta.deployIdle(address(adapter), 100e6);

        assertEq(venue.balanceOf(address(adapter)), 0, "nothing was deposited");
        assertEq(meta.aU(), aUBefore, "the float is whole");
        assertEq(meta.nav(), navBefore, "NAV did not move");
        assertEq(meta.aycMarked(address(adapter)), 0);
        assertEq(adapter.principal(), 0, "no principal is stranded against the cap");
        meta.delistAdapter(address(adapter));
    }

    /// The nonzero-share case on a second listing: the attacker seeds 1 raw unit and donates 30,000 USDC. The
    /// venue's cap is 5% of the 1,000,000 USDC AUM, 50,000 USDC. The deployment would receive 3 shares worth
    /// 48,000.000001 USDC and cost the float 1,999.999999 USDC. It is refused.
    function test_PoC_DonationCannotShortANonzeroShareDeploy() public {
        MockERC4626 venue = new MockERC4626(IERC20(Addresses.USDC), "m", "m");
        _prePosition(address(venue), 1, 30_000e6);
        (ERC4626Adapter adapter, uint256 cap) = _listSecond(address(venue));
        uint256 aUBefore = meta.aU();
        uint256 navBefore = meta.nav();
        assertEq(cap, 50_000e6, "5% of AUM");

        _expectRefusal(cap, 1_999_999_999);
        meta.deployIdle(address(adapter), cap);

        assertEq(meta.aU(), aUBefore, "the float is whole");
        assertEq(meta.nav(), navBefore, "NAV did not move");
        assertEq(venue.balanceOf(address(adapter)), 0);
        assertEq(adapter.principal(), 0);
    }

    /// A venue without virtual shares on a second listing: the attacker seeds 1 raw unit and donates 50,000 USDC.
    /// The deployment of the venue's 50,000 USDC cap would mint zero shares and the attacker's single share would
    /// redeem the whole vault. It is refused, and the share redeems only what the attacker put in.
    function test_PoC_ClassicVaultDonationCannotStealADeploy() public {
        ClassicERC4626 venue = new ClassicERC4626(IERC20(Addresses.USDC));
        _prePosition(address(venue), 1, 50_000e6);
        (ERC4626Adapter adapter, uint256 cap) = _listSecond(address(venue));
        uint256 aUBefore = meta.aU();
        uint256 navBefore = meta.nav();

        _expectRefusal(cap, cap);
        meta.deployIdle(address(adapter), cap);

        assertEq(meta.aU(), aUBefore, "the float is whole");
        assertEq(meta.nav(), navBefore, "NAV did not move");
        vm.prank(attacker);
        assertEq(venue.redeem(1, attacker, attacker), 50_000e6 + 1, "the attacker redeems only their own money");
    }
}

/// @notice Honest friction on the launch venues, on the Base fork: a deposit into Morpho Steakhouse Prime loses at
/// most one raw USDC unit and a deposit into sUSDS at most two, over random sizes and elapsed time. The
/// adapter's deposit refuses anything above its own tolerance, so a green run also shows no honest deposit is
/// refused.
contract AYCDepositFrictionLaunchVenueTest is ForkFixture {
    uint256 internal constant MAX_PREMIUM_BPS = 2_000;
    uint256 internal constant PRIME_FRICTION_MAX = 1;
    uint256 internal constant SUSDS_FRICTION_MAX = 2;

    IERC20 internal constant USDC_TOKEN = IERC20(Addresses.USDC);

    address internal registry;

    function setUp() public override {
        super.setUp();
        registry = address(new AdapterRegistryMock(MAX_PREMIUM_BPS));
    }

    function _deposit(address adapter, uint256 amount) internal returns (uint256 friction) {
        uint256 valueBefore = IBaseAYCAdapter(adapter).valuationInUSDC();
        fundUSDC(registry, amount);
        vm.startPrank(registry);
        USDC_TOKEN.approve(adapter, amount);
        IBaseAYCAdapter(adapter).deposit(amount);
        vm.stopPrank();
        uint256 rise = IBaseAYCAdapter(adapter).valuationInUSDC() - valueBefore;
        friction = amount > rise ? amount - rise : 0;
    }

    /// @dev The deploy script's listing check against the real launch venue: one USDC mints at least 1e6 share
    /// units, so Morpho Steakhouse Prime is taken.
    function test_resolveAycVenue_takesTheRealMorphoPrime() public view {
        assertGe(IERC4626(Addresses.MORPHO_PRIME_USDC).previewDeposit(1e6), 1e6, "one USDC mints at least 1e6 shares");
        assertEq(Deploy.resolveAycVenue("", Addresses.BASE, address(0)), Addresses.MORPHO_PRIME_USDC);
    }

    /// @dev Unoptimized, 1,000 runs took 6.23 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_deposit_morphoPrimeLosesAtMostOneRawUnit(uint256 firstSeed, uint256 timeSeed, uint256 secondSeed)
        public
    {
        ERC4626Adapter adapter = new ERC4626Adapter(registry, Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        assertLe(_deposit(address(adapter), bound(firstSeed, 1, 900_000e6)), PRIME_FRICTION_MAX);
        vm.warp(vm.getBlockTimestamp() + bound(timeSeed, 0, 30 days));
        assertLe(_deposit(address(adapter), bound(secondSeed, 1, 900_000e6)), PRIME_FRICTION_MAX);
    }

    /// @dev Unoptimized, 1,000 runs took 2.80 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_deposit_susdsLosesAtMostTwoRawUnits(uint256 firstSeed, uint256 timeSeed, uint256 secondSeed)
        public
    {
        SusdsAdapter adapter =
            new SusdsAdapter(registry, Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, MAX_PREMIUM_BPS);
        assertLe(_deposit(address(adapter), bound(firstSeed, 1e6, 500_000e6)), SUSDS_FRICTION_MAX);
        vm.warp(vm.getBlockTimestamp() + bound(timeSeed, 0, 400 days));
        assertLe(_deposit(address(adapter), bound(secondSeed, 1e6, 500_000e6)), SUSDS_FRICTION_MAX);
    }
}
