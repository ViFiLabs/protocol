// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ForcedTerminationGasBase, ForcedTerminationGasBurningBase} from "test/ForcedTerminationGas.t.sol";
import {USDC_TO_WAD} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice What stands after a forced close of every currency over the five-venue launch set: the loss still
/// unbooked, the vault's share price before and after one more mark, and what each vault door does in between.
/// The figures are logged as `AFTER` lines
contract ForcedTerminationAftermathTest is ForcedTerminationGasBase {
    uint256 internal constant DEPOSIT_ASSETS = 1_000e6;
    uint256 internal constant BUYER_FUNDS = 1_000_000e6;
    address internal buyer = makeAddr("aftermathBuyer");

    function _registryMax() internal pure override returns (uint256) {
        return 10;
    }

    function setUp() public override {
        super.setUp();
        fundUSDC(buyer, BUYER_FUNDS);
        vm.prank(buyer);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
    }

    // A call as the buyer, reduced to whether it succeeded and the selector it reverted with
    function _asBuyer(bytes memory data) internal returns (string memory outcome) {
        vm.prank(buyer);
        (bool ok, bytes memory ret) = address(vault).call(data);
        if (ok) return "ok";
        bytes4 sel = ret.length >= 4 ? bytes4(ret) : bytes4(0);
        if (sel == Errors.Vault__LossNotMarked.selector) return "reverts Vault__LossNotMarked";
        return string.concat("reverts ", vm.toString(abi.encodePacked(sel)));
    }

    function _asLp(bytes memory data) internal returns (string memory outcome) {
        vm.prank(lp);
        (bool ok, bytes memory ret) = address(vault).call(data);
        if (ok) return "ok";
        bytes4 sel = ret.length >= 4 ? bytes4(ret) : bytes4(0);
        if (sel == Errors.Vault__LossNotMarked.selector) return "reverts Vault__LossNotMarked";
        return string.concat("reverts ", vm.toString(abi.encodePacked(sel)));
    }

    function _fulfill() internal returns (string memory outcome) {
        (bool ok, bytes memory ret) = address(vault).call(abi.encodeCall(vault.fulfillEpoch, ()));
        if (ok) return "ok";
        bytes4 sel = ret.length >= 4 ? bytes4(ret) : bytes4(0);
        if (sel == Errors.Vault__LossNotMarked.selector) return "reverts Vault__LossNotMarked";
        return string.concat("reverts ", vm.toString(abi.encodePacked(sel)));
    }

    function _navUsdc() internal view returns (uint256) {
        return meta.nav() / USDC_TO_WAD;
    }

    function _head(string memory label, uint256 n) internal pure returns (string memory) {
        return string.concat("AFTER ", label, " n=", vm.toString(n));
    }

    function _log(string memory label, uint256 n, uint256 navBefore) internal view {
        string memory head = _head(label, n);
        uint256 unbooked = _unbooked();
        console.log(head, "unbookedUsdc", unbooked);
        console.log(head, "unbookedPpmOfNavBefore", unbooked * 1_000_000 / navBefore);
        console.log(head, "navUsdc", _navUsdc());
        console.log(head, "sharePrice", vault.sharePrice());
        console.log(head, "totalAssets", vault.totalAssets());
        console.log(head, "lossMarked", _lossMarked());
    }

    function _doorsAtSweep(uint256 n) internal {
        string memory head = _head("T0 doors", n);
        console.log(head, "previewDeposit(1000)", vault.previewDeposit(DEPOSIT_ASSETS));
        console.log(head, "maxDeposit", vault.maxDeposit(buyer));
        console.log(head, "deposit", _asBuyer(abi.encodeCall(vault.deposit, (DEPOSIT_ASSETS, buyer))));
        console.log(head, "mint", _asBuyer(abi.encodeCall(vault.mint, (1e18, buyer))));
        uint256 queued = vault.balanceOf(lp) / 20;
        console.log(head, "requestRedeem", _asLp(abi.encodeCall(vault.requestRedeem, (queued, lp, lp))));
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        console.log(head, "fulfillEpoch", _fulfill());
    }

    function _doorsAfterMark(uint256 n) internal {
        string memory head = _head("T1 doors", n);
        console.log(head, "previewDeposit(1000)", vault.previewDeposit(DEPOSIT_ASSETS));
        console.log(head, "deposit", _asBuyer(abi.encodeCall(vault.deposit, (DEPOSIT_ASSETS, buyer))));
        console.log(head, "fulfillEpoch", _fulfill());
    }

    function _aftermath(uint256 n) internal {
        uint256 outer = vm.snapshotState();
        _deployVenues();
        uint256 navBefore = _navUsdc();
        string memory head = _head("before-loss", n);
        console.log(head, "navUsdc", navBefore);
        console.log(head, "sharePrice", vault.sharePrice());
        _loseVenues();
        _loseIdle();

        keeper.markYield();
        assertEq(_closed(), n, "the sweep closes every currency");
        uint256 price0 = vault.sharePrice();
        _log("T0-after-sweep", n, navBefore);
        _doorsAtSweep(n);

        keeper.markYield();
        _log("T1-after-one-more-mark", n, navBefore);
        assertTrue(_lossMarked(), "one ordinary mark books the whole remainder");
        console.log(_head("gap", n), "priceT0", price0);
        console.log(_head("gap", n), "priceT1", vault.sharePrice());
        _doorsAfterMark(n);
        vm.revertToState(outer);
    }

    function test_aftermath_fiveLaunchVenues() public {
        _listRest(4);
        for (uint256 n = 1; n <= 10; n++) {
            _open(string.concat("C", vm.toString(n)));
            if (n == 1) id = ids[0];
            if (n == 6 || n == 10) _aftermath(n);
        }
    }
}

