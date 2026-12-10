// UNSAFE: a fee-charging or rebasing token is out of scene

// Every external entry below is UNRESOLVED, so it answers only a call whose receiver no conf compiles (USDC, rwaFiat,
// sUSDS, FT, RT). A compiled contract with the same selectors, the vault share above all, runs its own code.
methods {
    function _.balanceOf(address account) external
        => balanceOfERC20CVL(calledContract, account) expect uint256 UNRESOLVED;

    // TRUSTED: every modelled token reports a fixed decimals(), a client rule for the rwaFiat (AUDIT_READINESS.md)
    function _.decimals() external
        => require_uint8(ghostERC20Decimals8[calledContract]) expect uint8 UNRESOLVED;

    function _.totalSupply() external
        => require_uint256(ghostERC20TotalSupply256[calledContract]) expect uint256 UNRESOLVED;

    // UNSAFE: drops the refusal a paused token or a blacklisted or frozen account raises, so an approval lands
    function _.approve(address spender, uint256 amount) external with (env e)
        => approveERC20CVL(calledContract, e.msg.sender, spender, amount) expect bool UNRESOLVED;

    // UNSAFE: drops the refusal a paused token or a blacklisted or frozen account raises, so a transfer lands
    function _.transfer(address to, uint256 amount) external with (env e)
        => transferERC20CVL(calledContract, e.msg.sender, to, amount) expect bool UNRESOLVED;

    // UNSAFE: drops the refusal a paused token or a blacklisted or frozen account raises, so a pull lands
    function _.transferFrom(address from, address to, uint256 amount) external with (env e)
        => transferFromERC20CVL(calledContract, e.msg.sender, from, to, amount) expect bool UNRESOLVED;

    function _.allowance(address owner, address spender) external
        => require_uint256(ghostERC20Allowances256[calledContract][owner][spender]) expect uint256 UNRESOLVED;
}

// Maximum number of distinct ERC20 account addresses in the bounded set.
definition MAX_ERC20_USERS() returns mathint = 5;

// Return true when address is an existing ERC20 account
definition ERC20_ACCOUNT_BOUNDS(address token, address account) returns bool =
    ghostErc20AccountsValues[token][0] == account
    || ghostErc20AccountsValues[token][1] == account
    || ghostErc20AccountsValues[token][2] == account
    || ghostErc20AccountsValues[token][3] == account
    || ghostErc20AccountsValues[token][4] == account
    ;

// Key domain of a mirror over a real ledger: an existing account, or the zero key, which holds nothing
definition ERC20_ACCOUNT_BOUNDS_OR_ZERO(address token, address account) returns bool =
    account == 0 || ERC20_ACCOUNT_BOUNDS(token, account);

// The bounded account set: MAX_ERC20_USERS addresses per token
persistent ghost ghostErc20Accounts(address, mathint) returns address {
    // UNSAFE: the accounts of the bounded set are pairwise distinct
    axiom forall address token. forall mathint i. forall mathint j.
        i >= 0 && i < MAX_ERC20_USERS()
        && j >= 0 && j < MAX_ERC20_USERS()
        && i != j
        => ghostErc20Accounts(token, i) != ghostErc20Accounts(token, j);
}

persistent ghost mapping (address => mapping (mathint => address)) ghostErc20AccountsValues {
    // SAFE: values mirror the ghost function
    axiom forall address token. forall mathint i.
        ghostErc20AccountsValues[token][i] == ghostErc20Accounts(token, i);
    // SAFE: bounded account addresses are non-zero
    axiom forall address token. forall mathint i.
        (i >= 0 && i < MAX_ERC20_USERS())
        => ghostErc20AccountsValues[token][i] != 0;
}

// Helper: check if tokens were transferred from one address to another
definition ERC20_TRANSFERRED(
    mathint senderBalanceBefore,
    mathint senderBalanceAfter,
    mathint receiverBalanceBefore,
    mathint receiverBalanceAfter
) returns bool =
    senderBalanceAfter < senderBalanceBefore
    && receiverBalanceAfter > receiverBalanceBefore
    && (senderBalanceBefore - senderBalanceAfter)
        == (receiverBalanceAfter - receiverBalanceBefore);

// Use as a requirement in setup function
definition ERC20_TOTAL_SUPPLY_SOLVENCY() returns bool =
    forall address token.
        ghostERC20TotalSupply256[token]
        == ghostERC20Balances128[token][ghostErc20AccountsValues[token][0]]
        + ghostERC20Balances128[token][ghostErc20AccountsValues[token][1]]
        + ghostERC20Balances128[token][ghostErc20AccountsValues[token][2]]
        + ghostERC20Balances128[token][ghostErc20AccountsValues[token][3]]
        + ghostERC20Balances128[token][ghostErc20AccountsValues[token][4]];

function setupERC20() {

    require(ERC20_TOTAL_SUPPLY_SOLVENCY(),
        "UNSAFE: no token holder outside the bounded account set"
    );

    require(forall address token.
        ghostERC20Decimals8[token] <= 18,
        "UNSAFE: token decimals at most 18, so the refusal of a wider fiat leg is not explored"
    );
}

persistent ghost mapping(address => uint8) ghostERC20Decimals8;

persistent ghost mapping(address => mapping(address => mathint)) ghostERC20Balances128 {
    init_state axiom forall address token. forall address account.
        ghostERC20Balances128[token][account] == 0;
    // UNSAFE: a balance wider than 128 bits is out of scene
    axiom forall address token. forall address account.
        ghostERC20Balances128[token][account] >= 0
        && ghostERC20Balances128[token][account] <= max_uint128;
}

