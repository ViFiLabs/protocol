// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Errors} from "src/utils/Errors.sol";
import {AdapterRegistryMock} from "test/utils/AdapterRegistryMock.sol";
import {ZeroAssetsRefusingVault} from "test/utils/AdversarialVaults.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

/// @notice The generic ERC-4626 AYC venue, against Morpho's Steakhouse Prime USDC on Base.
/// @dev WHY THIS VENUE EXISTS ALONGSIDE `SusdsAdapter`, AND WHY BOTH ARE KEPT. Sky's PSM3 is a
/// peg module rather than a curve, so its capacity is bare inventory rather than slippage:
/// measured at `FORK_BLOCK` it absorbs 1,072,325 USDC (its sUSDS balance) and returns 996,522
/// (its USDC balance), and a 1.8M deployment reverts `SUsds/insufficient-balance`. This vault
/// holds 448,532,188 USDC at the same block. `test_deposit_absorbsWhatPsm3Cannot` is the whole
/// reason for the change.
/// @dev THE TWO SUITES TEST DIFFERENT PROPERTIES ON PURPOSE. sUSDS accrues through an oracle
/// rate that is a pure function of time, so `vm.warp` moves it and `Ayc.t.sol` can drive the
/// yield path there. A lending vault accrues from borrower interest, which a fork cannot
/// advance -- measured, all three Morpho USDC vaults on Base show a `previewRedeem` delta of
/// exactly 0 over a 30-day warp after a deposit. So yield is proved on sUSDS and depth is
/// proved here, which is also the first real exercise of the multi-venue adapter shape.
contract ERC4626AdapterTest is ForkFixture {
    // Deliberately far above the 5 units a round trip actually costs, so the ceiling never
    // masks a real gain; `test_valuation_clampsAtTheCeiling` drives it directly instead.
    uint256 internal constant MAX_GAIN_BPS = 2_000;

    // What PSM3 refuses. Its sUSDS inventory caps deposits at 1,072,325 USDC.
    uint256 internal constant BEYOND_PSM3 = 1_800_000e6;

    // `ZeroAssetsRefusingVault` mints a million shares per raw USDC unit, and the seed deposit sets its supply
    uint256 internal constant SHARES_PER_RAW_UNIT = 1e6;
    uint256 internal constant SEED = 1_000e6;

    ERC4626Adapter internal adapter;
    address internal metaVifi = makeAddr("metaVifi");

    function setUp() public override {
        super.setUp();
        metaVifi = address(new AdapterRegistryMock(MAX_GAIN_BPS));
        adapter = new ERC4626Adapter(metaVifi, Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
    }

    function _deposit(uint256 amount) internal {
        fundUSDC(metaVifi, amount);
        vm.startPrank(metaVifi);
        IERC20(Addresses.USDC).approve(address(adapter), amount);
        adapter.deposit(amount);
        vm.stopPrank();
    }

    /// @notice THE POINT OF THIS VENUE: it takes a deployment Sky's PSM3 cannot.
    /// @dev Not a synthetic bound. PSM3 pays sUSDS out of its own balance, so a 1.8M deposit
    /// obliges it to send 1,624,770 sUSDS against the 967,666 it holds and it reverts
    /// `SUsds/insufficient-balance` -- an inventory shortfall, not slippage, because a peg
    /// module has no curve to absorb size.
    function test_deposit_absorbsWhatPsm3Cannot() public {
        _deposit(BEYOND_PSM3);
        assertApproxEqAbs(
            adapter.valuationInUSDC(), BEYOND_PSM3, 5, "the venue booked substantially the whole deployment"
        );
    }

    /// @dev The round trip a contraction actually drives: deploy, then draw an exact figure back.
    function test_withdrawExact_returnsTheAmountAsked() public {
        _deposit(BEYOND_PSM3);
        address to = makeAddr("payee");
        vm.prank(metaVifi);
        adapter.withdrawExact(500_000e6, to);
        assertEq(IERC20(Addresses.USDC).balanceOf(to), 500_000e6, "the payee got exactly what was asked");
    }

    /// @dev Rounding stays protocol-side across a full round trip, the same direction
    /// `SusdsAdapter` takes: the venue may keep a unit, it may never owe one.
    function test_roundTrip_costsAtMostAFewUnits() public {
        _deposit(BEYOND_PSM3);
        address to = makeAddr("payee");
        uint256 all = adapter.valuationInUSDC();
        vm.prank(metaVifi);
        adapter.withdrawExact(all, to);
        assertLe(IERC20(Addresses.USDC).balanceOf(to), BEYOND_PSM3, "the round trip never returns more than went in");
        assertApproxEqAbs(IERC20(Addresses.USDC).balanceOf(to), BEYOND_PSM3, 5, "and loses only rounding");
    }

    /// @dev `deposit` and `withdrawExact` are the core's alone -- the gate `BaseAYCAdapter`
    /// carries and the reason a venue cannot be drained by whoever finds it.
    function test_deposit_refusesANonCoreCaller() public {
        fundUSDC(address(this), 1_000e6);
        IERC20(Addresses.USDC).approve(address(adapter), 1_000e6);
        vm.expectRevert(Errors.AYCAdapter__NotMetaVifi.selector);
        adapter.deposit(1_000e6);
    }

    function test_withdrawExact_refusesANonCoreCaller() public {
        _deposit(1_000e6);
        vm.expectRevert(Errors.AYCAdapter__NotMetaVifi.selector);
        adapter.withdrawExact(1e6, address(this));
    }

    /// @dev The constructor's one real check. A vault settling in something other than USDC
    /// would leave every valuation wrong by an exchange rate nobody applied, and the venue is
    /// immutable after construction, so this is the only place to catch it.
    /// @dev DRIVEN WITH A MOCK, DELIBERATELY. The obvious real candidate is sUSDS -- a venue,
    /// on Base, whose asset is USDS -- but on Base sUSDS is a BRIDGED ERC-20 whose `asset()`
    /// reverts outright, so the constructor would fail on the external call and never reach
    /// the comparison. That test would have passed while proving nothing. This mock answers
    /// `asset()` honestly with a non-USDC address, which is the only way to reach the branch.
    function test_constructor_refusesAVaultThatIsNotUsdcDenominated() public {
        address wrong = address(new AssetStub(Addresses.CNGN));
        vm.expectRevert(
            abi.encodeWithSelector(Errors.ERC4626Adapter__AssetMismatch.selector, Addresses.USDC, Addresses.CNGN)
        );
        new ERC4626Adapter(metaVifi, Addresses.USDC, wrong);
    }

    /// @dev The plausibility ceiling `BaseAYCAdapter` applies over the tracked cost basis. The
    /// mark is balance-fed and must be, so anyone may donate shares to inflate it; the ceiling
    /// is what bounds that. Driven with a real donation rather than a mocked valuation.
    function test_valuation_clampsAtTheCeiling() public {
        ERC4626Adapter tight = new ERC4626Adapter(metaVifi, Addresses.USDC, Addresses.MORPHO_PRIME_USDC); // 1%
        AdapterRegistryMock(metaVifi).setGain(address(tight), 100);
        uint256 principal = 100_000e6;
        fundUSDC(metaVifi, principal);
        vm.startPrank(metaVifi);
        IERC20(Addresses.USDC).approve(address(tight), principal);
        tight.deposit(principal);
        vm.stopPrank();

        // A donor mints shares straight to the adapter -- the vector the ceiling exists for.
        address donor = makeAddr("donor");
        fundUSDC(donor, 900_000e6);
        vm.startPrank(donor);
        IERC20(Addresses.USDC).approve(Addresses.MORPHO_PRIME_USDC, 900_000e6);
        IERC4626(Addresses.MORPHO_PRIME_USDC).deposit(900_000e6, address(tight));
        vm.stopPrank();

        assertEq(tight.valuationInUSDC(), principal + principal / 100, "a 10x donation still marks at basis + 1%");
    }

    /// @dev Unoptimized, 1,000 runs took 5.43 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_withdrawExact_preservesUnmarkedYield(uint256 fractionSeed, uint256 yieldSeed) public {
        uint256 deposit = 100_000e6;
        _deposit(deposit);
        uint256 donation = deposit * bound(yieldSeed, 1, MAX_GAIN_BPS) / 10_000;
        fundUSDC(address(this), donation);
        IERC20(Addresses.USDC).approve(address(adapter.vault()), donation);
        adapter.vault().deposit(donation, address(adapter));
        uint256 payout = deposit * bound(fractionSeed, 0, 10_000) / 10_000;

        if (payout != 0) {
            vm.prank(metaVifi);
            adapter.withdrawExact(payout, metaVifi);
        }

        uint256 gross = adapter.vault().previewRedeem(adapter.vault().balanceOf(address(adapter)));
        assertEq(IERC20(Addresses.USDC).balanceOf(metaVifi), payout);
        assertApproxEqAbs(adapter.valuationInUSDC(), gross, 5);
        assertLe(payout + adapter.valuationInUSDC(), deposit + deposit * MAX_GAIN_BPS / 10_000);
    }

    function test_deposit_gas() public {
        fundUSDC(metaVifi, 100_000e6);
        vm.startPrank(metaVifi);
        IERC20(Addresses.USDC).approve(address(adapter), 100_000e6);
        adapter.deposit(100_000e6);
        vm.snapshotGasLastCall("ERC4626Adapter deposit");
        vm.stopPrank();
    }

    function test_withdrawExact_gas() public {
        _deposit(100_000e6);
        vm.prank(metaVifi);
        adapter.withdrawExact(99_000e6, metaVifi);
        vm.snapshotGasLastCall("ERC4626Adapter withdrawExact");
    }

    function test_bytecodeSize_isDeployable() public {
        uint256 size = address(adapter).code.length;
        assertLe(size, 24_576);
        vm.snapshotValue("ERC4626Adapter bytecode size", size);
    }

    /// @dev Synchronicity is about the settlement MECHANISM, and a 4626 withdraw settles in the calling
    /// transaction -- no queue, no epoch.
    function test_isSynchronous() public view {
        assertTrue(adapter.isSynchronous(), "a 4626 withdraw settles in the transaction that asks");
    }

    function test_priceUpdatedAt_isTheCurrentBlock() public view {
        assertEq(adapter.priceUpdatedAt(), block.timestamp);
    }

    /// @dev MEASURED QUIRK, PINNED SO IT IS NOT MISTAKEN FOR A BUG LATER. The default venue is
    /// Morpho Vaults V2, whose `maxWithdraw`/`maxRedeem` report 0 while `withdraw` succeeds --
    /// so `withdrawableNow()` reads 0 on a position that is fully withdrawable, and a caller
    /// must never gate on it. This asserts the contradiction directly: zero reported, and a
    /// real withdrawal in the same test.
    function test_withdrawableNow_readsZeroOnThisVaultDespiteBeingWithdrawable() public {
        _deposit(BEYOND_PSM3);
        assertEq(adapter.withdrawableNow(), 0, "Vaults V2 reports no withdrawable amount");
        vm.prank(metaVifi);
        adapter.withdrawExact(500_000e6, makeAddr("payee"));
        assertGt(adapter.valuationInUSDC(), 0, "yet the withdrawal succeeded, so the zero was not a liquidity bound");
    }

    /*  sweeping what a full pull left behind  */

    /// @dev The inverted Cyfrin #12 case on Morpho Steakhouse Prime: shares sent to the adapter lift its value past
    /// the ceiling, a full pull of the counted value clears the basis, and the sweep redeems every share left
    function test_sweep_paysTheValueAboveTheCeilingAfterAFullPull() public {
        _deposit(50_000e6);
        IERC4626 vault = adapter.vault();
        address donor = makeAddr("donor");
        fundUSDC(donor, 15_000e6);
        vm.startPrank(donor);
        IERC20(Addresses.USDC).approve(address(vault), 15_000e6);
        vault.deposit(15_000e6, address(adapter));
        vm.stopPrank();
        uint256 ceiling = adapter.principal() + adapter.principal() * MAX_GAIN_BPS / 10_000;
        assertEq(adapter.valuationInUSDC(), ceiling, "the venue reads at its ceiling");

        vm.prank(metaVifi);
        adapter.withdrawExact(ceiling, metaVifi);
        assertEq(adapter.principal(), 0, "a full pull at the ceiling clears the basis");
        uint256 left = vault.previewRedeem(vault.balanceOf(address(adapter)));
        assertApproxEqAbs(left, 5_000e6, 5, "and the excess over the ceiling stays in shares");
        assertEq(adapter.valuationInUSDC(), 0, "where the valuation cannot see it");

        uint256 coreBefore = IERC20(Addresses.USDC).balanceOf(metaVifi);
        vm.prank(metaVifi);
        uint256 paid = adapter.sweep(metaVifi);

        assertApproxEqAbs(paid, left, 1, "the sweep redeems the shares at the vault's price");
        assertEq(IERC20(Addresses.USDC).balanceOf(metaVifi) - coreBefore, paid);
        assertEq(vault.balanceOf(address(adapter)), 0, "no share is left");
        assertEq(adapter.principal(), 0, "the basis stays zero");
        assertEq(adapter.valuationInUSDC(), 0);
    }

    function test_sweep_sweepsASharesTransferMadeAfterTheAdapterWasEmptied() public {
        _deposit(10_000e6);
        uint256 all = adapter.valuationInUSDC();
        vm.prank(metaVifi);
        adapter.withdrawExact(all, metaVifi);
        assertEq(adapter.principal(), 0);

        IERC4626 vault = adapter.vault();
        fundUSDC(address(this), 1_000e6);
        IERC20(Addresses.USDC).approve(address(vault), 1_000e6);
        vault.deposit(1_000e6, address(adapter));

        vm.prank(metaVifi);
        uint256 paid = adapter.sweep(address(this));
        assertApproxEqAbs(paid, 1_000e6, 2);
        assertEq(IERC20(Addresses.USDC).balanceOf(address(this)), paid);
        assertEq(vault.balanceOf(address(adapter)), 0);
    }

    function test_sweep_paysZeroForAnEmptyAdapter() public {
        vm.prank(metaVifi);
        assertEq(adapter.sweep(address(this)), 0);
    }

    function test_sweep_revertsForAnyoneButTheCore() public {
        vm.expectRevert(Errors.AYCAdapter__NotMetaVifi.selector);
        adapter.sweep(address(this));
    }

    function test_sweep_revertsWhileTheBasisIsOpen() public {
        _deposit(1_000e6);
        vm.prank(metaVifi);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYCAdapter__SweepWithBasis.selector, 1_000e6));
        adapter.sweep(metaVifi);
    }

    /*  a vault that refuses a redemption paying zero assets  */

    /// @dev An adapter over a vault whose share unit is worth a millionth of a raw USDC and that refuses a
    /// zero-asset redemption. Another depositor's seed gives the vault a supply, and `shares` of it go to the adapter
    function _adapterHolding(uint256 shares)
        internal
        returns (ERC4626Adapter refusing, ZeroAssetsRefusingVault refusingVault)
    {
        refusingVault = new ZeroAssetsRefusingVault(IERC20(Addresses.USDC));
        refusing = new ERC4626Adapter(metaVifi, Addresses.USDC, address(refusingVault));
        address seeder = makeAddr("seeder");
        fundUSDC(seeder, SEED);
        vm.startPrank(seeder);
        IERC20(Addresses.USDC).approve(address(refusingVault), SEED);
        refusingVault.deposit(SEED, seeder);
        refusingVault.transfer(address(refusing), shares);
        vm.stopPrank();
    }

    function test_sweep_leavesABalanceWorthNoRawUnitInTheVault() public {
        (ERC4626Adapter refusing, ZeroAssetsRefusingVault refusingVault) = _adapterHolding(SHARES_PER_RAW_UNIT - 1);
        assertEq(refusingVault.previewRedeem(SHARES_PER_RAW_UNIT - 1), 0, "the balance is worth no raw unit");

        vm.expectCall(address(refusingVault), abi.encodeWithSelector(IERC4626.redeem.selector), 0);
        vm.prank(metaVifi);
        assertEq(refusing.sweep(metaVifi), 0, "the sweep pays nothing");
        assertEq(refusingVault.balanceOf(address(refusing)), SHARES_PER_RAW_UNIT - 1, "the balance stays in the vault");
    }

    function test_sweep_redeemsABalanceWorthOneRawUnitInFull() public {
        (ERC4626Adapter refusing, ZeroAssetsRefusingVault refusingVault) = _adapterHolding(SHARES_PER_RAW_UNIT);
        assertEq(refusingVault.previewRedeem(SHARES_PER_RAW_UNIT), 1, "the balance is worth one raw unit");

        vm.expectCall(address(refusingVault), abi.encodeWithSelector(IERC4626.redeem.selector), 1);
        vm.prank(metaVifi);
        assertEq(refusing.sweep(metaVifi), 1, "the sweep pays the raw unit");
        assertEq(refusingVault.balanceOf(address(refusing)), 0, "and no share is left");
    }

    /// @dev A balance worth a raw unit is redeemed, so a vault that cannot pay that redeem reverts the sweep and the
    /// shares stay with the adapter
    function test_sweep_revertsWhenTheVaultRefusesToRedeemABalanceWorthARawUnit() public {
        (ERC4626Adapter refusing, ZeroAssetsRefusingVault refusingVault) = _adapterHolding(SHARES_PER_RAW_UNIT);
        assertEq(refusingVault.previewRedeem(SHARES_PER_RAW_UNIT), 1, "the balance is worth one raw unit");
        vm.mockCallRevert(
            address(refusingVault),
            abi.encodeWithSelector(IERC4626.redeem.selector),
            abi.encodeWithSignature("Error(string)", "illiquid")
        );

        vm.prank(metaVifi);
        vm.expectRevert(bytes("illiquid"));
        refusing.sweep(metaVifi);
        assertEq(refusingVault.balanceOf(address(refusing)), SHARES_PER_RAW_UNIT, "the shares stay with the adapter");
    }

    /// @dev Below one raw unit the balance stays; from one raw unit up every share is redeemed, the remainder of a
    /// partial unit included
    function test_fuzz_sweep_redeemsInFullOrLeavesTheWholeBalance(uint256 shares) public {
        shares = bound(shares, 1, 5 * SHARES_PER_RAW_UNIT);
        (ERC4626Adapter refusing, ZeroAssetsRefusingVault refusingVault) = _adapterHolding(shares);
        uint256 worth = refusingVault.previewRedeem(shares);

        vm.prank(metaVifi);
        uint256 paid = refusing.sweep(metaVifi);

        if (worth == 0) {
            assertEq(paid, 0, "a balance worth no raw unit pays nothing");
            assertEq(refusingVault.balanceOf(address(refusing)), shares, "and stays whole");
        } else {
            assertEq(paid, worth, "a balance worth a raw unit pays its value");
            assertEq(refusingVault.balanceOf(address(refusing)), 0, "and is redeemed in full");
        }
    }
}

/// @notice A vault that answers `asset()` with something other than USDC. The one thing no
/// real Base venue could supply: a 4626 whose `asset()` both works and is wrong.
contract AssetStub {
    address public asset;

    constructor(address asset_) {
        asset = asset_;
    }
}
