// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ForcedTerminationFixture} from "test/ForcedTermination.t.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice What terminated registry entries cost the raise, which loops over every entry the core has ever
/// registered. A loss past the pools' liquid capacity but inside the live currencies' equity makes the raise sum
/// the capacity and pull depth over the registry, and a terminated entry has no capacity to give. The same loss
/// is raised over the same live currencies with none, six and twelve terminated entries ahead of them: the
/// figures raised must agree, and each terminated entry must cost the raise only its storage reads. The gas is
/// logged as `GAS` lines
contract TerminatedEntriesGasTest is ForcedTerminationFixture {
    // The loss placed past the pools' liquid capacity, USDC (6 decimals)
    uint256 internal constant LOSS_PAST_CAPACITY = 1_000e6;
    // The live currencies every run keeps
    uint256 internal constant LIVE = 2;
    // The terminated entries a run puts ahead of them
    uint256 internal constant FEW_TERMINATED = 6;
    uint256 internal constant MANY_TERMINATED = 12;
    // Float for every provision a run draws
    uint256 internal constant FLOAT_PROVISIONS = 16;
    // What one terminated entry may add to the raise, in gas. Each entry still costs its id, its flag and the
    // books the escrow sums read; the capacity calls are what the raise saves. Measured at twelve entries: 17,671
    // with the capacity loops skipping terminated entries and 23,541 with them calling the library for each
    uint256 internal constant PER_TERMINATED_ENTRY_MAX = 20_000;

    address internal guardian = makeAddr("terminatedGuardian");
    address internal curator = makeAddr("terminatedCurator");

    struct Result {
        uint256 gasUsed;
        uint256 realized;
        uint256 unmet;
        uint256 need;
    }

    function setUp() public override {
        super.setUp();
        uint256 more = FLOAT_PROVISIONS * PROVISION;
        fundUSDC(lp, more);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), more);
        vault.deposit(more, lp);
        vm.stopPrank();
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
    }

    // Closes a currency through the Curator's door
    function _close(bytes32 cid) internal {
        vm.prank(guardian);
        meta.cosignTermination(cid);
        vm.prank(curator);
        keeper.declareTermination(cid);
    }

    // The registry: terminated entries first, then the live currencies, and every spare dollar in the venue
    function _build(uint256 terminated, uint256 live) internal {
        for (uint256 i = 0; i < terminated + live; i++) {
            bytes32 cid = _open(string.concat("E", vm.toString(i)));
            if (i < terminated) _close(cid);
        }
        id = ids[terminated];
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
    }

    // What the ledger stages of a loss can absorb, summed over the live currencies, USDC (6 decimals)
    function _vaultClaimAll() internal view returns (uint256 claim) {
        claim = meta.aU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (c.terminated) continue;
            claim += c.hU + c.qU + _cU(meta, ids[i]);
        }
    }

    // One raise over a registry of the given shape, from the state the call finds and back to it
    function _raise(uint256 terminated) internal returns (Result memory r) {
        uint256 snap = vm.snapshotState();
        _build(terminated, LIVE);
        r.need = lens.liquidCapacityTotal() + LOSS_PAST_CAPACITY;
        uint256 loss = _vaultClaimAll() + r.need;
        assertLt(loss, _lossCeiling(), "the live equity covers the loss, so nothing closes");
        _impair(loss);
        (r.realized, r.unmet) = keeper.realizeForLoss();
        Vm.Gas memory last = vm.lastFrameGas();
        r.gasUsed = last.gasTotalUsed;
        for (uint256 i = 0; i < ids.length; i++) {
            assertEq(meta.currency(ids[i]).terminated, i < terminated, "only the terminated entries are closed");
        }
        vm.revertToState(snap);
        vm.clearMockedCalls();
    }

    function _log(uint256 terminated, Result memory r) internal pure {
        console.log("GAS terminated entries", terminated, "realizeForLoss gas", r.gasUsed);
        console.log("GAS terminated entries", terminated, "realized", r.realized);
        console.log("GAS terminated entries", terminated, "unmet", r.unmet);
    }

    /// @dev The raise over the same live currencies books the same figures however many terminated entries sit in
    /// the registry, and a terminated entry adds at most the stated gas
    function test_realizeForLoss_terminatedEntriesAddOnlyTheirReads() public {
        Result memory none = _raise(0);
        Result memory few = _raise(FEW_TERMINATED);
        Result memory many = _raise(MANY_TERMINATED);
        _log(0, none);
        _log(FEW_TERMINATED, few);
        _log(MANY_TERMINATED, many);

        assertEq(few.need, none.need, "the same loss past the vault's claim");
        assertEq(many.need, none.need, "the same loss past the vault's claim, with many terminated entries");
        assertGt(none.realized, 0, "the pools raised something");
        assertGt(none.unmet, 0, "the rest stays pending");
        assertEq(few.realized, none.realized, "the pools raise the same with terminated entries ahead");
        assertEq(few.unmet, none.unmet, "and leave the same unplaced");
        assertEq(many.realized, none.realized, "the same with many");
        assertEq(many.unmet, none.unmet, "and the same unplaced with many");

        uint256 perEntry = (many.gasUsed - none.gasUsed) / MANY_TERMINATED;
        uint256 perEntryFew = (few.gasUsed - none.gasUsed) / FEW_TERMINATED;
        console.log("GAS per terminated entry, six", perEntryFew);
        console.log("GAS per terminated entry, twelve", perEntry);
        assertLe(perEntry, PER_TERMINATED_ENTRY_MAX, "a terminated entry costs the raise only its reads");
    }
}
