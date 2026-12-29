// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ICoreState} from "src/interfaces/core/ICoreState.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Typed reads of the core's storage through extsload, for the values the core has no getter for
/// @dev Internal throughout, so a caller carries the code and the core does not. The slot numbers follow the
/// core's storage layout, which is append-only, so an upgrade never moves them
library CoreStateLib {
    uint256 internal constant COSIGNED_AT_SLOT = 11;
    uint256 internal constant DEFEND_SPENT_SLOT = 12;
    uint256 internal constant OTC_SLOT = 14;
    // The venue registry starts at slot 21, and its silentSince mapping is the fourth word of it.
    uint256 internal constant SILENT_SINCE_SLOT = 24;
    uint256 internal constant THETA_CLOCK_SLOT = 37;
    uint256 internal constant DEPTH_NEXT_AT_SLOT = 38;
    uint256 internal constant GENESIS_D_SLOT = 39;
    uint256 internal constant PENDING_LOSS_SINCE_SLOT = 40;

    // OtcLib's ERC-7201 location. Its observer words are the mapping at the start of that struct.
    bytes32 internal constant OTC_OBSERVER_LOCATION =
        keccak256(abi.encode(uint256(keccak256("vifi.storage.OtcLib")) - 1)) & ~bytes32(uint256(0xff));

    /// @dev The two door prices and the two floors of ccy's OTC desk. Prices are fiat per USD, WAD
    function otc(ICoreState core, bytes32 ccy) internal view returns (DataTypes.OtcState memory s) {
        uint256 slot = uint256(_mappingSlot(ccy, OTC_SLOT));
        uint256 first = uint256(core.extsload(bytes32(slot)));
        uint256 second = uint256(core.extsload(bytes32(slot + 1)));
        // forge-lint: disable-next-line(unsafe-typecast) , each field is half of a packed word
        s.pFwd = uint128(first);
        // forge-lint: disable-next-line(unsafe-typecast) , each field is half of a packed word
        s.floorZF = uint128(first >> 128);
        // forge-lint: disable-next-line(unsafe-typecast) , each field is half of a packed word
        s.floorZR = uint128(second);
        // forge-lint: disable-next-line(unsafe-typecast) , each field is half of a packed word
        s.pRev = uint128(second >> 128);
    }

    /// @dev The observer word for ccy: the street price at the first core touch of block blockLow and the
    /// reverse high-water mark. The first expansion or contraction of a block writes it
    function otcSnapshot(ICoreState core, bytes32 ccy) internal view returns (DataTypes.OtcSnapshot memory w) {
        uint256 word = uint256(core.extsload(keccak256(abi.encode(ccy, OTC_OBSERVER_LOCATION))));
        // forge-lint: disable-next-line(unsafe-typecast) , each field is the low bits of the shifted word
        w.sBlock = uint96(word);
        // forge-lint: disable-next-line(unsafe-typecast) , each field is the low bits of the shifted word
        w.mark = uint96(word >> 96);
        // forge-lint: disable-next-line(unsafe-typecast) , each field is the low bits of the shifted word
        w.blockLow = uint32(word >> 192);
        // forge-lint: disable-next-line(unsafe-typecast) , each field is the low bits of the shifted word
        w.markTime = uint32(word >> 224);
    }

    /// @dev When the Guardian last co-signed termination of id, in unix seconds; zero if never
    function cosignedAtOf(ICoreState core, bytes32 id) internal view returns (uint256) {
        return uint256(core.extsload(_mappingSlot(id, COSIGNED_AT_SLOT)));
    }

    /// @dev What the Allocator has moved into id's headroom in the current defend window, USDC 6 dp
    function defendSpentOf(ICoreState core, bytes32 id) internal view returns (uint256) {
        return uint256(core.extsload(_mappingSlot(id, DEFEND_SPENT_SLOT)));
    }

    /// @dev When venue's current silence was first found, in unix seconds; zero if none is stamped. The freeze
    /// window ends at this time plus the venue's freeze window, and a write-down is admitted one day before that
    function silentSince(ICoreState core, address venue) internal view returns (uint256) {
        return uint256(core.extsload(keccak256(abi.encode(venue, SILENT_SINCE_SLOT))));
    }

    /// @dev When id's open theta breach record was first measured, in unix seconds; zero if no record is open
    function thetaBreachedAtOf(ICoreState core, bytes32 id) internal view returns (uint256) {
        // breachedAt is the lowest 40 bits of the packed clock word.
        // forge-lint: disable-next-line(unsafe-typecast) , the field is the low 40 bits
        return uint40(uint256(core.extsload(_mappingSlot(id, THETA_CLOCK_SLOT))));
    }

    /// @dev The earliest time either depth direction can run again, in unix seconds
    function depthNextAt(ICoreState core) internal view returns (uint256) {
        return uint256(core.extsload(bytes32(DEPTH_NEXT_AT_SLOT)));
    }

    /// @dev The ssAMM pool's invariant D at genesis, WAD; zero before the Issuer's seed deposit
    function genesisDOf(ICoreState core, bytes32 id) internal view returns (uint256) {
        return uint256(core.extsload(_mappingSlot(id, GENESIS_D_SLOT)));
    }

    /// @dev When the loss that is still unbooked was first found, in unix seconds; zero when none is pending.
    /// It is read at marks and raises, so it can lag the books. Do not use it to decide a payment
    function pendingLossSince(ICoreState core) internal view returns (uint256) {
        return uint256(core.extsload(bytes32(PENDING_LOSS_SINCE_SLOT)));
    }

    function _mappingSlot(bytes32 key, uint256 slot) private pure returns (bytes32) {
        return keccak256(abi.encode(key, slot));
    }
}
