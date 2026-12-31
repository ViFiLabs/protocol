// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Vault share pricing around a VARQ round trip on the pinned Base fork.
abstract contract ExitValueNavFixture is ForkFixture {
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SWAP_IN = 10_000e6;
    uint256 internal constant DEPOSIT_IN = 100_000e6;

    MetaVifi internal meta;
    VifiUSDC internal vault;
    TestSwapper internal router;
    address internal depositor = makeAddr("depositor");

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        vault = newVault(address(meta), Addresses.USDC, address(governance), 1 days, 2 days);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        ERC4626Adapter adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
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
        vault.setFees(25, 25, 0, 0);
    }

    function _createCurrency(string memory name, uint256 gamma) internal returns (bytes32) {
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
                gamma: gamma,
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

    function _shareValue(address holder) internal view returns (uint256) {
        return Math.mulDiv(vault.balanceOf(holder), vault.sharePrice(), 1e30);
    }
}

contract DepthEligibleEpochTest is ExitValueNavFixture {
    function test_depthWaitsForConfiguredFees() public {
        bytes32 id = _createCurrency("NGN", 0);
        meta.pushToHub(id, 1_000e6);
        vm.mockCall(
            address(vault),
            abi.encodeWithSelector(VifiUSDC.fees.selector),
            abi.encode(uint16(0), uint16(0), uint16(0), uint16(0))
        );
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DepthFeeFloor.selector, uint256(0), uint256(50)));
        keeper.addDepth(id, 1e6, 1, type(uint160).max);
    }

    function test_bothDepthDirectionsWaitForAnEligibleUnstruckEpoch() public {
        bytes32 id = _createCurrency("NGN", 0);
        meta.pushToHub(id, 1_000e6);

        uint256 shares = vault.balanceOf(lp) / 10;
        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        assertTrue(vault.eligibleUnstruckEpoch());

        vm.expectRevert(Errors.Core__DepthDuringEligibleEpoch.selector);
        keeper.addDepth(id, 1e6, 1, type(uint160).max);
        vm.expectRevert(Errors.Core__DepthDuringEligibleEpoch.selector);
        keeper.removeDepth(id, 1e18);

        vault.fulfillEpoch();
        assertFalse(vault.eligibleUnstruckEpoch());
        keeper.addDepth(id, 1e6, 1, type(uint160).max);
    }
}

contract DepthEligibleBacklogTest is ExitValueNavFixture {
    /// @dev Epoch 1 is priced but cannot be funded, so epoch 2 waits behind it. Epoch 2 is the next to be
    /// priced once epoch 1 closes, so depth waits for it as well and cannot move its price.
    function test_depthWaitsForALaterEligibleEpochBehindAnUnfundedOne() public {
        bytes32 id = _createCurrency("NGN", 0);
        meta.pushToHub(id, 80_000e6); // most of the float leaves, so epoch 1 cannot be funded in full

        uint256 shares = vault.balanceOf(lp) * 40 / 100;
        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible1,,,,) = vault.epochAt(1);
        vm.warp(eligible1);
        vault.fulfillEpoch();
        assertEq(vault.settlementEpochIndex(), 1, "epoch 1 is priced but not whole");
        assertFalse(vault.eligibleUnstruckEpoch(), "nothing else is queued yet");

        vm.prank(lp);
        vault.requestRedeem(1e18, lp, lp);
        assertEq(vault.openEpochIndex(), 2);
        (, uint64 eligible2,,,,) = vault.epochAt(2);
        assertFalse(vault.eligibleUnstruckEpoch(), "epoch 2 is queued but not yet eligible");

        vm.warp(eligible2);
        assertTrue(vault.eligibleUnstruckEpoch(), "epoch 2 is eligible and unpriced behind epoch 1");
        vm.expectRevert(Errors.Core__DepthDuringEligibleEpoch.selector);
        keeper.addDepth(id, 1e6, 1, type(uint160).max);
        vm.expectRevert(Errors.Core__DepthDuringEligibleEpoch.selector);
        keeper.removeDepth(id, 1e18);

        meta.pullFromHub(id, 70_000e6);
        vault.fund();
        assertEq(vault.settlementEpochIndex(), 2, "epoch 1 closed");
        assertTrue(vault.eligibleUnstruckEpoch());
        vault.fulfillEpoch();
        assertFalse(vault.eligibleUnstruckEpoch(), "priced, so depth may run");
    }

    /// @dev An eligible epoch with no requests has nothing to price, so it does not hold depth, and the
    /// guard looks past it to a queued one.
    function test_depthIgnoresAnEmptyEpochButNotAQueuedOneBehindIt() public {
        bytes32 id = _createCurrency("NGN", 0);
        meta.pushToHub(id, 1_000e6);

        (, uint64 eligible1,,,,) = vault.epochAt(1);
        vm.warp(eligible1);
        vault.rollOpenEpoch();
        assertEq(vault.openEpochIndex(), 2);
        assertFalse(vault.eligibleUnstruckEpoch(), "epoch 1 is empty");

        vm.prank(lp);
        vault.requestRedeem(1e18, lp, lp);
        (, uint64 eligible2,,,,) = vault.epochAt(2);
        vm.warp(eligible2);
        assertEq(vault.settlementEpochIndex(), 1, "epoch 1 is still the settlement epoch");
        assertTrue(vault.eligibleUnstruckEpoch(), "epoch 2 is queued behind the empty epoch 1");
        vm.expectRevert(Errors.Core__DepthDuringEligibleEpoch.selector);
        keeper.addDepth(id, 1e6, 1, type(uint160).max);
    }
}

