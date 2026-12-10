// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ForcedTerminationFixture} from "test/ForcedTermination.t.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";

/// @notice How many currencies one forced close fits in a transaction at 2^24 gas with the largest venue set the
/// listing bound admits at the suite caps, two venues: the Prime adapter and a cash venue that holds the
/// deployable idle and loses all of it, past the float and every currency's equity. Every nested mark needs the
/// whole mark floor again, so the count is set by the floor and the gas the closes use
contract AYCForcedCloseLimitTest is ForcedTerminationFixture {
    uint256 internal constant TX_GAS = 16_777_216;
    uint256 internal constant CURRENCIES = 8; // the most live currencies the registry admits

    GasScriptedVenue internal big;

    function setUp() public override {
        super.setUp();
        fundUSDC(lp, 14 * PROVISION);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), 14 * PROVISION);
        vault.deposit(14 * PROVISION, lp);
        vm.stopPrank();
        big = new GasScriptedVenue(address(meta), Addresses.USDC);
        _listAboveTheRamp(
            meta,
            address(big),
            DataTypes.AdmissionParams(
                OPEN_CAP, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    function _closed() internal view returns (uint256 count) {
        for (uint256 i = 0; i < ids.length; i++) {
            if (meta.currency(ids[i]).terminated) count++;
        }
    }

    function _impairedMark(uint256 g) internal returns (bool ok, uint256 used, uint256 closed, bytes4 sel) {
        uint256 snap = vm.snapshotState();
        big.lose(IERC20(Addresses.USDC).balanceOf(address(big)));
        uint256 before_ = gasleft();
        bytes memory ret;
        (ok, ret) = address(keeper).call{gas: g}(abi.encodeCall(keeper.markYield, ()));
        used = before_ - gasleft();
        closed = ok ? _closed() : 0;
        sel = ret.length >= 4 ? bytes4(ret) : bytes4(0);
        vm.revertToState(snap);
    }

    /// @dev For each number of live currencies, whether the forced close of all of them fits one transaction at
    /// 2^24 gas, and the gas it uses without a limit. Every count up to the one logged as the last closes
    function test_forcedClose_twoVenues() public {
        uint256 lastFitting;
        for (uint256 n = 1; n <= CURRENCIES; n++) {
            _open(string.concat("C", vm.toString(n)));
            if (n == 1) id = ids[0];
            uint256 outer = vm.snapshotState();
            meta.deployIdle(address(big), deployableIdleOf(meta));
            (bool ok, uint256 used, uint256 closedAtCap, bytes4 sel) = _impairedMark(TX_GAS);
            (, uint256 usedFree, uint256 closedFree,) = _impairedMark(200_000_000);
            vm.revertToState(outer);
            console.log("currencies", n);
            console.log("  at 2^24: ok", ok ? 1 : 0, "closed", closedAtCap);
            console.log("  at 2^24: gas used", used);
            console.log("  with 200M: closed", closedFree, "gas used", usedFree);
            if (ok) lastFitting = n;
            else console.logBytes4(sel);
        }
        console.log("the last count of currencies that closes at 2^24 gas", lastFitting);
        assertGe(lastFitting, 8, "eight currencies close in one transaction with two venues");
    }
}
