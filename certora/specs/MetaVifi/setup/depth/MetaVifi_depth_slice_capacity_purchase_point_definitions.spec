// A currency near its registration, v4's rounding kept, and what one 1,000 USDC purchase changes in its capacity.

using AirlockLibDepthCapacityPriceHarness as _AirlockCapacityPurchase;
using AirlockLib as _CapacityPurchaseAirlockLib;
using AycLib as _CapacityPurchaseAycLib;
using GuarantorLib as _CapacityPurchaseGuarantorLib;
using MintLib as _CapacityPurchaseMintLib;
using OtcLib as _CapacityPurchaseOtcLib;
using TerminationLib as _CapacityPurchaseTerminationLib;
using VARQLib as _CapacityPurchaseVARQLib;
using WaterfallLib as _CapacityPurchaseWaterfallLib;

methods {
    function _AirlockCapacityPurchase.liquidCapacity(bytes32) external returns (uint256) envfree;
    function _AirlockCapacityPurchase.isTerminated(bytes32) external returns (bool) envfree;
    function _AirlockCapacityPurchase.poolManagerOf() external returns (address) envfree;
    function _AirlockCapacityPurchase.vpammPoolIdOf(bytes32) external returns (bytes32) envfree;
    function _AirlockCapacityPurchase.ftIsCurrency0Of(bytes32) external returns (bool) envfree;
    function _AirlockCapacityPurchase.vpammCurrency0Of(bytes32) external returns (address) envfree;
    function _AirlockCapacityPurchase.vpammCurrency1Of(bytes32) external returns (address) envfree;
    function _AirlockCapacityPurchase.fiatTokenOf(bytes32) external returns (address) envfree;
    function _AirlockCapacityPurchase.redemptionTokenOf(bytes32) external returns (address) envfree;
    function _AirlockCapacityPurchase.parkedFiatOf(bytes32) external returns (uint256) envfree;
    function _AirlockCapacityPurchase.parkedRedemptionOf(bytes32) external returns (uint256) envfree;
}

// The vpAMM key's tick spacing, per currency.
persistent ghost mapping(bytes32 => int24) ghostCapacityPurchaseTickSpacing24;

hook Sload int24 val _AirlockCapacityPurchase.currencies[KEY bytes32 id].vpammKey.tickSpacing {
    require(ghostCapacityPurchaseTickSpacing24[id] == val, "SAFE: binds the read to the vpAMM key's tick spacing");
}

// The vpAMM key's fee and hook, per currency.
persistent ghost mapping(bytes32 => uint24) ghostCapacityPurchaseFee24;

hook Sload uint24 val _AirlockCapacityPurchase.currencies[KEY bytes32 id].vpammKey.fee {
    require(ghostCapacityPurchaseFee24[id] == val, "SAFE: binds the read to the vpAMM key's fee");
}

persistent ghost mapping(bytes32 => address) ghostCapacityPurchaseHook;

hook Sload address val _AirlockCapacityPurchase.currencies[KEY bytes32 id].vpammKey.hooks {
    require(ghostCapacityPurchaseHook[id] == val, "SAFE: binds the read to the vpAMM key's hook");
}

// The flags v4 reads from the low fourteen bits of the vpAMM hook's address, the ones ViFiFactory demands.
definition MV_CAPACITY_PURCHASE_HOOK_FLAGS() returns mathint = 10408;

// The core's eight external libraries.
definition MV_CAPACITY_PURCHASE_CORE_LIBRARY(address a) returns bool =
    a == _CapacityPurchaseAirlockLib || a == _CapacityPurchaseAycLib || a == _CapacityPurchaseGuarantorLib
    || a == _CapacityPurchaseMintLib || a == _CapacityPurchaseOtcLib || a == _CapacityPurchaseTerminationLib
    || a == _CapacityPurchaseVARQLib || a == _CapacityPurchaseWaterfallLib;

// An address a neighbour of the core can have: no precompile, not the core and none of its libraries.
definition MV_CAPACITY_PURCHASE_PLAIN_ADDRESS(address a) returns bool =
    to_mathint(a) > 65535 && a != _AirlockCapacityPurchase && !MV_CAPACITY_PURCHASE_CORE_LIBRARY(a);

// The books near a registration on the client's NGN settings: supplies, and parked tokens with v4's rounding.
function mvCapacityPurchaseBooks(bytes32 id) {
    address ft = _AirlockCapacityPurchase.fiatTokenOf(id);
    address rt = _AirlockCapacityPurchase.redemptionTokenOf(id);
    require(ft != 0 && rt != 0 && ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
    require(!_AirlockCapacityPurchase.isTerminated(id), "SCOPE: a live currency");
    require(!_AirlockCapacityPurchase.ftIsCurrency0Of(id) && _AirlockCapacityPurchase.vpammCurrency0Of(id) == rt
        && _AirlockCapacityPurchase.vpammCurrency1Of(id) == ft,
        "SCOPE: FT as currency1, one of the two orders the token addresses can give");
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "UNSAFE: the supplies the genesis set mints, a supply ratio of 1329");
    require(_AirlockCapacityPurchase.parkedFiatOf(id) == 49173000000000000000000004
        && _AirlockCapacityPurchase.parkedRedemptionOf(id) == 21820,
        "UNSAFE: the parked books with v4's rounding kept; the code's registration parks no RT");
}

