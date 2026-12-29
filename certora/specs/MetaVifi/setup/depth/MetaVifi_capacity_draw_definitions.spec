// The helpers of the capacity-draw rules, which import this file: each condition under which the core's draw view
// promises the vault's draw of its whole ceiling goes through, named for what it says.

// The draw asks for a positive amount.
function mvDrawIsPositive(uint256 cap) returns bool {
    return cap > 0;
}

// The vault is the caller.
function mvDrawCalledByTheVault(env e) returns bool {
    return e.msg.sender == ghostMvVault;
}

// The call sends no ether.
function mvDrawSendsNoEther(env e) returns bool {
    return e.msg.value == 0;
}

// The protocol is not paused.
function mvDrawWhileNotPaused(env e) returns bool {
    return to_mathint(e.block.timestamp) >= ghostMvPausedUntil256;
}

// The core's idle USDC covers the draw, so the draw asks no venue.
function mvDrawCoveredByIdleUsdc(uint256 cap) returns bool {
    return to_mathint(balanceOfERC20CVL(_MetaVifi.usdc(), _MetaVifi)) >= to_mathint(cap);
}

// All five: the vault draws a positive amount, with no ether, while not paused, and idle USDC covers it.
function mvDrawOfTheCeilingCovered(env e, uint256 cap) returns bool {
    return mvDrawIsPositive(cap) && mvDrawCalledByTheVault(e) && mvDrawSendsNoEther(e) && mvDrawWhileNotPaused(e)
        && mvDrawCoveredByIdleUsdc(cap);
}