/// @notice What a sweep that does not fit one transaction leaves: the whole mark reverts with nothing closed, the
/// vault's pricing doors refuse, and the currencies can still be closed one by one through the Curator's door until
/// the sweep fits. Every venue burns its read cap; the figures are logged as `RECOVERY` lines
contract ForcedTerminationRecoveryTest is ForcedTerminationGasBurningBase {
    address internal guardian = makeAddr("recoveryGuardian");
    address internal curator = makeAddr("recoveryCurator");
    address internal buyer = makeAddr("recoveryBuyer");

    function _registryMax() internal pure override returns (uint256) {
        return 6;
    }

    function _declareUnderCap(bytes32 cid) internal returns (bool ok, uint256 used) {
        vm.prank(guardian);
        meta.cosignTermination(cid);
        vm.prank(curator);
        uint256 before_ = gasleft();
        (ok,) = address(keeper).call{gas: TX_GAS - TX_BASE_GAS}(abi.encodeCall(keeper.declareTermination, (cid)));
        used = before_ - gasleft();
    }

    function test_recovery_whenTheSweepDoesNotFit() public {
        _listRest(4);
        uint256 n = 4;
        for (uint256 i = 1; i <= n; i++) {
            _open(string.concat("C", vm.toString(i)));
        }
        id = ids[0];
        _deployVenues();
        _loseVenues();
        _loseIdle();
        uint256 cap = TX_GAS - TX_BASE_GAS;

        Run memory r = _markUnder(cap);
        assertFalse(r.ok, "the sweep does not fit one transaction");
        _logRefusal(r.ret);
        assertEq(_closed(), 0, "the revert closed nothing");
        console.log("RECOVERY markYield at the cap: closed", _closed());

        (bool ok2,) = address(keeper).call{gas: cap}(abi.encodeCall(keeper.realizeForLoss, ()));
        assertFalse(ok2, "realizeForLoss runs the same sweep");
        assertEq(_closed(), 0, "and closes nothing");

        vm.prank(buyer);
        (bool ok3, bytes memory ret3) = address(vault).call(abi.encodeCall(vault.deposit, (1_000e6, buyer)));
        assertFalse(ok3, "the vault prices on a mark");
        assertEq(bytes4(ret3), Errors.Vault__LossNotMarked.selector, "a loss stands unmarked");

        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(ids[0]);
        assertTrue(outcome != DataTypes.ThetaOutcome.Closed, "the theta door does not close on a venue loss");
        console.log("RECOVERY enforceTermination outcome", uint256(outcome));

        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);

        bool fits;
        uint256 doorCloses;
        for (uint256 k = 0; k <= n && !fits; k++) {
            Run memory attempt = _markUnder(cap);
            fits = attempt.ok;
            console.log("RECOVERY door closes", doorCloses, "markYield fits", fits);
            console.log("RECOVERY door closes", doorCloses, "markYield gas", attempt.used);
            console.log("RECOVERY door closes", doorCloses, "closed", _closed());
            if (fits) break;
            (bool ok, uint256 used) = _declareUnderCap(ids[k]);
            assertTrue(ok, "a door close fits one transaction");
            doorCloses++;
            console.log("RECOVERY declareTermination number", doorCloses, "gas", used);
        }
        assertTrue(fits, "the sweep fits once enough currencies are closed one by one");
    }
}
