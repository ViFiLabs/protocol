// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Derives raw storage slots within ViFiCore's published ERC-7201 namespace.
/// @dev This is the single slot-derivation source for the core, router, lens, and
/// tests. It performs no reads: consumers load the returned slots from ViFiCore.
///
/// The offset table follows `DataTypes.CoreStorage`, which holds the field
/// order spec 6.5 publishes:
///
/// | Field        | Offset |
/// |--------------|--------|
/// | aU           | 0      |
/// | tU           | 1      |
/// | vfes         | 2      |
/// | currencyIds  | 3      |
/// | ayc          | 4      |
/// | roles        | 5-8    |
///
/// Within `vfes[currencyId]`, `config` begins at offset 17 and
/// `RegistrationConfig.fiatProxy` at offset 5, so `fiatProxy` is VFE offset 22.
/// These offsets are a public compatibility surface: reordering an indexed
/// storage struct is a breaking change even though ViFiCore is not upgradeable.
library CoreSlots {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Constant Variables                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice ERC-7201 root for the `vifi.core.main` namespace.
    /// @dev `keccak256(abi.encode(uint256(keccak256("vifi.core.main")) - 1)) & ~bytes32(uint256(0xff))`.
    bytes32 internal constant CORE_STORAGE_ROOT = 0x6711cf63105b4bc8a0325d65a62541c5b0e9ad9f71a4940096e9bef12b929200;

    uint256 internal constant A_U_OFFSET = 0;
    uint256 internal constant T_U_OFFSET = 1;
    uint256 internal constant VFES_OFFSET = 2;
    uint256 internal constant CURRENCY_IDS_OFFSET = 3;
    uint256 internal constant AYC_OFFSET = 4;
    uint256 internal constant ROLES_OFFSET = 5;

    uint256 internal constant VFE_CONFIG_OFFSET = 17;
    uint256 internal constant REGISTRATION_FIAT_PROXY_OFFSET = 5;
    uint256 internal constant VFE_FIAT_PROXY_OFFSET = VFE_CONFIG_OFFSET + REGISTRATION_FIAT_PROXY_OFFSET;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Slot Derivation                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function aUSlot() internal pure returns (bytes32) {
        return _topLevelSlot(A_U_OFFSET);
    }

    function tUSlot() internal pure returns (bytes32) {
        return _topLevelSlot(T_U_OFFSET);
    }

    function vfesSlot() internal pure returns (bytes32) {
        return _topLevelSlot(VFES_OFFSET);
    }

    function aycSlot() internal pure returns (bytes32) {
        return _topLevelSlot(AYC_OFFSET);
    }

    function rolesSlot() internal pure returns (bytes32) {
        return _topLevelSlot(ROLES_OFFSET);
    }

    function vfeBase(bytes32 currencyId) internal pure returns (bytes32) {
        return keccak256(abi.encode(currencyId, vfesSlot()));
    }

    function fiatProxySlot(bytes32 currencyId) internal pure returns (bytes32) {
        return bytes32(uint256(vfeBase(currencyId)) + VFE_FIAT_PROXY_OFFSET);
    }

    function aycBase(address adapter) internal pure returns (bytes32) {
        return keccak256(abi.encode(adapter, aycSlot()));
    }

    function _topLevelSlot(uint256 offset) private pure returns (bytes32) {
        return bytes32(uint256(CORE_STORAGE_ROOT) + offset);
    }
}
