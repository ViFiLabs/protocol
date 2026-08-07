// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test, stdError} from "@forge-std/Test.sol";
import {VFiatTableHarness} from "test/utils/VFiatTableHarness.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Suite for the vFiat ERC-6909 table (spec 6.3): the table is the
/// tokenized leaf, wTknF its per-currency total (I10), and the raw surface is
/// narrowed per the 2026-07-19 decision - transfer closed, transferFrom
/// proxy-only. Coexistence of the 6909 sequential slots with the erc7201
/// namespace (spec 6.5) is proven here, deferred from #22.
contract ViFiCoreVFiatTest is Test {
    bytes32 internal constant CCY = keccak256("TTD.v1");
    uint256 internal constant ID = uint256(CCY);

    address internal constant PROXY = address(0xF1A7);
    address internal constant ALICE = address(0xA11CE);
    address internal constant BOB = address(0xB0B);

    VFiatTableHarness internal h;

    function setUp() public {
        h = new VFiatTableHarness();
        h.seedProxy(CCY, PROXY);
    }

    function _root() internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(uint256(keccak256("vifi.core.main")) - 1)) & ~bytes32(uint256(0xff)));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                mint / burn and the wTknF mirror            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_mint_updatesBalanceAndTotal() public {
        h.mint(ALICE, ID, 100e18);
        assertEq(h.balanceOf(ALICE, ID), 100e18, "balance");
        assertEq(h.wTknF(CCY), 100e18, "per-currency total (I10 leaf)");
    }

    function test_burn_updatesBalanceAndTotal() public {
        h.mint(ALICE, ID, 100e18);
        h.burn(ALICE, ID, 40e18);
        assertEq(h.balanceOf(ALICE, ID), 60e18, "balance");
        assertEq(h.wTknF(CCY), 60e18, "per-currency total");
    }

    function test_burn_beyondTotalReverts() public {
        h.mint(ALICE, ID, 10e18);
        vm.expectRevert(stdError.arithmeticError);
        h.burn(ALICE, ID, 11e18);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              narrowed surface ( decision 2026-07-19 )      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_transfer_alwaysReverts() public {
        h.mint(ALICE, ID, 100e18);
        vm.prank(ALICE);
        vm.expectRevert(Errors.VFC__VFiatTransferClosed.selector);
        h.transfer(BOB, ID, 1e18);
    }

    function test_transferFrom_revertsForNonProxy() public {
        h.mint(ALICE, ID, 100e18);
        vm.prank(BOB);
        vm.expectRevert(Errors.VFC__NotFiatProxy.selector);
        h.transferFrom(ALICE, BOB, ID, 1e18);
    }

    function test_transferFrom_revertsForHolderThemselves() public {
        h.mint(ALICE, ID, 100e18);
        vm.prank(ALICE);
        vm.expectRevert(Errors.VFC__NotFiatProxy.selector);
        h.transferFrom(ALICE, BOB, ID, 1e18);
    }

    function test_transferFrom_revertsForApprovedOperator() public {
        // the born-operator rule REPLACES the v4 operator/allowance path: an
        // approved operator is still not the proxy, so it cannot move vFiat.
        h.mint(ALICE, ID, 100e18);
        vm.prank(ALICE);
        h.setOperator(BOB, true);
        vm.prank(BOB);
        vm.expectRevert(Errors.VFC__NotFiatProxy.selector);
        h.transferFrom(ALICE, BOB, ID, 1e18);
    }

    function test_transferFrom_proxyMovesBalances() public {
        h.mint(ALICE, ID, 100e18);
        vm.prank(PROXY);
        bool ok = h.transferFrom(ALICE, BOB, ID, 30e18);
        assertTrue(ok);
        assertEq(h.balanceOf(ALICE, ID), 70e18, "sender");
        assertEq(h.balanceOf(BOB, ID), 30e18, "receiver");
        assertEq(h.wTknF(CCY), 100e18, "aggregate untouched (I9)");
    }

    function test_transferFrom_unregisteredIdAuthorizesNobody() public {
        bytes32 other = keccak256("ZZZ.v1");
        h.mint(ALICE, uint256(other), 5e18);
        vm.prank(PROXY); // proxy of CCY, not of `other`
        vm.expectRevert(Errors.VFC__NotFiatProxy.selector);
        h.transferFrom(ALICE, BOB, uint256(other), 1e18);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*            coexistence ( spec 6.5, deferred #22 )          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_coexistence_sequentialAndNamespaceLiveTogether() public {
        h.mint(ALICE, ID, 77e18);
        // 6909 balance at its sequential home: balanceOf is base slot 1,
        // nested mapping slot = keccak(id, keccak(owner, 1)).
        uint256 balSlot = uint256(keccak256(abi.encode(ID, keccak256(abi.encode(ALICE, uint256(1))))));
        assertEq(uint256(vm.load(address(h), bytes32(balSlot))), 77e18, "6909 sequential slot");
        // wTknF at its 7201 home: vfes offset 2, VFE.wTknF offset 6.
        uint256 vfeBase = uint256(keccak256(abi.encode(CCY, _root() + 2)));
        assertEq(uint256(vm.load(address(h), bytes32(vfeBase + 6))), 77e18, "7201 namespace slot");
    }

    /// @dev Freezes the 6909 base-slot positions: a future base contract
    /// inserted before ERC6909Claims in the declaration would shift these and
    /// fail the snapshot gate loudly.
    function test_layout_snapshot6909Slots() public {
        vm.snapshotValue("ERC6909.isOperator slot", 0);
        vm.snapshotValue("ERC6909.balanceOf slot", 1);
        vm.snapshotValue("ERC6909.allowance slot", 2);
    }
}

/// @notice Stateful handler over the table: random mint/burn/proxy-moves over
/// a bounded actor set. Written to join the lock suite's stateful harness once
/// the checkpoint exists (issue #25 task).
contract VFiatTableHandler is Test {
    VFiatTableHarness internal h;
    bytes32[2] internal ccys;
    address[3] internal actors;

    constructor(VFiatTableHarness _h, bytes32[2] memory _ccys, address[3] memory _actors) {
        h = _h;
        ccys = _ccys;
        actors = _actors;
    }

    function _proxyOf(bytes32 ccy) internal pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encode("proxy", ccy)))));
    }

    function mint(uint256 actorSeed, uint256 ccySeed, uint96 amount) external {
        h.mint(actors[actorSeed % 3], uint256(ccys[ccySeed % 2]), amount);
    }

    function burn(uint256 actorSeed, uint256 ccySeed, uint96 amount) external {
        address actor = actors[actorSeed % 3];
        uint256 id = uint256(ccys[ccySeed % 2]);
        uint256 bal = h.balanceOf(actor, id);
        if (bal == 0) return;
        h.burn(actor, id, uint256(amount) % bal + 1);
    }

    function moveViaProxy(uint256 fromSeed, uint256 toSeed, uint256 ccySeed, uint96 amount) external {
        address from = actors[fromSeed % 3];
        bytes32 ccy = ccys[ccySeed % 2];
        uint256 bal = h.balanceOf(from, uint256(ccy));
        if (bal == 0) return;
        vm.prank(_proxyOf(ccy));
        h.transferFrom(from, actors[toSeed % 3], uint256(ccy), uint256(amount) % bal + 1);
    }
}