contract ExitValueNavBracketTest is ExitValueNavFixture {
    function _depositBracket(uint256 gamma, bool acrossBlocks) internal {
        bytes32 id = _createCurrency("NGN", gamma);
        uint256 holderBefore = _shareValue(lp);
        fundUSDC(address(router), SWAP_IN);
        uint256 ftOut = router.expansion(id, SWAP_IN, address(router));
        if (acrossBlocks) {
            vm.roll(block.number + 1);
            vm.warp(block.timestamp + 12);
        }

        fundUSDC(depositor, DEPOSIT_IN);
        vm.startPrank(depositor);
        IERC20(Addresses.USDC).approve(address(vault), DEPOSIT_IN);
        uint256 shares = vault.deposit(DEPOSIT_IN, depositor);
        vm.stopPrank();
        if (acrossBlocks) {
            vm.roll(block.number + 1);
            vm.warp(block.timestamp + 12);
        }
        router.contraction(id, ftOut, address(router));

        assertGe(_shareValue(lp), holderBefore, "the resting holder lost value");
        uint256 exitProceeds = Math.mulDiv(Math.mulDiv(shares, vault.sharePrice(), 1e30), 9_975, 10_000);
        uint256 swapCost = SWAP_IN - IERC20(Addresses.USDC).balanceOf(address(router));
        assertLe(exitProceeds, DEPOSIT_IN + swapCost, "the combined bracket profits after fees");
    }

    function test_depositBracket_doesNotExtractFromVaultHolders() public {
        _depositBracket(0, false);
    }

    function test_depositBracket_threeBlocks() public {
        _depositBracket(0, true);
    }

    function test_depositBracket_gamma20Bps() public {
        _depositBracket(0.002e18, false);
    }

    function test_mintBracket_doesNotExtractFromVaultHolders() public {
        bytes32 id = _createCurrency("NGN", 0);
        uint256 holderBefore = _shareValue(lp);
        fundUSDC(address(router), SWAP_IN);
        uint256 ftOut = router.expansion(id, SWAP_IN, address(router));

        fundUSDC(depositor, 150_000e6);
        vm.startPrank(depositor);
        IERC20(Addresses.USDC).approve(address(vault), 150_000e6);
        uint256 shares = 100_000e18;
        uint256 assets = vault.mint(shares, depositor);
        vm.stopPrank();
        router.contraction(id, ftOut, address(router));

        assertGe(_shareValue(lp), holderBefore, "the resting holder lost value");
        uint256 exitProceeds = Math.mulDiv(Math.mulDiv(shares, vault.sharePrice(), 1e30), 9_975, 10_000);
        uint256 swapCost = SWAP_IN - IERC20(Addresses.USDC).balanceOf(address(router));
        assertLe(exitProceeds, assets + swapCost, "the mint bracket profits after fees");
    }
}

contract ExitValueNavSweepTest is ExitValueNavFixture {
    function _checkSwapSize(uint256 amount) internal {
        bytes32 id = _createCurrency("NGN", 0);
        uint256 navBefore = meta.nav();
        fundUSDC(address(router), amount);
        uint256 ftOut = router.expansion(id, amount, address(router));
        assertApproxEqAbs(meta.nav(), navBefore, 1e12, "the expansion moved exit-value NAV");
        router.contraction(id, ftOut, address(router));
        assertApproxEqAbs(meta.nav(), navBefore, 2e12, "the round trip moved exit-value NAV");
    }

    function test_swapSize10k() public {
        _checkSwapSize(10_000e6);
    }

    function test_swapSize50k() public {
        _checkSwapSize(50_000e6);
    }

    function test_swapSize100k() public {
        _checkSwapSize(100_000e6);
    }

    function test_swapSize300k() public {
        _checkSwapSize(300_000e6);
    }

    function test_swapSize1m() public {
        _checkSwapSize(1_000_000e6);
    }

    function test_twoCurrencies_bracketedTogether() public {
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), GENESIS_FLOAT);
        vault.deposit(GENESIS_FLOAT, lp);
        vm.stopPrank();
        bytes32 first = _createCurrency("NGN", 0);
        bytes32 second = _createCurrency("NGN2", 0);
        uint256 navBefore = meta.nav();
        fundUSDC(address(router), 300_000e6);
        uint256 firstFt = router.expansion(first, 100_000e6, address(router));
        uint256 secondFt = router.expansion(second, 200_000e6, address(router));
        assertApproxEqAbs(meta.nav(), navBefore, 2e12, "two expansions moved exit-value NAV");
        router.contraction(first, firstFt, address(router));
        router.contraction(second, secondFt, address(router));
        assertApproxEqAbs(meta.nav(), navBefore, 4e12, "two round trips moved exit-value NAV");
    }
}

