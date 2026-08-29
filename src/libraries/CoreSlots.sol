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

/// Within `vfes[currencyId]`, the supply tree fields:
/// | Field        | Offset |
/// |--------------|--------|
/// | yF           | 4      |
/// | wF           | 5      |
/// | wTknF        | 6      |
/// | zF           | 7      |
///
/// `config` begins at offset 17 and `RegistrationConfig.fiatProxy` at offset 6,
/// so `fiatProxy` is VFE offset 23. Three tail fields follow: `xSynF` at 29,
/// `params` at 30-32, and the Allocator's defend window at 33, which packs
/// `allocatorDefendedAmountInWindow` and `allocatorDefendWindowStart` into one
/// slot. The VFE is 34 slots.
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

    uint256 internal constant VFE_Y_F_OFFSET = 4;
    uint256 internal constant VFE_W_F_OFFSET = 5;
    uint256 internal constant VFE_W_TKN_F_OFFSET = 6;
    uint256 internal constant VFE_Z_F_OFFSET = 7;
    uint256 internal constant VFE_CONFIG_OFFSET = 17;
    uint256 internal constant VFE_PARAMS_OFFSET = 30;
    uint256 internal constant REGISTRATION_FIAT_PROXY_OFFSET = 6;
    uint256 internal constant VFE_FIAT_PROXY_OFFSET = VFE_CONFIG_OFFSET + REGISTRATION_FIAT_PROXY_OFFSET;
    /// @dev Appended tail field (spec 6.5 append-only rule): after config
    /// (17-25), status (26), lockedRate (27), thetaBreachedAt (28).
    uint256 internal constant VFE_X_SYN_F_OFFSET = 29;
    /// @dev The last tail field, after `params` (30-32). One slot for both
    /// halves of the defend window: a uint192 spend and a uint64 start.
    uint256 internal constant VFE_ALLOCATOR_DEFEND_OFFSET = 33;

    /// @dev v4 ERC6909's sequential base slots (ViFiCoreStorage declares no
    /// sequential storage, so the inherited bases sit at slots 0/1/2:
    /// isOperator, balanceOf, allowance). Spec 6.5, mixed-layout rule.
    uint256 internal constant ERC6909_BALANCE_OF_SLOT = 1;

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

    function yFSlot(bytes32 currencyId) internal pure returns (bytes32) {
        return bytes32(uint256(vfeBase(currencyId)) + VFE_Y_F_OFFSET);
    }

    function wFSlot(bytes32 currencyId) internal pure returns (bytes32) {
        return bytes32(uint256(vfeBase(currencyId)) + VFE_W_F_OFFSET);
    }

    function wTknFSlot(bytes32 currencyId) internal pure returns (bytes32) {
        return bytes32(uint256(vfeBase(currencyId)) + VFE_W_TKN_F_OFFSET);
    }

    function zFSlot(bytes32 currencyId) internal pure returns (bytes32) {
        return bytes32(uint256(vfeBase(currencyId)) + VFE_Z_F_OFFSET);
    }

    function xSynFSlot(bytes32 currencyId) internal pure returns (bytes32) {
        return bytes32(uint256(vfeBase(currencyId)) + VFE_X_SYN_F_OFFSET);
    }

    function aycBase(address adapter) internal pure returns (bytes32) {
        return keccak256(abi.encode(adapter, aycSlot()));
    }

    /// @dev balanceOf is mapping(address owner => mapping(uint256 id => uint256)).
    function erc6909BalanceSlot(address owner, uint256 id) internal pure returns (bytes32) {
        return keccak256(abi.encode(id, keccak256(abi.encode(owner, ERC6909_BALANCE_OF_SLOT))));
    }

    function _topLevelSlot(uint256 offset) private pure returns (bytes32) {
        return bytes32(uint256(CORE_STORAGE_ROOT) + offset);
    }
}
