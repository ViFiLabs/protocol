// The two token reads of the waterfall slice's scenes, which compile no token: one free value per token in each rule.

// Never written, so a token's reads in a rule all see one value: sound for the mark's steps, which move no token.
// UNSAFE: the nav slices read at most three currencies or venues; we lose a longer list
methods {
    function _.totalSupply() external => wfTokenSupplyCVL(calledContract) expect uint256 UNRESOLVED;
    // UNSAFE: cuts every venue draw of AycLib.fund: its balance re-read sees no gain, so it reverts VenueCannotPay
    function _.balanceOf(address account) external
        => wfTokenBalanceCVL(calledContract, account) expect uint256 UNRESOLVED;
}

persistent ghost mapping(address => uint256) ghostWfTokenSupply;

persistent ghost mapping(address => mapping(address => uint256)) ghostWfTokenBalance;

function wfTokenSupplyCVL(address token) returns uint256 {
    return ghostWfTokenSupply[token];
}

function wfTokenBalanceCVL(address token, address account) returns uint256 {
    return ghostWfTokenBalance[token][account];
}
