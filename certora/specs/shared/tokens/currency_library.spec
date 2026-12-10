// v4's CurrencyLibrary pays a leg by an assembly call; this keeps that payment on the shared token ledger.

import "erc20.spec";

methods {
    // UNSAFE: drops ERC20TransferFailed beyond a short balance (a paused or freezing leg) and the native branch
    function CurrencyLibrary.transfer(CurrencyLibrary.Currency currency, address to, uint256 amount) internal
        => transferCurrencyLibraryCVL(calledContract, currency, to, amount);
}

function transferCurrencyLibraryCVL(address from, address currency, address to, uint256 amount) {
    require(currency != 0,
        "TRUSTED: every pool the protocol trades has two ERC20 legs, so no transfer pays native value");
    require(transferERC20CVL(currency, from, to, amount),
        "ASSERT: ERC20TransferFailed, the payer's balance covers the amount");
}
