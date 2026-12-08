// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {ZeroAssetsRefusingVault} from "test/utils/AdversarialVaults.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

/// @notice The real core and the real `ERC4626Adapter` on a Base fork. A venue is emptied through the core's own
/// payout path, so its basis, watermark and valuation are all zero. One share unit of the venue, worth zero USDC,
/// then reaches the adapter. A vault that refuses a zero-asset redemption must not keep that venue from being
/// delisted, so the sweep leaves a balance worth no raw USDC unit in the vault.
contract AYCDelistDustShareTest is ForkFixture {
    uint256 internal constant PRINCIPAL = 50_000e6;
    IERC20 internal constant USDC_TOKEN = IERC20(Addresses.USDC);

    MetaVifi internal meta;
    address internal stranger = makeAddr("stranger");

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        // One address holds every role in the fixture; the core's vault is this contract
        meta.setVault(address(this));
        fundUSDC(address(this), PRINCIPAL);
        USDC_TOKEN.approve(address(meta), type(uint256).max);
        meta.putFloat(PRINCIPAL);
    }

    /// @dev Lists the venue, deploys the float above the buffer floor and draws the whole counted value back
    function _deployAndEmpty(address adapter) internal {
        meta.listAdapter(
            adapter,
            DataTypes.AdmissionParams(
                type(uint256).max, 0, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        meta.deployIdle(adapter, deployableIdleOf(meta));
        uint256 live = IBaseAYCAdapter(adapter).valuationInUSDC();
        meta.drawFloat(live + USDC_TOKEN.balanceOf(address(meta)));
        assertEq(IBaseAYCAdapter(adapter).principal(), 0, "the basis is zero");
        assertEq(meta.aycMarked(adapter), 0, "the watermark is zero");
        assertEq(IBaseAYCAdapter(adapter).valuationInUSDC(), 0, "the valuation reads zero");
    }

    /// @dev Any address deposits a little into the venue and sends the adapter `shares` of it
    function _sendShares(IERC4626 vault, address adapter, uint256 seed, uint256 shares) internal {
        fundUSDC(stranger, seed);
        vm.startPrank(stranger);
        USDC_TOKEN.approve(address(vault), seed);
        vault.deposit(seed, stranger);
        IERC20(address(vault)).transfer(adapter, shares);
        vm.stopPrank();
    }

    /// @dev Any address deposits a little into the venue and sends the adapter one share unit
    function _sendOneShareUnit(IERC4626 vault, address adapter, uint256 seed) internal {
        _sendShares(vault, adapter, seed, 1);
    }

    /// @dev The inverse of the Cyfrin #12 follow-up: a share unit worth zero USDC no longer blocks the delisting of
    /// a venue that holds no value. The sweep leaves the share in the vault instead of redeeming it
    function test_delistAdapter_aShareUnitWorthNothingDoesNotBlockTheDelisting() public {
        ZeroAssetsRefusingVault vault = new ZeroAssetsRefusingVault(USDC_TOKEN);
        ERC4626Adapter adapter = new ERC4626Adapter(address(meta), Addresses.USDC, address(vault));
        _deployAndEmpty(address(adapter));
        assertEq(vault.balanceOf(address(adapter)), 0, "the full pull left no share behind");

        _sendOneShareUnit(IERC4626(address(vault)), address(adapter), 1);
        assertEq(vault.balanceOf(address(adapter)), 1, "the adapter holds one share unit");
        assertEq(vault.previewRedeem(1), 0, "worth zero USDC");

        uint256 idleBefore = USDC_TOKEN.balanceOf(address(meta));
        meta.delistAdapter(address(adapter));
        assertEq(meta.adapterCount(), 0, "the empty venue is delisted");
        assertEq(USDC_TOKEN.balanceOf(address(meta)), idleBefore, "the sweep brought in nothing");
        assertEq(vault.balanceOf(address(adapter)), 1, "the share unit stays in the vault");
    }

    /// @dev Shares worth a raw unit are redeemed, so a vault that cannot pay that redeem fails the sweep. The
    /// delisting still goes through and the shares stay in the adapter, until a relisting and a second delisting
    /// redeem them once the vault can pay
    function test_delistAdapter_delistsAndLeavesTheSharesWhenTheVaultRefusesTheRedeem() public {
        ZeroAssetsRefusingVault vault = new ZeroAssetsRefusingVault(USDC_TOKEN);
        ERC4626Adapter adapter = new ERC4626Adapter(address(meta), Addresses.USDC, address(vault));
        _deployAndEmpty(address(adapter));

        uint256 oneRawUnitOfShares = 1e6;
        _sendShares(IERC4626(address(vault)), address(adapter), 2, oneRawUnitOfShares);
        assertGe(vault.previewRedeem(oneRawUnitOfShares), 1, "the balance is worth a raw unit");
        vm.mockCallRevert(
            address(vault),
            abi.encodeWithSelector(IERC4626.redeem.selector),
            abi.encodeWithSignature("Error(string)", "illiquid")
        );

        meta.delistAdapter(address(adapter));
        assertEq(meta.adapterCount(), 0, "the venue is delisted");
        assertEq(vault.balanceOf(address(adapter)), oneRawUnitOfShares, "and the adapter keeps its shares");

        vm.clearMockedCalls();
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(0, 0, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        meta.delistAdapter(address(adapter));
        assertEq(meta.adapterCount(), 0, "the second delisting goes through");
        assertEq(vault.balanceOf(address(adapter)), 0, "and redeems the shares once the vault can pay");
    }

    /// @dev Control on the launch ERC-4626 venue: Morpho Steakhouse Prime delists with the same dust. Its balance is
    /// worth no raw unit, so the sweep leaves it in the vault
    function test_delistAdapter_launchVenueDelistsWithAShareUnitWorthNothing() public {
        IERC4626 prime = IERC4626(Addresses.MORPHO_PRIME_USDC);
        ERC4626Adapter adapter = new ERC4626Adapter(address(meta), Addresses.USDC, address(prime));
        _deployAndEmpty(address(adapter));
        _sendOneShareUnit(prime, address(adapter), 1e6);
        meta.delistAdapter(address(adapter));
        assertEq(meta.adapterCount(), 0, "the delisting went through");
        uint256 left = IERC20(address(prime)).balanceOf(address(adapter));
        assertGt(left, 0, "the dust stays in the vault");
        assertEq(prime.previewRedeem(left), 0, "and is worth no raw unit");
    }
}
