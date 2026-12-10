// FT and RT: ERC20 legs on the shared token ledger whose mint and burn only their own core may call.

import "erc20.spec";

methods {
    // ASSERT: the leg refuses every caller but its core (NotMetaVifi); its receiver and supply prune as in mintERC20CVL
    function _.mint(address to, uint256 amount) external with (env e)
        => mintSplitLegCVL(calledContract, e.msg.sender, to, amount) expect void UNRESOLVED;

    // ASSERT: the leg refuses every caller but its core (NotMetaVifi) and a burn above the holder's balance
    function _.burn(address from, uint256 amount) external with (env e)
        => burnSplitLegCVL(calledContract, e.msg.sender, from, amount) expect void UNRESOLVED;
}

// The core each leg was deployed over: the leg's immutable metaVifi. Free until a scene binds the legs it names.
persistent ghost mapping(address => address) ghostSplitLegMetaVifi;

function mintSplitLegCVL(address leg, address caller, address to, uint256 amount) {
    require(caller == ghostSplitLegMetaVifi[leg], "ASSERT: NotMetaVifi, only the leg's core mints");
    require(mintERC20CVL(leg, to, amount), "ASSERT: the leg's mint succeeds");
}

function burnSplitLegCVL(address leg, address caller, address from, uint256 amount) {
    require(caller == ghostSplitLegMetaVifi[leg], "ASSERT: NotMetaVifi, only the leg's core burns");
    require(burnERC20CVL(leg, from, amount), "ASSERT: the leg's burn succeeds");
}

// Binds one leg the scene names to the core it was deployed over.
function setupSplitLeg(address leg, address core) {
    require(leg != 0 && core != 0, "TRUSTED: the factory deploys every leg at a nonzero address over a nonzero core");
    require(ghostSplitLegMetaVifi[leg] == core, "TRUSTED: the factory deploys each leg of a currency over this core");
    require(to_mathint(ghostERC20Decimals8[leg]) == 18, "TRUSTED: a leg keeps the OpenZeppelin default of 18 decimals");
}
