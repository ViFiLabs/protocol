// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {VifiUSDCFixture} from "test/vault/VifiUSDCFixture.sol";

/// @notice A year of dust redemption requests queued on one controller by a third party, each in its own epoch, ahead
/// of that controller's own request. Anyone may name any controller on a request and only the owner of the shares is
/// checked, so one share-wei per epoch costs the attacker nothing and leaves a fulfilled, unpayable request on the
/// victim's list. The tests record what the settlement and the victim's claim cost at that size, and bound it
/// @dev The epoch length is the shortest the vault admits, one day, so a year holds at most 365 epochs
contract VifiUSDCQueueStressTest is VifiUSDCFixture {
    uint64 internal constant DAY = 1 days;
    /// @dev The most epochs a year of one-day epochs holds
    uint256 internal constant DUST_EPOCHS = 365;
    /// @dev How many spent requests one `clearDust` call discharges
    uint256 internal constant DUST_PER_CLEAR = 32;
    /// @dev What the victim's own request asks for, of its deposit
    uint256 internal constant VICTIM_DEPOSIT = 10_000 * ONE_USDC;
    /// @dev A block of 30M gas, the mainnet limit, which one transaction must fit under
    uint256 internal constant BLOCK_GAS_LIMIT = 30_000_000;
    /// @dev What the calls cost at this size when measured, rounded up with headroom: a strike 249k, a clear of a full
    /// batch 2.03M
    uint256 internal constant STRIKE_GAS_BOUND = 400_000;
    uint256 internal constant CLEAR_GAS_BOUND = 2_500_000;
    uint256 internal constant CLAIM_AFTER_CLEAR_GAS_BOUND = 400_000;

    /// @dev The epoch the first dust request lands in: a request a day apart opens one epoch each from here
    uint64 internal firstEpoch;
    /// @dev The storage slot of the `claimHead` mapping, read once because each read of the layout file grows memory
    uint256 internal claimHeadSlot;

    function setUp() public override {
        super.setUp();
        vault.setEpochTiming(DAY, DAY);
        // The epoch open at setUp keeps the longer length it opened with. Past its cutoff, the next one opens at one day
        (uint64 cutoff,,,,,) = vault.epochAt(vault.openEpochIndex());
        vm.warp(cutoff);
        vault.rollOpenEpoch();
        _deposit(alice, VICTIM_DEPOSIT);
        _deposit(bob, VICTIM_DEPOSIT);
        firstEpoch = vault.openEpochIndex();
        string memory json = vm.readFile("out/VifiUSDC.sol/VifiUSDC.json");
        claimHeadSlot = vm.parseUint(vm.parseJsonString(json, ".storageLayout.storage[?(@.label=='claimHead')].slot"));
    }

    /// @dev Bob asks to redeem one share-wei with Alice as the controller, once a day for `count` days
    function _plantDust(uint256 count) internal {
        for (uint256 i = 0; i < count; i++) {
            vm.prank(bob);
            vault.requestRedeem(1, alice, bob);
            vm.warp(vm.getBlockTimestamp() + DAY);
        }
    }

    /// @dev Strikes every epoch up to `last`, each once it is eligible, and returns the most gas one strike used
    function _strikeThrough(uint64 last) internal returns (uint256 mostGas, uint256 strikes) {
        while (vault.settlementEpochIndex() <= last) {
            (, uint64 eligible,,,,) = vault.epochAt(vault.settlementEpochIndex());
            if (vm.getBlockTimestamp() < eligible) vm.warp(eligible);
            uint256 before = gasleft();
            vm.prank(keeper);
            vault.fulfillEpoch();
            uint256 used = before - gasleft();
            if (used > mostGas) mostGas = used;
            strikes++;
        }
    }

    /// @dev The cursor `claimHead[who]`, read from storage at the slot the compiler's layout gives the mapping
    function _claimHead(address who) internal view returns (uint256) {
        return uint256(vm.load(address(vault), keccak256(abi.encode(who, claimHeadSlot))));
    }

    /// @dev A year of dust ahead of a real request: the settlement still reaches the real epoch one strike per epoch,
    /// each strike costs the same as any other, and the victim's claim, which discharges every dust request ahead of
    /// it, stays far under the block gas limit and pays in full
    function test_queue_aYearOfDustEpochsAheadOfARealRequestStillSettlesAndPays() public {
        _plantDust(DUST_EPOCHS);
        uint256 shares = vault.balanceOf(alice) / 2;
        uint256 realEpoch = _request(alice, shares);
        assertEq(realEpoch, firstEpoch + DUST_EPOCHS, "the real request sits behind a year of epochs");

        uint256 firstStrike = vault.settlementEpochIndex();
        (uint256 mostStrikeGas, uint256 strikes) = _strikeThrough(uint64(realEpoch));
        assertEq(strikes, realEpoch - firstStrike + 1, "one strike per epoch, none skipped");
        emit log_named_uint("most gas of one strike", mostStrikeGas);
        assertLt(mostStrikeGas, STRIKE_GAS_BOUND, "a strike behind a year of dust costs no more than any other");

        (,, uint256 requested,, uint256 obligation, uint256 paid) = vault.epochAt(uint64(realEpoch));
        assertEq(requested, shares, "the real epoch holds only the real request");
        assertGt(obligation, 0, "the real epoch is priced");
        assertEq(paid, obligation, "and funded in full");

        uint256 claimable = vault.maxRedeem(alice);
        assertEq(claimable, shares, "the whole request is claimable");
        uint256 before = gasleft();
        vm.prank(alice);
        uint256 assets = vault.redeem(claimable, alice, alice);
        uint256 claimGas = before - gasleft();
        emit log_named_uint("gas of the claim behind a year of dust", claimGas);
        assertEq(assets, obligation, "the claim pays the epoch in full");
        assertLt(claimGas, BLOCK_GAS_LIMIT, "the claim fits under one block");
        assertEq(_claimHead(alice), DUST_EPOCHS, "the claim moved the cursor past every dust request");
    }

    /// @dev Anyone clears a year of spent dust in the stated number of calls, each within a fixed gas bound, and the
    /// victim's claim after it is as cheap as a claim with no dust at all
    function test_queue_clearDustFreesAYearOfDustInTwelveCalls() public {
        _plantDust(DUST_EPOCHS);
        uint256 shares = vault.balanceOf(alice) / 2;
        uint256 realEpoch = _request(alice, shares);
        _strikeThrough(uint64(realEpoch));

        uint256 calls;
        uint256 mostClearGas;
        while (_claimHead(alice) < DUST_EPOCHS) {
            uint256 head = _claimHead(alice);
            uint256 before = gasleft();
            vm.prank(carol);
            vault.clearDust(alice);
            uint256 used = before - gasleft();
            if (used > mostClearGas) mostClearGas = used;
            calls++;
            uint256 expected = head + DUST_PER_CLEAR < DUST_EPOCHS ? head + DUST_PER_CLEAR : DUST_EPOCHS;
            assertEq(_claimHead(alice), expected, "each call discharges a fixed batch");
        }
        emit log_named_uint("calls to clear a year of dust", calls);
        emit log_named_uint("most gas of one clear", mostClearGas);
        assertEq(calls, (DUST_EPOCHS + DUST_PER_CLEAR - 1) / DUST_PER_CLEAR, "twelve calls free a year of dust");
        assertLt(mostClearGas, CLEAR_GAS_BOUND, "a clear of a full batch costs what it measured");

        // The cursor stops at the real request, which clearDust leaves for its owner
        vm.prank(carol);
        vault.clearDust(alice);
        assertEq(_claimHead(alice), DUST_EPOCHS, "a further clear stops at the real request");

        uint256 claimShares = vault.maxRedeem(alice);
        uint256 before2 = gasleft();
        vm.prank(alice);
        uint256 assets = vault.redeem(claimShares, alice, alice);
        uint256 claimGas = before2 - gasleft();
        emit log_named_uint("gas of the claim after the clears", claimGas);
        assertGt(assets, 0, "the victim is paid");
        assertLt(claimGas, CLAIM_AFTER_CLEAR_GAS_BOUND, "a claim after the clears is as cheap as a claim with no dust");
    }

    /// @dev What the dust costs the attacker: one share-wei a day, which prices to no USDC, and which the victim's
    /// controller list keeps as a dead entry
    function test_queue_theDustIsWorthNothingToItsRecipient() public {
        uint256 bobBefore = vault.balanceOf(bob);
        _plantDust(DUST_EPOCHS);
        assertEq(bobBefore - vault.balanceOf(bob), DUST_EPOCHS, "the attacker spends one share-wei per epoch");
        uint256 realEpoch = _request(alice, vault.balanceOf(alice) / 2);
        _strikeThrough(uint64(realEpoch));
        for (uint64 epoch = firstEpoch; epoch < firstEpoch + DUST_EPOCHS; epoch++) {
            (,,,, uint256 obligation,) = vault.epochAt(epoch);
            assertEq(obligation, 0, "a share-wei prices to no USDC");
        }
        assertEq(vault.claimableRedeemRequest(1, alice), 0, "and is not claimable");
    }
}
