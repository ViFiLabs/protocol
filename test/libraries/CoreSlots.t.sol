// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {CoreSlots} from "src/libraries/CoreSlots.sol";
import {CoreStorageHarness} from "test/utils/CoreStorageHarness.sol";

/// @notice Differential suite for the shared CoreStorage slot derivation.
/// Values enter through the typed storage accessor and leave through ViFiCore's
/// public `extsload`, so a wrong but plausible offset fails mechanically.
contract CoreSlotsTest is Test {
    uint256 internal constant C = 0xCAFE00;
    uint256 internal constant A = 0xD00D00;

    bytes32 internal constant CCY = keccak256("TTD.v1");
    bytes32 internal constant UNKNOWN_CCY = keccak256("UNKNOWN.v1");
    address internal constant ADAPTER = address(0xADA);
    address internal constant REPLACEMENT_PROXY = address(0xA11CE);

    CoreStorageHarness internal h;

    function setUp() public {
        h = new CoreStorageHarness();
    }

    function _read(bytes32 slot) internal view returns (bytes32) {
        return h.extsload(slot);
    }

    function _asWord(address value) internal pure returns (bytes32) {
        return bytes32(uint256(uint160(value)));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Root and Top Level                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_root_matchesCoreStorageAccessor() public view {
        assertEq(CoreSlots.CORE_STORAGE_ROOT, h.root());
    }

    function test_topLevelSlots_matchTypedStorageGroundTruth() public {
        h.seedSingleton();
        h.seedVfe(CCY);
        h.seedAyc(ADAPTER);

        assertEq(uint256(_read(CoreSlots.aUSlot())), C + 0, "aU");
        assertEq(uint256(_read(CoreSlots.tUSlot())), C + 1, "tU");

        assertEq(_read(CoreSlots.vfesSlot()), bytes32(0), "vfes mapping marker");
        assertEq(uint256(_read(CoreSlots.vfeBase(CCY))), C + 0, "vfes[ccy].sU");

        assertEq(_read(CoreSlots.aycSlot()), bytes32(0), "ayc mapping marker");
        assertEq(uint256(_read(CoreSlots.aycBase(ADAPTER))), A + 0, "ayc[adapter].balance");

        bytes32 roles = CoreSlots.rolesSlot();
        assertEq(uint256(_read(roles)), C + 4, "roles.owner");
        assertEq(uint256(_read(bytes32(uint256(roles) + 1))), C + 5, "roles.curator");
        assertEq(uint256(_read(bytes32(uint256(roles) + 2))), C + 6, "roles.allocator");
        assertEq(uint256(_read(bytes32(uint256(roles) + 3))), C + 7, "roles.guardian");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     VFE Slot Derivation                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_fiatProxySlot_matchesGroundTruthAndPreservesAdjacentFields() public {
        h.seedVfe(CCY);

        bytes32 slot = CoreSlots.fiatProxySlot(CCY);
        assertEq(uint256(slot) - uint256(CoreSlots.vfeBase(CCY)), 23, "VFE fiatProxy offset");

        bytes32 beforeSlot = bytes32(uint256(slot) - 1);
        bytes32 afterSlot = bytes32(uint256(slot) + 1);
        bytes32 beforeValue = _read(beforeSlot);
        bytes32 afterValue = _read(afterSlot);

        h.seedFiatProxy(CCY, REPLACEMENT_PROXY);

        assertEq(_read(slot), _asWord(REPLACEMENT_PROXY), "fiatProxy");
        assertEq(_read(beforeSlot), beforeValue, "packed gate timestamps unchanged");
        assertEq(_read(afterSlot), afterValue, "gamma unchanged");
        assertEq(uint256(beforeValue), 0xAA | (uint256(0xBB) << 64), "distinct prior sentinel");
        assertEq(uint256(afterValue), C + 24, "distinct next sentinel");
    }

    /// @dev The published `params` offset proved against the compiler rather
    /// than against its own literal: an offset-keyed sentinel enters through
    /// the typed accessor and leaves through `extsload` at the derived slot,
    /// so a `params` that moves fails here. All three fields are read, since
    /// the offset names the struct and only its head would catch a shift.
    function test_vfeParamsSlots_matchTypedStorageGroundTruth() public {
        h.seedVfe(CCY);

        uint256 params = uint256(CoreSlots.vfeBase(CCY)) + CoreSlots.VFE_PARAMS_OFFSET;
        assertEq(uint256(_read(bytes32(params))), C + 30, "params.rrMax");
        assertEq(uint256(_read(bytes32(params + 1))), C + 31, "params.fundingN");
        assertEq(uint256(_read(bytes32(params + 2))), C + 32, "params.deployEpochCap");
    }

    /// @dev The same proof for the VFE's last slot, which packs two fields. The
    /// whole word is read, so a change to either half's width fails here.
    function test_vfeAllocatorDefendSlot_matchesTypedStorageGroundTruth() public {
        h.seedVfe(CCY);

        uint256 defend = uint256(CoreSlots.vfeBase(CCY)) + CoreSlots.VFE_ALLOCATOR_DEFEND_OFFSET;
        assertEq(uint256(_read(bytes32(defend))), (C + 33) | (uint256(0xE3) << 192), "packed defend window");
    }

    function test_fiatProxySlot_hostileKeysDoNotAlias() public {
        uint256 lowBits = 0xC0FFEE;
        bytes32 addressShapedCcy = bytes32(lowBits);
        bytes32 highBitCcy = bytes32((uint256(1) << 160) | lowBits);
        address addressShapedProxy = address(0xA11CE);
        address highBitProxy = address(0xB0B);

        h.seedFiatProxy(addressShapedCcy, addressShapedProxy);
        h.seedFiatProxy(highBitCcy, highBitProxy);

        bytes32 addressShapedSlot = CoreSlots.fiatProxySlot(addressShapedCcy);
        bytes32 highBitSlot = CoreSlots.fiatProxySlot(highBitCcy);
        assertTrue(addressShapedSlot != highBitSlot, "high 96 bits must reach the slot");
        assertEq(_read(addressShapedSlot), _asWord(addressShapedProxy), "address-shaped id");
        assertEq(_read(highBitSlot), _asWord(highBitProxy), "versioned id");
    }

    function test_fiatProxySlot_unregisteredCurrencyReadsZero() public view {
        assertEq(_read(CoreSlots.fiatProxySlot(UNKNOWN_CCY)), bytes32(0));
    }

    function test_fuzz_fiatProxySlot_readsRegisteredCurrency(bytes32 ccy, uint160 rawProxy) public {
        uint160 proxyBits = uint160(bound(uint256(rawProxy), 1, type(uint160).max));
        address proxy = address(proxyBits);
        h.seedFiatProxy(ccy, proxy);
        assertEq(_read(CoreSlots.fiatProxySlot(ccy)), _asWord(proxy));
    }

    function test_vfeSupplySlots_matchTypedStorageGroundTruth() public {
        h.seedVfe(CCY);
        assertEq(uint256(_read(CoreSlots.yFSlot(CCY))), C + 4, "yF");
        assertEq(uint256(_read(CoreSlots.wFSlot(CCY))), C + 5, "wF");
        assertEq(uint256(_read(CoreSlots.wTknFSlot(CCY))), C + 6, "wTknF");
        assertEq(uint256(_read(CoreSlots.zFSlot(CCY))), C + 7, "zF");
        assertEq(uint256(_read(CoreSlots.xSynFSlot(CCY))), C + 29, "xSynF");
    }

    function test_vfeSupplySlots_unknownCurrencyReadsZero() public view {
        assertEq(_read(CoreSlots.wFSlot(UNKNOWN_CCY)), bytes32(0), "unknown wF");
        assertEq(_read(CoreSlots.xSynFSlot(UNKNOWN_CCY)), bytes32(0), "unknown xSynF");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   ERC-6909 Balance Slots                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_erc6909BalanceSlot_matchesPublicGetter() public {
        address owner = address(0xB0B);
        h.mint6909(owner, CCY, 1234);
        bytes32 slot = CoreSlots.erc6909BalanceSlot(owner, uint256(CCY));
        assertEq(uint256(_read(slot)), h.balanceOf(owner, uint256(CCY)), "sequential regime decode");
        assertEq(uint256(_read(slot)), 1234, "value");
    }

    function test_fuzz_erc6909BalanceSlot_matchesPublicGetter(address owner, bytes32 ccy, uint256 amount) public {
        h.mint6909(owner, ccy, amount);
        assertEq(
            uint256(_read(CoreSlots.erc6909BalanceSlot(owner, uint256(ccy)))),
            h.balanceOf(owner, uint256(ccy)),
            "fuzzed sequential decode"
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Batched Reads                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_extsload_contiguousBatchEqualsSingleReads() public {
        h.seedSingleton();
        bytes32 startSlot = CoreSlots.aUSlot();
        bytes32[] memory values = h.extsload(startSlot, 8);

        assertEq(values.length, 8);
        for (uint256 i = 0; i < values.length; i++) {
            assertEq(values[i], _read(bytes32(uint256(startSlot) + i)), "contiguous batch");
        }
    }

    function test_extsload_sparseBatchEqualsSingleReads() public {
        h.seedSingleton();
        h.seedFiatProxy(CCY, REPLACEMENT_PROXY);

        bytes32[] memory slots = new bytes32[](4);
        slots[0] = CoreSlots.aUSlot();
        slots[1] = CoreSlots.tUSlot();
        slots[2] = CoreSlots.rolesSlot();
        slots[3] = CoreSlots.fiatProxySlot(CCY);

        bytes32[] memory values = h.extsload(slots);
        assertEq(values.length, slots.length);
        for (uint256 i = 0; i < values.length; i++) {
            assertEq(values[i], _read(slots[i]), "sparse batch");
        }
    }

    function test_extsload_reachableThroughIViFiCore() public {
        h.seedFiatProxy(CCY, REPLACEMENT_PROXY);
        IViFiCore core = IViFiCore(address(h));
        assertEq(core.extsload(CoreSlots.fiatProxySlot(CCY)), _asWord(REPLACEMENT_PROXY));
    }
}
