// The helper of the two capacity-draw runners, which import this file: the condition under which the core's draw
// view promises the vault's draw of its whole ceiling goes through.

// The vault draws, the protocol is not paused, and the core's idle USDC covers the ceiling, so the draw asks no venue.
function mvDrawOfTheCeilingCovered(env e, uint256 cap) returns bool {
    return cap > 0 && e.msg.sender == ghostMvVault && e.msg.value == 0
        && to_mathint(e.block.timestamp) >= ghostMvPausedUntil256
        && to_mathint(balanceOfERC20CVL(_MetaVifi.usdc(), _MetaVifi)) >= to_mathint(cap);
}
