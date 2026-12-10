// One floor for both legs, FT and RT: each conf verifies it against the one leg it compiles.

import "../../../shared/env.spec";

methods {
    function metaVifiExt() external returns (address) envfree;
}

definition EXCLUDED_FUNCTION_SL(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    ;

// Boundaries / domain constants
function setupBoundariesSplitLeg() {
}

function setupSplitLeg(env e) {
    setupEnv(e);
    setupBoundariesSplitLeg();
    require(e.msg.value == 0, "SCOPE: no function of the leg is payable");
    require(metaVifiExt() != 0 && metaVifiExt() != currentContract,
        "TRUSTED: the factory deploys each leg over its core, a nonzero contract other than the leg");
}

// OpenZeppelin ERC20 storage, slots 0 to 2

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostSlBalances256 {
    init_state axiom forall address a. ghostSlBalances256[a] == 0;
    // The sum over every holder is its own value, which the per holder axiom does not pin at the start.
    init_state axiom (usum address a. ghostSlBalances256[a]) == 0;
    axiom forall address a. ghostSlBalances256[a] >= 0 && ghostSlBalances256[a] <= max_uint256;
}

hook Sload uint256 val _balances[KEY address a] {
    require(require_uint256(ghostSlBalances256[a]) == val, "SAFE: binds the read to the holder's balance");
}

hook Sstore _balances[KEY address a] uint256 val {
    ghostSlBalances256[a] = val;
}

// Every holder, address(0) included: the rows are summed over all addresses, no holder set.
definition SL_BALANCES_SUM() returns mathint = (usum address a. ghostSlBalances256[a]);

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mapping(address => mathint)) ghostSlAllowances256 {
    init_state axiom forall address o. forall address s. ghostSlAllowances256[o][s] == 0;
    axiom forall address o. forall address s.
        ghostSlAllowances256[o][s] >= 0
        && ghostSlAllowances256[o][s] <= max_uint256;
}

hook Sload uint256 val _allowances[KEY address o][KEY address s] {
    require(require_uint256(ghostSlAllowances256[o][s]) == val,
        "SAFE: binds the read to the allowance the owner gave the spender");
}

hook Sstore _allowances[KEY address o][KEY address s] uint256 val {
    ghostSlAllowances256[o][s] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostSlTotalSupply256 {
    init_state axiom ghostSlTotalSupply256 == 0;
    axiom ghostSlTotalSupply256 >= 0 && ghostSlTotalSupply256 <= max_uint256;
}

hook Sload uint256 val _totalSupply {
    require(require_uint256(ghostSlTotalSupply256) == val, "SAFE: binds the read to the supply");
}

hook Sstore _totalSupply uint256 val {
    ghostSlTotalSupply256 = val;
}
