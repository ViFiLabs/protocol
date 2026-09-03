// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {CoreStorageHarness} from "test/utils/CoreStorageHarness.sol";

/// @notice Layout suite for the ERC-7201 CoreStorage namespace: the root is
/// asserted against the 7201 formula, and every published offset is proven by
/// seeding an offset-keyed sentinel through the accessor and reading the raw
/// slot back with `vm.load`. The snapshot test freezes root + offsets into
/// `snapshots/` — with FORGE_SNAPSHOT_CHECK=true any layout drift fails CI.
contract ViFiCoreStorageTest is Test {
    uint256 internal constant C = 0xCAFE00;
    uint256 internal constant B = 0xBEEF00;
    uint256 internal constant A = 0xD00D00;

    bytes32 internal constant CCY = keccak256("TTD.v1");
    bytes32 internal constant WRAPPER = keccak256("wTTD");
    address internal constant HOLDER = address(0xB0B);
    address internal constant ADAPTER = address(0xADA);

    CoreStorageHarness internal h;

    function setUp() public {
        h = new CoreStorageHarness();
    }

    /// @dev Independent recomputation — never reads the published constant.
    function _root() internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(uint256(keccak256("vifi.core.main")) - 1)) & ~bytes32(uint256(0xff)));
    }

    function _load(uint256 slot) internal view returns (uint256) {
        return uint256(vm.load(address(h), bytes32(slot)));
    }

    function _vfeBase(bytes32 ccy) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(ccy, _root() + 2)));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            root                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_coreStorageRoot_matchesErc7201Formula() public view {
        assertEq(uint256(h.root()), _root());
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     singleton offsets                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_layout_singletonOffsets() public {
        h.seedSingleton();
        uint256 r = _root();
        assertEq(_load(r + 0), C + 0, "aU");
        assertEq(_load(r + 1), C + 1, "tU");
        assertEq(_load(r + 5), C + 4, "roles.owner");
        assertEq(_load(r + 6), C + 5, "roles.curator");
        assertEq(_load(r + 7), C + 6, "roles.allocator");
        assertEq(_load(r + 8), C + 7, "roles.guardian");

        h.seedCurrencyId(CCY);
        assertEq(_load(r + 3), 1, "currencyIds.length");
        uint256 firstCurrencyIdSlot = uint256(keccak256(abi.encode(r + 3)));
        assertEq(_load(firstCurrencyIdSlot), uint256(CCY), "currencyIds[0]");

        // `roles` is a four-address struct, so it spans r+5 to r+8 and the
        // appended registry lands at r+9 - not r+6, which the field order
        // alone would suggest.
        h.seedAdapter(ADAPTER);
        assertEq(_load(r + 9), 1, "adapters.length");
        uint256 firstAdapterSlot = uint256(keccak256(abi.encode(r + 9)));
        assertEq(_load(firstAdapterSlot), uint256(uint160(ADAPTER)), "adapters[0]");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        VFE offsets                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_layout_vfeOffsets() public {
        h.seedVfe(CCY);
        uint256 v = _vfeBase(CCY);
        assertEq(_load(v + 0), C + 0, "sU");
        assertEq(_load(v + 1), C + 1, "sR");
        assertEq(_load(v + 2), C + 2, "sF");
        assertEq(_load(v + 3), C + 3, "xR");
        assertEq(_load(v + 4), C + 4, "yF");
        assertEq(_load(v + 5), C + 5, "wF");
        assertEq(_load(v + 6), C + 6, "wTknF");
        assertEq(_load(v + 7), C + 7, "zF");
        assertEq(_load(v + 8), C + 8, "zR");
        assertEq(_load(v + 9), C + 9, "eU");
        assertEq(_load(v + 10), C + 10, "qU");
        assertEq(_load(v + 11), C + 11, "bU");
        assertEq(_load(v + 12), C + 12, "hU");
        assertEq(_load(v + 13), C + 13, "sL");
        assertEq(_load(v + 14), C + 14, "oR");
        assertEq(_load(v + 15), 0xE1, "oRTimestamp (uint64, low bytes)");
        // v + 16 is the books mapping marker slot (always zero)
        assertEq(_load(v + 17), uint160(C + 17), "config.issuer");
        assertEq(_load(v + 18), C + 18, "config.iR");
        assertEq(_load(v + 19), uint160(C + 19), "config.oracleGate");
        assertEq(_load(v + 20), C + 20, "config.gateConfig.b");
        assertEq(_load(v + 21), C + 21, "config.gateConfig.m");
        assertEq(_load(v + 22), 0xAA | (uint256(0xBB) << 64), "config.gateConfig tauO|tauStale packed");
        assertEq(_load(v + 23), uint160(C + 23), "config.fiatProxy");
        assertEq(_load(v + 24), C + 24, "config.gamma");
        assertEq(_load(v + 25), C + 25, "config.alphaShare");
        assertEq(_load(v + 26), 1, "status (Terminated ordinal)");
        assertEq(_load(v + 27), C + 27, "lockedRate");
        assertEq(_load(v + 28), 0xE2, "thetaBreachedAt");
        assertEq(_load(v + 29), C + 29, "xSynF");
        assertEq(_load(v + 30), C + 30, "params.rrMax");
        assertEq(_load(v + 31), C + 31, "params.fundingN");
        assertEq(_load(v + 32), C + 32, "params.deployEpochCap");
        assertEq(_load(v + 33), (C + 33) | (uint256(0xE3) << 192), "allocator defend window packed slot");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              wrapper book and guarantor offsets            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_layout_wrapperBookOffsets() public {
        h.seedBook(CCY, WRAPPER, HOLDER);
        uint256 w = uint256(keccak256(abi.encode(WRAPPER, _vfeBase(CCY) + 16)));
        assertEq(_load(w + 0), B + 0, "xSynF");
        assertEq(_load(w + 1), B + 1, "yRwaF");
        assertEq(_load(w + 2), B + 2, "guarantor.sG");
        assertEq(_load(w + 3), B + 3, "guarantor.aB");
        assertEq(_load(uint256(keccak256(abi.encode(HOLDER, w + 4)))), B + 4, "guarantor.gI[holder]");
        assertEq(_load(uint256(keccak256(abi.encode(HOLDER, w + 5)))), B + 5, "guarantor.dI[holder]");
        uint256 lenSlot = uint256(keccak256(abi.encode(HOLDER, w + 6)));
        assertEq(_load(lenSlot), 1, "guarantor.pending[holder].length");
        uint256 elem = uint256(keccak256(abi.encode(lenSlot)));
        assertEq(_load(elem + 0), B + 6, "pending[0].shares");
        assertEq(_load(elem + 1), 0xCC, "pending[0].releasableAt");
        assertEq(_load(w + 7), B + 7, "cfg.aSS");
        assertEq(_load(w + 8), B + 8, "cfg.fSS");
        assertEq(_load(w + 9), 0xDD, "cfg.tau");
        // Appended after `cfg` rather than inside `guarantor`: that struct
        // inlines here, so growing it would have walked `cfg` off offset 7.
        assertEq(_load(w + 10), B + 9, "pendingShares");
        // Appended after `pendingShares` rather than inside `cfg`, for the
        // same reason one field up: `cfg` inlines here too.
        assertEq(_load(w + 11), B + 10, "rwaScale");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        AYC offsets                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_layout_aycOffsets() public {
        h.seedAyc(ADAPTER);
        uint256 p = uint256(keccak256(abi.encode(ADAPTER, _root() + 4)));
        assertEq(_load(p + 0), A + 0, "balance");
        assertEq(_load(p + 1), A + 1, "exposureCap");
        assertEq(_load(p + 2), A + 2, "haircut");
        assertEq(_load(p + 3), A + 3, "trustBand");
        assertEq(
            _load(p + 4),
            0xEE | (uint256(0xFF) << 64) | (uint256(0xAA) << 128),
            "staleness|harvestCadence|lastMarkAt packed"
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       layout freeze                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The committed offsets table: with FORGE_SNAPSHOT_CHECK=true any
    /// change to the root or an offset fails CI until the snapshot is
    /// consciously re-recorded. Offsets are relative; the sweep tests above
    /// prove them against the compiler, this test publishes them.
    function test_layout_snapshotFreeze() public {
        vm.snapshotValue("CoreStorage erc7201 root", uint256(h.root()));
        vm.snapshotValue("CoreStorage.aU offset", 0);
        vm.snapshotValue("CoreStorage.tU offset", 1);
        vm.snapshotValue("CoreStorage.vfes offset", 2);
        vm.snapshotValue("CoreStorage.currencyIds offset", 3);
        vm.snapshotValue("CoreStorage.ayc offset", 4);
        vm.snapshotValue("CoreStorage.roles offset", 5);
        vm.snapshotValue("CoreStorage.adapters offset", 9);
        vm.snapshotValue("VFE.sU offset", 0);
        vm.snapshotValue("VFE.sR offset", 1);
        vm.snapshotValue("VFE.sF offset", 2);
        vm.snapshotValue("VFE.xR offset", 3);
        vm.snapshotValue("VFE.yF offset", 4);
        vm.snapshotValue("VFE.wF offset", 5);
        vm.snapshotValue("VFE.wTknF offset", 6);
        vm.snapshotValue("VFE.zF offset", 7);
        vm.snapshotValue("VFE.zR offset", 8);
        vm.snapshotValue("VFE.eU offset", 9);
        vm.snapshotValue("VFE.qU offset", 10);
        vm.snapshotValue("VFE.bU offset", 11);
        vm.snapshotValue("VFE.hU offset", 12);
        vm.snapshotValue("VFE.sL offset", 13);
        vm.snapshotValue("VFE.oR offset", 14);
        vm.snapshotValue("VFE.oRTimestamp offset", 15);
        vm.snapshotValue("VFE.books offset", 16);
        vm.snapshotValue("VFE.config offset", 17);
        vm.snapshotValue("RegistrationConfig.issuer offset", 0);
        vm.snapshotValue("RegistrationConfig.iR offset", 1);
        vm.snapshotValue("RegistrationConfig.oracleGate offset", 2);
        vm.snapshotValue("RegistrationConfig.gateConfig offset", 3);
        vm.snapshotValue("RegistrationConfig.fiatProxy offset", 6);
        vm.snapshotValue("VFE.status offset", 26);
        vm.snapshotValue("VFE.lockedRate offset", 27);
        vm.snapshotValue("VFE.thetaBreachedAt offset", 28);
        vm.snapshotValue("VFE.xSynF offset", 29);
        vm.snapshotValue("VFE.params offset", 30);
        vm.snapshotValue("VFE.allocatorDefendedAmountInWindow offset", 33);
        vm.snapshotValue("VFE.allocatorDefendWindowStart offset", 33);
        vm.snapshotValue("WrapperBook.xSynF offset", 0);
        vm.snapshotValue("WrapperBook.yRwaF offset", 1);
        vm.snapshotValue("WrapperBook.guarantor offset", 2);
        vm.snapshotValue("WrapperBook.cfg offset", 7);
        vm.snapshotValue("WrapperBook.pendingShares offset", 10);
        vm.snapshotValue("WrapperBook.rwaScale offset", 11);
        vm.snapshotValue("AYCPosition.balance offset", 0);
        vm.snapshotValue("AYCPosition.exposureCap offset", 1);
        vm.snapshotValue("AYCPosition.haircut offset", 2);
        vm.snapshotValue("AYCPosition.trustBand offset", 3);
        vm.snapshotValue("AYCPosition.staleness offset", 4);
        vm.snapshotValue("AYCPosition.lastMarkAt offset", 4);
    }
}