contract ExitValueNavEpochTest is ExitValueNavFixture {
    uint256 internal constant VICTIM_DEPOSIT = 50_000e6;
    uint256 internal constant STRIKE_SWAP = 10_000e6;

    function _queue(uint256 gamma) internal returns (bytes32 id, uint256 honestObligation) {
        id = _createCurrency("NGN", gamma);
        address victim = makeAddr("victim");
        fundUSDC(victim, VICTIM_DEPOSIT);
        vm.startPrank(victim);
        IERC20(Addresses.USDC).approve(address(vault), VICTIM_DEPOSIT);
        uint256 shares = vault.deposit(VICTIM_DEPOSIT, victim);
        vault.requestRedeem(shares, victim, victim);
        vm.stopPrank();

        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        (,, uint256 batch,,,) = vault.epochAt(1);
        uint256 gross = Math.mulDiv(batch, vault.sharePrice(), 1e30);
        honestObligation = gross - Math.ceilDiv(gross * 25, 10_000);
    }

    function test_fulfillEpoch_swapBracketDoesNotUnderpayQueue() public {
        (bytes32 id, uint256 honestObligation) = _queue(0);
        uint256 restingPrice = vault.sharePrice();
        fundUSDC(address(router), STRIKE_SWAP);
        uint256 ftOut = router.expansion(id, STRIKE_SWAP, address(router));

        vault.fulfillEpoch();
        (,,, uint256 struckPrice, uint256 obligation,) = vault.epochAt(1);
        router.contraction(id, ftOut, address(router));

        assertApproxEqAbs(struckPrice, restingPrice, 1e12, "the strike moved the share price");
        assertApproxEqAbs(obligation, honestObligation, 2, "the bracket underpaid queued redeemers");
    }

    function test_fulfillEpoch_gamma20BpsDoesNotUnderpayQueue() public {
        (bytes32 id, uint256 honestObligation) = _queue(0.002e18);
        uint256 restingPrice = vault.sharePrice();
        fundUSDC(address(router), STRIKE_SWAP);
        uint256 ftOut = router.expansion(id, STRIKE_SWAP, address(router));

        vault.fulfillEpoch();
        (,,, uint256 struckPrice, uint256 obligation,) = vault.epochAt(1);
        router.contraction(id, ftOut, address(router));

        assertGe(struckPrice, restingPrice, "the fee-bearing bracket lowered the strike price");
        assertGe(obligation, honestObligation, "the fee-bearing bracket underpaid the queue");
    }

    function test_fulfillEpoch_threeBlockBracketDoesNotUnderpayQueue() public {
        (bytes32 id, uint256 honestObligation) = _queue(0);
        uint256 restingPrice = vault.sharePrice();
        fundUSDC(address(router), STRIKE_SWAP);
        uint256 ftOut = router.expansion(id, STRIKE_SWAP, address(router));
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + 12);
        vault.fulfillEpoch();
        (,,, uint256 struckPrice, uint256 obligation,) = vault.epochAt(1);
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + 12);
        router.contraction(id, ftOut, address(router));

        assertApproxEqAbs(struckPrice, restingPrice, 1e12, "the three-block strike moved the share price");
        assertApproxEqAbs(obligation, honestObligation, 2, "the three-block bracket underpaid the queue");
    }

    function test_depthOperationBracketCannotMoveAnEligibleEpochPrice() public {
        (bytes32 id, uint256 honestObligation) = _queue(0);
        meta.pushToHub(id, 50_000e6);
        vm.expectRevert(Errors.Core__DepthDuringEligibleEpoch.selector);
        keeper.addDepth(id, 10_000e6, 1, type(uint160).max);
        vault.fulfillEpoch();
        (,,,, uint256 obligation,) = vault.epochAt(1);
        assertApproxEqAbs(obligation, honestObligation, 2);
    }
}

