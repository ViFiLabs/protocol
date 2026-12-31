// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice The depth lock behind a short epoch: a settlement epoch that is priced but short of cash, with the cash
/// behind vpAMM depth, and one share wei queued in the next epoch. `removeDepth` is refused while that epoch is
/// eligible and unpriced, because `fulfillEpoch` prices only the settlement epoch and the depth guard reads every
/// eligible unpriced epoch. These tests pin the accepted state, not a fix: the lock, the Allocator's unwind when no
/// later epoch is queued, and the release by new money
/// @dev Base fork, real core, real vault, real keeper, launch fees 25/25 bps. The base contract takes the vault's
/// cooldown and epoch length from its subclasses
abstract contract DepthLockBase is ForkFixture {
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant DEPTH = 10_000e6;
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant ENTRY_FEE_BPS = 25;
    uint256 internal constant EXIT_FEE_BPS = 25;

    /// @dev The share of the vault's supply the holder queues in the first epoch, in percent
    uint256 internal constant QUEUED_PERCENT = 90;

    /// @dev What the griefing holder deposits before it queues one share wei, USDC 6 dp
    uint256 internal constant ONE_WEI_DEPOSIT = 1e6;

    MetaVifi internal meta;
    VifiUSDC internal vault;
    bytes32 internal id;
    uint256 internal rPooled;
    address internal griefer = makeAddr("griefer");
    address internal outsider = makeAddr("outsider");
    address internal saver = makeAddr("saver");

    function _cooldown() internal pure virtual returns (uint64);

    function _epochLength() internal pure virtual returns (uint64);

    function setUp() public virtual override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        vault = newVault(address(meta), Addresses.USDC, address(governance), _cooldown(), _epochLength());
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        ERC4626Adapter adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), GENESIS_FLOAT);
        vault.deposit(GENESIS_FLOAT, lp);
        vm.stopPrank();
        vault.setFees(uint16(ENTRY_FEE_BPS), uint16(EXIT_FEE_BPS), 0, 0);

        id = _createCurrency("NGN");
        // The Allocator's routine: float to the hub, the hub into depth. The hub ends empty
        meta.pushToHub(id, DEPTH);
        (rPooled,) = keeper.addDepth(id, DEPTH, 1, type(uint160).max);
    }

    function _createCurrency(string memory name) internal returns (bytes32) {
        address rateSource = _gateFor(name);
        ssAMMHook hook = _deployHookFor(SSAMM_A);
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: name,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: 0,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
    }

    /// @dev A holder queues 90% of the supply, which is more than the float the genesis and the depth call left.
    /// Epoch 1 is priced and only part funded; the rest of the cash sits behind the currency
    function _priceShortEpoch() internal {
        uint256 shares = vault.balanceOf(lp) * QUEUED_PERCENT / 100;
        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible1,,,,) = vault.epochAt(1);
        vm.warp(eligible1);
        vault.fulfillEpoch();

        (,,,, uint256 obligation, uint256 paid) = vault.epochAt(1);
        assertEq(vault.settlementEpochIndex(), 1, "epoch 1 is priced but not whole");
        assertLt(paid, obligation, "the float cannot fund epoch 1");
        assertEq(meta.currency(id).hU, 0, "the hub was emptied into depth");
        assertFalse(vault.eligibleUnstruckEpoch(), "nothing else is queued yet");
    }

    /// @dev Any holder: one raw USDC buys shares, one share wei is queued in the next epoch
    function _queueOneWeiLater() internal {
        fundUSDC(griefer, ONE_WEI_DEPOSIT);
        vm.startPrank(griefer);
        IERC20(Addresses.USDC).approve(address(vault), ONE_WEI_DEPOSIT);
        vault.deposit(ONE_WEI_DEPOSIT, griefer);
        vault.requestRedeem(1, griefer, griefer);
        vm.stopPrank();
        assertEq(vault.openEpochIndex(), 2, "the wei is queued in epoch 2");
    }
}

