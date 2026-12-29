// A currency near its registration, v4's rounding kept, one fiat holder, and the answers v4 and the payer give.

import "MetaVifi_exit_out_slice_definitions.spec";

using AirlockLib as _ExitPointAirlockLib;
using AycLib as _ExitPointAycLib;
using GuarantorLib as _ExitPointGuarantorLib;
using MintLib as _ExitPointMintLib;
using OtcLib as _ExitPointOtcLib;
using TerminationLib as _ExitPointTerminationLib;
using VARQLib as _ExitPointVARQLib;
using WaterfallLib as _ExitPointWaterfallLib;

// The core's eight external libraries.
definition MV_EXIT_POINT_CORE_LIBRARY(address a) returns bool =
    a == _ExitPointAirlockLib || a == _ExitPointAycLib || a == _ExitPointGuarantorLib || a == _ExitPointMintLib
    || a == _ExitPointOtcLib || a == _ExitPointTerminationLib || a == _ExitPointVARQLib
    || a == _ExitPointWaterfallLib;

// An address a user or a deployed contract can have: no precompile and none of the core's libraries.
definition MV_EXIT_POINT_PLAIN_ADDRESS(address a) returns bool =
    to_mathint(a) > 65535 && !MV_EXIT_POINT_CORE_LIBRARY(a);

// The flags v4 reads from the low fourteen bits of the vpAMM hook's address, the ones ViFiFactory demands.
definition MV_EXIT_POINT_HOOK_FLAGS() returns mathint = 10408;

// The USDC the exit pays out, 998 USDC in 6 decimals: 1,000 USDC redeemed less the 0.2% fee.
definition MV_EXIT_POINT_USDC_OUT() returns mathint = 998000000;

// The fiat tokens the holder bought from the stable pool.
definition MV_EXIT_POINT_HOLDER_FIAT() returns mathint = 1400000000000000000000000;

// The fiat tokens the PoolManager holds before the exit.
definition MV_EXIT_POINT_MANAGER_FIAT() returns mathint = 15876999999999999999999996;

// The fiat tokens v4 takes for the 1,000 redemption tokens the exit buys.
definition MV_EXIT_POINT_FIAT_TO_POOL() returns mathint = 67806122448979591836726;

// All the fiat tokens the exit asks for: the pool's part and 1,329,000 for the 1,000 USDC redeemed.
definition MV_EXIT_POINT_FIAT_IN() returns mathint = 1396806122448979591836726;

// The reads the point's own harness adds to the slice's.
methods {
    function _VarqExit.alphaBpsOf(bytes32) external returns (uint256) envfree;
    function _VarqExit.xROf(bytes32) external returns (uint256) envfree;
    function _VarqExit.zROf(bytes32) external returns (uint256) envfree;
    function _VarqExit.hUOf(bytes32) external returns (uint256) envfree;
    function _VarqExit.terminatedOf(bytes32) external returns (bool) envfree;
    function _VarqExit.vpammFeeOf(bytes32) external returns (uint24) envfree;
    function _VarqExit.vpammTickSpacingOf(bytes32) external returns (int24) envfree;
    function _VarqExit.vpammHooksOf(bytes32) external returns (address) envfree;
    function _VarqExit.deskSnapshotOf(bytes32) external returns (DataTypes.OtcSnapshot memory) envfree;
}

// The v4 id of the currency's vpAMM pool.
function mvExitPointPoolId(bytes32 id) returns bytes32 {
    return ghostPoolManagerPoolId(_VarqExit.vpammLeg0Of(id), _VarqExit.vpammLeg1Of(id),
        _VarqExit.vpammFeeOf(id), _VarqExit.vpammTickSpacingOf(id), _VarqExit.vpammHooksOf(id));
}

// The books near a registration on the client's NGN settings, v4's rounding kept, the hub moved into escrow.
function mvExitPointBooks(bytes32 id) {
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    // (config: config/ngn.config.toml currency.fee.gamma, currency.fee.alpha_bps)
    require(_VarqExit.gammaOf(id) == 2000000000000000 && _VarqExit.alphaBpsOf(id) == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    require(_VarqExit.pRevOf(id) == 0, "SCOPE: the OTC desk never set, so no fill");
    require(_VarqExit.qUOf(id) == 0 && _VarqExit.bUOf(id) == 0,
        "SCOPE: no fee or rent booked yet, as a registration leaves them");
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "UNSAFE: the supplies the genesis set mints, a supply ratio of 1329");
    require(_VarqExit.sUOf(id) == 100000000000 && _VarqExit.zFOf(id) == 49173000000000000000000004
        && _VarqExit.xROf(id) == 49999999999999999978180,
        "SCOPE: the escrow of 100,000 USDC; parked fiat and pooled redemption tokens with v4's rounding");
    require(_VarqExit.zROf(id) == 21820 && _VarqExit.hUOf(id) == 0
        && !_VarqExit.terminatedOf(id),
        "SCOPE: v4's residue of parked redemption tokens, the code parks none; hub in escrow, a live currency");
    DataTypes.OtcSnapshot w = _VarqExit.deskSnapshotOf(id);
    require(w.sBlock == 0 && w.mark == 0 && w.blockLow == 0 && w.markTime == 0,
        "SCOPE: no street price recorded yet, since a registration never calls the desk");
}

