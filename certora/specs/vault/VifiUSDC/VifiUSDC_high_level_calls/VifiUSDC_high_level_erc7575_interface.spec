// The vault claims the ERC-7575 interface id, as ERC-7540 asks of a conforming vault. Own file: the vault alone, no neighbour models.

import "../setup/high_level/VifiUSDC_high_level_erc7575_interface_definitions.spec";

// --- high_level ---

// VU-HL-83: the vault claims the ERC-7575 interface id, as ERC-7540 asks of a conforming vault.
rule hlVuTheVaultClaimsTheErc7575InterfaceId() {
    assert(supportsInterface(to_bytes4(0x2f0a18c5)), "the vault claims the ERC-7575 interface id");
}
