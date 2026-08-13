// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IViFiLens} from "src/interfaces/IViFiLens.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {CoreStorageHarness} from "test/utils/CoreStorageHarness.sol";
import {LockHarness, LensDeltaProbe} from "test/utils/LockHarness.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

/// @notice Differential suite for the read lens: values enter through the
/// harness's typed storage accessor and leave through the lens getters, so a
/// wrong but plausible decode fails mechanically (issue #38 methodology).
contract ViFiLensTest is Test {
    uint256 internal constant C = 0xCAFE00;
    bytes32 internal constant CCY = keccak256("TTD.v1");

    CoreStorageHarness internal h;
    IViFiLens internal lens;

    function setUp() public {
        h = new CoreStorageHarness();
        lens = new ViFiLens(IViFiCore(address(h)));
    }

    function test_constructor_zeroCoreReverts() public {
        vm.expectRevert(Errors.VFL__ZeroCore.selector);
        new ViFiLens(IViFiCore(address(0)));
    }

    function test_core_returnsBoundCore() public view {
        assertEq(address(lens.core()), address(h));
    }

    function test_version_nonEmpty() public view {
        assertGt(bytes(lens.version()).length, 0);
    }

    function test_float_zeroOnFreshCore() public view {
        assertEq(Dollars.unwrap(lens.float()), 0);
    }

    function test_float_matchesSeededSingleton() public {
        h.seedSingleton();
        assertEq(Dollars.unwrap(lens.float()), C + 0, "aU via lens");
    }

    function test_circulatingSupply_matchesSeededVfe() public {
        h.seedVfe(CCY);
        assertEq(Fiat.unwrap(lens.circulatingSupply(CCY)), C + 5, "wF via lens");
    }

    function test_circulatingSupply_unregisteredCurrencyReadsZero() public view {
        assertEq(Fiat.unwrap(lens.circulatingSupply(keccak256("UNKNOWN.v1"))), 0);
    }

    function test_supplyBreakdown_matchesSeededVfe() public {
        h.seedVfe(CCY);
        (Fiat wTknF, Fiat xSynF, Fiat yF, Fiat zF) = lens.supplyBreakdown(CCY);
        assertEq(Fiat.unwrap(wTknF), C + 6, "wTknF");
        assertEq(Fiat.unwrap(xSynF), C + 29, "xSynF");
        assertEq(Fiat.unwrap(yF), C + 4, "yF");
        assertEq(Fiat.unwrap(zF), C + 7, "zF");
    }

    function test_fuzz_supplyGetters_matchSeededState(
        bytes32 ccy,
        uint256 wF,
        uint256 wTknF,
        uint256 xSynF,
        uint256 yF,
        uint256 zF
    ) public {
        h.seedSupplyTree(ccy, wF, wTknF, xSynF, yF, zF);
        assertEq(Fiat.unwrap(lens.circulatingSupply(ccy)), wF, "wF");
        (Fiat a, Fiat b, Fiat c, Fiat d) = lens.supplyBreakdown(ccy);
        assertEq(Fiat.unwrap(a), wTknF, "wTknF");
        assertEq(Fiat.unwrap(b), xSynF, "xSynF");
        assertEq(Fiat.unwrap(c), yF, "yF");
        assertEq(Fiat.unwrap(d), zF, "zF");
    }

    function test_vFiatBalanceOf_matchesPublicGetter() public {
        address owner = address(0xB0B);
        h.mint6909(owner, CCY, 777);
        assertEq(lens.vFiatBalanceOf(owner, CCY), h.balanceOf(owner, uint256(CCY)), "regimes agree");
        assertEq(lens.vFiatBalanceOf(owner, CCY), 777, "value");
    }

    function test_fuzz_vFiatBalanceOf_matchesPublicGetter(address owner, bytes32 ccy, uint256 amount) public {
        h.mint6909(owner, ccy, amount);
        assertEq(lens.vFiatBalanceOf(owner, ccy), h.balanceOf(owner, uint256(ccy)));
    }

    function test_vFiatBalanceOf_zeroForUnknownOwner() public view {
        assertEq(lens.vFiatBalanceOf(address(0xDEAD), CCY), 0);
    }

    function test_currencyDelta_readsLiveDeltaMidLockAndZeroAfter() public {
        LockHarness lockCore = new LockHarness(address(0xA0));
        IViFiLens lockLens = new ViFiLens(IViFiCore(address(lockCore)));
        LensDeltaProbe probe = new LensDeltaProbe(lockCore, lockLens);

        bytes32 key = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
        probe.probe(key, int128(42));

        assertEq(probe.midLock(), 42, "live delta visible through exttload mid-lock");
        assertEq(lockLens.currencyDelta(address(probe), key), 0, "transient state gone after close");
    }

    function test_fuzz_currencyDelta_agreesWithAccounting(int128 delta) public {
        delta = int128(bound(delta, type(int128).min + 1, type(int128).max));
        LockHarness lockCore = new LockHarness(address(0xA0));
        IViFiLens lockLens = new ViFiLens(IViFiCore(address(lockCore)));
        LensDeltaProbe probe = new LensDeltaProbe(lockCore, lockLens);

        probe.probe(bytes32(uint256(0xBEEF)), delta);
        assertEq(probe.midLock(), int256(delta), "mid-lock read equals booked delta");
    }

    function test_getters_gas() public {
        h.seedSingleton();
        h.seedVfe(CCY);
        lens.float();
        vm.snapshotGasLastCall("ViFiLens.float");
        lens.circulatingSupply(CCY);
        vm.snapshotGasLastCall("ViFiLens.circulatingSupply");
        lens.supplyBreakdown(CCY);
        vm.snapshotGasLastCall("ViFiLens.supplyBreakdown");
        lens.vFiatBalanceOf(address(0xB0B), CCY);
        vm.snapshotGasLastCall("ViFiLens.vFiatBalanceOf");
        lens.currencyDelta(address(this), bytes32(uint256(0xBEEF)));
        vm.snapshotGasLastCall("ViFiLens.currencyDelta");
        vm.snapshotValue("ViFiLens bytecode size", address(lens).code.length);
    }
}
