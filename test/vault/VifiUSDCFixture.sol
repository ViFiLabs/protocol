// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {MockMetaVifi} from "test/utils/MockMetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice The shared rig: a core, an asset, a vault bound to both, and funded actors.
abstract contract VifiUSDCFixture is Test {
    MockUSDC internal usdc;
    MockMetaVifi internal metaVifi;
    VifiUSDC internal vault;
    VifiGovernance internal governance;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal carol = address(0xCA401);
    address internal keeper = address(0x4EE9E4);

    uint64 internal constant COOLDOWN = 7 days;
    uint64 internal constant EPOCH_LENGTH = 14 days;
    uint256 internal constant ONE_USDC = 1e6;

    function setUp() public virtual {
        usdc = new MockUSDC();
        metaVifi = new MockMetaVifi(IERC20(address(usdc)));
        // This contract holds every role, so the fixture's own parameter calls pass the gates.
        governance = new VifiGovernance(
            VifiGovernance.Appointment({
                admin: address(this),
                owner: address(this),
                curator: address(this),
                allocator: address(this),
                guardian: address(this)
            }),
            VifiGovernance.Delays({curator: 0, grant: 0}),
            1 days
        );
        vault = newVault(address(metaVifi), address(usdc), address(governance), COOLDOWN, EPOCH_LENGTH);
        governance.bindVault(address(vault));

        _fund(alice, 1_000_000 * ONE_USDC);
        _fund(bob, 1_000_000 * ONE_USDC);
        _fund(carol, 1_000_000 * ONE_USDC);
    }

    function _fund(address who, uint256 amount) internal {
        usdc.mint(who, amount);
        vm.prank(who);
        usdc.approve(address(vault), type(uint256).max);
    }

    function _deposit(address who, uint256 assets) internal returns (uint256 shares) {
        vm.prank(who);
        return vault.deposit(assets, who);
    }

    function _request(address who, uint256 shares) internal returns (uint256 requestId) {
        vm.prank(who);
        return vault.requestRedeem(shares, who, who);
    }

    /// @dev Walk the clock to the settlement epoch's fulfilment moment and strike it.
    function _fulfilNext() internal {
        (, uint64 eligible,,,,) = _epochView(vault.settlementEpochIndex());
        if (block.timestamp < eligible) vm.warp(eligible);
        vm.prank(keeper);
        vault.fulfillEpoch();
    }

    function _epochView(uint64 index)
        internal
        view
        returns (uint64 cutoff, uint64 eligible, uint256 shares, uint256 pE, uint256 obligation, uint256 paid)
    {
        return vault.epochAt(index);
    }
}
