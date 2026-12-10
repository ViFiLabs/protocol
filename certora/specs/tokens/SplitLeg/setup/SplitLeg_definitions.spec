// The helper functions of the SplitLeg properties spec, which imports this file.

function requireSplitLegLedger() {
    require(ghostSlTotalSupply256 == SL_BALANCES_SUM(),
        "TRUSTED: OpenZeppelin ERC20 keeps a leg's total supply equal to the sum of its balances, outside the audit");
    require(ghostSlBalances256[0] == 0,
        "TRUSTED: OpenZeppelin ERC20 never credits the zero address a leg balance, outside the audit");
}

function setupSplitLegValidState(env e) {
    setupSplitLeg(e);
    requireSplitLegLedger();
}

function SETUP_SL(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupSplitLeg(e);
}

function SETUP_FULL_SL(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupSplitLeg(e);
    requireSplitLegLedger();
}
