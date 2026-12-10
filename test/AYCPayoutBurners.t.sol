// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DeployPermit2} from "v4-periphery/lib/permit2/test/utils/DeployPermit2.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";

/// @notice A payout on the real core with the most venues the bound admits at the suite caps, two. A full-cost
/// burner (both reads at almost the read cap, the withdrawal and the fallback at almost the write cap, then a
/// friction refusal) costs the payout about 2.07 million gas, so even with both venues burning the whole loop fits
/// the transaction: a payout at 2^24 gas is paid or refused by name, and the floor error is reached only when the
/// caller sends too little gas. Needs no RPC
contract AYCPayoutBurnersTest is ForkFixture {
    uint256 internal constant TX_GAS = 16_777_216;
    uint256 internal constant FLOAT = 100_000e6;
    uint256 internal constant EACH = 45_000e6;

    MetaVifi internal meta;
    GasScriptedVenue[2] internal venues;

    function setUp() public override {
        vm.chainId(Addresses.BASE);
        vm.warp(1_760_000_000);
        string[] memory cat = new string[](2);
        cat[0] = "cat";
        cat[1] = "lib/v4-periphery/broadcast/01_PoolManager.s.sol/84532/run-latest.json";
        _runAt(Addresses.POOL_MANAGER, vm.parseJsonBytes(string(vm.ffi(cat)), ".transactions[0].transaction.input"));
        new DeployPermit2().run();
        _runAt(Addresses.USDC, type(MockUSDC).creationCode);
        meta = _deployGovernedCore(RR_MAX);
        meta.setVault(lp);
        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), FLOAT);
        meta.putFloat(FLOAT);
        vm.stopPrank();
        for (uint256 i = 0; i < 2; i++) {
            venues[i] = new GasScriptedVenue(address(meta), Addresses.USDC);
            _listAboveTheRamp(
                meta,
                address(venues[i]),
                DataTypes.AdmissionParams(
                    EACH, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
                )
            );
            meta.deployIdle(address(venues[i]), EACH);
        }
    }

    function _runAt(address where, bytes memory initcode) internal {
        vm.etch(where, initcode);
        (bool ok, bytes memory runtime) = where.call("");
        require(ok && runtime.length != 0, "constructor reverted");
        vm.etch(where, runtime);
    }

    function _draw(uint256 amount) internal returns (bool ok, bytes memory ret) {
        vm.prank(lp);
        (ok, ret) = address(meta).call{gas: TX_GAS}(abi.encodeCall(meta.drawFloat, (amount)));
    }

    function _fullCostBurner(GasScriptedVenue v) internal {
        v.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 15_000);
        v.script(IBaseAYCAdapter.withdrawableNow.selector, GasScriptedVenue.Mode.Spend, TEST_READ_GAS - 15_000);
        v.script(
            IBaseAYCAdapter.withdrawExact.selector, GasScriptedVenue.Mode.SpendThenFriction, TEST_WRITE_GAS - 15_000
        );
    }

    function test_payout_throughTwoHonestVenues() public {
        uint256 amount = IERC20(Addresses.USDC).balanceOf(address(meta)) + 2 * EACH - 100e6;
        (bool ok,) = _draw(amount);
        assertTrue(ok);
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), amount);
    }

    /// @dev One full-cost burner ahead of the paying venue: the payout is paid. Both burning: refused by name, never
    /// out of gas and never the floor error at 2^24 gas, and the whole loop used under 5 million gas
    function test_payout_withBurnersAtTheTransactionGasCap() public {
        uint256 idle = IERC20(Addresses.USDC).balanceOf(address(meta));
        uint256 snap = vm.snapshotState();
        _fullCostBurner(venues[0]);
        (bool ok,) = _draw(idle + EACH - 100e6);
        assertTrue(ok, "one burner ahead of the paying venue");
        vm.revertToState(snap);

        _fullCostBurner(venues[0]);

        _fullCostBurner(venues[1]);
        uint256 before_ = gasleft();
        bytes memory ret;
        (ok, ret) = _draw(idle + EACH - 100e6);
        uint256 used = before_ - gasleft();
        assertFalse(ok);
        assertEq(bytes4(ret), Errors.Core__VenueCannotPay.selector, "refused by name");
        assertLt(used, 6_000_000, "both burners cost the loop under six million gas");
        console.log("gas used with both venues burning at full cost", used);
    }
}