contract TerminationPendingShareGateTest is ExitValueNavFixture {
    /// @dev A Guarantor withdrawal that takes theta under its floor shuts the gate, and the backfill that lifts
    /// it reopens the gate: the stretch below lasted no time, so no record is left on the clock
    function test_aGuarantorWithdrawalHoldsDepositUntilABackfillRestoresTheta() public {
        bytes32 id = _createCurrency("NGN", 0);
        (uint256 ftOut, uint256 fiatOut) = _withdrawIssuerShare(meta, id, 9_500);
        assertTrue(meta.terminationPending(), "the withdrawal drove theta below its floor");

        fundUSDC(depositor, DEPOSIT_IN);
        vm.startPrank(depositor);
        IERC20(Addresses.USDC).approve(address(vault), DEPOSIT_IN);
        vm.expectRevert(Errors.Vault__TerminationPending.selector);
        vault.deposit(DEPOSIT_IN, depositor);
        vm.stopPrank();

        _backfill(id, ftOut, fiatOut);
        assertFalse(meta.terminationPending(), "the backfill restores the gate");
    }

    /// @dev What used to shut the gate, a million dollars of fiat issued, moves no theta now: the gate stays open
    /// and a deposit lands, and a contraction changes nothing either
    function test_largeExpansionDoesNotHoldTheGate() public {
        bytes32 id = _createCurrency("NGN", 0);
        uint256 amount = 1_000_000e6;
        fundUSDC(address(router), amount);
        uint256 ftOut = router.expansion(id, amount, address(router));
        assertFalse(meta.terminationPending(), "the issued fiat moved no theta");

        fundUSDC(depositor, DEPOSIT_IN);
        vm.startPrank(depositor);
        IERC20(Addresses.USDC).approve(address(vault), DEPOSIT_IN);
        assertGt(vault.deposit(DEPOSIT_IN, depositor), 0, "a deposit lands");
        vm.stopPrank();

        router.contraction(id, ftOut, address(router));
        assertFalse(meta.terminationPending(), "and the reverse swap changes nothing");
    }

    /// @dev ERC-4626 limits report zero whenever a deposit or mint would revert, so the pending-termination
    /// gate closes `maxDeposit` and `maxMint` with it and the backfill reopens them.
    function test_maxDepositAndMaxMint_areZeroWhileTerminationIsPending() public {
        bytes32 id = _createCurrency("NGN", 0);
        assertFalse(meta.terminationPending());
        assertEq(vault.maxDeposit(depositor), type(uint256).max, "open before the gate trips");
        assertEq(vault.maxMint(depositor), type(uint256).max, "open before the gate trips");

        (uint256 ftOut, uint256 fiatOut) = _withdrawIssuerShare(meta, id, 9_500);
        assertTrue(meta.terminationPending(), "the withdrawal drove theta below its floor");
        assertEq(vault.maxDeposit(depositor), 0, "no deposit can land");
        assertEq(vault.maxMint(depositor), 0, "no mint can land");

        _backfill(id, ftOut, fiatOut);
        assertFalse(meta.terminationPending());
        assertEq(vault.maxDeposit(depositor), type(uint256).max, "reopened with the gate");
        assertEq(vault.maxMint(depositor), type(uint256).max, "reopened with the gate");
    }

    /// @dev The Issuer puts the withdrawn tokens back
    function _backfill(bytes32 id, uint256 ftAmount, uint256 fiatAmount) internal {
        DataTypes.Currency memory c = meta.currency(id);
        vm.startPrank(issuer);
        IERC20(address(c.ft)).approve(address(keeper), ftAmount);
        IERC20(c.rwaFiat).approve(address(keeper), fiatAmount);
        keeper.addLiquidity(id, ftAmount, fiatAmount, 1);
        vm.stopPrank();
    }

    function test_maxDepositAndMaxMint_areZeroWhileATerminationIsCosigned() public {
        bytes32 id = _createCurrency("NGN", 0);
        meta.cosignTermination(id);
        assertTrue(meta.terminationPending());
        assertEq(vault.maxDeposit(depositor), 0);
        assertEq(vault.maxMint(depositor), 0);
    }

    function test_cosignedTermination_blocksStrikeButLeavesVarqOpen() public {
        bytes32 id = _createCurrency("NGN", 0);
        uint256 shares = vault.balanceOf(lp) / 2;
        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);

        meta.cosignTermination(id);
        assertTrue(meta.terminationPending());
        fundUSDC(address(router), 10_000e6);
        uint256 ftOut = router.expansion(id, 10_000e6, address(router));
        router.contraction(id, ftOut, address(router));

        vm.expectRevert(Errors.Vault__TerminationPending.selector);
        vault.fulfillEpoch();

        keeper.declareTermination(id);
        assertFalse(meta.terminationPending());
        vault.fulfillEpoch();
        (,,, uint256 price,,) = vault.epochAt(1);
        assertGt(price, 0);
    }
}
