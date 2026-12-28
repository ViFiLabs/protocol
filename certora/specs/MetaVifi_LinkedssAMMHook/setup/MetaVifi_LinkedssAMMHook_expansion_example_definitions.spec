// The contraction example's start, with the caller spending 1,000 USDC on fiat tokens instead.

import "MetaVifi_LinkedssAMMHook_contraction_example_definitions.spec";

// The USDC the caller spends, 1,000, and the fiat tokens it gets.
definition MS_PURCHASE_USDC() returns mathint = 1000000000;
definition MS_PURCHASE_FIAT() returns mathint = 1391361314482920898858787;

// The PoolManager's fiat tokens after the pool pays for the 998 redemption tokens the purchase mints.
definition MS_MANAGER_FIAT_AFTER_THE_PURCHASE() returns mathint = 13212604822610778408340732;

// That start, and the caller spending 1,000 USDC for itself.
function setupMsExpansionExample(env e, address issuer, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMsExampleStart(e, issuer);
    require(id == ghostMvCurrencyIdOne && amount == 0 - MS_PURCHASE_USDC() && recipient == e.msg.sender,
        "SCOPE: the caller spends 1,000 USDC exact in, paid to itself");
    require(data.length == 0, "UNSAFE: no callback data");
    require(ghostERC20Balances128[_MetaVifi.usdc()][e.msg.sender] == MS_PURCHASE_USDC(),
        "SCOPE: the caller holds the 1,000 USDC it spends");
}

// v4's answer to the sale of the 998 redemption tokens, and a caller that pays what it owes, no more.
function msExampleAnswersThePurchase() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = msExamplePoolId();
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 633204417628503410943914629139
        && ghostPoolManagerTick[pm][pid] == 41571
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "TRUSTED: v4 leaves the pool at its own price and tick after the sale, the liquidity unchanged");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][pm] == MS_MANAGER_FIAT_AFTER_THE_PURCHASE(),
        "TRUSTED: v4 pays the fiat tokens its curve gives for the sale");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][_MetaVifi] == MS_PARKED_FIAT()
        && ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 1011000000000,
        "SCOPE: the caller pays the 1,000 USDC it owes and gives nothing else");
}