/// @notice The lock at the timing of the claim's proof of concept, a one-day cooldown and a two-day epoch
contract DepthLockTest is DepthLockBase {
    function _cooldown() internal pure override returns (uint64) {
        return 1 days;
    }

    function _epochLength() internal pure override returns (uint64) {
        return 2 days;
    }

    /// @dev A later one-wei request keeps `removeDepth` refused while the settlement epoch is short, and no door
    /// but a deposit funds that epoch
    function test_depthLock_aLaterOneWeiRequestHoldsDepthWhileTheSettlementEpochIsShort() public {
        _priceShortEpoch();

        // The depth call that parked the cash set a seven-day cooldown, which outlasts the strike
        uint256 nextAt = meta.depthNextAt();
        assertGt(nextAt, vm.getBlockTimestamp(), "the depth cooldown outlasts the strike");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DepthCooldown.selector, nextAt));
        keeper.removeDepth(id, rPooled / 2);

        _queueOneWeiLater();
        (, uint64 eligible2,,,,) = vault.epochAt(2);
        assertLe(eligible2, nextAt, "epoch 2 turns eligible before the cooldown ends");

        vm.warp(nextAt);
        assertTrue(vault.eligibleUnstruckEpoch(), "epoch 2 is eligible and unpriced behind epoch 1");
        vm.expectRevert(Errors.Core__DepthDuringEligibleEpoch.selector);
        keeper.removeDepth(id, rPooled / 2);

        // Every door that needs no new money leaves epoch 1 short
        (,,,, uint256 obligation, uint256 paidBefore) = vault.epochAt(1);
        vault.fund();
        (,,,,, uint256 paidAfterFund) = vault.epochAt(1);
        assertEq(paidAfterFund, paidBefore, "fund found no new cash");

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__PullExceedsHub.selector, uint256(1), uint256(0)));
        meta.pullFromHub(id, 1);

        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__AlreadyFulfilled.selector, uint64(1)));
        vault.fulfillEpoch();

        vm.expectPartialRevert(Errors.Core__ForcedRealizationNotRequired.selector);
        vm.prank(outsider);
        keeper.realizeForLoss();

        // The permissionless headroom door, used to the full where it has anything to give
        vm.prank(outsider);
        try meta.convertExcessHeadroom(id) returns (uint256 excess) {
            meta.pullFromHub(id, excess);
            vault.fund();
        } catch {}
        assertEq(vault.settlementEpochIndex(), 1, "a door without new money funded epoch 1");
        (,,,,, uint256 paidAfterDoors) = vault.epochAt(1);
        assertLt(paidAfterDoors, obligation, "epoch 1 is still short");

        // Time alone does not end it
        vm.warp(nextAt + 28 days);
        vault.fund();
        assertEq(vault.settlementEpochIndex(), 1, "time alone funded epoch 1");
        assertTrue(vault.eligibleUnstruckEpoch(), "epoch 2 still holds depth");
        vm.expectRevert(Errors.Core__DepthDuringEligibleEpoch.selector);
        keeper.removeDepth(id, rPooled / 2);
    }

    /// @dev Control: the same short epoch, the same moment, no later request. The Allocator unwinds depth and the
    /// cash reaches the short epoch, which is the path the later wei closes
    function test_depthLock_removeDepthFundsTheShortEpochWithNoLaterRequest() public {
        _priceShortEpoch();
        vm.warp(meta.depthNextAt());
        assertFalse(vault.eligibleUnstruckEpoch(), "with no later request nothing holds depth");

        (,,,,, uint256 paidBefore) = vault.epochAt(1);
        (, uint256 usdcToHub) = keeper.removeDepth(id, rPooled / 2);
        assertGt(usdcToHub, 0, "the removal returned cash to the hub");
        meta.pullFromHub(id, usdcToHub);
        vault.fund();
        (,,,,, uint256 paidAfter) = vault.epochAt(1);
        assertGt(paidAfter, paidBefore, "the unwound depth reached the short epoch");
    }

    /// @dev New money releases the lock: a deposit funds epoch 1, epoch 2 is then priced and depth runs again
    function test_depthLock_aFreshDepositReleasesTheLock() public {
        _priceShortEpoch();
        _queueOneWeiLater();
        vm.warp(meta.depthNextAt());
        assertTrue(vault.eligibleUnstruckEpoch(), "epoch 2 holds depth");

        (,,,, uint256 obligation, uint256 paid) = vault.epochAt(1);
        uint256 need = obligation - paid;
        fundUSDC(saver, need);
        vm.startPrank(saver);
        IERC20(Addresses.USDC).approve(address(vault), need);
        vault.deposit(need, saver);
        vm.stopPrank();
        assertEq(vault.settlementEpochIndex(), 2, "the deposit funded epoch 1");

        vault.fulfillEpoch();
        assertFalse(vault.eligibleUnstruckEpoch(), "epoch 2 is priced");
        (, uint256 usdcToHub) = keeper.removeDepth(id, rPooled / 2);
        assertGt(usdcToHub, 0, "depth runs again once new money funded the queue");
    }
}

/// @notice The same short epoch at the launch timing, a seven-day cooldown and a fourteen-day epoch: the Allocator
/// has the whole window between the short epoch's eligibility and the next epoch's
contract DepthLockLaunchTimingTest is DepthLockBase {
    function _cooldown() internal pure override returns (uint64) {
        return 7 days;
    }

    function _epochLength() internal pure override returns (uint64) {
        return 14 days;
    }

    /// @dev With one wei queued in the next epoch, `removeDepth` works from the short epoch's eligibility until
    /// the next epoch's, one epoch length later, and the lock holds from then on
    function test_depthLock_launchTimingLeavesTheAllocatorTheWholeWindow() public {
        // A long warp must not read as a stale rate
        vm.mockCall(_gateFor("NGN"), abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
        _priceShortEpoch();
        _queueOneWeiLater();

        (, uint64 eligible1,,,,) = vault.epochAt(1);
        (, uint64 eligible2,,,,) = vault.epochAt(2);
        assertEq(eligible2 - eligible1, _epochLength(), "the window is one epoch length wide");
        assertLe(meta.depthNextAt(), vm.getBlockTimestamp(), "the depth cooldown is clear at the strike");
        assertFalse(vault.eligibleUnstruckEpoch(), "epoch 2 is not eligible yet");

        (,,,,, uint256 paidBefore) = vault.epochAt(1);
        (, uint256 usdcToHub) = keeper.removeDepth(id, rPooled / 2);
        assertGt(usdcToHub, 0, "the removal returned cash to the hub inside the window");
        meta.pullFromHub(id, usdcToHub);
        vault.fund();
        (,,,,, uint256 paidAfter) = vault.epochAt(1);
        assertGt(paidAfter, paidBefore, "the unwound depth reached the short epoch");

        vm.warp(eligible2);
        assertTrue(vault.eligibleUnstruckEpoch(), "epoch 2 is eligible and unpriced");
        assertLe(meta.depthNextAt(), vm.getBlockTimestamp(), "the depth cooldown is clear, so the lock is the guard");
        vm.expectRevert(Errors.Core__DepthDuringEligibleEpoch.selector);
        keeper.removeDepth(id, rPooled / 4);
    }
}
