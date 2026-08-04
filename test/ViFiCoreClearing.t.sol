// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test, stdError} from "@forge-std/Test.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {LockHarness, ClearingRouter, ReentrantToken, MaliciousRouter} from "test/utils/LockHarness.sol";
import {MockToken, FeeOnTransferToken, RevertingToken} from "test/utils/TokenMocks.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Suite for the spec 2.1 clearing verbs: external tokens clear
/// against real balances (sync/settle/take, native decimals), vFiat clears as
/// a 6909 claim (burn/mint, 18d) under the spec 6.3 authorization surface.
/// Every session runs through the real router; the harness door stands in for
/// the #30+ primitives that will open deltas in production.
contract ViFiCoreClearingTest is Test {
    LockHarness internal core;
    ClearingRouter internal router;
    MockToken internal usdc;

    address internal constant ALICE = address(0x0A11CE);
    address internal constant PROXY = address(0x9209);

    /// @dev Never handed to `seedCurrency`, so the registration sentinel is zero.
    bytes32 internal constant UNREGISTERED_CCY = bytes32((uint256(9) << 160) | uint256(0xdead));
    /// @dev A registered id that is also address-shaped: the case a key-shape
    /// classifier gets wrong and a registration lookup gets right.
    bytes32 internal constant ADDRESS_SHAPED_CCY = bytes32(uint256(uint160(address(0xBEEF))));

    /// @dev A versioned vFiat id: high bits set, disjoint from every address key.
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));

    function setUp() public {
        usdc = new MockToken("USD Coin", "USDC", 6);
        core = new LockHarness(address(usdc));
        router = new ClearingRouter(core);
        usdc.mint(address(router), 1_000_000e6);
        core.seedCurrency(CCY, PROXY);
    }

    function _id(bytes32 ccy) internal pure returns (uint256) {
        return uint256(ccy);
    }

    /// @dev Clearing verbs are the closing half of a wider lifecycle
    /// operation. These helpers supply the supply, reserve, and escrow effects
    /// that the omitted opening half would have made.
    function _mintClaim(address to, uint256 amount) internal {
        uint256 postWF = core.wFOf(CCY) + amount;
        core.seedClearingCheckpoint(CCY, postWF, postWF, 0);
        router.mintClaim(CCY, to, amount);
    }

    function _burnClaim(address from, uint256 amount) internal {
        uint256 currentWF = core.wFOf(CCY);
        uint256 postWF = currentWF - amount;
        core.seedClearingCheckpoint(CCY, currentWF, currentWF + postWF, currentWF);
        router.burnClaim(CCY, from, amount);
    }

    function _mixedPlan(uint256 tokenAmt, uint256 fiatAmt, address to) internal {
        uint256 postWF = core.wFOf(CCY) + fiatAmt;
        core.seedClearingCheckpoint(CCY, postWF, postWF, 0);
        router.mixedPlan(usdc, tokenAmt, CCY, fiatAmt, to);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             the external leg ( sync / settle )             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The v4-verbatim exemption: sync writes only the transient snapshot,
    /// so it is callable outside a session and dies with the transaction.
    function test_sync_isUngatedOutsideSession() public {
        core.sync(Currency.wrap(address(usdc)));
    }

    /// @dev The happy inbound path: debt opened, synced, paid, settled; the
    /// session closes with the counter at zero and the tokens escrowed.
    function test_settle_paysBalanceDiff() public {
        router.settleIn(usdc, 100e6, 100e6);
        assertEq(router.recordedPaid(), 100e6, "credited the balance diff");
        assertEq(usdc.balanceOf(address(core)), 100e6, "tokens escrowed");
        assertEq(core.deltaCount(), 0, "settled at close");
        assertFalse(core.isUnlocked(), "session closed");
    }

    /// @dev No synced token: v4 would fall through to native settling, which
    /// does not exist here - the verb must revert, not credit.
    function test_settle_revertsWithoutSync() public {
        vm.expectRevert(Errors.VFC__TokenNotSynced.selector);
        router.settleNoSync(usdc, 100e6);
    }

    /// @dev Underpayment leaves the debt open: settle credits only what
    /// arrived and the close-assert rejects the session.
    function test_settle_underpaymentDiesAtClose() public {
        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        router.settleIn(usdc, 100e6, 99e6);
    }

    /// @dev The adversarial token boundary: a fee-on-transfer token credits
    /// what the core measured, never what the sender claims to have sent.
    function test_settle_feeOnTransferCreditsReceivedNotSent() public {
        FeeOnTransferToken feeToken = new FeeOnTransferToken(100); // 1%
        feeToken.mint(address(router), 100e18);
        router.settleIn(feeToken, 99e18, 100e18); // pays 100, arrives 99
        assertEq(router.recordedPaid(), 99e18, "credited what arrived");
        assertEq(feeToken.balanceOf(address(core)), 99e18);
    }

    /// @dev The gate restated (spec 5.1): the verb is the session boundary,
    /// because _accountDelta beneath it is ungated internal machinery.
    function test_settle_revertsOutsideSession() public {
        vm.expectRevert(Errors.VFC__CoreLocked.selector);
        core.settle();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                the external leg ( take )                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The outbound path: a credit taken out to a third party.
    function test_take_paysOut() public {
        usdc.mint(address(core), 500e6);
        router.takeOut(usdc, ALICE, 200e6);
        assertEq(usdc.balanceOf(ALICE), 200e6, "recipient paid");
        assertEq(usdc.balanceOf(address(core)), 300e6, "escrow reduced");
        assertFalse(core.isUnlocked(), "session closed");
    }

    function test_take_revertsOutsideSession() public {
        vm.expectRevert(Errors.VFC__CoreLocked.selector);
        core.take(Currency.wrap(address(usdc)), ALICE, 1);
    }

    /// @dev The reverting-transfer boundary: the failure bubbles instead of
    /// stranding a booked debit behind a silent no-op.
    function test_take_revertingTokenBubbles() public {
        RevertingToken bad = new RevertingToken();
        bad.mint(address(core), 10e18);
        vm.expectRevert();
        router.takeOut(bad, ALICE, 1e18);
    }

    /// @dev The natspec claim on take, asserted: the debit books before the
    /// transfer (FRE-PI), so a reentrant callback reading mid-transfer sees
    /// the credit already consumed - zero, not +amount.
    function test_take_reentrantObserverSeesReducedDelta() public {
        ReentrantToken spy = new ReentrantToken(core);
        spy.mint(address(core), 10e18);
        spy.setObserved(address(router));
        router.takeOut(spy, ALICE, 1e18);
        assertEq(spy.observedDelta(), 0, "debit booked before the interaction");
        assertEq(spy.balanceOf(ALICE), 1e18, "payout still lands");
    }

    /// @dev The abuse case: a reentrant second take succeeds in the moment
    /// (the session is open, the gate passes) but books an unbacked negative
    /// delta on the token's own account, and the close-assert unwinds the
    /// entire transaction - stolen transfer included. Flash accounting does
    /// not block reentrancy; it makes reentrancy unable to survive the close.
    function test_take_reentrantDoubleTakeDiesAtClose() public {
        ReentrantToken thief = new ReentrantToken(core);
        thief.mint(address(core), 10e18);
        thief.setAttack(true);
        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        router.takeOut(thief, ALICE, 1e18);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*               the vFiat leg ( mint / burn )                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Mint realizes the credit as a claim and books the holdings pair:
    /// wF (aggregate, the verb) and wTknF (leaf, the 6909 override) move in
    /// lockstep - the I9 identity asserted at the close.
    function test_mint_realizesCreditAndBooksHoldings() public {
        _mintClaim(ALICE, 5e18);
        assertEq(core.balanceOf(ALICE, _id(CCY)), 5e18, "claim minted");
        assertEq(core.wFOf(CCY), 5e18, "wF aggregate booked");
        assertEq(core.wTknFOf(CCY), 5e18, "wTknF leaf mirrored");
        assertEq(core.deltaCount(), 0, "credit consumed");
    }

    /// @dev The per-write touch (ruled on #27): the verb registers its own
    /// currency because no entry point can enumerate a session's currencies
    /// upfront. Observable only mid-session - the close clears the set.
    function test_mint_touchesItsCurrency() public {
        _mintClaim(ALICE, 1e18);
        assertEq(router.recordedTouched(), 1, "the verb touched its currency");
        assertEq(core.touchedCount(), 0, "set cleared at close");
    }

    function test_mint_revertsOutsideSession() public {
        vm.expectRevert(Errors.VFC__CoreLocked.selector);
        core.mint(CCY, ALICE, 1);
    }

    /// @dev Burn from the router's own balance needs no approval: from is
    /// msg.sender inside the core.
    function test_burn_dischargesDebtFromSelf() public {
        _mintClaim(address(router), 7e18);
        _burnClaim(address(router), 7e18);
        assertEq(core.balanceOf(address(router), _id(CCY)), 0, "claim burned");
        assertEq(core.wFOf(CCY), 0, "wF unwound");
        assertEq(core.wTknFOf(CCY), 0, "wTknF unwound");
    }

    /// @dev The operator arm of the spec 6.3 authorization surface.
    function test_burn_underOperatorApproval() public {
        _mintClaim(ALICE, 3e18);
        vm.prank(ALICE);
        core.setOperator(address(router), true);
        _burnClaim(ALICE, 3e18);
        assertEq(core.balanceOf(ALICE, _id(CCY)), 0, "burned under operator");
    }

    /// @dev The allowance arm: a finite allowance is spent by the burn.
    function test_burn_underAllowanceSpendsIt() public {
        _mintClaim(ALICE, 3e18);
        vm.prank(ALICE);
        core.approve(address(router), _id(CCY), 3e18);
        _burnClaim(ALICE, 2e18);
        assertEq(core.balanceOf(ALICE, _id(CCY)), 1e18, "partial burn");
        assertEq(core.allowance(ALICE, address(router), _id(CCY)), 1e18, "allowance spent");
    }

    /// @dev vFiat cannot move without authorization: no allowance, no
    /// operator, no burn (v4's 6909 rejects via checked allowance math).
    function test_burn_unauthorizedReverts() public {
        _mintClaim(ALICE, 3e18);
        core.seedClearingCheckpoint(CCY, 3e18, 3e18, 3e18);
        vm.expectRevert(stdError.arithmeticError);
        router.burnClaim(CCY, ALICE, 3e18);
    }

    function test_burn_revertsOutsideSession() public {
        vm.expectRevert(Errors.VFC__CoreLocked.selector);
        core.burn(CCY, ALICE, 1);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             the mixed plan ( dispatch shape )              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The expansion shape: one session owing USDC and owed vFiat, each
    /// key cleared by its own verb - the SETTLE_ALL/TAKE_ALL dispatch the
    /// router (#31) will encode, exercised harness-side.
    function test_mixedPlan_eachKeyClearsWithItsOwnVerb() public {
        _mixedPlan(100e6, 5e18, ALICE);
        assertEq(router.recordedPaid(), 100e6, "external leg settled");
        assertEq(usdc.balanceOf(address(core)), 100e6, "USDC escrowed");
        assertEq(core.balanceOf(ALICE, _id(CCY)), 5e18, "vFiat leg minted");
        assertEq(core.wFOf(CCY), 5e18, "holdings booked");
        assertEq(core.deltaCount(), 0, "both keys settled");
        assertFalse(core.isUnlocked(), "one checkpoint out");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*            the adversarial router ( the open door )        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `unlock` is permissionless, so the router is untrusted by design:
    /// these prove the core needs no allowlist, because every attack either
    /// hits a door gate or dies at the settled close.

    /// @dev Re-entering the plan door from inside its own callback: sessions
    /// do not nest (spec 5.1).
    function test_maliciousRouter_nestedUnlockReverts() public {
        MaliciousRouter bad = new MaliciousRouter(core);
        vm.expectRevert(Errors.VFC__AlreadyUnlocked.selector);
        bad.attackNestedUnlock();
    }

    /// @dev The other half of mutual exclusion: the direct door refuses to
    /// open while a plan holds the lock, so no entry escapes the checkpoint.
    function test_maliciousRouter_directDoorMidSessionReverts() public {
        MaliciousRouter bad = new MaliciousRouter(core);
        vm.expectRevert(Errors.VFC__AlreadyUnlocked.selector);
        bad.attackDirectDoorMidSession();
    }

    /// @dev The headline case: a hostile router takes real tokens it never
    /// earned. The transfer succeeds in the moment - and the close-assert
    /// unwinds the whole transaction, because the debit it booked against
    /// itself has nothing behind it. No allowlist required.
    function test_maliciousRouter_takeWithoutCreditDiesAtClose() public {
        MaliciousRouter bad = new MaliciousRouter(core);
        usdc.mint(address(core), 1_000e6);
        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        bad.attackTakeWithoutCredit(usdc, ALICE, 1_000e6);
        assertEq(usdc.balanceOf(ALICE), 0, "nothing left the core");
        assertEq(usdc.balanceOf(address(core)), 1_000e6, "escrow intact");
    }

    /// @dev The same defense on the claim side: vFiat cannot be printed, and
    /// the holdings it transiently booked unwind with the revert.
    function test_maliciousRouter_mintWithoutCreditDiesAtClose() public {
        MaliciousRouter bad = new MaliciousRouter(core);
        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        bad.attackMintWithoutCredit(CCY, ALICE, 5e18);
        assertEq(core.balanceOf(ALICE, _id(CCY)), 0, "no claim minted");
        assertEq(core.wFOf(CCY), 0, "wF unwound");
    }

    /// @dev Replay on the inbound leg: one payment, two settles. The sync
    /// snapshot is consumed by the first, so the second finds nothing to diff
    /// and reverts rather than crediting the payment twice.
    function test_maliciousRouter_doubleSettleReverts() public {
        MaliciousRouter bad = new MaliciousRouter(core);
        usdc.mint(address(bad), 100e6);
        vm.expectRevert(Errors.VFC__TokenNotSynced.selector);
        bad.attackDoubleSettle(usdc, 100e6);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           fuzz                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Any bounded amount settles in and leaves the counter at zero.
    function test_fuzz_settle_roundTripsAnyAmount(uint256 amount) public {
        amount = bound(amount, 1, 1e30);
        usdc.mint(address(router), amount);
        router.settleIn(usdc, amount, amount);
        assertEq(router.recordedPaid(), amount);
        assertEq(core.deltaCount(), 0);
    }

    /// @dev Mint-then-burn is value-neutral: claims, wF, and wTknF all return
    /// to zero, and vFiat supply moved only under authorization (self-burn).
    function test_fuzz_mintBurn_roundTripIsNeutral(uint256 amount) public {
        amount = bound(amount, 1, 1e30);
        _mintClaim(address(router), amount);
        _burnClaim(address(router), amount);
        assertEq(core.balanceOf(address(router), _id(CCY)), 0);
        assertEq(core.wFOf(CCY), 0);
        assertEq(core.wTknFOf(CCY), 0);
    }

    /// @dev The mixed plan over arbitrary bounded legs: both classes clear in
    /// one session for any amounts.
    function test_fuzz_mixedPlan_bothClassesClear(uint256 tokenAmt, uint256 fiatAmt) public {
        tokenAmt = bound(tokenAmt, 1, 1e30);
        fiatAmt = bound(fiatAmt, 1, 1e30);
        usdc.mint(address(router), tokenAmt);
        _mixedPlan(tokenAmt, fiatAmt, ALICE);
        assertEq(core.balanceOf(ALICE, _id(CCY)), fiatAmt);
        assertEq(core.deltaCount(), 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            gas                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_settle_gas() public {
        router.settleIn(usdc, 100e6, 100e6);
        vm.snapshotGasLastCall("settle session (sync, pay, settle)");
    }

    function test_take_gas() public {
        usdc.mint(address(core), 500e6);
        router.takeOut(usdc, ALICE, 200e6);
        vm.snapshotGasLastCall("take session (credit, take)");
    }

    function test_mint_gas() public {
        _mintClaim(ALICE, 5e18);
        vm.snapshotGasLastCall("mint session (credit, mint claim)");
    }

    function test_burn_gas() public {
        _mintClaim(address(router), 5e18);
        _burnClaim(address(router), 5e18);
        vm.snapshotGasLastCall("burn session (debt, burn claim)");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    the asset-class wall                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev An unregistered id has no VFE, so booking wF against it would write
    /// a ledger that does not exist. Registration is the sentinel.
    function test_mint_revertsForUnregisteredId() public {
        vm.expectRevert(Errors.VFC__NotVFiat.selector);
        router.mintClaim(UNREGISTERED_CCY, ALICE, 1e18);
    }

    function test_burn_revertsForUnregisteredId() public {
        vm.expectRevert(Errors.VFC__NotVFiat.selector);
        router.burnClaim(UNREGISTERED_CCY, address(router), 1e18);
    }

    /// @dev The wall from the other side, and why the sentinel is registration
    /// rather than key shape: this id IS address-shaped, so a shape test would
    /// hand it to the external verbs.
    function test_take_revertsForAddressShapedVFiatId() public {
        core.seedCurrency(ADDRESS_SHAPED_CCY, PROXY);
        vm.expectRevert(Errors.VFC__NotExternalToken.selector);
        router.takeOut(MockToken(address(uint160(uint256(ADDRESS_SHAPED_CCY)))), ALICE, 1);
    }

    /// @dev Spec 2.1 strips the native paths; settle already reverts, and the
    /// other two external verbs must refuse address(0) rather than treat it as
    /// a token whose balance is the core's ether.
    function test_sync_revertsForNativeCurrency() public {
        vm.expectRevert(Errors.VFC__NotExternalToken.selector);
        core.sync(Currency.wrap(address(0)));
    }

    function test_take_revertsForNativeCurrency() public {
        vm.expectRevert(Errors.VFC__NotExternalToken.selector);
        router.takeOut(MockToken(address(0)), ALICE, 1);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
}
