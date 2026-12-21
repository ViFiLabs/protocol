// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {Errors} from "src/utils/Errors.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {VifiUSDCFixture} from "test/vault/VifiUSDCFixture.sol";
import {MockMetaVifi} from "test/utils/MockMetaVifi.sol";

contract VifiUSDCAuditHandler is Test {
    VifiUSDC internal immutable i_vault;
    MockMetaVifi internal immutable i_metaVifi;
    MockUSDC internal immutable i_usdc;
    address internal immutable i_owner;

    constructor(VifiUSDC _vault, MockMetaVifi _metaVifi, MockUSDC _usdc, address _owner) {
        i_vault = _vault;
        i_metaVifi = _metaVifi;
        i_usdc = _usdc;
        i_owner = _owner;
        i_usdc.approve(address(i_vault), type(uint256).max);
    }

    function depositAndRedeem(uint256 deposit, uint16 entry, uint16 exitFee, bool useVaultController) external {
        deposit = bound(deposit, 2, 100e6);
        entry = uint16(bound(entry, 0, 100));
        exitFee = uint16(bound(exitFee, 0, 100));
        vm.prank(i_owner);
        i_vault.setFees(entry, exitFee, 0, 0);

        i_usdc.mint(address(this), deposit);
        uint256 feesBefore = i_metaVifi.purse();
        uint256 preview = i_vault.previewDeposit(deposit);
        uint256 shares = i_vault.deposit(deposit, address(this));
        assertEq(shares, preview);
        uint256 entryCharged = Math.ceilDiv(deposit * entry, 10_000);
        assertEq(i_metaVifi.purse() - feesBefore, entryCharged);

        _assertControllerRejected(shares, useVaultController ? address(i_vault) : address(0));
        uint64 epoch = i_vault.openEpochIndex();
        assertEq(i_vault.requestRedeem(shares, address(this), address(this)), epoch);
        (, uint64 eligible,,,,) = i_vault.epochAt(epoch);
        vm.warp(eligible);
        i_vault.fulfillEpoch();

        (,,, uint256 price, uint256 obligation, uint256 paid) = i_vault.epochAt(epoch);
        uint256 gross = Math.mulDiv(shares, price, 1e30);
        uint256 exitCharged = Math.ceilDiv(gross * exitFee, 10_000);
        assertEq(obligation, gross - exitCharged);
        assertEq(paid, obligation);
        assertEq(i_metaVifi.purse() - feesBefore, entryCharged + exitCharged);

        if (obligation == 0) i_vault.clearDust(address(this));
        else assertEq(i_vault.redeem(shares, address(this), address(this)), obligation);
    }

    function enablePerformanceFee(uint256 gain, uint16 fee) external {
        gain = bound(gain, 1, 10e6);
        fee = uint16(bound(fee, 1, 2_000));
        i_metaVifi.setUnmarkedGain(gain);
        uint256 feesBefore = i_metaVifi.purse();
        vm.prank(i_owner);
        i_vault.setFees(0, 0, 0, fee);
        assertEq(i_metaVifi.unmarkedGain(), 0);
        assertEq(i_metaVifi.purse(), feesBefore);
        vm.prank(i_owner);
        i_vault.setFees(0, 0, 0, 0);
        assertEq(i_metaVifi.purse(), feesBefore);
    }

    function _assertControllerRejected(uint256 shares, address controller) internal {
        uint64 open = i_vault.openEpochIndex();
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__InvalidController.selector, controller));
        i_vault.requestRedeem(shares, controller, address(this));
        assertEq(i_vault.balanceOf(address(this)), shares);
        assertEq(i_vault.openEpochIndex(), open);
        assertEq(i_vault.pendingRedeemRequest(open, controller), 0);
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract VifiUSDCAuditInvariantTest is VifiUSDCFixture {
    function setUp() public override {
        super.setUp();
        _deposit(alice, 100e6);
        targetContract(address(new VifiUSDCAuditHandler(vault, metaVifi, usdc, address(this))));
    }

    function invariant_leavesNoUnsettledClaimsOrUnmarkedGains() public view {
        assertEq(vault.outstandingObligationTotal(), 0);
        assertEq(vault.pendingManagerFees(), 0);
        assertEq(metaVifi.aResU(), 0);
        assertEq(metaVifi.unmarkedGain(), 0);
    }
}
