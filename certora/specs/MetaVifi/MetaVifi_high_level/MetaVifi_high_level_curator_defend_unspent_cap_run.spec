// Entry file for a Curator's defend before the Allocator spent any of its daily cap, from one start. Own file: that
// start and its cuts.

import "MetaVifi_high_level.spec";
import "../setup/core/MetaVifi_hub_push_spent_cap_point_definitions.spec";
import "../setup/core/MetaVifi_real_unread_limits_definitions.spec";

// Only deployHubToHeadroom stays, with the views the setup reads; the baseline's file cuts five more functions.
// PROVER: both rules call deployHubToHeadroom alone, so a call cut here is only code the prover no longer reads
methods {
    function _MetaVifi.expansion(bytes32, int256, address, bytes) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.contraction(bytes32, int256, address, bytes) external returns (uint256, uint256)
        => NONDET DELETE;

    function _MetaVifi.putFloat(uint256) external => NONDET DELETE;
    function _MetaVifi.drawFloat(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.accrueManagerFee(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.collectManagerFee(address, uint256) external => NONDET DELETE;
    function _MetaVifi.reserveFloat(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.releaseFloat(uint256) external => NONDET DELETE;

    function _MetaVifi.pause(bool, bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.cosignTermination(bytes32) external => NONDET DELETE;
    function _MetaVifi.setVault(address) external => NONDET DELETE;
    function _MetaVifi.setFactory(address) external => NONDET DELETE;
    function _MetaVifi.setKeeper(address) external => NONDET DELETE;

    function _MetaVifi.listAdapter(address, DataTypes.AdmissionParams) external => NONDET DELETE;
    function _MetaVifi.stepAdapterCap(address, uint256, uint256, uint256) external => NONDET DELETE;
    function _MetaVifi.delistAdapter(address) external => NONDET DELETE;
    function _MetaVifi.forceDelistAdapter(address) external => NONDET DELETE;
    function _MetaVifi.recoverRetiredVenue(address) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.deployIdle(address, uint256) external => NONDET DELETE;

    function _MetaVifi.pushToHub(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.pullFromHub(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.addDepth(bytes32, uint256) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.removeDepth(bytes32, uint256) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.convertExcessHeadroom(bytes32) external returns (uint256) => NONDET DELETE;

    function _MetaVifi.setOtcPrices(bytes32, uint256, uint256) external => NONDET DELETE;
    function _MetaVifi.setOtcFloors(bytes32, uint256, uint256) external => NONDET DELETE;
    function _MetaVifi.setThetaMin(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.setAlphaBps(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.syncTheta(bytes32) external => NONDET DELETE;
    function _MetaVifi.registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256) external
        => NONDET DELETE;

    function _MetaVifi.claimFiat(bytes32, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.claimRent(bytes32, address) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.addLiquidity(bytes32, address, uint256, uint256, uint256) external returns (uint256)
        => NONDET DELETE;
    function _MetaVifi.requestRemoveLiquidity(bytes32, address, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.removeLiquidity(bytes32, address, uint256, uint256) external returns (uint256, uint256)
        => NONDET DELETE;
    function _MetaVifi.claimBook(bytes32, address) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.sweepssAMM(bytes32) external returns (uint256, uint256) => NONDET DELETE;
}

// PROVER: the views neither rule nor the setup reads, cut the same way
methods {
    function _MetaVifi.nav() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.navL() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.navLP(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.residualDepth(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.deployableFloat() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.maxDraw() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.vaultLiquidity() external returns (uint256, uint256, bool) => NONDET DELETE;
    function _MetaVifi.pendingGain() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.theta(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.terminationPending() external returns (bool) => NONDET DELETE;
    function _MetaVifi.aycStatus() external returns (uint256, address[], uint256) => NONDET DELETE;
    function _MetaVifi.otc(bytes32) external returns (DataTypes.OtcState) => NONDET DELETE;
    function _MetaVifi.otcSnapshot(bytes32) external returns (DataTypes.OtcSnapshot) => NONDET DELETE;
    function _MetaVifi.impairmentResidual() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.liquidCapacity(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.liquidCapacityTotal() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.lambdaOf(bytes32, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.fundedROf(bytes32, uint256, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.splitFeeOf(bytes32, uint256) external returns (uint256, uint256, uint256) => NONDET DELETE;
}

// The books after three deposits of 50,000 USDC, the registration and a push of 40,000, before anyone spends from
// the hub. The four books hold 140,000, so the Allocator's cap is 35,000 and the hub holds 5,000 more than that.
function mvUnspentCapBooks() {
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address pm = _MetaVifi.poolManager();
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 40000000000
        && ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow of 100,000 USDC and the 40,000 pushed to the hub, no fee or rent yet");
    require(ghostMvAU256 == 19625000000 && ghostMvTU256 == 375000000 && ghostMvAResU256 == 0,
        "SCOPE: the float those steps leave and the deposits' entry fees of 375 USDC, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 160000000000,
        "SCOPE: the core's idle USDC is the sum of its books");
    require(ERC20_ACCOUNT_BOUNDS(_MetaVifi.usdc(), _MetaVifi),
        "SCOPE: the core is one of the USDC's five holders, so its supply counts the core's balance");
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "SCOPE: the supplies the registration mints, a supply ratio of 1329");
    require(ghostMvOneCurrencyXR256 == 49999999999999999978180
        && ghostMvOneCurrencyZF256 == 49173000000000000000000004 && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: untraded pooled and parked books near genesis, v4's rounding kept, not the code's");
    require(ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004
        && ghostERC20Balances128[rt][_MetaVifi] == 21820
        && ghostERC20Balances128[ft][pm] == 3322499999999999999999996
        && ghostERC20Balances128[rt][pm] == 49999999999999999978180,
        "SCOPE: the core holds the parked tokens, the PoolManager the two legs of the vpAMM");
    require(ghostMvAycVenuesLength == 0, "UNSAFE: no venue listed, as the Base deployment's approved list is empty");
    require(ghostMvAycVenuesElements[0] == 0 && ghostMvAycVenuesElements[1] == 0 && !ghostMvAycExemptionSpent,
        "SCOPE: an empty venue list, and the first listing's exemption still unspent");
    require(!ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycListed[ghostMvVenueTwo]
        && !ghostMvAycClosed[ghostMvVenueOne] && !ghostMvAycClosed[ghostMvVenueTwo]
        && ghostMvAycParamsExposureCap256[ghostMvVenueOne] == 0 && ghostMvAycParamsExposureCap256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxGainBps256[ghostMvVenueOne] == 0 && ghostMvAycParamsMaxGainBps256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxAge256[ghostMvVenueOne] == 0 && ghostMvAycParamsMaxAge256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueOne] == 0
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueTwo] == 0
        && ghostMvAycSilentSince256[ghostMvVenueOne] == 0 && ghostMvAycSilentSince256[ghostMvVenueTwo] == 0
        && ghostMvAycCapRaisedAt256[ghostMvVenueOne] == 0 && ghostMvAycCapRaisedAt256[ghostMvVenueTwo] == 0
        && ghostMvAycMarked256[ghostMvVenueOne] == 0 && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the two pinned venues' rows empty, neither ever listed");
}

// The core at the hour the spent-cap start's Allocator spent, and a Curator who calls. The setup's list of invariants
// is left out: the fixed figures below meet every one of them.
override function setupMetaVifiValidState(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvSpentCapCurrency(e, ghostMvCurrencyIdOne);
    mvUnspentCapBooks();
    mvSpentCapPools();
    require(e.block.timestamp == 1794960000, "SCOPE: the call one day after the registration");
    mvRealClocksNeverStarted(e);
    mvSpentCapRegistration(e);
    mvRealFiatHolders();
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
    require(MV_HELD_ONLY_BY(ghostMvOneCurrencyRt, _MetaVifi, _MetaVifi.poolManager()),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostVifiGovernanceIsCurator[e.msg.sender], "SCOPE: the caller is a Curator, the case of both rules");
    require(e.msg.value == 0, "SAFE: the call takes no ether");
}

// NOTE: The rules as written, over the setup above; the second rule's own run file takes any start.
use rule rcMvACuratorsDefendCanPassTheAllocatorsCap;
use rule hlMvACuratorsDefendChargesNothingToTheWindow;