// Who holds both tokens: the core its parked books, the PoolManager both pools' tokens, the caller what it bought.
function mvExitPointHolders(env e, bytes32 id) {
    address pm = _VarqExit.poolManagerAddress();
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    require(e.msg.sender != _VarqExit && e.msg.sender != pm && e.msg.sender != ft && e.msg.sender != rt,
        "SCOPE: a caller outside the protocol");
    require(ghostERC20Balances128[ft][_VarqExit] == 49173000000000000000000004
        && ghostERC20Balances128[rt][_VarqExit] == 21820,
        "SCOPE: the core holds the parked fiat and the parked redemption tokens, no more");
    require(ghostERC20Balances128[ft][pm] == MV_EXIT_POINT_MANAGER_FIAT()
        && ghostERC20Balances128[rt][pm] == 49999999999999999978180,
        "SCOPE: the PoolManager holds the core's two vpAMM legs and the fiat left in the stable pool");
    require(ghostERC20Balances128[ft][e.msg.sender] == MV_EXIT_POINT_HOLDER_FIAT()
        && ghostERC20Balances128[rt][e.msg.sender] == 0,
        "SCOPE: the caller holds the 1,400,000 fiat tokens it bought from the stable pool");
}

// The vpAMM pool at the premium near genesis, v4's rounding kept in its legs.
function mvExitPointPool(bytes32 id) {
    address pm = _VarqExit.poolManagerAddress();
    // (config: config/ngn.config.toml currency.vpamm.fee, currency.vpamm.tick_spacing)
    require(_VarqExit.vpammFeeOf(id) == 0 && _VarqExit.vpammTickSpacingOf(id) == 60
        && !_VarqExit.ftIsCurrency0Of(id),
        "SCOPE: the vpAMM at the config's fee and tick spacing, FT as currency1");
    setupPoolManagerVpammPool(pm, _VarqExit.vpammLeg0Of(id), _VarqExit.vpammLeg1Of(id),
        _VarqExit.vpammFeeOf(id), _VarqExit.vpammTickSpacingOf(id), _VarqExit.vpammHooksOf(id));
    bytes32 pid = mvExitPointPoolId(id);
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerTick[pm][pid] == 41966
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "SCOPE: the vpAMM pool at the premium, the core's full-range position its only liquidity");
    vpammPinLedgerCVL(_VarqExit.vpammHooksOf(id), pid, 49999999999999999978180, 3322499999999999999999996);
}

// The holder, both tokens, the hook and the PoolManager at addresses of their own, and one real block of 2026.
function mvExitPointAddressesAndBlock(env e, bytes32 id) {
    address pm = _VarqExit.poolManagerAddress();
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    address hookAt = _VarqExit.vpammHooksOf(id);
    require(MV_EXIT_POINT_PLAIN_ADDRESS(e.msg.sender) && MV_EXIT_POINT_PLAIN_ADDRESS(ft)
        && MV_EXIT_POINT_PLAIN_ADDRESS(rt) && MV_EXIT_POINT_PLAIN_ADDRESS(pm) && MV_EXIT_POINT_PLAIN_ADDRESS(hookAt),
        "SCOPE: neither the holder nor a neighbour of the core is one of its libraries or a precompile");
    require(to_mathint(hookAt) % 16384 == MV_EXIT_POINT_HOOK_FLAGS(),
        "SCOPE: the vpAMM's hook at an address with the flags the factory demands");
    require(hookAt != ft && hookAt != rt && hookAt != pm && hookAt != e.msg.sender && pm != ft && pm != rt,
        "SCOPE: the hook and the PoolManager are contracts apart from the tokens and the holder");
    require(ft != _VarqExit && rt != _VarqExit && hookAt != _VarqExit,
        "SCOPE: neither token nor the hook is the core");
    require(e.block.timestamp == 1788296549 && e.block.number == 50753601,
        "SCOPE: a block of September 2026, whose number and time the exit records with the street price");
}

// The whole start: the state above on the slice's own premises, the caller sending no callback data.
function setupVarqExitExcessPoint(env e, bytes32 id, bytes data) {
    requireVarqExitKeyMatchesTokens(id);
    requireVarqExitPoolManagerApart();
    requireVarqExitLegsOverThisCore(id);
    require(_VarqExit.ftOf(id) != _VarqExit.rtOf(id), "TRUSTED: ViFiFactory makes both legs fresh and apart");
    mvExitPointBooks(id);
    mvExitPointHolders(e, id);
    mvExitPointPool(id);
    mvExitPointAddressesAndBlock(e, id);
    address pm = _VarqExit.poolManagerAddress();
    setupPoolManagerUnlocked(pm);
    require(ghostPoolManagerCurrencyDelta[pm][_VarqExit][_VarqExit.ftOf(id)] == 0
        && ghostPoolManagerCurrencyDelta[pm][_VarqExit][_VarqExit.rtOf(id)] == 0,
        "SCOPE: the core owes the PoolManager nothing and is owed nothing, as a registration leaves it");
    require(data.length == 0, "UNSAFE: no callback data");
}

// v4's answer to the purchase of 1,000 redemption tokens, and a payer that hands over what it is asked.
function mvExitPointAnswers(env e, bytes32 id) {
    address pm = _VarqExit.poolManagerAddress();
    address ft = _VarqExit.ftOf(id);
    bytes32 pid = mvExitPointPoolId(id);
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 659023650820784019414472494084
        && ghostPoolManagerTick[pm][pid] == 42370
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "TRUSTED: v4 leaves the pool at its own price and tick after the purchase, the liquidity unchanged");
    require(ghostERC20Balances128[ft][pm] == MV_EXIT_POINT_MANAGER_FIAT() + MV_EXIT_POINT_FIAT_TO_POOL(),
        "TRUSTED: v4 charges the fiat tokens its curve asks for the purchase");
    require(ghostVARQCallbackLastPaid256 == ghostVARQCallbackLastOwed256
        && ghostERC20Balances128[ft][e.msg.sender] == MV_EXIT_POINT_HOLDER_FIAT() - MV_EXIT_POINT_FIAT_IN(),
        "SCOPE: the caller pays the fiat tokens it is asked for and sends nothing more");
}
