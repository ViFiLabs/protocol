// The vault claims the ERC-7575 interface id, as ERC-7540 asks of a conforming vault. Own file: the vault alone, no neighbour models.

import "../setup/unit/VifiUSDC_unit_tests_erc7575_interface_definitions.spec";

// --- unit_tests ---

// VU-UT-28: the vault claims the ERC-7575 interface id, as ERC-7540 asks of a conforming vault.
rule utVuTheVaultClaimsTheErc7575InterfaceId() {
    assert(supportsInterface(to_bytes4(0x2f0a18c5)), "the vault claims the ERC-7575 interface id");
}
