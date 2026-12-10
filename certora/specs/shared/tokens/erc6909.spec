// ERC6909 ledger: balances per token, owner and id, allowances per id, operators; the issuer answers its own entries.

// Maximum number of distinct ERC6909 owners per (token contract, id) in the bounded set.
definition MAX_ERC6909_USERS() returns mathint = 3;

// Return true when the owner is an existing holder of the id
definition ERC6909_ACCOUNT_BOUNDS(address token, uint256 id, address owner) returns bool =
    ghostErc6909AccountsValues[token][id][0] == owner
    || ghostErc6909AccountsValues[token][id][1] == owner
    || ghostErc6909AccountsValues[token][id][2] == owner
    ;

// Key domain of a mirror over a real ledger: an existing holder, or the zero key, which holds nothing
definition ERC6909_ACCOUNT_BOUNDS_OR_ZERO(address token, uint256 id, address owner) returns bool =
    owner == 0 || ERC6909_ACCOUNT_BOUNDS(token, id, owner);

// The bounded holder set: MAX_ERC6909_USERS addresses per (token contract, id)
persistent ghost ghostErc6909Accounts(address, uint256, mathint) returns address {
    // UNSAFE: the holders of the bounded set are pairwise distinct
    axiom forall address token. forall uint256 id. forall mathint i. forall mathint j.
        i >= 0 && i < MAX_ERC6909_USERS()
        && j >= 0 && j < MAX_ERC6909_USERS()
        && i != j
        => ghostErc6909Accounts(token, id, i) != ghostErc6909Accounts(token, id, j);
}

persistent ghost mapping(address => mapping(uint256 => mapping(mathint => address))) ghostErc6909AccountsValues {
    // SAFE: values mirror the ghost function
    axiom forall address token. forall uint256 id. forall mathint i.
        ghostErc6909AccountsValues[token][id][i] == ghostErc6909Accounts(token, id, i);
    // SAFE: bounded holder addresses are non-zero
    axiom forall address token. forall uint256 id. forall mathint i.
        (i >= 0 && i < MAX_ERC6909_USERS())
        => ghostErc6909AccountsValues[token][id][i] != 0;
}

// The supply of each id equals the sum of its bounded holders' balances
definition ERC6909_TOTAL_SUPPLY_SOLVENCY() returns bool =
    forall address token. forall uint256 id.
        ghostERC6909TotalSupply256[token][id]
        == ghostERC6909Balances128[token][ghostErc6909AccountsValues[token][id][0]][id]
        + ghostERC6909Balances128[token][ghostErc6909AccountsValues[token][id][1]][id]
        + ghostERC6909Balances128[token][ghostErc6909AccountsValues[token][id][2]][id];

function setupERC6909() {
    require(ERC6909_TOTAL_SUPPLY_SOLVENCY(),
        "UNSAFE: no claim holder outside the bounded holder set"
    );
}

persistent ghost mapping(address => mapping(address => mapping(uint256 => mathint))) ghostERC6909Balances128 {
    init_state axiom forall address token. forall address owner. forall uint256 id.
        ghostERC6909Balances128[token][owner][id] == 0;
    // UNSAFE: a claim balance wider than 128 bits is out of scene
    axiom forall address token. forall address owner. forall uint256 id.
        ghostERC6909Balances128[token][owner][id] >= 0
        && ghostERC6909Balances128[token][owner][id] <= max_uint128;
}

persistent ghost mapping(address => mapping(address => mapping(address => mapping(uint256 => mathint))))
    ghostERC6909Allowances256 {
    init_state axiom forall address token. forall address owner. forall address spender. forall uint256 id.
        ghostERC6909Allowances256[token][owner][spender][id] == 0;
    // SAFE: the axiom restates the uint256 width of the allowance.
    axiom forall address token. forall address owner. forall address spender. forall uint256 id.
        ghostERC6909Allowances256[token][owner][spender][id] >= 0
        && ghostERC6909Allowances256[token][owner][spender][id] <= max_uint256;
}