// The vpAMM pool at the premium near genesis, v4's rounding kept in its legs.
function mvCapacityPurchasePool(bytes32 id) {
    address pm = _AirlockCapacityPurchase.poolManagerOf();
    setupPoolManager(pm);
    bytes32 pid = _AirlockCapacityPurchase.vpammPoolIdOf(id);
    bytes32 position = ghostPoolManagerPositionKey(_AirlockCapacityPurchase, -887220, 887220, to_bytes32(0));
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostCapacityPurchaseTickSpacing24[id] == 60, "SCOPE: the vpAMM at the config's tick spacing");
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerTick[pm][pid] == 41966
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110096319,
        "SCOPE: the core's full-range vpAMM position at the premium, the pool's only liquidity");
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    vpammPinLedgerCVL(ghostCapacityPurchaseHook[id], pid, 49999999999999999978180, 3322499999999999999999996);
}

// The vpAMM key as the factory writes it, and the tokens, hook and PoolManager at addresses of their own.
function mvCapacityPurchaseKeyAndAddresses(bytes32 id) {
    address pm = _AirlockCapacityPurchase.poolManagerOf();
    address ft = _AirlockCapacityPurchase.fiatTokenOf(id);
    address rt = _AirlockCapacityPurchase.redemptionTokenOf(id);
    address hookAt = ghostCapacityPurchaseHook[id];
    bytes32 pid = _AirlockCapacityPurchase.vpammPoolIdOf(id);
    // (config: config/ngn.config.toml currency.vpamm.fee, currency.vpamm.fee)
    require(ghostCapacityPurchaseFee24[id] == 0 && ghostPoolManagerLpFee24[pm][pid] == 0,
        "SCOPE: the vpAMM charges no fee, as the config sets");
    require(to_mathint(hookAt) % 16384 == MV_CAPACITY_PURCHASE_HOOK_FLAGS(),
        "SCOPE: the vpAMM's hook at an address with the flags the factory demands");
    require(to_mathint(rt) < to_mathint(ft),
        "SCOPE: the redemption token's address is the lower one, as v4 asks of a pool's first token");
    require(MV_CAPACITY_PURCHASE_PLAIN_ADDRESS(pm) && MV_CAPACITY_PURCHASE_PLAIN_ADDRESS(ft)
        && MV_CAPACITY_PURCHASE_PLAIN_ADDRESS(rt) && MV_CAPACITY_PURCHASE_PLAIN_ADDRESS(hookAt),
        "SCOPE: none of the four is a precompile, the core or one of its libraries");
    require(pm != ft && pm != rt && pm != hookAt && hookAt != ft && hookAt != rt,
        "SCOPE: the PoolManager and the hook are contracts apart from the tokens and from each other");
}

// The two sizes ExitMath gives for an exit of all circulating fiat, before and after the purchase.
function mvCapacityPurchaseExitSizes() {
    require(ghostOptimalR(13954500000000000000000001, 49999999999999999978179, 3322499999999999999999995,
        1329000000000000000000) == 9884033678782713277007, "PROVED: exitMathSizesTheCirculatingExitAtRegistration");
    require(ghostOptimalR(15345861314482920898858788, 50997999999999999978179, 3257480685517079101141208,
        1329000000000000000000) == 10882033678782713276983, "PROVED: exitMathSizesTheCirculatingExitAfterAPurchase");
}

// The whole start: a registration's books and pool, and the two exit sizes.
function setupMvCapacityPurchasePoint(bytes32 id) {
    mvCapacityPurchaseBooks(id);
    mvCapacityPurchasePool(id);
    mvCapacityPurchaseKeyAndAddresses(id);
    mvCapacityPurchaseExitSizes();
}

// What a purchase of 1,000 USDC at the genesis rate changes in the capacity's inputs: 998 redemption tokens and
// 1,326,342 fiat tokens minted, the 998 sold to the pool. The parked books end as they were.
function mvCapacityPurchaseMade(bytes32 id) {
    address pm = _AirlockCapacityPurchase.poolManagerOf();
    bytes32 pid = _AirlockCapacityPurchase.vpammPoolIdOf(id);
    ghostERC20TotalSupply256[_AirlockCapacityPurchase.fiatTokenOf(id)] = 67776342000000000000000000;
    ghostERC20TotalSupply256[_AirlockCapacityPurchase.redemptionTokenOf(id)] = 50998000000000000000000;
    ghostPoolManagerSqrtPriceX96[pm][pid] = 633204417628503410943914629139;
    ghostPoolManagerTick[pm][pid] = 41571;
}
