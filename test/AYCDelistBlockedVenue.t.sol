// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {DeployPermit2} from "v4-periphery/lib/permit2/test/utils/DeployPermit2.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {PausableRedeemVault} from "test/utils/AdversarialVaults.sol";
import {aycValueOf, deployableIdleOf} from "test/utils/AycViews.sol";

/// @notice The accepted state in which a venue the core has emptied cannot be delisted: its vault refuses
/// redemptions while the adapter holds shares worth real USDC. Runs on a local chain and needs no RPC. The real
/// core and the real `ERC4626Adapter` are used, and the venue is emptied through the core's own payout path, so its
/// basis, watermark and valuation are all zero. Any address can then send the adapter shares. The sweep redeems
/// them, so while redemptions are off the delisting reverts and the venue stays listed at zero value. The gift
/// goes to the core at the next delisting that works
contract AYCDelistBlockedVenueTest is ForkFixture {
    uint256 internal constant PRINCIPAL = 50_000e6;
    uint256 internal constant GIFT = 1e6;
    IERC20 internal constant USDC_TOKEN = IERC20(Addresses.USDC);

    MetaVifi internal meta;
    PausableRedeemVault internal vault;
    ERC4626Adapter internal adapter;
    address internal stranger = makeAddr("stranger");

    function setUp() public override {
        _startLocalChain();
        meta = _deployGovernedCore(RR_MAX);
        // One address holds every role in the fixture; the core's vault is this contract
        meta.setVault(address(this));
        fundUSDC(address(this), PRINCIPAL);
        USDC_TOKEN.approve(address(meta), type(uint256).max);
        meta.putFloat(PRINCIPAL);

        vault = new PausableRedeemVault(USDC_TOKEN);
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, address(vault));

        // List the venue, deploy the float above the buffer floor and draw the whole counted value back
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(type(uint256).max, 0, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        meta.deployIdle(address(adapter), deployableIdleOf(meta));
        uint256 live = IBaseAYCAdapter(address(adapter)).valuationInUSDC();
        meta.drawFloat(live + USDC_TOKEN.balanceOf(address(meta)));
        assertEq(IBaseAYCAdapter(address(adapter)).principal(), 0, "the basis is zero");
        assertEq(meta.aycMarked(address(adapter)), 0, "the watermark is zero");
        assertEq(vault.balanceOf(address(adapter)), 0, "the full pull left no share behind");
    }

    /// @dev Stands up what ForkFixture would have read from the Base fork, at the same addresses
    function _startLocalChain() internal {
        vm.chainId(Addresses.BASE);
        vm.warp(1_760_000_000);
        string[] memory cat = new string[](2);
        cat[0] = "cat";
        cat[1] = "lib/v4-periphery/broadcast/01_PoolManager.s.sol/84532/run-latest.json";
        bytes memory poolManagerInitcode = vm.parseJsonBytes(string(vm.ffi(cat)), ".transactions[0].transaction.input");
        _runAt(Addresses.POOL_MANAGER, poolManagerInitcode);
        new DeployPermit2().run();
        _runAt(Addresses.USDC, type(MockUSDC).creationCode);
        _runAt(Addresses.CNGN, abi.encodePacked(type(MockFiat).creationCode, abi.encode("cNGN", "cNGN", uint8(6))));
    }

    /// @dev Runs a constructor at a chosen address
    function _runAt(address where, bytes memory initcode) internal {
        vm.etch(where, initcode);
        (bool ok, bytes memory runtime) = where.call("");
        require(ok && runtime.length != 0, "constructor reverted");
        vm.etch(where, runtime);
    }

    /// @dev Any address deposits `usdc` into the venue and sends the shares to the adapter
    function _gift(uint256 usdc) internal returns (uint256 shares) {
        fundUSDC(stranger, usdc);
        vm.startPrank(stranger);
        USDC_TOKEN.approve(address(vault), usdc);
        shares = vault.deposit(usdc, stranger);
        vault.transfer(address(adapter), shares);
        vm.stopPrank();
    }

    function test_delistAdapter_revertsAndKeepsTheVenueWhileItsRedemptionsAreOff() public {
        _gift(GIFT);
        assertEq(IBaseAYCAdapter(address(adapter)).valuationInUSDC(), 0, "the valuation still reads zero");
        assertGt(vault.previewRedeem(vault.balanceOf(address(adapter))), 0, "the balance is worth USDC");
        vault.setPaused(true);

        vm.expectRevert(bytes("PAUSED"));
        meta.delistAdapter(address(adapter));
        assertEq(meta.adapterCount(), 1, "the venue stays listed while it cannot redeem");
        assertEq(aycValueOf(meta), 0, "and reads zero value");
        assertEq(vault.balanceOf(address(adapter)), GIFT, "the gift stays in the adapter");

        // The remedy: delist once the venue pays again. The gift goes to the core as idle USDC
        vault.setPaused(false);
        uint256 idleBefore = USDC_TOKEN.balanceOf(address(meta));
        meta.delistAdapter(address(adapter));
        assertEq(meta.adapterCount(), 0, "the delisting goes through once the venue pays");
        assertEq(USDC_TOKEN.balanceOf(address(meta)) - idleBefore, GIFT, "and the sweep returns the gift to the core");
    }

    /// @dev Control: the same state with redemptions open delists and sweeps the gift to the core
    function test_delistAdapter_delistsAndSweepsTheGiftWhileTheVenueCanRedeem() public {
        _gift(GIFT);
        uint256 idleBefore = USDC_TOKEN.balanceOf(address(meta));
        meta.delistAdapter(address(adapter));
        assertEq(meta.adapterCount(), 0, "the delisting went through");
        assertEq(USDC_TOKEN.balanceOf(address(meta)) - idleBefore, GIFT, "and the sweep returned the gift");
    }

    /// @dev A venue with redemptions off and no gift delists, since the sweep has nothing to redeem
    function test_delistAdapter_delistsAPausedVenueThatHoldsNoShares() public {
        vault.setPaused(true);
        meta.delistAdapter(address(adapter));
        assertEq(meta.adapterCount(), 0, "the paused venue delists");
    }

    /// @dev One share unit worth one raw USDC unit is enough to block, so the block costs the sender gas only
    function test_delistAdapter_aGiftOfOneRawUnitBlocksAPausedVenue() public {
        uint256 shares = _gift(1);
        assertEq(shares, 1, "one share unit");
        assertEq(vault.previewRedeem(shares), 1, "worth one raw USDC unit");
        vault.setPaused(true);

        vm.expectRevert(bytes("PAUSED"));
        meta.delistAdapter(address(adapter));
        assertEq(meta.adapterCount(), 1, "the venue stays listed");
    }
}