persistent ghost mapping(address => mapping(address => mapping(address => bool))) ghostERC6909Operators {
    init_state axiom forall address token. forall address owner. forall address operator.
        !ghostERC6909Operators[token][owner][operator];
}

persistent ghost mapping(address => mapping(uint256 => mathint)) ghostERC6909TotalSupply256 {
    init_state axiom forall address token. forall uint256 id.
        ghostERC6909TotalSupply256[token][id] == 0;
    // SAFE: the axiom restates the uint256 width of the supply.
    axiom forall address token. forall uint256 id.
        ghostERC6909TotalSupply256[token][id] >= 0
        && ghostERC6909TotalSupply256[token][id] <= max_uint256;
}

function balanceOfERC6909CVL(address token, address owner, uint256 id) returns uint256 {
    require(ERC6909_ACCOUNT_BOUNDS_OR_ZERO(token, id, owner),
        "UNSAFE: the owner is zero or in the bounded holder set");
    return require_uint256(ghostERC6909Balances128[token][owner][id]);
}

function allowanceERC6909CVL(address token, address owner, address spender, uint256 id) returns uint256 {
    return require_uint256(ghostERC6909Allowances256[token][owner][spender][id]);
}

function isOperatorERC6909CVL(address token, address owner, address operator) returns bool {
    return ghostERC6909Operators[token][owner][operator];
}

function approveERC6909CVL(address token, address owner, address spender, uint256 id, uint256 amount) returns bool {
    ghostERC6909Allowances256[token][owner][spender][id] = amount;
    return true;
}

function setOperatorERC6909CVL(address token, address owner, address operator, bool approved) returns bool {
    ghostERC6909Operators[token][owner][operator] = approved;
    return true;
}

function transferERC6909CVL(address token, address sender, address receiver, uint256 id, uint256 amount) returns bool {
    require(ERC6909_ACCOUNT_BOUNDS(token, id, sender) && ERC6909_ACCOUNT_BOUNDS(token, id, receiver),
        "UNSAFE: sender and receiver are in the bounded holder set");
    require(ghostERC6909Balances128[token][sender][id] >= amount,
        "ASSERT: the sender's claim balance covers the amount");
    ghostERC6909Balances128[token][sender][id] = ghostERC6909Balances128[token][sender][id] - amount;
    ghostERC6909Balances128[token][receiver][id] = ghostERC6909Balances128[token][receiver][id] + amount;
    return true;
}

function transferFromERC6909CVL(
    address token,
    address caller,
    address sender,
    address receiver,
    uint256 id,
    uint256 amount
) returns bool {
    if (caller != sender && !ghostERC6909Operators[token][sender][caller]) {
        require(ghostERC6909Allowances256[token][sender][caller][id] >= amount,
            "ASSERT: the caller's allowance covers the amount");
        if (ghostERC6909Allowances256[token][sender][caller][id] != max_uint256) {
            ghostERC6909Allowances256[token][sender][caller][id] =
                ghostERC6909Allowances256[token][sender][caller][id] - amount;
        }
    }
    return transferERC6909CVL(token, sender, receiver, id, amount);
}

function mintERC6909CVL(address token, address receiver, uint256 id, uint256 amount) returns bool {
    require(ERC6909_ACCOUNT_BOUNDS(token, id, receiver),
        "UNSAFE: the receiver is in the bounded holder set");
    ghostERC6909Balances128[token][receiver][id] = ghostERC6909Balances128[token][receiver][id] + amount;
    ghostERC6909TotalSupply256[token][id] = ghostERC6909TotalSupply256[token][id] + amount;
    return true;
}

function burnERC6909CVL(address token, address sender, uint256 id, uint256 amount) returns bool {
    require(ERC6909_ACCOUNT_BOUNDS(token, id, sender),
        "UNSAFE: the holder is in the bounded holder set");
    require(ghostERC6909Balances128[token][sender][id] >= amount,
        "ASSERT: the holder's claim balance covers the burn");
    ghostERC6909Balances128[token][sender][id] = ghostERC6909Balances128[token][sender][id] - amount;
    ghostERC6909TotalSupply256[token][id] = ghostERC6909TotalSupply256[token][id] - amount;
    return true;
}
