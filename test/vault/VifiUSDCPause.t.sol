// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {VifiUSDCFixture} from "test/VifiUSDC.t.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";

/// @notice The Guardian's global pause on the vault: every mutating entry a user can call refuses while it is on,
/// the role-only timing setter and the share token's own transfers do not, and it ends at its deadline.
/// @dev The core here is a mock that answers the one question the vault asks, the global deadline. The vault never
/// reads a currency pause, which `test/PauseMatrix.t.sol` shows against the real core. A refusal is matched as exact
/// bytes, and the call that refuses is the one made next after `vm.expectRevert`.
contract VifiUSDCPauseTest is VifiUSDCFixture {
    /// @dev The user-callable mutating entries of the vault, in the order a user meets them.
    enum Door {
        Deposit,
        Mint,
        RequestRedeem,
        RollOpenEpoch,
        FulfillEpoch,
        Fund,
        Redeem,
        Withdraw,
        ClearDust,
        SetFees,
        SetOperator
    }

    uint256 internal constant PAUSE_FOR = 1 days;
    uint256 internal constant DEPOSIT = 10_000 * ONE_USDC;

    /// @dev What the door's call uses, set by `_ready` so that the call itself is the next call after the expectation.
    uint256 internal requestShares;
    uint256 internal redeemShares;
    uint256 internal withdrawAssets;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    One door at a time                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Killed by: the entry's gate removed; a deadline test of `<=`; the release not read.
    function test_deposit_followsTheGlobalPause() public {
        _checkDoor(Door.Deposit);
    }

    function test_mint_followsTheGlobalPause() public {
        _checkDoor(Door.Mint);
    }

    function test_requestRedeem_followsTheGlobalPause() public {
        _checkDoor(Door.RequestRedeem);
    }

    function test_rollOpenEpoch_followsTheGlobalPause() public {
        _checkDoor(Door.RollOpenEpoch);
    }

    function test_fulfillEpoch_followsTheGlobalPause() public {
        _checkDoor(Door.FulfillEpoch);
    }

    function test_fund_followsTheGlobalPause() public {
        _checkDoor(Door.Fund);
    }

    function test_redeem_followsTheGlobalPause() public {
        _checkDoor(Door.Redeem);
    }

    function test_withdraw_followsTheGlobalPause() public {
        _checkDoor(Door.Withdraw);
    }

    function test_clearDust_followsTheGlobalPause() public {
        _checkDoor(Door.ClearDust);
    }

    function test_setFees_followsTheGlobalPause() public {
        _checkDoor(Door.SetFees);
    }

    function test_setOperator_followsTheGlobalPause() public {
        _checkDoor(Door.SetOperator);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   What stays open                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The Curator's timing setter is role-only, so a pause does not stop it, and the roll it makes inside is not
    /// the permissionless entry's gate.
    /// @dev Killed by: the pause gate put on the roll that `setEpochTiming` calls.
    function test_setEpochTiming_runsWhilePaused() public {
        _deposit(alice, DEPOSIT);
        _pause(block.timestamp + PAUSE_FOR);

        vault.setEpochTiming(2 days, 3 days);

        (uint64 cooldown, uint64 length) = vault.epochTiming();
        assertEq(cooldown, 2 days, "the cooldown was set inside the pause");
        assertEq(length, 3 days, "and so was the epoch length");
    }

    /// @dev The vault shares are a token: they transfer and approve inside the pause.
    function test_shareTransfers_runWhilePaused() public {
        uint256 shares = _deposit(alice, DEPOSIT);
        _pause(block.timestamp + PAUSE_FOR);

        vm.startPrank(alice);
        vault.transfer(bob, shares / 2);
        vault.approve(carol, shares / 4);
        vm.stopPrank();

        assertEq(vault.balanceOf(bob), shares / 2, "the shares moved inside the pause");
        assertEq(vault.allowance(alice, carol), shares / 4, "and the allowance was set");
    }

    /// @dev A refused entry moves nothing: the books, the fees, the operators and the balances are as they were.
    function test_refusedEntries_changeNoState() public {
        _ready(Door.SetFees);
        _pause(block.timestamp + PAUSE_FOR);
        bytes32 before = _stateOf();

        for (uint256 d = 0; d <= uint256(type(Door).max); d++) {
            _expectRefused(Door(d));
        }
        assertEq(_stateOf(), before, "no refused entry changed a thing");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Helpers                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Puts the vault where `door` would succeed if it were not paused. Every door sees a funded holder, and the
    /// doors that act on an epoch see one that is eligible, priced or claimable as the door needs.
    function _ready(Door door) internal {
        _deposit(alice, DEPOSIT);
        if (door == Door.RequestRedeem) {
            requestShares = vault.balanceOf(alice) / 10;
        } else if (door == Door.RollOpenEpoch) {
            (uint64 cutoff,,,,,) = vault.epochAt(vault.openEpochIndex());
            vm.warp(uint256(cutoff) + 1);
        } else if (door == Door.FulfillEpoch) {
            _request(alice, vault.balanceOf(alice) / 2);
            (, uint64 eligible,,,,) = vault.epochAt(vault.settlementEpochIndex());
            vm.warp(eligible);
        } else if (door == Door.Fund || door == Door.Redeem || door == Door.Withdraw) {
            _request(alice, vault.balanceOf(alice) / 2);
            _fulfilNext();
            redeemShares = vault.maxRedeem(alice) / 2;
            withdrawAssets = vault.maxWithdraw(alice) / 2;
        }
    }

    /// @dev Makes the door's call as the account it is made for.
    function _call(Door door) internal {
        if (door == Door.Deposit) {
            vm.prank(bob);
            vault.deposit(1_000 * ONE_USDC, bob);
        } else if (door == Door.Mint) {
            vm.prank(bob);
            vault.mint(1e18, bob);
        } else if (door == Door.RequestRedeem) {
            vm.prank(alice);
            vault.requestRedeem(requestShares, alice, alice);
        } else if (door == Door.RollOpenEpoch) {
            vault.rollOpenEpoch();
        } else if (door == Door.FulfillEpoch) {
            vm.prank(keeper);
            vault.fulfillEpoch();
        } else if (door == Door.Fund) {
            vault.fund();
        } else if (door == Door.Redeem) {
            vm.prank(alice);
            vault.redeem(redeemShares, alice, alice);
        } else if (door == Door.Withdraw) {
            vm.prank(alice);
            vault.withdraw(withdrawAssets, alice, alice);
        } else if (door == Door.ClearDust) {
            vault.clearDust(alice);
        } else if (door == Door.SetFees) {
            vault.setFees(100, 100, 0, 0);
        } else {
            vm.prank(bob);
            vault.setOperator(carol, true);
        }
    }

    function _expectRefused(Door door) internal {
        vm.expectRevert(VifiUSDC.ProtocolPaused.selector);
        _call(door);
    }

    /// @dev A pause with a deadline, read the way the vault reads it. The mock core stores no deadline of its own, so
    /// the answer is mocked.
    function _pause(uint256 until) internal {
        vm.mockCall(address(metaVifi), abi.encodeWithSignature("pausedUntil()"), abi.encode(until));
    }

    /// @dev The whole life of one door under the pause: refused, refused one second before the deadline, open at the
    /// deadline with no call in between, and open at once when the pause is released early.
    function _checkDoor(Door door) internal {
        _ready(door);
        uint256 until = block.timestamp + PAUSE_FOR;
        _pause(until);

        bytes32 before = _stateOf();
        _expectRefused(door);
        assertEq(_stateOf(), before, "a refused call changes no state");

        vm.warp(until - 1);
        _expectRefused(door);

        uint256 snap = vm.snapshotState();
        vm.warp(until);
        _call(door);
        vm.revertToState(snap);

        _pause(0);
        _call(door);
    }

    /// @dev What a vault entry could move: supply, the holders' balances, the fees, the epoch cursors, an operator
    /// flag and the vault's and the float's USDC.
    function _stateOf() internal view returns (bytes32) {
        (uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) = vault.fees();
        return keccak256(
            abi.encode(
                vault.totalSupply(),
                vault.balanceOf(alice),
                vault.balanceOf(bob),
                vault.balanceOf(address(vault)),
                entry,
                exit,
                mgmt,
                perf,
                vault.openEpochIndex(),
                vault.settlementEpochIndex(),
                vault.isOperator(bob, carol),
                usdc.balanceOf(address(vault)),
                usdc.balanceOf(alice),
                metaVifi.aU()
            )
        );
    }
}