/// @notice The conservation invariant later primitives inherit: for every
/// currency, the sum of table balances equals the recorded wTknF total.
/// @dev This suite opts out of `--isolate`. The flag exists to make the gas
/// accounting behind the committed snapshots accurate (AGENTS.md section 11),
/// and this suite records no snapshot - it asserts a supply identity, never a
/// cost. Paying for it means wrapping all runs x depth handler calls in their
/// own transaction, which cost 668s of the suite's 685s. The invariant, the
/// handler surface, and the run/depth budget are unchanged.
/// forge-config: default.isolate = false
/// forge-config: pr.isolate = false
/// forge-config: ci.isolate = false
contract VFiatTableInvariantTest is Test {
    VFiatTableHarness internal h;
    VFiatTableHandler internal handler;
    bytes32[2] internal ccys = [keccak256("TTD.v1"), keccak256("KES.v1")];
    address[3] internal actors = [address(0xA1), address(0xA2), address(0xA3)];

    function setUp() public {
        h = new VFiatTableHarness();
        for (uint256 i = 0; i < 2; i++) {
            h.seedProxy(ccys[i], address(uint160(uint256(keccak256(abi.encode("proxy", ccys[i]))))));
        }
        handler = new VFiatTableHandler(h, ccys, actors);
        targetContract(address(handler));
    }

    function invariant_sumOfBalancesEqualsTotal() public view {
        for (uint256 i = 0; i < 2; i++) {
            uint256 sum;
            for (uint256 j = 0; j < 3; j++) {
                sum += h.balanceOf(actors[j], uint256(ccys[i]));
            }
            assertEq(sum, h.wTknF(ccys[i]), "sum of balances != wTknF");
        }
    }
}
