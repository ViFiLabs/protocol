// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {DeployPermit2} from "v4-periphery/lib/permit2/test/utils/DeployPermit2.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {CoreCaller} from "test/TestSwapper.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";

/// @notice Runs on a local chain and needs no RPC. ForkFixture supplies the suite's deployment helpers and
/// its fork is replaced in setUp. Every ViFi contract is the real one: VifiUSDC is bound to MetaVifi, its
/// 400,000 USDC float comes in through the vault, one currency is admitted and an FT holder bought 60,000
/// USDC of FT. Two ERC-4626 venues: the second holds 22,000 USDC and the first holds the rest. No vault fee
contract VifiUSDCPaidOutGainTest is ForkFixture {
    uint256 internal constant FLOAT = 400_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SECOND_DEPLOYED = 22_000e6;
    uint256 internal constant SECOND_GAIN = 1_000e6;
    uint256 internal constant EXIT = 22_500e6;
    uint256 internal constant ASSETS = 10_000e6;
    uint256 internal constant SHARES = 10_000e18;

    IERC20 internal constant USDC = IERC20(Addresses.USDC);

    MetaVifi internal meta;
    ViFiFactory internal factory;
    VifiUSDC internal vault;
    CoreCaller internal holder;
    MockERC4626 internal firstVault;
    MockERC4626 internal secondVault;
    ERC4626Adapter internal first;
    ERC4626Adapter internal second;
    bytes32 internal id;
    address internal bob = makeAddr("bob");

    function setUp() public override {
        _startLocalChain();
        address rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        holder = new CoreCaller(Addresses.POOL_MANAGER, address(meta));

        vault = newVault(address(meta), Addresses.USDC, meta.governance(), 1 days, 2 days);
        VifiGovernance(meta.governance()).bindVault(address(vault));
        meta.setVault(address(vault));

        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        USDC.approve(address(vault), FLOAT);
        vault.deposit(FLOAT, lp);
        vm.stopPrank();

        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: 0.5e18,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(1_000)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
        fundUSDC(address(holder), 60_000e6);
        holder.expand(id, -int256(60_000e6), address(holder));

        firstVault = new MockERC4626(USDC, "first", "first");
        secondVault = new MockERC4626(USDC, "second", "second");
        first = _list(firstVault, 500_000e6);
        second = _list(secondVault, SECOND_DEPLOYED);
        meta.deployIdle(address(second), SECOND_DEPLOYED);
        // The core keeps its buffer floor idle, so the first venue takes every other idle dollar
        meta.deployIdle(address(first), deployableIdleOf(meta));

        // The second venue earns 1,000 USDC that no mark has booked yet
        MockUSDC(Addresses.USDC).mint(address(secondVault), SECOND_GAIN);
    }

    function _list(MockERC4626 venueVault, uint256 cap) internal returns (ERC4626Adapter adapter) {
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, address(venueVault));
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(cap, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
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

    /// @dev An FT holder exits for 22,500 USDC before any mark. The first venue is fully lent out, so the
    /// payout drains the second venue past its 22,000 watermark: the watermark goes to zero and the 500 of
    /// gain paid out with it waits in the core for the next mark. The idle buffer floor pays first, so the
    /// exit asks for it on top and the second venue is pulled for 22,500
    function _payOutPastTheWatermark() internal {
        vm.mockCallRevert(address(firstVault), abi.encodeWithSelector(IERC4626.withdraw.selector), "lent out");
        holder.contract_(id, int256(EXIT + USDC.balanceOf(address(meta))), address(holder));
        vm.clearMockedCalls();
        assertEq(meta.aycMarked(address(second)), 0, "fixture: the payout cleared the second venue's watermark");
    }

    /// @dev What a deposit of ASSETS mints and what a mint of SHARES costs, each from the same state
    function _real() internal returns (uint256 mintedShares, uint256 paidAssets) {
        fundUSDC(bob, 1_000_000e6);
        vm.startPrank(bob);
        USDC.approve(address(vault), type(uint256).max);
        uint256 snapshot = vm.snapshotState();
        mintedShares = vault.deposit(ASSETS, bob);
        vm.revertToState(snapshot);
        paidAssets = vault.mint(SHARES, bob);
        vm.revertToState(snapshot);
        vm.stopPrank();
    }

    function _log(uint256 quotedShares, uint256 mintedShares, uint256 quotedAssets, uint256 paidAssets) internal pure {
        console.log("previewDeposit(10,000 USDC), shares (wei)", quotedShares);
        console.log("deposit(10,000 USDC), shares (wei)       ", mintedShares);
        console.log("previewMint(10,000 shares), raw USDC     ", quotedAssets);
        console.log("mint(10,000 shares), raw USDC            ", paidAssets);
    }

    /// @dev The second venue still shows 500 over its watermark, and 500 more already left it with the payout.
    /// The deposit's own mark books the 500 that left whole and the 500 the venue shows at its rate over the base the
    /// payout left, and the previews count both whole: previewDeposit is no more than deposit and previewMint no
    /// less than mint, and both are strictly on the safe side while the shown part waits
    function test_previews_stayOnTheSafeSideAfterAPaidOutGain() public {
        _payOutPastTheWatermark();

        uint256 shown = second.valuationInUSDC() - meta.aycMarked(address(second));
        uint256 snapshot = vm.snapshotState();
        uint256 navBefore = vault.liveNav();
        keeper.markYield();
        uint256 booked = (vault.liveNav() - navBefore) / 1e12;
        vm.revertToState(snapshot);
        console.log("gain the venues show over their watermarks (raw USDC)", shown);
        console.log("gain the next mark books (raw USDC)                  ", booked);
        assertGt(booked, 400e6, "the mark books the gain that left the venue, which no venue shows");
        assertLt(booked, shown + 400e6, "and the part the venue still shows only at its rate");

        uint256 quotedShares = vault.previewDeposit(ASSETS);
        uint256 quotedAssets = vault.previewMint(SHARES);
        (uint256 mintedShares, uint256 paidAssets) = _real();
        _log(quotedShares, mintedShares, quotedAssets, paidAssets);

        assertLe(quotedShares, mintedShares, "previewDeposit is no more than deposit");
        assertGe(quotedAssets, paidAssets, "previewMint is no less than mint");
        assertLt(quotedShares, mintedShares, "the preview counts the shown gain whole, so it quotes fewer shares");
        assertGt(quotedAssets, paidAssets, "and a higher cost");
    }

    /// @dev The same payout, then the rest of the second venue goes out in a second exit and the empty venue is
    /// delisted before any mark. The gain paid out stays pending in the core after the venue is gone, and both
    /// previews still count it
    function test_previews_stayOnTheSafeSideAfterThePayingVenueIsDelisted() public {
        _payOutPastTheWatermark();

        vm.mockCallRevert(address(firstVault), abi.encodeWithSelector(IERC4626.withdraw.selector), "lent out");
        holder.contract_(id, int256(second.valuationInUSDC() + USDC.balanceOf(address(meta))), address(holder));
        vm.clearMockedCalls();
        assertEq(second.principal(), 0, "fixture: the second exit emptied the second venue");

        meta.delistAdapter(address(second));
        assertEq(meta.adapterCount(), 1, "fixture: only the first venue is listed");
        assertGt(meta.pendingGain(), 0, "the paid-out gain waits in the core after the delisting");

        uint256 quotedShares = vault.previewDeposit(ASSETS);
        uint256 quotedAssets = vault.previewMint(SHARES);
        (uint256 mintedShares, uint256 paidAssets) = _real();
        _log(quotedShares, mintedShares, quotedAssets, paidAssets);

        assertLe(quotedShares, mintedShares, "previewDeposit is no more than deposit");
        assertGe(quotedAssets, paidAssets, "previewMint is no less than mint");
        assertEq(quotedShares, mintedShares, "the previews count what the mark books");
        assertEq(quotedAssets, paidAssets, "the previews count what the mark books");
    }

    /// @dev CONTROL. The same payout, then a mark before the previews: nothing is left unmarked, and both
    /// previews stay on the side ERC-4626 allows
    function test_control_previewsHoldOnceTheMarkHasRun() public {
        _payOutPastTheWatermark();
        keeper.markYield();

        uint256 quotedShares = vault.previewDeposit(ASSETS);
        uint256 quotedAssets = vault.previewMint(SHARES);
        (uint256 mintedShares, uint256 paidAssets) = _real();
        _log(quotedShares, mintedShares, quotedAssets, paidAssets);

        assertLe(quotedShares, mintedShares, "previewDeposit is no more than deposit");
        assertGe(quotedAssets, paidAssets, "previewMint is no less than mint");
    }
}
