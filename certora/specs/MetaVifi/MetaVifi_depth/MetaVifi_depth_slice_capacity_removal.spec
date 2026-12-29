// The removal of a currency's whole liquid capacity in one call. Own file: the capacity delivery files share it.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../setup/depth/MetaVifi_depth_slice_removal_tie.spec";

// A currency's whole liquid capacity, removed in one call: the capacity view's promise, «the dollars a single
// removeDepth can raise from id now», on the hub harness, with the core lane's removal tie on its own position.

// The shipped tie reads the harness through this alias; this spec names the harness it runs on.
using AirlockLibDepthCapacityHubHarness as _AirlockDepth;

methods {
    function _AirlockDepth.fiatTokenOf(bytes32) external returns (address) envfree;
    function _AirlockDepth.redemptionTokenOf(bytes32) external returns (address) envfree;
    function _AirlockDepth.poolReserves(bytes32) external returns (uint256, uint256) envfree;
    function _AirlockDepth.liquidCapacity(bytes32) external returns (uint256) envfree;
    function _AirlockDepth.isTerminated(bytes32) external returns (bool) envfree;
    function _AirlockDepth.positionRedemptionOf(bytes32) external returns (uint256) envfree;
    function _AirlockDepth.escrowOf(bytes32) external returns (uint256) envfree;
    function _AirlockDepth.hubOf(bytes32) external returns (uint256) envfree;
    function _AirlockDepth.parkedRedemptionOf(bytes32) external returns (uint256) envfree;
    function _AirlockDepth.parkedFiatOf(bytes32) external returns (uint256) envfree;
    function _AirlockDepth.ftIsCurrency0Of(bytes32) external returns (bool) envfree;
    function _AirlockDepth.vpammCurrency0Of(bytes32) external returns (address) envfree;
    function _AirlockDepth.vpammCurrency1Of(bytes32) external returns (address) envfree;
    function _AirlockDepth.vpammTickSpacingOf(bytes32) external returns (int24) envfree;
    function _AirlockDepth.vpammHooksOf(bytes32) external returns (address) envfree;
    function _AirlockDepth.vpammFeeOf(bytes32) external returns (uint24) envfree;
    function _AirlockDepth.poolManagerOf() external returns (address) envfree;
}

// The two books a registered currency keeps on any state the core reaches: the RT supply is the pool position plus
// the parked RT, and the parked fiat is held.
function mvDepthCapacityBooksHold(bytes32 id) returns bool {
    address ft = _AirlockDepth.fiatTokenOf(id);
    address rt = _AirlockDepth.redemptionTokenOf(id);
    return ft != 0 && ft != rt
        && ghostERC20TotalSupply256[rt] == _AirlockDepth.positionRedemptionOf(id) + _AirlockDepth.parkedRedemptionOf(id)
        && ghostERC20Balances128[ft][_AirlockDepth] >= _AirlockDepth.parkedFiatOf(id);
}

// The full point, the earlier refusal witness's state at the one pool and position the removal reads: FT first at
// about 1329 FT per RT, whose floored inverse reads high; ten RT parked with a tenth of an FT; the escrow at capacity.
function mvDepthCapacityAtTheFullPoint(env e, bytes32 id) returns bool {
    address ft = _AirlockDepth.fiatTokenOf(id);
    address rt = _AirlockDepth.redemptionTokenOf(id);
    address manager = _AirlockDepth.poolManagerOf();
    uint256 poolRedemption;
    uint256 poolFiat;
    poolRedemption, poolFiat = _AirlockDepth.poolReserves(id);
    bool terminated = _AirlockDepth.isTerminated(id);
    bool booksHold = mvDepthCapacityBooksHold(id);
    uint256 position = _AirlockDepth.positionRedemptionOf(id);
    uint256 parkedRedemption = _AirlockDepth.parkedRedemptionOf(id);
    uint256 parkedFiat = _AirlockDepth.parkedFiatOf(id);
    bool ftFirst = _AirlockDepth.ftIsCurrency0Of(id);
    address currency0 = _AirlockDepth.vpammCurrency0Of(id);
    address currency1 = _AirlockDepth.vpammCurrency1Of(id);
    int24 tickSpacing = _AirlockDepth.vpammTickSpacingOf(id);
    address hooks = _AirlockDepth.vpammHooksOf(id);
    uint24 fee = _AirlockDepth.vpammFeeOf(id);
    uint256 escrow = _AirlockDepth.escrowOf(id);
    uint256 hub = _AirlockDepth.hubOf(id);
    bytes32 pid = ghostPoolManagerPoolId(currency0, currency1, fee, tickSpacing, hooks);
    bytes32 pos = ghostPoolManagerPositionKey(_AirlockDepth, -887220, 887220, to_bytes32(0));
    return !terminated && e.msg.value == 0 && booksHold && position >= poolRedemption
        && ftFirst && currency0 == ft && currency1 == rt && tickSpacing == 60
        && !PM_HOOK_RETURNS_LIQUIDITY_DELTA(hooks)
        && ghostERC20TotalSupply256[ft] == 36468745011190312576992822
        && ghostERC20TotalSupply256[rt] == 27440739102420153272724
        && parkedRedemption == 10000000000000000000 && parkedFiat == 13290101000000006791190
        && position == 27430739102420153272724
        && ghostOptimalR(2643073958570680087, 27430739102420153272724, 36455452267116353999521545,
            1329000100000000679119) == 994384428602540
        && escrow == 1010000000 && hub == 0 && manager != _AirlockDepth
        && ghostERC20Balances128[ft][_AirlockDepth] == 13290101000000006791190
        && ghostERC20Balances128[rt][_AirlockDepth] == 10000000000000000000
        && ghostERC20Balances128[ft][manager] == 36455452267116353999521545
        && ghostERC20Balances128[rt][manager] == 27430739102420153272724
        && ghostPoolManagerSqrtPriceX96[manager][pid] == 2173287055492929374069993049
        && ghostPoolManagerTick[manager][pid] == -71926
        && ghostPoolManagerLiquidity128[manager][pid] == 10 ^ 24
        && ghostPoolManagerPositionLiquidity128[manager][pid][pos] == 10 ^ 24
        && ghostPoolManagerLpFee24[manager][pid] == 0 && ghostPoolManagerDonationFree[manager][pid]
        && ghostVpammReserve0128[hooks][pid] == 36455452267116353999521545
        && ghostVpammReserve1128[hooks][pid] == 27430739102420153272724
        && ghostVpammLastPrice0128[hooks][pid] == 0 && ghostVpammLastPrice1128[hooks][pid] == 0;
}