persistent ghost mapping(address => mapping(address => mapping(address => mathint))) ghostERC20Allowances256 {
    init_state axiom forall address token. forall address owner.
        forall address spender.
            ghostERC20Allowances256[token][owner][spender] == 0;
    // SAFE: the axiom restates the uint256 width of the allowance.
    axiom forall address token. forall address owner.
        forall address spender.
            ghostERC20Allowances256[token][owner][spender] >= 0
            && ghostERC20Allowances256[token][owner][spender] <= max_uint256;
}

persistent ghost mapping(address => mathint) ghostERC20TotalSupply256 {
    init_state axiom forall address token.
        ghostERC20TotalSupply256[token] == 0;
    // SAFE: the axiom restates the uint256 width of the total supply.
    axiom forall address token.
        ghostERC20TotalSupply256[token] >= 0
        && ghostERC20TotalSupply256[token] <= max_uint256;
}

// Access tracking ghost for MAX_ERC20_USERS debug test
persistent ghost mapping(address => mapping(address => bool)) ghostERC20AccountAccessed {
    init_state axiom forall address token. forall address account.
        ghostERC20AccountAccessed[token][account] == false;
}

function balanceOfERC20CVL(address token, address account) returns uint256 {
    require(token != 0,
        "SCOPE: a called token is never the zero address");
    require(ERC20_ACCOUNT_BOUNDS(token, account),
        "UNSAFE: the account is in the bounded account set");
    ghostERC20AccountAccessed[token][account] = true;
    return require_uint256(ghostERC20Balances128[token][account]);
}

function approveERC20CVL(
    address token,
    address owner,
    address spender,
    uint256 amount
) returns bool {

    require(token != 0,
        "SCOPE: a called token is never the zero address");
    require(
        ERC20_ACCOUNT_BOUNDS(token, owner)
        && ERC20_ACCOUNT_BOUNDS(token, spender),
        "UNSAFE: owner and spender are in the bounded account set"
    );

    ghostERC20Allowances256[token][owner][spender] = require_uint256(amount);

    ghostERC20AccountAccessed[token][owner] = true;
    ghostERC20AccountAccessed[token][spender] = true;

    return true;
}

function transferERC20CVL(
    address token,
    address from,
    address to,
    uint256 amount
) returns bool {

    require(token != 0,
        "SCOPE: a called token is never the zero address");
    require(
        ERC20_ACCOUNT_BOUNDS(token, from)
        && ERC20_ACCOUNT_BOUNDS(token, to),
        "UNSAFE: sender and receiver are in the bounded account set"
    );

    require(ghostERC20Balances128[token][from] >= amount,
        "ASSERT: InsufficientBalance");

    ghostERC20Balances128[token][from] =
        require_uint256(ghostERC20Balances128[token][from] - amount);
    ghostERC20Balances128[token][to] =
        require_uint256(ghostERC20Balances128[token][to] + amount);

    ghostERC20AccountAccessed[token][from] = true;
    ghostERC20AccountAccessed[token][to] = true;

    return true;
}

function transferFromERC20CVL(
    address token,
    address spender,
    address from,
    address to,
    uint256 amount
) returns bool {

    require(token != 0,
        "SCOPE: a called token is never the zero address");
    require(
        ERC20_ACCOUNT_BOUNDS(token, from)
        && ERC20_ACCOUNT_BOUNDS(token, to),
        "UNSAFE: sender and receiver are in the bounded account set"
    );

    require(
        ghostERC20Allowances256[token][from][spender] == max_uint256
        || ghostERC20Allowances256[token][from][spender] >= amount,
        "ASSERT: InsufficientAllowance"
    );

    if (ghostERC20Allowances256[token][from][spender] != max_uint256) {
        ghostERC20Allowances256[token][from][spender] =
            require_uint256(
                ghostERC20Allowances256[token][from][spender]
                - amount
            );
    }

    require(ghostERC20Balances128[token][from] >= amount,
        "ASSERT: InsufficientBalance");
    ghostERC20Balances128[token][from] =
        require_uint256(ghostERC20Balances128[token][from] - amount);
    ghostERC20Balances128[token][to] =
        require_uint256(ghostERC20Balances128[token][to] + amount);

    ghostERC20AccountAccessed[token][from] = true;
    ghostERC20AccountAccessed[token][to] = true;

    return true;
}

function mintERC20CVL(
    address token,
    address to,
    uint256 amount
) returns bool {

    require(token != 0,
        "SCOPE: a called token is never the zero address");
    require(ERC20_ACCOUNT_BOUNDS(token, to),
        "UNSAFE: the receiver is in the bounded account set");

    ghostERC20Balances128[token][to] =
        require_uint256(ghostERC20Balances128[token][to] + amount);
    ghostERC20TotalSupply256[token] =
        require_uint256(ghostERC20TotalSupply256[token] + amount);

    ghostERC20AccountAccessed[token][to] = true;

    return true;
}

function burnERC20CVL(
    address token,
    address from,
    uint256 amount
) returns bool {

    require(token != 0,
        "SCOPE: a called token is never the zero address");
    require(ERC20_ACCOUNT_BOUNDS(token, from),
        "UNSAFE: the holder is in the bounded account set");

    require(ghostERC20Balances128[token][from] >= amount,
        "ASSERT: InsufficientBalance");

    ghostERC20Balances128[token][from] =
        require_uint256(ghostERC20Balances128[token][from] - amount);
    ghostERC20TotalSupply256[token] =
        require_uint256(ghostERC20TotalSupply256[token] - amount);

    ghostERC20AccountAccessed[token][from] = true;

    return true;
}
