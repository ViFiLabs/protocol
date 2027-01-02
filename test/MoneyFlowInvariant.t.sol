// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MoneyFlowFixture, CURRENCY_COUNT, GENESIS_CAP, GenesisKit, genesisName} from "test/utils/MoneyFlowFixture.sol";
import {BackingBound} from "test/BackingBound.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, AYC_ROUNDING_DUST, BUFFER_FLOOR_DIVISOR, USDC_TO_WAD} from "src/MetaVifi.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {AycLib, AYC_GAIN_BPS, AYC_GAIN_ELAPSED_CAP, AYC_GAIN_YEAR} from "src/lib/AycLib.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {SHARE_PRICE_TO_USDC} from "src/vault/VifiUSDCStorage.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Permit2Digest} from "script/helpers/Permit2Digest.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice Two currencies, up to two more created at run time, three vault holders and a router against the real
/// core, keeper, vault and Morpho venue. Every action is bounded to what the core accepts. A refusal the design makes
/// by name is counted apart, and any other revert counts as a handler revert, which fails the campaign
/// @dev The handler holds the Allocator and Curator roles, so it moves the hubs and the headroom, deploys idle USDC
/// and creates currencies itself. It never reads `msg.sender`: the actor of each action is picked from a fuzzed seed
contract MoneyFlowHandler is Test {
    uint256 internal constant PAUSE_MAX = 7 days; // the fixture's pause maximum

    using PoolIdLibrary for PoolKey;
    uint256 internal constant MAX_BUY = 30_000e6; // USDC 6 dp
    /// @dev One expansion in this many buys less than one USDC, down to one raw unit. The seed's high bits pick it, so
    /// the small seeds the tests and the opening script pass never do
    uint256 internal constant EXPANSION_DUST_ONE_IN = 4;
    uint256 internal constant DUST_SHIFT = 128;
    uint256 internal constant DUST_SEED = (1 << DUST_SHIFT) | 123_456;
    uint256 internal constant MAX_EXACT_OUT = 4_000e6;
    uint256 internal constant MAX_DEPOSIT = 60_000e6;
    uint256 internal constant MAX_HUB_MOVE = 20_000e6;
    uint256 internal constant MAX_WARP = 30 days;
    uint256 internal constant MAX_PRINT_BPS = 300;
    uint256 internal constant BPS = 10_000;
    uint256 internal constant ROUTER_USDC = 10_000_000e6; // what the router holds between actions
    uint256 internal constant SHARES_PER_UNIT = 1e12; // one raw USDC unit of shares in an 18 decimal vault
    /// @dev Under this many shares a claim can price to zero raw units once the exit fee is taken off
    uint256 internal constant DUST_SHARES = 2 * SHARES_PER_UNIT;
    uint256 internal constant ACTOR_COUNT = 3;
    uint256 internal constant GUARANTOR_COUNT = 2;
    uint256 internal constant MAX_OTC_FLOOR = 1e18; // the Curator's ceiling on a parked-book floor, WAD
    uint256 public constant DEPTH_STEPS = 1_000; // the sizes an added depth is drawn from, as shares of its room
    uint256 internal constant FLOOR_SPREAD = 3e17; // how far above its lowest legal value most floors are drawn, WAD
    /// @dev A Guarantor exit leaves theta above this share of genesis, so no exit opens a breach
    uint256 internal constant MIN_THETA_AFTER = 1e15;
    /// @dev The share of its ssAMM shares the Issuer withdraws to take theta under the floor, bps
    uint256 internal constant ISSUER_EXIT_BPS = 9_500;
    /// @dev The wei the protocol rate may move from flooring it before and after a contraction
    uint256 internal constant RATE_FLOOR_WEI = 2;
    IERC4626 internal constant MORPHO = IERC4626(Addresses.MORPHO_PRIME_USDC);
    uint256 internal constant MAX_GAIN = 5_000e6; // a gain the venue's 20% ceiling over principal can show
    uint256 internal constant MIN_LOSS = 1e6;
    /// @dev A loss the float and hubs absorb alone, so no mark reaches the Guarantors or a raise
    uint256 internal constant MAX_LOSS_BPS = 500;
    /// @dev Raw USDC units a call may move the vault's value by through floors and venue rounding, for each live
    /// currency the call can touch
    uint256 public constant ROUNDING_UNITS_PER_CURRENCY = 2;
    /// @dev A voluntary close leaves at least this many currencies live, so the run keeps trading
    uint256 internal constant MIN_LIVE_AFTER_CLOSE = 1;
    /// @dev One in this many draws of the large-loss action takes the loss
    uint256 internal constant BIG_LOSS_ONE_IN = 8;
    /// @dev The seed bit an action reads to draw the second venue
    uint256 internal constant VENUE_SHIFT = 200;
    uint256 public constant SECOND_VENUE = 1 << VENUE_SHIFT;
    /// @dev One in this many large losses first concentrates the float in the venue
    uint256 internal constant CONCENTRATE_ONE_IN = 2;
    /// @dev Deployments of a concentration: enough to move the float of a run into the venue at the per-call cap
    uint256 internal constant CONCENTRATE_STEPS = 30;
    /// @dev The most currencies a run holds: the fixture's and the ones it creates
    uint256 internal constant MAX_CURRENCIES = CURRENCY_COUNT + GENESIS_CAP;
    /// @dev A run-time genesis draws its provision from this range, USDC 6 dp, and from no more than the float
    /// can fund
    uint256 internal constant MIN_GENESIS = 10_000e6;
    uint256 internal constant MAX_GENESIS = 100_000e6;
    /// @dev Raw units a provision scaled down to the float's room is lowered by, so the floors of the draw cannot
    /// lift it back over the room
    uint256 internal constant GENESIS_ROOM_SLACK = 4;
    /// @dev The keeper's bound on how far navL may fall across a genesis, USDC 6 dp: the price rule allows a genesis
    /// this much and no more
    uint256 internal constant GENESIS_NAV_TOLERANCE = 1;
    /// @dev The Issuer's seed permits for run-time geneses take nonces from here, clear of the fixture's
    uint256 internal constant GENESIS_NONCE_BASE = 1 << 128;
    uint256 internal constant PERMIT_LIFETIME = 1 hours; // a seed permit is signed in the call that redeems it

    /// @dev The vault's price and the fee books before a call, and each currency's headroom
    struct Snap {
        uint256 price; // `sharePrice()`, WAD of USDC per share
        uint256 supply; // `totalSupply()`
        uint256 pending; // `pendingManagerFees()`, USDC 6 dp
        uint256 purse; // `tU`
        uint256[MAX_CURRENCIES] headroom; // `sU - S_R / 1e12`, USDC 6 dp, in the order of the handler's ids
        uint256 nav; // `nav()`, WAD of USDC
    }

    /// @dev An expansion's books before the call
    struct Trade {
        bytes32 id;
        uint256 usdc0; // the router's USDC
        uint256 fees0; // the currency's `qU + bU`
        uint256 lambda0; // the funding rate, WAD
        bool repriced; // the oracle rate stood above the protocol rate
    }

    /// @dev What a mark that closes a currency is measured against, read before the call
    struct Standing {
        uint256 live; // `liveCount()`
        uint256 books; // `booked()`, USDC 6 dp
        uint256[] gaps; // `_closeGaps()`
    }

    MetaVifi internal immutable i_metaVifi;
    VifiUSDC internal immutable i_vault;
    VifiKeeper internal immutable i_keeper;
    ERC4626Adapter internal immutable i_adapter;
    /// @dev The second listed venue: a distinct adapter over the same Morpho vault, so each venue keeps its own
    /// position, watermark and clock. Zero until the test sets it
    ERC4626Adapter public second;
    TestSwapper internal immutable i_router;
    ViFiLens internal immutable i_lens;
    address internal immutable i_gate;

    /// @dev The live currencies: the fixture's, then the ones the run created, in order
    bytes32[] internal ids;
    mapping(bytes32 => uint256) internal startRate;
    address[ACTOR_COUNT] internal actors; // the vault holders: the first is the seed depositor
    address[GUARANTOR_COUNT] internal guarantors; // the Guarantors who add and remove ssAMM liquidity
    GenesisKit internal kit;
    /// @dev The currencies the run created, which is also the index of the next hook pair
    uint256 public genesisCount;

    /// @dev Calls that landed and calls refused by name, per action
    mapping(bytes4 => uint256) public landed;
    mapping(bytes4 => uint256) public refused;
    uint256 public handlerReverts;
    bytes4 public firstRevertAction;
    bytes public firstRevertData;
    /// @dev The most the booked dollars exceeded the held ones right after a mark
    uint256 public maxUnbackedAfterMark;
    /// @dev The loss the core reported standing past the vault's books at the last mark, USDC 6 dp: the larger of what
    /// its raise could not place and the shortfall it reported. A level, not a flow, so it is replaced at every mark
    /// and not added up
    uint256 public shortfallLevel;
    /// @dev The part of a loss the last mark left unbooked, USDC 6 dp, which the next mark may book
    uint256 public carriedLoss;
    /// @dev What the last mark's raise reported it could not place, USDC 6 dp
    uint256 public lastUnmet;
    /// @dev The most venue gain a mark left unrecognized although the venue's rate allowance covered it, USDC 6 dp: the
    /// smaller of the venue's value above its watermark and its allowance, less what the mark booked. A leak from the
    /// float lowers the room a mark has to credit a gain, so it shows here and not in the books
    uint256 public maxUnrecognizedAfterMark;
    /// @dev The venue gain the marks booked, USDC 6 dp, so a run that marked nothing is visible
    uint256 public yieldMarked;
    /// @dev The widest gap seen between the redemption supply and the escrow, in redemption-token wei. The core's
    /// check floors the supply to USDC, so a gap under 1e12 is its rounding, not a shortfall
    uint256 public maxCanonGap;
    /// @dev A venue loss is dirty from the drop until the next mark: the books are not backed in between, by design.
    /// `pendingLoss` is what the venue lost since the last mark, USDC 6 dp
    bool public dirty;
    uint256 public pendingLoss;
    /// @dev Calls that left the vault's price lower than the fees, marked losses and rounding explain, the first of
    /// them, and the largest unexplained fall
    uint256 public navBreaches;
    bytes4 public firstBreachAction;
    uint256 public firstBreachFall; // WAD of USDC
    uint256 public firstBreachAllowed; // WAD of USDC
    uint256 public maxFallUnits; // the largest fall past fees and losses, raw USDC units
    /// @dev Pauses and lifts that moved a book or the vault's price, and claims on a closed currency that paid out
    /// other than the claim at the locked rate
    uint256 public pauseBreaches;
    uint256 public claimBreaches;
    /// @dev Voluntary closes across which the spot NAV fell by more than rounding
    uint256 public closeBreaches;
    /// @dev The most the spot NAV rose across a voluntary close, USDC 6 dp
    uint256 public maxCloseGain;
    /// @dev The least escrow left over the holders' claim at the supply ratio, over every live currency after every
    /// call, USDC 6 dp. Starts at the maximum, which no state reaches
    int256 public minEscrowSlack = type(int256).max;
    /// @dev Expansions the price rule leaves out because the oracle rate stood above the protocol rate
    uint256 public repricedExpansions;
    /// @dev Expansions whose fee books did not rise by the fee, and whose headroom fell by more than the subsidy bound
    uint256 public feeBreaches;
    uint256 public subsidyBreaches;
    /// @dev OTC desk fills, and fills whose logged fee is not the fee the rate charges on what the desk took
    uint256 public deskFills;
    uint256 public deskReverseFills;
    uint256 public deskFeeBreaches;
    /// @dev Contractions whose fee books did not rise by the desk's fee and the exit's fee
    uint256 public exitFeeBreaches;
    /// @dev Fiat sent to a hook directly, per currency, that no sweep has taken yet, and sweeps that took less than
    /// that or booked other than they took
    mapping(bytes32 => uint256) public donated;
    uint256 public sweepBreaches;
    /// @dev Depth removals that left the pool holding fewer redemption tokens than an exit of all circulating fiat
    /// bought before the removal
    uint256 public removalBreaches;
    /// @dev Contractions after which the protocol rate moved by more than the exit's rounding explains, the largest
    /// move seen in WAD of fiat per redemption token, and the supplies read before the call being measured
    uint256 public repricedContractions;
    uint256 public maxContractionDrift;
    uint256 internal stashedFt;
    uint256 internal stashedRt;
    /// @dev Closes the theta door was due to make after a full grace window under the floor, and did not
    uint256 public thetaCloseMisses;
    /// @dev The top of the band the Curator may set the theta floor in, WAD, and the grace window a breach must run
    /// before the door closes, seconds. Set once, before the opening script
    uint256 internal thetaCeiling;
    uint256 internal graceWindow;

    constructor(
        MetaVifi metaVifi,
        VifiUSDC vault,
        VifiKeeper keeper,
        ERC4626Adapter adapter,
        TestSwapper router,
        ViFiLens lens,
        address gate,
        bytes32[CURRENCY_COUNT] memory currencyIds,
        address[ACTOR_COUNT] memory vaultHolders
    ) {
        i_metaVifi = metaVifi;
        i_vault = vault;
        i_keeper = keeper;
        i_adapter = adapter;
        i_router = router;
        i_lens = lens;
        i_gate = gate;
        actors = vaultHolders;
        guarantors = [makeAddr("moneyFlowGuarantorA"), makeAddr("moneyFlowGuarantorB")];
        for (uint256 i = 0; i < CURRENCY_COUNT; i++) {
            ids.push(currencyIds[i]);
            startRate[currencyIds[i]] = metaVifi.currency(currencyIds[i]).rateSource.rate(currencyIds[i]);
        }
        deal(Addresses.USDC, address(router), ROUTER_USDC, true);
    }

    /// @dev Lists the second venue the actions may draw. Set once, before the opening script
    function setSecond(ERC4626Adapter venue) external {
        second = venue;
    }

    /// @dev Sets the theta floor's ceiling and the grace window the theta door waits for. Set once, before the opening
    /// script
    function setThetaBand(uint256 ceiling, uint256 grace) external {
        thetaCeiling = ceiling;
        graceWindow = grace;
    }

    /// @dev Hands the handler what a genesis needs. Set once, before the opening script
    function setGenesisKit(GenesisKit memory genesisKit) external {
        kit = genesisKit;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Reads                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function booked() public view returns (uint256) {
        return BackingBound.mU(i_metaVifi, idList());
    }

    function held() public view returns (uint256) {
        return BackingBound.valueAum(i_metaVifi);
    }

    function unbacked() public view returns (uint256) {
        uint256 b = booked();
        uint256 h = held();
        return b > h ? b - h : 0;
    }

    /// @dev Every live currency, the ones the run created included
    function idList() public view returns (bytes32[] memory) {
        return ids;
    }

    function currencyCount() external view returns (uint256) {
        return ids.length;
    }

    /// @dev The redemption tokens an exit of all the circulating fiat of a live currency buys from its pool, and the
    /// pool's reserve of them, WAD. Read from the supplies, the parked book and the hook's ledger, apart from the
    /// core's own read of the same figure
    function fullExit(bytes32 id) public view returns (uint256 exitR, uint256 xR) {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        uint256 yF;
        (xR, yF) = VpammReads.reserves(c.vpammKey, c.ftIsCurrency0);
        uint256 supplyF = c.ft.totalSupply();
        exitR = ExitMath.optimalR(supplyF - yF - c.zF, xR, yF, Math.mulDiv(supplyF, 1e18, c.rt.totalSupply()));
    }

    /// @dev Counts a breach when the pool holds fewer redemption tokens than `exitBefore`, the full exit read before a
    /// removal. Public, so a test can measure a removal it makes itself
    function checkRemoval(bytes32 id, uint256 exitBefore) public {
        (, uint256 xAfter) = fullExit(id);
        if (xAfter < exitBefore) removalBreaches++;
    }

    /// @dev The first live currency from the drawn position on, in creation order, or zero when every one is closed.
    /// A closed currency takes no further action but a claim
    function _id(uint256 which) internal view returns (bytes32) {
        uint256 n = ids.length;
        for (uint256 k = 0; k < n; k++) {
            bytes32 id = ids[(which % n + k) % n];
            if (!i_metaVifi.currency(id).terminated) return id;
        }
        return bytes32(0);
    }

    /// @dev The first closed currency from the drawn position on, or zero when none is closed
    function _closedId(uint256 which) internal view returns (bytes32) {
        uint256 n = ids.length;
        for (uint256 k = 0; k < n; k++) {
            bytes32 id = ids[(which % n + k) % n];
            if (i_metaVifi.currency(id).terminated) return id;
        }
        return bytes32(0);
    }

    /// @dev How many currencies are still live
    function liveCount() public view returns (uint256 n) {
        for (uint256 i = 0; i < ids.length; i++) {
            if (!i_metaVifi.currency(ids[i]).terminated) n++;
        }
    }

    /// @dev The currencies still live
    function liveList() public view returns (bytes32[] memory live) {
        live = new bytes32[](liveCount());
        uint256 n;
        for (uint256 i = 0; i < ids.length; i++) {
            if (!i_metaVifi.currency(ids[i]).terminated) live[n++] = ids[i];
        }
    }

    /// @dev The currencies closed so far
    function closedList() public view returns (bytes32[] memory closed) {
        closed = new bytes32[](ids.length - liveCount());
        uint256 n;
        for (uint256 i = 0; i < ids.length; i++) {
            if (i_metaVifi.currency(ids[i]).terminated) closed[n++] = ids[i];
        }
    }

    /// @dev The fiat tokens of a currency that the holders outside the core and its vpAMM position hold, WAD: the
    /// router, the vault holders, the Guarantors, the Issuer, and the ssAMM hook, through its ERC-6909 claim in the
    /// PoolManager and the tokens sent to it directly. Every holder an action can pay fiat to is named here
    /// @dev The hook's claim also holds any fiat leg an exit could not pay because the token refused it. That fiat is
    /// still circulating, held for its owner until a claim pays it, so it is counted once, through the claim, and is
    /// not subtracted
    /// @dev The escrow of a live currency less what a close at its supply ratio would owe the holders: the fiat outside
    /// the pool and the parked book, at the ratio of fiat supply to redemption supply, rounded up. Signed, USDC 6 dp
    function escrowSlack(bytes32 id) public view returns (int256) {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        (, uint256 poolFiat) = VpammReads.reserves(c.vpammKey, c.ftIsCurrency0);
        uint256 fiatSupply = c.ft.totalSupply();
        uint256 holdersFiat = fiatSupply - poolFiat - c.zF;
        uint256 ratio = Math.mulDiv(fiatSupply, 1e18, c.rt.totalSupply());
        uint256 claim = Math.mulDiv(holdersFiat, 1e6, ratio, Math.Rounding.Ceil);
        return int256(c.sU) - int256(claim);
    }

    function census(bytes32 id) external view returns (uint256 total) {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        address hook = address(c.ssammKey.hooks);
        total = c.ft.balanceOf(address(i_router)) + c.ft.balanceOf(c.issuer) + c.ft.balanceOf(hook)
            + IPoolManager(Addresses.POOL_MANAGER).balanceOf(hook, uint256(uint160(address(c.ft))));
        for (uint256 k = 0; k < ACTOR_COUNT; k++) {
            total += c.ft.balanceOf(actors[k]);
        }
        for (uint256 k = 0; k < GUARANTOR_COUNT; k++) {
            total += c.ft.balanceOf(guarantors[k]);
        }
    }

    function _actor(uint256 which) internal view returns (address) {
        return actors[which % ACTOR_COUNT];
    }

    /// @dev The refusals the design makes by name, for each action that has any. Every other action accepts none.
    /// `size` is the shares of a vault claim. A `Vault__ZeroAssets` from a claim of `DUST_SHARES` or more is a failure: the
    /// vault prices a claim that large to at least one raw unit, so a refusal for no assets means the core paid
    /// nothing on a priced claim
    function _isDesigned(bytes4 action, bytes4 s, uint256 size) internal view returns (bool) {
        if (_isPauseRefusal(s) && _pauseActive()) return true;
        if (action == this.claimFiat.selector) {
            return (dirty || shortfallLevel != 0) && s == Errors.Core__ForcedRealizationRequired.selector;
        }
        if (action == this.deployHubToHeadroom.selector) return s == Errors.Core__DefendCapExceeded.selector;
        if (action == this.convertExcessHeadroom.selector) return s == Errors.Core__HeadroomWithinCap.selector;
        if (action == this.deployIdle.selector) {
            return s == Errors.Core__FrictionExceedsFloat.selector || s == Errors.AYC__ExposureCapExceeded.selector;
        }
        if (action == this.deposit.selector) {
            // A vault whose holders' equity a loss has taken to zero has no price to deposit at
            return (dirty && s == Errors.Vault__LossNotMarked.selector)
                || (s == Errors.Vault__PriceUndefined.selector && i_vault.liveNav() == 0);
        }
        if (action == this.fulfillEpoch.selector) {
            return s == Errors.Vault__AlreadyFulfilled.selector || (dirty && s == Errors.Vault__LossNotMarked.selector);
        }
        if (action == this.redeem.selector) {
            return (s == Errors.Vault__ZeroAssets.selector && size < DUST_SHARES)
                || s == Errors.Vault__ClaimFrictionTooHigh.selector || s == Errors.Core__VenueCannotPay.selector
                || s == Errors.Core__FrictionExceedsFloat.selector;
        }
        // A depth call is bounded by the core's own caps on its effect on nav() and on the exit it leaves, and a
        // removal by the depth the pool can release and the fiat the parked book holds
        if (action == this.addDepth.selector) return s == Errors.Core__DepthNavExceeded.selector;
        if (action == this.removeDepth.selector) {
            return s == Errors.Core__DepthNavExceeded.selector || s == Errors.Core__ExitImpactTooHigh.selector
                || s == Errors.Core__RemovalExceedsResidual.selector || s == Errors.Core__ParkedFiatShortfall.selector;
        }
        if (action == this.claimRent.selector) {
            // Rent waits while a loss past the vault's claim is still to be booked
            if (s == Errors.Core__RentWaitsForWriteDown.selector) return dirty || shortfallLevel != 0;
            return s == Errors.Core__VenueCannotPay.selector || s == Errors.Core__FrictionExceedsFloat.selector;
        }
        return false;
    }

    function _refusal(bytes4 action, bytes memory reason) internal {
        _refusal(action, reason, 0);
    }

    /// @dev A refusal the pause makes: the core's, the vault's and the ssAMM's own
    function _isPauseRefusal(bytes4 s) internal pure returns (bool) {
        return s == Errors.Core__ProtocolPaused.selector || s == Errors.Core__CurrencyPaused.selector
            || s == Errors.Vault__ProtocolPaused.selector || s == Errors.ssAMM__ProtocolPaused.selector
            || s == Errors.ssAMM__CurrencyPaused.selector;
    }

    /// @dev Whether the Guardian's pause stands on the protocol or on any currency now
    function _pauseActive() internal view returns (bool) {
        uint256 now_ = vm.getBlockTimestamp();
        if (now_ < i_metaVifi.pausedUntil()) return true;
        for (uint256 i = 0; i < ids.length; i++) {
            if (now_ < i_metaVifi.pausedUntilOf(ids[i])) return true;
        }
        return false;
    }

    /// @dev The error a hook raised, out of the PoolManager's wrapper around it
    function _unwrapped(bytes memory reason) internal pure returns (bytes memory inner) {
        if (reason.length < 4 || bytes4(reason) != CustomRevert.WrappedError.selector) return reason;
        (,, inner,) = abi.decode(_errorArgs(reason), (address, bytes4, bytes, bytes));
    }

    /// @dev An error's arguments, without its selector
    function _errorArgs(bytes memory reason) internal pure returns (bytes memory args) {
        args = new bytes(reason.length - 4);
        for (uint256 i = 0; i < args.length; i++) {
            args[i] = reason[i + 4];
        }
    }

    /// @dev Whether an exact-out sale asked the PoolManager for more fiat than it holds. The router pays an exact-out
    /// input after the swap, and the VARQ hook takes that input during it, so the take can draw only on the fiat the
    /// PoolManager already has. Paying first lifts the limit
    function _isUnpaidSaleShort(IERC20 ft, bytes memory reason) internal view returns (bool) {
        bytes memory taken = _unwrapped(reason);
        if (taken.length < 4 || bytes4(taken) != CustomRevert.WrappedError.selector) return false;
        (address token,, bytes memory inner,) = abi.decode(_errorArgs(taken), (address, bytes4, bytes, bytes));
        if (token != address(ft) || inner.length < 4) return false;
        if (bytes4(inner) != IERC20Errors.ERC20InsufficientBalance.selector) return false;
        (address payer,, uint256 needed) = abi.decode(_errorArgs(inner), (address, uint256, uint256));
        return payer == Addresses.POOL_MANAGER && needed > ft.balanceOf(Addresses.POOL_MANAGER);
    }

    function _refusal(bytes4 action, bytes memory reason, uint256 size) internal {
        reason = _unwrapped(reason);
        bytes4 s = reason.length >= 4 ? bytes4(reason) : bytes4(0);
        if (_isDesigned(action, s, size)) {
            refused[action]++;
            return;
        }
        if (handlerReverts == 0) {
            firstRevertAction = action;
            firstRevertData = reason;
        }
        handlerReverts++;
    }

    /// @dev Called at the end of every action
    function _observe() internal {
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = i_metaVifi.currency(ids[i]);
            if (!c.terminated) {
                int256 slack = escrowSlack(ids[i]);
                if (slack < minEscrowSlack) minEscrowSlack = slack;
            }
            uint256 supply = c.rt.totalSupply();
            uint256 escrow = c.sU * USDC_TO_WAD;
            if (supply > escrow && supply - escrow > maxCanonGap) maxCanonGap = supply - escrow;
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The vault's price                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev What a call is measured against. Public, so a test can measure a call it makes itself
    function snapshot() public view returns (Snap memory s) {
        s.price = i_vault.sharePrice();
        s.supply = i_vault.totalSupply();
        s.pending = i_vault.pendingManagerFees();
        s.purse = i_metaVifi.tU();
        s.nav = i_metaVifi.nav();
        for (uint256 i = 0; i < ids.length; i++) {
            s.headroom[i] = _headroom(ids[i]);
        }
    }

    function _headroom(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        if (c.terminated) return 0;
        return c.sU - c.rt.totalSupply() / USDC_TO_WAD;
    }

    /// @dev The headroom the currencies spent across a call, USDC 6 dp. An expansion at an oracle rate below the
    /// protocol rate issues redemption tokens above par from it, and the vault's price may fall by up to that: the
    /// market-making channel, which the design lets move the vault's value
    /// A currency the call created had no headroom before it, so it adds nothing here
    function _headroomSpent(Snap memory s) internal view returns (uint256 spent) {
        for (uint256 i = 0; i < ids.length; i++) {
            uint256 now_ = _headroom(ids[i]);
            if (s.headroom[i] > now_) spent += s.headroom[i] - now_;
        }
    }

    /// @dev Measures a call against its snapshot: the vault's price may fall only by the fees the holders bore, the
    /// loss the call marked, the headroom it spent and rounding. `ownerFees` is the fee the transacting user paid
    /// itself, an entry or an exit fee, which the holders do not bear
    /// @dev The fall is in WAD of USDC: `(p0 - p1) * min(s0, s1) / 1e18`, the shares that stood before and after the call.
    /// A deposit's new shares are priced after the fee that accrued, and a redeemer's burned shares are paid at it, so
    /// neither bore it
    function settle(bytes4 action, Snap memory s, uint256 channel, uint256 loss, uint256 ownerFees) public {
        _observe();
        uint256 p1 = i_vault.sharePrice();
        if (p1 >= s.price) return;
        uint256 fall = Math.mulDiv(s.price - p1, Math.min(s.supply, i_vault.totalSupply()), 1e18);
        int256 booked = int256(i_vault.pendingManagerFees()) + int256(i_metaVifi.tU()) - int256(s.pending)
            - int256(s.purse) - int256(ownerFees);
        uint256 fees = booked > 0 ? uint256(booked) : 0;
        uint256 explained = (fees + loss + channel) * USDC_TO_WAD;
        uint256 unexplained = fall > explained ? fall - explained : 0;
        if (unexplained / USDC_TO_WAD > maxFallUnits) maxFallUnits = unexplained / USDC_TO_WAD;
        uint256 allowed = explained + ROUNDING_UNITS_PER_CURRENCY * ids.length * USDC_TO_WAD;
        if (fall > allowed) {
            if (navBreaches == 0) {
                firstBreachAction = action;
                firstBreachFall = fall;
                firstBreachAllowed = allowed;
            }
            navBreaches++;
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Genesis                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The Curator creates a currency through the keeper, funded by the Issuer's signed seed permit, at most
    /// GENESIS_CAP times a run, each on the next hook pair mined at setUp. The provision is drawn from the seed and
    /// lowered to what the float can fund, the lower of the core's custody ceiling and its deployable float, and the
    /// call is left out when that is under MIN_GENESIS. The new currency's rate is mocked at the rate the gate
    /// registered it at, as the fixture's are, and every later action may draw it
    /// @dev The price rule allows a genesis the keeper's own tolerance on navL, and rounding
    function genesis(uint256 seed) external {
        if (genesisCount == GENESIS_CAP) return;
        ViFiFactory.CurrencyParams memory p = _genesisParams(seed);
        if (p.provision == 0) return;
        Snap memory s = snapshot();
        try i_keeper.createCurrency(p, _seedPermit(p)) returns (bytes32 id) {
            landed[this.genesis.selector]++;
            _admitted(id);
        } catch (bytes memory reason) {
            _refusal(this.genesis.selector, reason);
        }
        settle(this.genesis.selector, s, GENESIS_NAV_TOLERANCE, 0, 0);
    }

    /// @dev The next genesis's parameters: the kit's template, the next name and hook pair, and a provision the float
    /// can fund, zero when it can fund none. Mocks the new currency's rate at the one the gate registered
    function _genesisParams(uint256 seed) internal returns (ViFiFactory.CurrencyParams memory p) {
        p = kit.template;
        p.currencyName = genesisName(genesisCount);
        p.ssammHook = kit.ssammHooks[genesisCount];
        p.varqHook = kit.varqHooks[genesisCount];
        bytes32 id = keccak256(bytes(p.currencyName));
        uint256 rate = IRateSource(i_gate).rate(id);
        vm.mockCall(i_gate, abi.encodeCall(IRateSource.rate, (id)), abi.encode(rate));
        p.provision = _genesisProvision(seed, rate);
    }

    /// @dev A provision drawn from the seed, lowered to the float's room when its draw is larger. Zero when the room
    /// cannot fund MIN_GENESIS
    function _genesisProvision(uint256 seed, uint256 rate) internal view returns (uint256 provision) {
        uint256 room = Math.min(i_metaVifi.maxDraw(), i_metaVifi.deployableFloat());
        provision = bound(seed, MIN_GENESIS, MAX_GENESIS);
        uint256 draw = _genesisDraw(provision, rate);
        if (draw > room) {
            provision = Math.mulDiv(provision, room, draw);
            provision = provision > GENESIS_ROOM_SLACK ? provision - GENESIS_ROOM_SLACK : 0;
        }
        if (provision < MIN_GENESIS || _genesisDraw(provision, rate) > room) return 0;
    }

    /// @dev What a genesis of `provision` takes from the float, USDC 6 dp: the escrow and the buffer the core books,
    /// each floored to USDC, less the Issuer's stake
    function _genesisDraw(uint256 provision, uint256 rate) internal view returns (uint256) {
        GenesisMath.Genesis memory g =
            GenesisMath.construct(provision * USDC_TO_WAD, rate, kit.template.premium, kit.template.buffer);
        return g.xR / USDC_TO_WAD + g.cU / USDC_TO_WAD - GenesisMath.issuerUsdc(provision);
    }

    /// @dev The Issuer's consent to fund `p`, capped at whatever the keeper pulls, valid for PERMIT_LIFETIME
    function _seedPermit(ViFiFactory.CurrencyParams memory p)
        internal
        view
        returns (VifiKeeper.IssuerPermit memory permit)
    {
        permit.usdcAmount = type(uint256).max;
        permit.rwaAmount = type(uint256).max;
        permit.nonce = GENESIS_NONCE_BASE + genesisCount;
        permit.deadline = vm.getBlockTimestamp() + PERMIT_LIFETIME;
        (uint8 v, bytes32 r, bytes32 sig) = vm.sign(kit.issuerKey, _seedDigest(p, permit));
        permit.signature = abi.encodePacked(r, sig, v);
    }

    /// @dev The digest the Issuer signs for `permit`: USDC then the rwaFiat, at the rate the gate holds for `p`
    function _seedDigest(ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit)
        internal
        view
        returns (bytes32)
    {
        ISignatureTransfer.TokenPermissions[] memory permitted = new ISignatureTransfer.TokenPermissions[](2);
        permitted[0] = ISignatureTransfer.TokenPermissions({token: Addresses.USDC, amount: permit.usdcAmount});
        permitted[1] = ISignatureTransfer.TokenPermissions({token: p.rwaFiat, amount: permit.rwaAmount});
        uint256 rate = IRateSource(i_gate).rate(keccak256(bytes(p.currencyName)));
        return Permit2Digest.seedDigest(
            block.chainid, Addresses.PERMIT2, address(i_keeper), p, rate, permitted, permit.nonce, permit.deadline
        );
    }

    /// @dev Adds a created currency to the live ones every later action draws from
    function _admitted(bytes32 id) internal {
        ids.push(id);
        startRate[id] = i_metaVifi.currency(id).rateSource.rate(id);
        genesisCount++;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Expansion, contraction                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The router buys vFiat through the VARQ pool, exact-in or exact-out
    /// @dev With the oracle rate above the protocol rate, an expansion re-prices the protocol rate toward the
    /// oracle and the vault's price moves by other than the fee share, up or down depending on the pool. That is
    /// designed behaviour (owner ruling 2026-12-07), so the price rule leaves out exactly that case. At an oracle rate at or below the protocol rate
    /// the price must rise by the fee share and nothing else. The fee and the headroom bounds hold on every expansion,
    /// the left-out ones included
    function expansion(uint256 seed, uint256 which, bool exactOut) external {
        Snap memory s = snapshot();
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        uint256 usd =
            (seed >> DUST_SHIFT) % EXPANSION_DUST_ONE_IN == 1 ? bound(seed, 1, 1e6 - 1) : bound(seed, 1e6, MAX_BUY);
        Trade memory t = beginTrade(id);
        if (exactOut) {
            // The fiat the dollars would buy at the street price, WAD
            uint256 fiat = Math.mulDiv(usd, i_lens.dMark(id), 1e6);
            try i_router.expand(id, int256(fiat), address(i_router)) {
                landed[this.expansion.selector]++;
            } catch (bytes memory reason) {
                _refusal(this.expansion.selector, reason);
            }
        } else {
            try i_router.expansion(id, usd, address(i_router)) {
                landed[this.expansion.selector]++;
            } catch (bytes memory reason) {
                _refusal(this.expansion.selector, reason);
            }
        }
        endTrade(t, s);
        _topUpRouter();
    }

    /// @dev What an expansion is measured against: the router's USDC, the traded currency's fee books and funding
    /// rate, and whether the oracle rate stood above the protocol rate. Public, so a test can measure a trade it makes
    function beginTrade(bytes32 id) public returns (Trade memory t) {
        vm.recordLogs();
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        t.id = id;
        t.usdc0 = IERC20(Addresses.USDC).balanceOf(address(i_router));
        t.fees0 = c.qU + c.bU;
        t.lambda0 = i_lens.lambda(id);
        t.repriced = c.rateSource.rate(id) > i_lens.pR(id);
    }

    /// @dev Checks an expansion. The router paid `usdIn`; the gross input carries the fee, rounded up, and splits
    /// between the vault's and the Guarantors' books, so those two rise by exactly `ceil(usdIn * gamma / 1e18)`. The
    /// net input issues redemption tokens at par, or above it by at most `(lambda - 1)` of the net input, which the
    /// headroom funds, so the headroom falls by at most that, with one unit for the floor of the supply. Both bounds
    /// read the books and not the price, so they hold on a call the price rule leaves out. The price rule gets the
    /// headroom spent, capped by that bound
    /// @dev The OTC desk may fill a part of the input first. A forward fill books its own fee, `ceil(filled * gamma)`,
    /// on the part it takes, and the VARQ leg books the fee on the rest, so the two books rise by the two fees. The
    /// subsidy bound reads the net input of the VARQ leg alone: the desk's fill issues nothing from headroom. A desk
    /// fill may move the vault's price by up to the desk's bound on nav()
    function endTrade(Trade memory t, Snap memory s) public {
        uint256 usdIn = t.usdc0 - IERC20(Addresses.USDC).balanceOf(address(i_router));
        uint256 spent = _headroomSpent(s);
        uint256 cap;
        uint256 desk;
        if (usdIn != 0) {
            DataTypes.Currency memory c = i_metaVifi.currency(t.id);
            (uint256 deskUsd, uint256 deskFee,) = _deskFill(true);
            uint256 rest = usdIn - deskUsd;
            uint256 restFee = Math.mulDiv(rest, c.gamma, 1e18, Math.Rounding.Ceil);
            uint256 deskFeeDue = Math.mulDiv(deskUsd, c.gamma, 1e18, Math.Rounding.Ceil);
            if (deskFee != deskFeeDue) deskFeeBreaches++;
            if (c.qU + c.bU - t.fees0 != deskFeeDue + restFee) feeBreaches++;
            uint256 lambdaAbove = t.lambda0 > 1e18 ? t.lambda0 - 1e18 : 0;
            cap = Math.mulDiv(rest - restFee, lambdaAbove, 1e18) + 1;
            if (spent > cap) subsidyBreaches++;
            if (deskUsd != 0) {
                desk = deskChannel(s);
                deskFills++;
            }
        }
        if (t.repriced) {
            repricedExpansions++;
            _observe();
        } else {
            settle(this.expansion.selector, s, Math.min(spent, cap) + desk, 0, 0);
        }
    }

    /// @dev The desk fills the recorded logs hold in one direction: the amount filled (USDC forward, fiat reverse),
    /// the fee charged, USDC 6 dp, and the rate the last fill cleared at. Reading the logs clears them
    function _deskFill(bool forward) internal returns (uint256 filled, uint256 fee, uint256 rate) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 topic = keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)");
        for (uint256 k = 0; k < logs.length; k++) {
            if (logs[k].emitter != address(i_metaVifi) || logs[k].topics.length < 3 || logs[k].topics[0] != topic) {
                continue;
            }
            if ((uint256(logs[k].topics[2]) != 0) != forward) continue;
            (uint256 fmr,, uint256 done,, uint256 charged) =
                abi.decode(logs[k].data, (uint256, uint256, uint256, uint256, uint256));
            filled += done;
            fee += charged;
            rate = fmr;
        }
    }

    /// @dev What a desk fill may move the vault's price by, USDC 6 dp: the desk's bound on its effect, in bps of
    /// `nav()` (`OtcLib.NAV_CAP_BPS`), taken on the `nav()` before the call
    function deskChannel(Snap memory s) public pure returns (uint256) {
        return Math.mulDiv(s.nav, OtcLib.NAV_CAP_BPS, BPS, Math.Rounding.Ceil) / USDC_TO_WAD + 1;
    }

    /// @dev What a depth call may move the vault's price by, USDC 6 dp: the core's own bound on the movement of
    /// `nav()` across a depth call, in bps of the `nav()` before it (`MetaVifi.depthNavCapBps`)
    function depthChannel(Snap memory s) public view returns (uint256) {
        return Math.mulDiv(s.nav, i_metaVifi.depthNavCapBps(), BPS, Math.Rounding.Ceil) / USDC_TO_WAD + 1;
    }

    /// @dev The router sells part of the vFiat it holds back through the VARQ pool, exact-in or exact-out
    function contraction(uint256 seed, uint256 which, bool exactOut) external {
        Snap memory s = snapshot();
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        DataTypes.Currency memory c0 = i_metaVifi.currency(id);
        uint256 fiat = Math.mulDiv(c0.ft.balanceOf(address(i_router)), bound(seed, 1, 100), 100);
        if (fiat == 0) return;
        stashSupplies(id);
        vm.recordLogs();
        uint256 target; // the USDC an exact-out call asks for, zero for an exact-in one
        bool ok;
        if (exactOut) {
            // A USDC target worth about half the fiat, so the exit does not run past the router's balance, and no
            // more than the pool pays out in one exact-out exit
            target = Math.min(Math.mulDiv(fiat, 1e6, i_lens.dMark(id)) / 2, MAX_EXACT_OUT);
            if (target == 0) return;
            try i_router.contract_(id, int256(target), address(i_router)) {
                landed[this.contraction.selector]++;
                ok = true;
            } catch (bytes memory reason) {
                if (_isUnpaidSaleShort(c0.ft, reason)) refused[this.contraction.selector]++;
                else _refusal(this.contraction.selector, reason);
            }
        } else {
            try i_router.contraction(id, fiat, address(i_router)) {
                landed[this.contraction.selector]++;
                ok = true;
            } catch (bytes memory reason) {
                _refusal(this.contraction.selector, reason);
            }
        }
        (uint256 deskFiat, uint256 deskFee, uint256 deskRate) = _deskFill(false);
        uint256 channel;
        if (deskFiat != 0) {
            // The reverse fee, on the gross the hub paid, rounded up
            uint256 gross = Math.mulDiv(deskFiat, 1e18, deskRate) / USDC_TO_WAD;
            if (deskFee != Math.mulDiv(gross, c0.gamma, 1e18, Math.Rounding.Ceil)) deskFeeBreaches++;
            channel = deskChannel(s);
            deskFills++;
            deskReverseFills++;
        }
        if (ok) {
            _checkExitBooks(id, c0.sU, c0.qU + c0.bU, target, deskFiat, deskFee, deskRate);
            checkNoReprice(id);
        }
        settle(this.contraction.selector, s, channel, 0, 0);
    }

    /// @dev Records a currency's fiat and redemption supplies before a contraction. Public, so a test can measure a
    /// contraction it makes itself
    function stashSupplies(bytes32 id) public {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        stashedFt = c.ft.totalSupply();
        stashedRt = c.rt.totalSupply();
    }

    /// @dev Checks that a contraction left the protocol rate where it was. The exercise burns the fiat and the
    /// redemption tokens at the rate, floored to a wei, so each exercised redemption token leaves under a wei of fiat
    /// unburned. That sits over the redemption tokens left, plus the floor of the rate before and after. A larger move
    /// is a reprice
    function checkNoReprice(bytes32 id) public {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        uint256 ft1 = c.ft.totalSupply();
        uint256 rt1 = c.rt.totalSupply();
        if (rt1 == 0) return;
        uint256 rate0 = Math.mulDiv(stashedFt, 1e18, stashedRt);
        uint256 rate1 = Math.mulDiv(ft1, 1e18, rt1);
        uint256 drift = rate0 > rate1 ? rate0 - rate1 : rate1 - rate0;
        if (drift > maxContractionDrift) maxContractionDrift = drift;
        uint256 exercised = stashedRt > rt1 ? stashedRt - rt1 : 0;
        if (drift > Math.ceilDiv(exercised + 1e18, rt1) + RATE_FLOOR_WEI) repricedContractions++;
    }

    /// @dev Checks the fee books of a contraction that landed. The vault's and the Guarantors' books rise by the
    /// desk's fee and the fee of the exit through the pool. The exit leg is the only thing that moves the escrow, by
    /// its gross dollars. An exact-in exit charges `ceil(gross * gamma)` on them. An exact-out exit pays `target`
    /// less what the desk paid, and its gross is that net grossed up by the fee, rounded up, so its fee is the gross
    /// less that net. A desk fill that takes the whole target leaves the exit leg nothing to book
    function _checkExitBooks(
        bytes32 id,
        uint256 sU0,
        uint256 fees0,
        uint256 target,
        uint256 deskFiat,
        uint256 deskFee,
        uint256 deskRate
    ) internal {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        if (c.sU > sU0) {
            exitFeeBreaches++;
            return;
        }
        uint256 gross = sU0 - c.sU;
        uint256 exitFee;
        if (target == 0) {
            exitFee = Math.mulDiv(gross, c.gamma, 1e18, Math.Rounding.Ceil);
        } else {
            uint256 deskNet = deskFiat == 0 ? 0 : Math.mulDiv(deskFiat, 1e18, deskRate) / USDC_TO_WAD - deskFee;
            uint256 net = target > deskNet ? target - deskNet : 0;
            if (gross != Math.mulDiv(net, 1e18, 1e18 - c.gamma, Math.Rounding.Ceil)) {
                exitFeeBreaches++;
                return;
            }
            exitFee = gross - net;
        }
        if (c.qU + c.bU != fees0 + deskFee + exitFee) exitFeeBreaches++;
    }

    function _topUpRouter() internal {
        if (IERC20(Addresses.USDC).balanceOf(address(i_router)) < ROUTER_USDC / 2) {
            deal(Addresses.USDC, address(i_router), ROUTER_USDC, true);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The float, hubs and headroom            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Moves float into a hub, at most the deployable float, and while the reverse door is posted at most what
    /// keeps the hub inside the desk's capacity
    function pushToHub(uint256 seed, uint256 which) external {
        Snap memory s = snapshot();
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        uint256 room = i_metaVifi.deployableFloat();
        if (i_metaVifi.otc(id).pRev != 0) {
            uint256 hub = i_metaVifi.currency(id).hU;
            uint256 maxHub = _maxCapacity(i_metaVifi.currency(id));
            room = Math.min(room, hub < maxHub ? maxHub - hub : 0);
        }
        if (room == 0) return;
        try i_metaVifi.pushToHub(id, bound(seed, 1, Math.min(room, MAX_HUB_MOVE))) {
            landed[this.pushToHub.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.pushToHub.selector, reason);
        }
        settle(this.pushToHub.selector, s, 0, 0, 0);
    }

    /// @dev Moves a hub's dollars back to the float
    function pullFromHub(uint256 seed, uint256 which) external {
        Snap memory s = snapshot();
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        uint256 hub = i_metaVifi.currency(id).hU;
        if (hub == 0) return;
        try i_metaVifi.pullFromHub(id, bound(seed, 1, hub)) {
            landed[this.pullFromHub.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.pullFromHub.selector, reason);
        }
        settle(this.pullFromHub.selector, s, 0, 0, 0);
    }

    /// @dev Moves a hub's dollars into the escrow, as the Allocator, so the defend cap applies
    function deployHubToHeadroom(uint256 seed, uint256 which) external {
        Snap memory s = snapshot();
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        uint256 hub = i_metaVifi.currency(id).hU;
        if (hub == 0) return;
        try i_metaVifi.deployHubToHeadroom(id, bound(seed, 1, hub)) {
            landed[this.deployHubToHeadroom.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.deployHubToHeadroom.selector, reason);
        }
        settle(this.deployHubToHeadroom.selector, s, 0, 0, 0);
    }

    /// @dev Moves the escrow above the reserve cap back to the hub. Anyone may call it
    function convertExcessHeadroom(uint256 which) external {
        Snap memory s = snapshot();
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        try i_metaVifi.convertExcessHeadroom(id) {
            landed[this.convertExcessHeadroom.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.convertExcessHeadroom.selector, reason);
        }
        settle(this.convertExcessHeadroom.selector, s, 0, 0, 0);
    }

    /// @dev The venue a seed draws: the second one when the seed's venue bit is set and one is listed
    function _venue(uint256 seed) internal view returns (ERC4626Adapter) {
        return address(second) != address(0) && (seed >> VENUE_SHIFT) % 2 == 1 ? second : i_adapter;
    }

    /// @dev Sum of the dollars the core has marked across the listed venues
    function _marked() internal view returns (uint256 total) {
        total = i_metaVifi.aycMarked(address(i_adapter));
        if (address(second) != address(0)) total += i_metaVifi.aycMarked(address(second));
    }

    /// @dev The gain one mark may book for one venue now: what it holds past its watermark, up to its allowance
    function _bookable(ERC4626Adapter venue) internal view returns (uint256) {
        uint256 live = venue.valuationInUSDC();
        uint256 mark_ = i_metaVifi.aycMarked(address(venue));
        return live > mark_ ? Math.min(live - mark_, _allowance(venue)) : 0;
    }

    /// @dev What a venue's watermark stands above its value: a loss an earlier mark set against unrecognized gain
    /// and left unbooked. A gain on another venue cannot be credited past it
    function _overhang(ERC4626Adapter venue) internal view returns (uint256) {
        uint256 live = venue.valuationInUSDC();
        uint256 mark_ = i_metaVifi.aycMarked(address(venue));
        return mark_ > live ? mark_ - live : 0;
    }

    /// @dev Deploys idle USDC to a venue, leaving the buffer floor idle
    function deployIdle(uint256 seed) external {
        Snap memory s = snapshot();
        uint256 idle = IERC20(Addresses.USDC).balanceOf(address(i_metaVifi));
        uint256 floor_ = i_metaVifi.navL() / BUFFER_FLOOR_DIVISOR;
        if (idle <= floor_) return;
        uint256 amount = bound(seed % SECOND_VENUE, 1, Math.min(idle - floor_, MAX_HUB_MOVE));
        try i_metaVifi.deployIdle(address(_venue(seed)), amount) {
            landed[this.deployIdle.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.deployIdle.selector, reason);
        }
        settle(this.deployIdle.selector, s, 0, 0, 0);
    }

    /// @dev Books the venue's gain and any loss since the last mark. The check is on the books right after the mark
    function mark() external {
        _mark(this.mark.selector, snapshot());
    }

    /// @dev The venue gains and a mark books it
    function gainAndMark(uint256 seed) external {
        Snap memory s = snapshot();
        uint256 amount = bound(seed % SECOND_VENUE, MIN_LOSS, MAX_GAIN);
        deal(Addresses.USDC, address(this), amount);
        IERC20(Addresses.USDC).approve(address(MORPHO), amount);
        MORPHO.deposit(amount, address(_venue(seed)));
        _mark(this.gainAndMark.selector, s);
    }

    /// @dev The venue loses a part of its value and a mark books it
    function loseAndMark(uint256 seed) external {
        Snap memory s = snapshot();
        if (!_venueLoss(seed)) return;
        _mark(this.loseAndMark.selector, s);
    }

    /// @dev The venue loses a part of its value and no mark follows, so the books are not backed until one does
    function loseOnly(uint256 seed) external {
        Snap memory s = snapshot();
        if (!_venueLoss(seed)) return;
        landed[this.loseOnly.selector]++;
        settle(this.loseOnly.selector, s, 0, 0, 0);
    }

    /// @dev Moves a share of the venue's Morpho position to a dead address, so its value falls with no ledger write.
    /// Returns whether the venue lost anything
    function _venueLoss(uint256 seed) internal returns (bool) {
        ERC4626Adapter venue = _venue(seed);
        uint256 valuation = venue.valuationInUSDC();
        if (valuation < MIN_LOSS) return false;
        uint256 loss =
            bound(seed % SECOND_VENUE, MIN_LOSS, Math.min(valuation, valuation * MAX_LOSS_BPS / BPS + MIN_LOSS));
        return _venueLossOf(venue, loss, valuation);
    }

    /// @dev Moves `loss` of the venue's value to a dead address, from a valuation read just before. Returns whether the
    /// venue lost anything
    function _venueLossOf(ERC4626Adapter venue, uint256 loss, uint256 valuation) internal returns (bool) {
        uint256 shares = Math.min(MORPHO.convertToShares(loss), IERC20(address(MORPHO)).balanceOf(address(venue)));
        vm.prank(address(venue));
        IERC20(address(MORPHO)).transfer(address(0xdead), shares);
        uint256 lost = valuation - venue.valuationInUSDC();
        if (lost == 0) return false;
        pendingLoss += lost;
        dirty = true;
        return true;
    }

    /// @dev The gain one mark may book for the venue now: its base, the larger of the watermark and the adapter's
    /// principal, at the listed rate for the time since the venue's clock, counted up to the cap. The clock is read
    /// from the core's storage
    function _allowance(ERC4626Adapter venue) internal view returns (uint256) {
        bytes32 slot = keccak256(abi.encode(address(venue), uint256(AycLib.AYC_STORAGE_LOCATION) + 1));
        uint256 elapsed =
            Math.min(vm.getBlockTimestamp() - uint256(vm.load(address(i_metaVifi), slot)), AYC_GAIN_ELAPSED_CAP);
        uint256 base = Math.max(i_metaVifi.aycMarked(address(venue)), venue.principal());
        return Math.mulDiv(base, TEST_GAIN_RATE_BPS * elapsed, AYC_GAIN_BPS * AYC_GAIN_YEAR);
    }

    /// @dev Right after a mark the booked dollars are held, but for the loss the core itself reports as standing past
    /// the vault's books. Replaces the level with what this mark's logs report. Returns what those logs cut from the
    /// Guarantors' rent and the closed currencies' claims, USDC 6 dp
    function _checkBackedAfterMark() internal returns (uint256 cut) {
        uint256 level;
        uint256 unmetSeen;
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(i_metaVifi) || logs[i].topics.length == 0) continue;
            if (logs[i].topics[0] == IRealizer.ShortfallUnbooked.selector) {
                level = Math.max(level, abi.decode(logs[i].data, (uint256)));
            } else if (logs[i].topics[0] == IRealizer.Realized.selector) {
                (,, uint256 unmet) = abi.decode(logs[i].data, (uint256, uint256, uint256));
                unmetSeen = unmet;
                level = Math.max(level, unmet);
            } else if (
                logs[i].topics[0] == IRealizer.RentWrittenDown.selector
                    || logs[i].topics[0] == IRealizer.ClaimsWrittenDown.selector
            ) {
                cut += abi.decode(logs[i].data, (uint256));
            }
        }
        shortfallLevel = level;
        lastUnmet = unmetSeen;
        uint256 gap = unbacked();
        // A loss inside the vault's claim that the mark left unbooked stays until a later mark books it, and the vault
        // refuses to price until then
        carriedLoss = gap;
        (,, bool lossMarked) = i_metaVifi.vaultLiquidity();
        dirty = !lossMarked;
        uint256 excess = gap > level ? gap - level : 0;
        // The vault's own float stands first in line for a loss, so the books of every other holder of the venue's
        // dollars are held but for the part the raise reports it could not place
        uint256 books = booked();
        uint256 others = books > i_metaVifi.aU() ? books - i_metaVifi.aU() : 0;
        uint256 othersGap = others > held() ? others - held() : 0;
        uint256 othersExcess = othersGap > unmetSeen ? othersGap - unmetSeen : 0;
        excess = Math.max(excess, othersExcess);
        if (excess > maxUnbackedAfterMark) maxUnbackedAfterMark = excess;
    }

    /// @dev What a close at spot takes from the vault past what `nav()` counts, for each live currency, USDC 6 dp, and
    /// zero for a closed one. A close locks the circulating fiat at `pR + rho` and leaves that claim in the escrow, no
    /// more than the escrow holds, while `nav()` subtracts the fiat's exit value, which is lower
    function _closeGaps() internal view returns (uint256[] memory gaps) {
        gaps = new uint256[](ids.length);
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = i_metaVifi.currency(ids[i]);
            if (c.terminated || c.rt.totalSupply() == 0) continue;
            (, uint256 poolFiat) = VpammReads.reserves(c.vpammKey, c.ftIsCurrency0);
            (uint256 priceR, uint256 priceF) = VpammReads.priceReserves(c.vpammKey, c.ftIsCurrency0);
            uint256 fiatSupply = c.ft.totalSupply();
            uint256 lockedD = Math.mulDiv(fiatSupply, 1e18, c.rt.totalSupply())
                + Math.mulDiv(priceF, 1e18, priceR, Math.Rounding.Ceil);
            uint256 claim = Math.mulDiv(fiatSupply - poolFiat - c.zF, 1e6, lockedD, Math.Rounding.Ceil);
            (uint256 exitR,) = fullExit(ids[i]);
            uint256 paid = Math.min(claim, c.sU);
            uint256 exitValue = Math.ceilDiv(exitR, USDC_TO_WAD);
            if (paid > exitValue) gaps[i] = paid - exitValue;
        }
    }

    /// @dev The gaps of the currencies that have closed since `_closeGaps` read them, USDC 6 dp
    function _closedGaps(uint256[] memory gaps) internal view returns (uint256 total) {
        for (uint256 i = 0; i < gaps.length; i++) {
            if (i_metaVifi.currency(ids[i]).terminated) total += gaps[i];
        }
    }

    function _mark(bytes4 action, Snap memory s) internal {
        uint256 loss = pendingLoss + carriedLoss;
        uint256 markedBefore = _marked();
        uint256 bookable = _bookable(i_adapter);
        uint256 overhang = _overhang(i_adapter);
        if (address(second) != address(0)) {
            bookable += _bookable(second);
            overhang += _overhang(second);
        }
        Standing memory before = Standing(liveCount(), booked(), _closeGaps());
        vm.recordLogs();
        try i_keeper.markYield() returns (uint256 y) {
            landed[action]++;
            yieldMarked += y;
            dirty = false;
            pendingLoss = 0;
            uint256 cut = _checkBackedAfterMark();
            uint256 marked = _marked();
            uint256 advanced = marked > markedBefore ? marked - markedBefore : 0;
            // A gain is credited to the live currencies, up to the room between what is held and what is booked, so a
            // mark with a loss to place, a loss left over or no live currency leaves it unrecognized by design
            bool gainCreditable = loss == 0 && shortfallLevel == 0 && liveCount() != 0;
            // The gain the books can take is also held back by any venue still below its watermark
            uint256 accounted = advanced + overhang;
            if (gainCreditable && bookable > accounted && bookable - accounted > maxUnrecognizedAfterMark) {
                maxUnrecognizedAfterMark = bookable - accounted;
            }
            uint256 closeGap;
            // A mark that closes a currency may also lower the price by the spot gap of that close. Its loss is then at
            // most what it took off the books: not what it left unbooked, nor what it cut from rent or closed claims
            if (liveCount() < before.live) {
                closeGap = _closedGaps(before.gaps);
                uint256 left = booked() + cut;
                loss = Math.min(loss, before.books > left ? before.books - left : 0);
                // The venue marks fall by each dollar of loss the call books, so books lost any other way stay counted
                loss = Math.min(loss, markedBefore > marked + cut ? markedBefore - marked - cut : 0);
            }
            settle(action, s, closeGap, loss, 0);
        } catch (bytes memory reason) {
            _refusal(action, reason);
            settle(action, s, 0, 0, 0);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          The vault                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function deposit(uint256 seed, uint256 who) external {
        Snap memory s = snapshot();
        address actor = _actor(who);
        uint256 amount = bound(seed, 1_000e6, MAX_DEPOSIT);
        uint256 entryFee;
        deal(Addresses.USDC, actor, amount, true);
        vm.startPrank(actor);
        IERC20(Addresses.USDC).approve(address(i_vault), amount);
        try i_vault.deposit(amount, actor) {
            landed[this.deposit.selector]++;
            (uint16 entryBps,,,) = i_vault.fees();
            entryFee = Math.mulDiv(amount, entryBps, BPS, Math.Rounding.Ceil);
        } catch (bytes memory reason) {
            _refusal(this.deposit.selector, reason);
        }
        vm.stopPrank();
        settle(this.deposit.selector, s, 0, 0, entryFee);
    }

    /// @dev A holder queues a part of its shares
    function requestRedeem(uint256 seed, uint256 who) external {
        Snap memory s = snapshot();
        address actor = _actor(who);
        uint256 shares = Math.mulDiv(i_vault.balanceOf(actor), bound(seed, 1, 20), 100);
        if (shares == 0) return;
        vm.startPrank(actor);
        try i_vault.requestRedeem(shares, actor, actor) {
            landed[this.requestRedeem.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.requestRedeem.selector, reason);
        }
        vm.stopPrank();
        settle(this.requestRedeem.selector, s, 0, 0, 0);
    }

    /// @dev Waits for the settlement epoch to become eligible and prices it
    function fulfillEpoch() external {
        Snap memory s = snapshot();
        try i_vault.rollOpenEpoch() {}
        catch (bytes memory reason) {
            _refusal(this.fulfillEpoch.selector, reason);
            return;
        }
        uint64 epoch = i_vault.settlementEpochIndex();
        (, uint64 eligible,,,,) = i_vault.epochAt(epoch);
        if (vm.getBlockTimestamp() < eligible) vm.warp(eligible);
        vm.roll(block.number + 1);
        uint256 exitFee;
        try i_vault.fulfillEpoch() {
            landed[this.fulfillEpoch.selector]++;
            // The exit fee the redeemers pay: the rate on what their shares were priced at
            (,, uint256 requested, uint256 price,,) = i_vault.epochAt(epoch);
            (, uint16 exitBps,,) = i_vault.fees();
            exitFee = Math.mulDiv(Math.mulDiv(requested, price, SHARE_PRICE_TO_USDC), exitBps, BPS, Math.Rounding.Ceil);
        } catch (bytes memory reason) {
            _refusal(this.fulfillEpoch.selector, reason);
        }
        settle(this.fulfillEpoch.selector, s, 0, 0, exitFee);
    }

    /// @dev A holder claims a part of what its priced requests have been funded
    function redeem(uint256 seed, uint256 who) external {
        Snap memory s = snapshot();
        address actor = _actor(who);
        uint256 claimable = i_vault.maxRedeem(actor);
        if (claimable < SHARES_PER_UNIT) return;
        uint256 shares = seed % 3 == 0 ? claimable : bound(seed >> 8, SHARES_PER_UNIT, claimable);
        vm.prank(actor);
        try i_vault.redeem(shares, actor, actor) {
            landed[this.redeem.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.redeem.selector, reason, shares);
        }
        settle(this.redeem.selector, s, 0, 0, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Depth                              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Waits out the depth cooldown and strikes every epoch that is eligible, because a depth call is refused
    /// while one stands. Returns false when an unmarked loss keeps an epoch from being priced. The strikes are calls of
    /// their own, measured on their own
    function _depthReady() internal returns (bool) {
        vm.warp(Math.max(vm.getBlockTimestamp(), i_metaVifi.depthNextAt()));
        if (dirty) return false;
        for (uint256 k = 0; k < 4 && i_vault.eligibleUnstruckEpoch(); k++) {
            this.fulfillEpoch();
        }
        return !i_vault.eligibleUnstruckEpoch();
    }

    /// @dev The hub dollars an added depth may draw while the forward door is posted: the fiat their mint parks stays
    /// inside the room the door's capacity cap leaves above the floor. The mint parks at most the dollars at the oracle
    /// rate, whatever the push returns to the pool
    function _depthRoom(DataTypes.Currency memory c, bytes32 id) internal view returns (uint256) {
        uint256 unit = (c.genesisOr + c.premium) * USDC_TO_WAD;
        uint256 held = Math.mulDiv(i_metaVifi.otc(id).floorZF, _genesisZF(c), 1e18);
        uint256 limit = Math.mulDiv(_maxCapacity(c), unit, 1e18) + held;
        if (limit <= c.zF) return 0;
        return Math.mulDiv(limit - c.zF, 1e18, c.rateSource.rate(id) * USDC_TO_WAD);
    }

    /// @dev The Allocator pulls dollars from a hub into the vpAMM, with the price band at the live price
    function addDepth(uint256 seed, uint256 which) external {
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        uint256 top = c.hU;
        if (i_metaVifi.otc(id).pFwd != 0) top = Math.min(top, _depthRoom(c, id));
        if (top == 0 || !_depthReady()) return;
        Snap memory s = snapshot();
        uint160 sqrtP = VpammReads.sqrtPriceX96(c.vpammKey);
        try i_keeper.addDepth(id, Math.max(1, Math.mulDiv(top, 1 + seed % DEPTH_STEPS, DEPTH_STEPS)), sqrtP, sqrtP) {
            landed[this.addDepth.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.addDepth.selector, reason);
        }
        settle(this.addDepth.selector, s, depthChannel(s), 0, 0);
    }

    /// @dev The Allocator takes redemption tokens out of the position and the parked book back to the hub. Each
    /// redemption token wei exercised adds one USDC unit per `USDC_TO_WAD` to the hub, so while the reverse door is
    /// posted the amount stays inside the hub's room under the desk's capacity
    /// @dev A removal that lands leaves the pool holding at least the redemption tokens an exit of all circulating
    /// fiat bought before it
    function removeDepth(uint256 seed, uint256 which) external {
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        uint256 top = c.xR / 10;
        if (i_metaVifi.otc(id).pRev != 0) {
            uint256 maxHub = _maxCapacity(c);
            top = Math.min(top, c.hU < maxHub ? (maxHub - c.hU) * USDC_TO_WAD : 0);
        }
        if (c.xR < 1e18 || top < 1e18 || !_depthReady()) return;
        (uint256 exitBefore,) = fullExit(id);
        Snap memory s = snapshot();
        try i_keeper.removeDepth(id, bound(seed, 1e18, top)) {
            landed[this.removeDepth.selector]++;
            checkRemoval(id, exitBefore);
        } catch (bytes memory reason) {
            _refusal(this.removeDepth.selector, reason);
        }
        settle(this.removeDepth.selector, s, depthChannel(s), 0, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        The OTC desk                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The most the desk may be able to sell or pay, USDC 6 dp
    function _maxCapacity(DataTypes.Currency memory c) internal pure returns (uint256) {
        return Math.mulDiv(c.provision, OtcLib.MAX_CAPACITY_BPS, BPS);
    }

    /// @dev The genesis parked fiat of a currency, WAD
    function _genesisZF(DataTypes.Currency memory c) internal pure returns (uint256) {
        return GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer).zF;
    }

    /// @dev The USDC the parked fiat above `floorZF` is worth at the street price the currency opened at: the
    /// forward door's capacity
    function _forwardCapacity(DataTypes.Currency memory c, uint256 floorZF) internal pure returns (uint256) {
        uint256 held = Math.mulDiv(floorZF, _genesisZF(c), 1e18);
        uint256 backed = c.zF > held ? c.zF - held : 0;
        return Math.mulDiv(backed, 1e18, (c.genesisOr + c.premium) * USDC_TO_WAD, Math.Rounding.Ceil);
    }

    /// @dev The lowest floor, WAD, that leaves the forward door's capacity inside the cap. Above MAX_OTC_FLOOR means
    /// no floor does
    function _minFloor(DataTypes.Currency memory c) internal pure returns (uint256) {
        uint256 allowed = Math.mulDiv(_maxCapacity(c), (c.genesisOr + c.premium) * USDC_TO_WAD, 1e18);
        if (c.zF <= allowed) return 0;
        return Math.mulDiv(c.zF - allowed, 1e18, _genesisZF(c), Math.Rounding.Ceil);
    }

    /// @dev The Allocator posts both door prices, each off or inside the range the setter accepts, and the next block
    /// begins, so the desk's first touch of it is a trade. A door whose capacity would pass the cap, or a post while
    /// the rate is stale or pending, is left out
    function post(uint256 seedF, uint256 seedR, uint256 which) external {
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        if (c.rateSource.isStale(id) || c.rateSource.isPending(id)) return;
        Snap memory s = snapshot();
        uint256 street = i_lens.dMark(id);
        uint256 pFwd = _forwardCapacity(c, i_metaVifi.otc(id).floorZF) > _maxCapacity(c) ? 0 : _price(seedF, street);
        uint256 pRev = c.hU > _maxCapacity(c) ? 0 : _reversePrice(seedR, street, c, c.rateSource.rate(id));
        try i_metaVifi.setOtcPrices(id, pFwd, pRev) {
            landed[this.post.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.post.selector, reason);
        }
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + 2);
        settle(this.post.selector, s, 0, 0, 0);
    }

    /// @dev A door price: off, or between half and three times the street price. The setter refuses below half
    function _price(uint256 seed, uint256 street) internal pure returns (uint256) {
        if (seed % 5 == 0) return 0;
        return street / OtcLib.MIN_PRICE_DIVISOR + (seed / 5) % (street * 5 / 2 + 1);
    }

    /// @dev A reverse door price: off, or from the lowest price the setter accepts, the larger of half the street
    /// price and the rate the core serves plus the opening premium less its fee multiple, to the street price. One
    /// draw in four reaches up to three times the street price
    function _reversePrice(uint256 seed, uint256 street, DataTypes.Currency memory c, uint256 rate)
        internal
        pure
        returns (uint256)
    {
        if (seed % 5 == 0) return 0;
        uint256 floorPrice =
            Math.mulDiv(rate + c.premium, 1e18 - OtcLib.REVERSE_FEE_MULTIPLE * c.gamma, 1e18, Math.Rounding.Ceil);
        uint256 low = Math.max(street / OtcLib.MIN_PRICE_DIVISOR, floorPrice);
        // a door above the street price never fills, so most draws stay at or below it
        uint256 high = Math.max(low, (seed >> 128) % 4 == 3 ? street * 3 : street);
        return low + (seed / 5) % (high - low + 1);
    }

    /// @dev What it takes for the desk's reverse door to fill, from any state, by legal moves: the Allocator draws
    /// the hub down to the desk's capacity, the oracle prints the rate down, the router sells all the fiat it holds
    /// back, which lifts the street price to its high, the Curator and the Allocator post the lowest reverse price
    /// the setter accepts, and in the next block the router buys a little fiat and sells it back, which the door fills
    /// while the street price stands within one fee of its high. The cycle may end without a fill when the state does
    /// not allow one. It counts as landed when the desk filled
    function reverseCycle(uint256 seed, uint256 which) external {
        uint256 fillsBefore = deskReverseFills;
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        uint256 cap = _maxCapacity(c);
        if (c.hU > cap) this.pullFromHub(c.hU - cap, which);
        this.print(MAX_PRINT_BPS, which, true);
        if (c.ft.balanceOf(address(i_router)) == 0) this.expansion(MAX_BUY / 3, which, false);
        this.contraction(100, which, false);
        this.setFloor(seed, which);
        this.post(1, 1, which);
        this.expansion(MAX_BUY / 100, which, false);
        this.contraction(100, which, false);
        if (deskReverseFills > fillsBefore) landed[this.reverseCycle.selector]++;
    }

    /// @dev The Curator sets the parked-book floors. The floor stays at or above the lowest one that keeps the forward
    /// door's capacity inside the cap, which a posted door requires and a later post needs, and the call is left out
    /// when none does
    function setFloor(uint256 seed, uint256 which) external {
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        uint256 low = _minFloor(i_metaVifi.currency(id));
        if (low > MAX_OTC_FLOOR) return;
        Snap memory s = snapshot();
        uint256 span = (seed >> 128) % 4 == 3 ? MAX_OTC_FLOOR - low : Math.min(MAX_OTC_FLOOR - low, FLOOR_SPREAD);
        uint256 floorZF = low + seed % (span + 1);
        try i_metaVifi.setOtcFloors(id, floorZF, bound(seed >> 128, 0, MAX_OTC_FLOOR)) {
            landed[this.setFloor.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.setFloor.selector, reason);
        }
        settle(this.setFloor.selector, s, 0, 0, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        The Guarantors                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _hook(bytes32 id) internal view returns (ssAMMHook) {
        return ssAMMHook(address(i_metaVifi.currency(id).ssammKey.hooks));
    }

    /// @dev A Guarantor adds a share of the ssAMM's reserves in both legs. The fiat comes from the router's holding, so
    /// the supply stays what the expansions made it
    function guarantorAdd(uint256 seed, uint256 which) external {
        Snap memory s = snapshot();
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        (uint256 r0, uint256 r1) = _hook(id).reserves();
        bool ftIs0 = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);
        uint256 bps = bound(seed >> 8, 10, 500);
        uint256 ftAmount = (ftIs0 ? r0 : r1) * bps / BPS;
        uint256 fiatAmount = (ftIs0 ? r1 : r0) * bps / BPS;
        if (ftAmount == 0 || fiatAmount == 0 || c.ft.balanceOf(address(i_router)) < ftAmount) return;
        address actor = guarantors[seed % GUARANTOR_COUNT];
        vm.prank(address(i_router));
        c.ft.transfer(actor, ftAmount);
        deal(c.rwaFiat, actor, fiatAmount, true);
        vm.startPrank(actor);
        IERC20(address(c.ft)).approve(address(i_keeper), ftAmount);
        IERC20(c.rwaFiat).approve(address(i_keeper), fiatAmount);
        try i_keeper.addLiquidity(id, ftAmount, fiatAmount, 0) {
            landed[this.guarantorAdd.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.guarantorAdd.selector, reason);
        }
        vm.stopPrank();
        settle(this.guarantorAdd.selector, s, 0, 0, 0);
    }

    /// @dev Whether the Guarantors' book left after `shares` go stays over the floor no exit may open a breach under
    function _exitIsSafe(bytes32 id, uint256 shares) internal view returns (bool) {
        ssAMMHook h = _hook(id);
        uint256 supply = h.totalShares() + h.totalPending();
        return shares != 0 && supply > shares && i_metaVifi.theta(id) * (supply - shares) / supply >= MIN_THETA_AFTER;
    }

    /// @dev A Guarantor asks to withdraw a part of its shares, which starts the cooldown
    function guarantorRequest(uint256 seed, uint256 which) external {
        Snap memory s = snapshot();
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        address actor = guarantors[seed % GUARANTOR_COUNT];
        ssAMMHook h = _hook(id);
        uint256 active = h.shares(actor);
        uint256 shares = active * bound(seed >> 8, 1_000, 9_500) / BPS;
        if (active == 0 || h.pendingShares(actor) != 0 || !_exitIsSafe(id, shares)) return;
        vm.prank(actor);
        try i_keeper.requestRemoveLiquidity(id, shares) {
            landed[this.guarantorRequest.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.guarantorRequest.selector, reason);
        }
        settle(this.guarantorRequest.selector, s, 0, 0, 0);
    }

    /// @dev A Guarantor waits out the cooldown and takes its pending shares' part of both reserves
    function guarantorRemove(uint256 seed, uint256 which) external {
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        address actor = guarantors[seed % GUARANTOR_COUNT];
        ssAMMHook h = _hook(id);
        uint256 pending = h.pendingShares(actor);
        if (pending == 0 || !_exitIsSafe(id, pending)) return;
        uint256 unlockAt = h.unlockAt(actor);
        if (vm.getBlockTimestamp() < unlockAt) vm.warp(unlockAt);
        Snap memory s = snapshot();
        vm.prank(actor);
        try i_keeper.removeLiquidity(id, 0, 0) {
            landed[this.guarantorRemove.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.guarantorRemove.selector, reason);
        }
        settle(this.guarantorRemove.selector, s, 0, 0, 0);
    }

    /// @dev Anyone sends fiat tokens to a hook directly, as a holder who pays them away. The hook counts them in no
    /// Guarantor share, so the next sweep takes them into the parked book
    function donate(uint256 seed, uint256 which) external {
        Snap memory s = snapshot();
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        uint256 amount = Math.mulDiv(c.ft.balanceOf(address(i_router)), bound(seed, 1, 500), BPS);
        if (amount == 0) return;
        address hook = address(_hook(id));
        vm.prank(address(i_router));
        c.ft.transfer(hook, amount);
        donated[id] += amount;
        landed[this.donate.selector]++;
        settle(this.donate.selector, s, 0, 0, 0);
    }

    /// @dev Anyone sweeps the ssAMM's value no Guarantor share owns: the fiat into the parked book, the rwaFiat to the
    /// Issuer. The parked book rises by the fiat the sweep returns, and that is at least what was donated since the
    /// last sweep
    function sweep(uint256 which) external {
        Snap memory s = snapshot();
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        uint256 zF0 = i_metaVifi.currency(id).zF;
        try i_keeper.sweepssAMM(id) returns (uint256 ftToZF, uint256) {
            landed[this.sweep.selector]++;
            if (i_metaVifi.currency(id).zF != zF0 + ftToZF || ftToZF < donated[id]) sweepBreaches++;
            donated[id] = 0;
        } catch (bytes memory reason) {
            _refusal(this.sweep.selector, reason);
        }
        settle(this.sweep.selector, s, 0, 0, 0);
    }

    /// @dev Anyone settles a Guarantor's rent, paid out of the Guarantors' fee book
    function claimRent(uint256 seed, uint256 which) external {
        Snap memory s = snapshot();
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        address holder = seed % 3 == 0 ? i_metaVifi.currency(id).issuer : guarantors[seed % GUARANTOR_COUNT];
        try i_metaVifi.claimRent(id, holder) {
            landed[this.claimRent.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.claimRent.selector, reason);
        }
        settle(this.claimRent.selector, s, 0, 0, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The oracle and time                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev An oracle print up to MAX_PRINT_BPS either way of the start rate
    function print(uint256 seed, uint256 which, bool down) external {
        Snap memory s = snapshot();
        uint256 b = bound(seed, 0, MAX_PRINT_BPS);
        bytes32 id = _id(which);
        if (id == bytes32(0)) return;
        uint256 rate = Math.mulDiv(startRate[id], down ? BPS - b : BPS + b, BPS);
        vm.mockCall(i_gate, abi.encodeCall(IRateSource.rate, (id)), abi.encode(rate));
        landed[this.print.selector]++;
        settle(this.print.selector, s, 0, 0, 0);
    }

    function warp(uint256 seed) external {
        Snap memory s = snapshot();
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + bound(seed, 1, MAX_WARP));
        landed[this.warp.selector]++;
        settle(this.warp.selector, s, 0, 0, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 Pause, termination, a large loss           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The Guardian pauses the protocol or one currency for a bounded time, or lifts the pause early. A pause
    /// moves no book and no price
    function guardianPause(uint256 seed, uint256 which) external {
        Snap memory s = snapshot();
        uint256 mU0 = booked();
        bool isGlobal = seed % 3 == 0;
        uint256 duration = seed % 4 == 0 ? 0 : bound(seed >> 8, 1, PAUSE_MAX);
        bytes32 id = isGlobal ? bytes32(0) : ids[which % ids.length];
        try i_metaVifi.pause(isGlobal, id, duration) {
            landed[this.guardianPause.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.guardianPause.selector, reason);
        }
        if (booked() != mU0 || i_vault.sharePrice() != s.price) pauseBreaches++;
        settle(this.guardianPause.selector, s, 0, 0, 0);
    }

    /// @dev The Guardian co-signs and the Curator declares the closing of a live currency, while another stays live.
    /// The handler marks the venue first, through its own mark path, so the venue's gain and any loss are booked
    /// before the close and the close alone is measured: `navL` does not fall across it, and the vault's price may
    /// fall by no more than the gap between `nav()` and `navL` before it, the equity at exit value that a closed
    /// currency no longer adds. A loss a refused mark leaves unbooked is booked by the close and lowers `navL` by it
    function terminateCurrency(uint256 which) external {
        if (liveCount() < MIN_LIVE_AFTER_CLOSE + 1) return;
        this.mark();
        Snap memory s = snapshot();
        bytes32 id = _id(which);
        i_metaVifi.cosignTermination(id);
        _close(this.terminateCurrency.selector, id, s, false, 0);
    }

    /// @dev The rule door, end to end. The Issuer asks to withdraw most of its ssAMM shares and takes them after the
    /// cooldown, which takes theta under the floor, the Curator raises the floor to the top of its band, and a full
    /// grace window later `enforceTermination` closes the currency while another stays live. The vault does not price
    /// while the breach stands, so the whole sequence runs inside one call. A standing pause tolls the clock, so the
    /// call is left out while one does. The close is measured as the Curator's is, and one that falls due and does not
    /// close counts as a miss
    function thetaClose(uint256 which) external {
        if (liveCount() < MIN_LIVE_AFTER_CLOSE + 1 || _pauseActive()) return;
        bytes32 id = _id(which);
        ssAMMHook h = _hook(id);
        address issuer = i_metaVifi.currency(id).issuer;
        uint256 shares = h.shares(issuer) * ISSUER_EXIT_BPS / BPS;
        uint256 supply = h.totalShares() + h.totalPending();
        if (shares == 0 || shares >= supply || h.pendingShares(issuer) != 0) return;
        uint256 thetaAfter = i_metaVifi.theta(id) * (supply - shares) / supply;
        if (thetaAfter < MIN_THETA_AFTER || thetaAfter >= thetaCeiling) return;
        Snap memory s = snapshot();
        vm.prank(issuer);
        try i_keeper.requestRemoveLiquidity(id, shares) returns (uint256 unlockAt) {
            vm.warp(Math.max(vm.getBlockTimestamp(), unlockAt));
        } catch (bytes memory reason) {
            _refusal(this.thetaClose.selector, reason);
            return;
        }
        vm.prank(issuer);
        try i_keeper.removeLiquidity(id, 0, 0) {}
        catch (bytes memory reason) {
            _refusal(this.thetaClose.selector, reason);
            return;
        }
        i_metaVifi.setThetaMin(id, thetaCeiling);
        vm.warp(vm.getBlockTimestamp() + graceWindow + 1);
        vm.roll(block.number + 1);
        uint256 loss0 = pendingLoss + carriedLoss;
        this.mark();
        uint256 loss1 = pendingLoss + carriedLoss;
        _close(this.thetaClose.selector, id, s, true, loss0 > loss1 ? loss0 - loss1 : 0);
    }

    /// @dev Closes `id` through the Curator's declaration or through the theta door, and measures the close: `navL` does
    /// not fall across it, and the vault's price falls by no more than the gap between `nav()` and `navL` before it
    /// and the loss the close or the mark before it booked. A close the door was due to make and did not make counts as a miss
    function _close(bytes4 action, bytes32 id, Snap memory s, bool viaTheta, uint256 bookedEarlier) internal {
        uint256 navL0 = i_metaVifi.navL();
        uint256 navUsdc0 = i_metaVifi.nav() / USDC_TO_WAD;
        uint256 exitGap = navUsdc0 > navL0 ? navUsdc0 - navL0 : 0;
        uint256 loss = pendingLoss + carriedLoss;
        uint256 markedBefore = _marked();
        vm.recordLogs();
        bool closed;
        if (viaTheta) {
            try i_keeper.enforceTermination(id) returns (DataTypes.ThetaOutcome outcome, uint256) {
                closed = outcome == DataTypes.ThetaOutcome.Closed;
                if (!closed) thetaCloseMisses++;
            } catch (bytes memory reason) {
                _refusal(action, reason);
            }
        } else {
            try i_keeper.declareTermination(id) {
                closed = true;
            } catch (bytes memory reason) {
                _refusal(action, reason);
            }
        }
        if (closed) {
            landed[action]++;
            if (_marked() < markedBefore) {
                dirty = false;
                pendingLoss = 0;
                _checkBackedAfterMark();
            } else {
                loss = 0;
            }
            uint256 navL1 = i_metaVifi.navL();
            if (navL1 > navL0 && navL1 - navL0 > maxCloseGain) maxCloseGain = navL1 - navL0;
            if (navL1 + loss + ROUNDING_UNITS_PER_CURRENCY * ids.length < navL0) closeBreaches++;
        } else {
            loss = 0;
        }
        settle(action, s, exitGap, loss + bookedEarlier, 0);
    }

    /// @dev The router burns fiat of a closed currency for USDC at the locked rate. The claim pays what the locked rate
    /// owes, less the share of the escrow a loss has cut, and the escrow falls by the whole claim
    function claimFiat(uint256 seed, uint256 which) external {
        bytes32 id = _closedId(which);
        if (id == bytes32(0)) return;
        Snap memory s = snapshot();
        DataTypes.Currency memory c0 = i_metaVifi.currency(id);
        uint256 balance = c0.ft.balanceOf(address(i_router));
        if (balance == 0) return;
        uint256 fiat = seed % 3 == 0 ? balance : bound(seed >> 8, 1, balance);
        uint256 usdc0 = IERC20(Addresses.USDC).balanceOf(address(i_router));
        vm.prank(address(i_router));
        try i_metaVifi.claimFiat(id, fiat) returns (uint256 usdcOut) {
            landed[this.claimFiat.selector]++;
            DataTypes.Currency memory c1 = i_metaVifi.currency(id);
            uint256 owed = c0.sU + c0.sLossU;
            uint256 claim = Math.mulDiv(fiat, 1e18, c0.lockedD) / USDC_TO_WAD;
            bool paidRight = usdcOut == (owed == 0 ? 0 : Math.mulDiv(claim, c0.sU, owed));
            bool receivedRight = IERC20(Addresses.USDC).balanceOf(address(i_router)) == usdc0 + usdcOut;
            bool escrowRight = c1.sU + c1.sLossU + claim == owed && c0.sU - c1.sU == usdcOut;
            if (!paidRight || !receivedRight || !escrowRight) claimBreaches++;
        } catch (bytes memory reason) {
            _refusal(this.claimFiat.selector, reason);
        }
        settle(this.claimFiat.selector, s, 0, 0, 0);
    }

    /// @dev A rare large venue loss that a mark books: past what the float and hubs absorb, so the raise reaches the
    /// Guarantors and may close currencies. The check is that the books stay backed right after the mark
    function bigLossAndMark(uint256 seed) external {
        if (seed % BIG_LOSS_ONE_IN != 0) return;
        if ((seed / BIG_LOSS_ONE_IN) % CONCENTRATE_ONE_IN == 0) _concentrate();
        Snap memory s = snapshot();
        uint256 valuation = i_adapter.valuationInUSDC();
        if (valuation < MIN_LOSS) return;
        uint256 floor_ = valuation * MAX_LOSS_BPS / BPS + MIN_LOSS;
        uint256 loss = bound(seed / (BIG_LOSS_ONE_IN * CONCENTRATE_ONE_IN), floor_, Math.max(floor_, valuation));
        if (!_venueLossOf(i_adapter, loss, valuation)) return;
        _mark(this.bigLossAndMark.selector, s);
    }

    /// @dev The Allocator moves every live hub back to the float and deploys all idle USDC but the buffer floor to the
    /// venue, so the venue holds the most the core lets it and a loss can pass the vault's books
    function _concentrate() internal {
        bytes32[] memory live = liveList();
        for (uint256 i = 0; i < live.length; i++) {
            uint256 hub = i_metaVifi.currency(live[i]).hU;
            if (hub != 0) this.pullFromHub(hub, i);
        }
        for (uint256 k = 0; k < CONCENTRATE_STEPS; k++) {
            this.deployIdle(MAX_HUB_MOVE);
        }
    }

    /// @dev The venue loses `loss` of its value and a mark books it. Not a campaign selector
    function loseAndMarkAmount(uint256 loss) external {
        Snap memory s = snapshot();
        if (!_venueLossOf(i_adapter, loss, i_adapter.valuationInUSDC())) return;
        _mark(this.bigLossAndMark.selector, s);
    }

    /// @dev The venue loses `bps` of its value and a mark books it. Not a campaign selector: the tests drive it with the
    /// size they need
    function loseAndMarkBps(uint256 bps) external {
        Snap memory s = snapshot();
        uint256 valuation = i_adapter.valuationInUSDC();
        if (!_venueLossOf(i_adapter, Math.mulDiv(valuation, bps, BPS), valuation)) return;
        _mark(this.bigLossAndMark.selector, s);
    }

    /// @dev A fixed opening script that drives every action once, so a run never lacks one whatever it draws
    function prelude() external {
        this.expansion(MAX_BUY, 0, false);
        this.expansion(10_000e6, 1, true);
        this.expansion(DUST_SEED, 0, false);
        this.expansion(DUST_SEED, 1, true);
        this.contraction(50, 0, false);
        this.contraction(30, 1, true);
        this.pushToHub(5_000e6, 0);
        this.pullFromHub(1_000e6, 0);
        this.deployHubToHeadroom(2_000e6, 1);
        this.convertExcessHeadroom(0);
        this.deployIdle(5_000e6);
        this.deployIdle(SECOND_VENUE | 1_000e6);
        this.print(100, 0, true);
        this.deposit(20_000e6, 1);
        this.requestRedeem(10, 0);
        this.warp(1 days);
        this.loseOnly(100e6);
        this.mark();
        this.warp(AYC_GAIN_ELAPSED_CAP);
        this.gainAndMark(SECOND_VENUE | MIN_LOSS);
        this.warp(AYC_GAIN_ELAPSED_CAP);
        this.gainAndMark(100e6);
        this.loseAndMark(100e6);
        this.loseAndMark(SECOND_VENUE | 100e6);
        this.fulfillEpoch();
        this.redeem(0, 0);
        this.setFloor(1e17, 0);
        this.post(1, 1, 0);
        this.expansion(MAX_BUY, 0, false);
        this.contraction(50, 0, false);
        this.setFloor(1e17, 0);
        this.reverseCycle(1e17, 1);
        this.guarantorAdd(100, 0);
        this.guarantorRequest(100, 0);
        this.guarantorRemove(100, 0);
        this.claimRent(1, 0);
        this.donate(500, 0);
        this.sweep(0);
        this.addDepth(2_000e6, 1);
        this.removeDepth(1e18, 1);
        this.genesis(50_000e6);
        this.guardianPause(1, 0);
        this.guardianPause(4, 0);
        this.expansion(10_000e6, 2, false);
        this.bigLossAndMark(BIG_LOSS_ONE_IN);
        this.terminateCurrency(2);
        this.claimFiat(1, 2);
        this.genesis(50_000e6);
        this.expansion(10_000e6, 3, false);
        this.thetaClose(3);
        this.claimFiat(1, 3);
    }
}

/// @notice The money flows of the core in any order, currencies created at run time included: custody of the booked
/// dollars, solvency of every currency's escrow, the place of every redemption token and parked fiat token, and the
/// split of the booked dollars into the vault's, the Guarantors', the fiat holders' and the purse's claims, after
/// every call
/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract MoneyFlowInvariantTest is MoneyFlowFixture {
    /// @dev A currency's fields sit at these word offsets from the start of its struct in the core's `currencies`
    /// mapping, which `test_layout_` pins to the getters
    uint256 internal constant SU_OFFSET = 18;
    uint256 internal constant ZF_OFFSET = 19;
    uint256 internal constant XR_OFFSET = 29;
    uint256 internal constant QU_OFFSET = 22;
    /// @dev The most the books may count as circulating fiat above what the census finds, WAD. The vpAMM rounds every
    /// swap and liquidity change in its own favour, so the PoolManager holds a few wei of fiat above the position the
    /// core reads, and the books count those wei as circulating. A million wei, a trillionth of one fiat token, leaves
    /// that rounding a wide margin, and a misbooking any larger fails the check
    uint256 internal constant PARTITION_DUST = 1e6;
    uint256 internal constant FIAT_UNIT = 1e18; // one whole fiat token, 18 dp
    /// @dev The venues the campaign lists: one mark credits each venue's gain on its own, so each rounds on its own
    uint256 internal constant LISTED_VENUES = 2;
    /// @dev The exposure cap the second venue lists at: a venue listed after the first may not exceed the initial
    /// share of the float, so it is smaller than the first's
    uint256 internal constant SECOND_VENUE_CAP = 10_000e6;
    /// @dev The second venue's loss in the test is a twentieth of its value, the largest the action draws
    uint256 internal constant SECOND_LOSS_DIVISOR = 20;
    uint256 internal constant SECOND_LOSS_ROUNDS = 6;
    /// @dev The share of the venue a loss takes, bps, so that the raise at the opening script's state leaves a loss past
    /// the live currencies' rent unplaced and closes none. A smaller loss is placed whole and a larger one closes
    /// every live currency
    uint256 internal constant PENDING_LOSS_BPS = 8_450;
    /// @dev A removal size the draw binds into the room a currency has, which the opening script's state leaves wide
    uint256 internal constant REMOVAL_SEED = 1_000e18;
    /// @dev Where the vpAMM hook keeps its `reservesOf` mapping
    uint256 internal constant HOOK_RESERVES_SLOT = 0;

    MoneyFlowHandler internal handler;
    bytes4[] internal actions;
    string[] internal actionNames;

    function setUp() public override {
        super.setUp();
        address[3] memory holders = [lp, makeAddr("moneyFlowHolderA"), makeAddr("moneyFlowHolderB")];
        handler = new MoneyFlowHandler(meta, vault, keeper, adapter, router, lens, gate, ids, holders);
        handler.setGenesisKit(_genesisKit());
        ERC4626Adapter second = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(second),
            DataTypes.AdmissionParams(
                SECOND_VENUE_CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        handler.setSecond(second);
        handler.setThetaBand(THETA_MIN_CEILING, GRACE_WINDOW);
        governance.grantRole(governance.ALLOCATOR_ROLE(), address(handler), 0);
        governance.grantRole(governance.CURATOR_ROLE(), address(handler), 0);
        governance.grantRole(governance.GUARDIAN_ROLE(), address(handler), 0);
        handler.prelude();

        _target(MoneyFlowHandler.expansion.selector, "expansion");
        _target(MoneyFlowHandler.contraction.selector, "contraction");
        _target(MoneyFlowHandler.pushToHub.selector, "pushToHub");
        _target(MoneyFlowHandler.pullFromHub.selector, "pullFromHub");
        _target(MoneyFlowHandler.deployHubToHeadroom.selector, "deployHubToHeadroom");
        _target(MoneyFlowHandler.convertExcessHeadroom.selector, "convertExcessHeadroom");
        _target(MoneyFlowHandler.deployIdle.selector, "deployIdle");
        _target(MoneyFlowHandler.mark.selector, "mark");
        _target(MoneyFlowHandler.gainAndMark.selector, "gainAndMark");
        _target(MoneyFlowHandler.loseAndMark.selector, "loseAndMark");
        _target(MoneyFlowHandler.loseOnly.selector, "loseOnly");
        _target(MoneyFlowHandler.deposit.selector, "deposit");
        _target(MoneyFlowHandler.requestRedeem.selector, "requestRedeem");
        _target(MoneyFlowHandler.fulfillEpoch.selector, "fulfillEpoch");
        _target(MoneyFlowHandler.redeem.selector, "redeem");
        _target(MoneyFlowHandler.print.selector, "print");
        _target(MoneyFlowHandler.warp.selector, "warp");
        _target(MoneyFlowHandler.addDepth.selector, "addDepth");
        _target(MoneyFlowHandler.removeDepth.selector, "removeDepth");
        _target(MoneyFlowHandler.post.selector, "post");
        _target(MoneyFlowHandler.setFloor.selector, "setFloor");
        _target(MoneyFlowHandler.guarantorAdd.selector, "guarantorAdd");
        _target(MoneyFlowHandler.guarantorRequest.selector, "guarantorRequest");
        _target(MoneyFlowHandler.guarantorRemove.selector, "guarantorRemove");
        _target(MoneyFlowHandler.claimRent.selector, "claimRent");
        _target(MoneyFlowHandler.sweep.selector, "sweep");
        _target(MoneyFlowHandler.donate.selector, "donate");
        _target(MoneyFlowHandler.reverseCycle.selector, "reverseCycle");
        _target(MoneyFlowHandler.genesis.selector, "genesis");
        _target(MoneyFlowHandler.guardianPause.selector, "guardianPause");
        _target(MoneyFlowHandler.terminateCurrency.selector, "terminateCurrency");
        _target(MoneyFlowHandler.thetaClose.selector, "thetaClose");
        _target(MoneyFlowHandler.claimFiat.selector, "claimFiat");
        _target(MoneyFlowHandler.bigLossAndMark.selector, "bigLossAndMark");
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: actions}));
        targetSender(makeAddr("moneyFlowSender"));
    }

    function _target(bytes4 selector, string memory name) internal {
        actions.push(selector);
        actionNames.push(name);
    }

    /// @dev Logs what the last run landed and was refused by name, so a campaign that silently stopped reaching an
    /// action is visible in `-vv` output
    function afterInvariant() public {
        for (uint256 i = 0; i < actions.length; i++) {
            emit log_named_uint(string.concat("landed ", actionNames[i]), handler.landed(actions[i]));
            emit log_named_uint(string.concat("refused ", actionNames[i]), handler.refused(actions[i]));
        }
        emit log_named_uint("largest fall past fees, losses and headroom spent, USDC raw units", handler.maxFallUnits());
        emit log_named_uint("venue gain the marks booked, USDC 6 dp", handler.yieldMarked());
        emit log_named_uint("largest spot NAV gain across a close, USDC raw units", handler.maxCloseGain());
        emit log_named_uint("largest protocol-rate move across a contraction, WAD wei", handler.maxContractionDrift());
        emit log_named_uint("OTC desk fills", handler.deskFills());
        emit log_named_uint("OTC desk reverse fills", handler.deskReverseFills());
        emit log_named_uint("max redemption-supply gap over the escrow, wei", handler.maxCanonGap());
        emit log_named_int(
            "least escrow over the holders' claim at the supply ratio, USDC raw units", handler.minEscrowSlack()
        );
        emit log_named_uint("currencies created", handler.genesisCount());
        emit log_named_uint("currencies closed", handler.closedList().length);
        bytes32[] memory live = handler.liveList();
        for (uint256 i = 0; i < live.length; i++) {
            emit log_named_uint("circulating fiat the books count above the census, wei", _censusGap(live[i]));
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Invariants                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The booked dollars `A_U + T_U + sum E_U` never exceed the USDC balance plus the venue's value by more than
    /// the venue loss no mark has booked yet and the venue's one unit of rounding. While a loss is unmarked the books
    /// are not backed, by design, but the shortfall is at most what the venue lost. Right after a mark they are backed
    /// to the unit
    /// @dev Between marks the venue's unmarked gain (over 100 USDC after a long warp) sits on the held side, so a
    /// leak smaller than it is invisible to the first check. The mark credits at most the room between the held and
    /// the booked dollars, so a leak leaves that much of the venue's gain unrecognized: the last check reads it
    function invariant_custody() public view {
        assertLe(
            handler.booked(),
            handler.held() + handler.pendingLoss() + handler.shortfallLevel() + AYC_ROUNDING_DUST,
            "booked dollars exceed what the core holds and the venue lost"
        );
        assertEq(handler.maxUnbackedAfterMark(), 0, "a mark left booked dollars with no backing");
        assertLe(
            handler.maxUnrecognizedAfterMark(),
            _unrecognizedBound(),
            "a mark left venue gain unrecognized beyond rounding"
        );
    }

    /// @dev The venue gain a mark may leave unrecognized, USDC 6 dp, summed over the listed venues. A mark credits
    /// each venue's gain to each live currency by
    /// flooring the currency's share, which loses at most one unit for all but one currency, and the booked dollars
    /// may sit one unit above idle USDC plus the venue's watermark. The listing's rounding reserve is zero for a
    /// venue that declares a rounding bound of one unit. Currencies are only ever added, so the bound read now
    /// covers every earlier mark
    function _unrecognizedBound() internal view returns (uint256) {
        return (handler.currencyCount() - 1 + AYC_ROUNDING_DUST) * LISTED_VENUES;
    }

    /// @dev Every expansion, a left-out one included, books the fee the currency charges to the vault's and the
    /// Guarantors' books together, and spends no more headroom than the funding rate lets it subsidize. Every
    /// contraction books the fee of its exit and of the desk's fill the same way
    function invariant_expansionBooks() public view {
        assertEq(handler.feeBreaches(), 0, "an expansion booked a fee other than the rate charges");
        assertEq(handler.exitFeeBreaches(), 0, "a contraction booked a fee other than the rate charges");
        assertEq(handler.deskFeeBreaches(), 0, "the desk charged a fee other than the rate charges on what it took");
        assertEq(handler.subsidyBreaches(), 0, "an expansion spent more headroom than the funding rate allows");
    }

    /// @dev Every live currency's escrow covers its redemption supply, in the floored form the core checks. The lens's
    /// `cU` reads the same two fields with the same floor, so it adds no independent check and is not asserted
    function invariant_solvency() public view {
        bytes32[] memory live = handler.liveList();
        for (uint256 i = 0; i < live.length; i++) {
            DataTypes.Currency memory c = meta.currency(live[i]);
            assertGe(c.sU, c.rt.totalSupply() / USDC_TO_WAD, "the escrow is below the redemption supply");
        }
    }

    /// @dev Every redemption token sits in the pool or the parked book, as the ledgers say, and the core holds the
    /// parked fiat it books
    function invariant_locations() public view {
        bytes32[] memory live = handler.liveList();
        for (uint256 i = 0; i < live.length; i++) {
            DataTypes.Currency memory c = meta.currency(live[i]);
            assertEq(c.xR, c.rt.balanceOf(Addresses.POOL_MANAGER), "X_R is not what the PoolManager holds");
            assertEq(c.zR, c.rt.balanceOf(address(meta)), "Z_R is not what the core holds");
            assertEq(c.rt.totalSupply(), c.xR + c.zR, "the redemption supply is not X_R plus Z_R");
            assertEq(c.ft.balanceOf(address(meta)), c.zF, "Z_F is not what the core holds");
            assertEq(VpammReads.ledgerFailure(c, IPoolManager(Addresses.POOL_MANAGER)), "", "the vpAMM ledger");
        }
        assertEq(handler.sweepBreaches(), 0, "a sweep booked other than the fiat it took, or less than was sent");
    }

    /// @dev The booked dollars split into four claims that add up to them: the vault's spot value navL, the
    /// Guarantors' fee books, every live currency's circulating fiat valued at the protocol rate plus the vpAMM price,
    /// and the purse. The sum rearranges the ledgers, so it holds by construction up to the floor of navL and the floor
    /// of each currency's headroom, under one raw USDC unit each. It stays as a cheap check of the valuation
    /// @dev The circulating fiat the books count, the fiat supply less the core's vpAMM position and parked book, is
    /// the figure the exit value prices. The census checks it against the holders: it is never below the fiat they
    /// hold, and above it by the vpAMM's rounding at most. A parked book its ledger misstates, a position worth other
    /// than the fiat the pool holds for it, or fiat at a holder no action pays, breaks it
    function invariant_partition() public view {
        bytes32[] memory live = handler.liveList();
        for (uint256 i = 0; i < live.length; i++) {
            uint256 counted = _circulatingFt(live[i]);
            uint256 held = handler.census(live[i]);
            assertGe(counted, held, "the books count less circulating fiat than the holders hold");
            assertLe(counted - held, PARTITION_DUST, "the books count circulating fiat no holder holds");
        }
        assertApproxEqAbs(
            _claimsWad(live),
            BackingBound.mU(meta, live) * USDC_TO_WAD,
            (live.length + 1) * USDC_TO_WAD,
            "the four claims do not add up to the booked dollars"
        );
    }

    /// @dev navL, the Guarantors' fee books, the circulating fiat at the protocol rate plus the vpAMM price, and the
    /// purse, WAD of USDC
    function _claimsWad(bytes32[] memory live) internal view returns (uint256 total) {
        total = (meta.navL() + meta.tU()) * USDC_TO_WAD;
        for (uint256 i = 0; i < live.length; i++) {
            total += meta.currency(live[i]).bU * USDC_TO_WAD
            + Math.mulDiv(_circulatingFt(live[i]), 1e18, lens.dMark(live[i]));
        }
    }

    /// @dev How far the books' circulating fiat stands above the census, WAD, zero when it is below
    function _censusGap(bytes32 id) internal view returns (uint256) {
        uint256 counted = _circulatingFt(id);
        uint256 held = handler.census(id);
        return counted > held ? counted - held : 0;
    }

    /// @dev Across every call, the vault's price falls by no more than the fees its holders bore, the venue loss the
    /// call marked, the headroom an expansion spent, the spot gap of a currency a mark closed and rounding, but for an
    /// expansion at an oracle rate above the protocol rate. A user's own entry or
    /// exit fee is not the holders'
    function invariant_nav() public view {
        assertEq(
            handler.navBreaches(),
            0,
            string.concat(
                "a call lowered the vault's price past what the fees and losses explain: ",
                _nameOf(handler.firstBreachAction()),
                " fell ",
                vm.toString(handler.firstBreachFall()),
                " WAD, allowed ",
                vm.toString(handler.firstBreachAllowed())
            )
        );
    }

    function _nameOf(bytes4 selector) internal view returns (string memory) {
        for (uint256 i = 0; i < actions.length; i++) {
            if (actions[i] == selector) return actionNames[i];
        }
        return "none";
    }

    /// @dev Every live currency's escrow covers the fiat the holders hold, valued at the supply ratio. A close at that
    /// rate releases the escrow above this claim, so a shortfall here would be a claim the close cannot pay. It holds
    /// because the claim is at most the redemption supply and every writer of the escrow keeps it at or above that
    /// supply
    function invariant_escrowCoversClaimsAtPR() public view {
        bytes32[] memory live = handler.liveList();
        for (uint256 i = 0; i < live.length; i++) {
            assertGe(handler.escrowSlack(live[i]), 0, "the escrow is below the holders' claim at the supply ratio");
        }
        assertGe(handler.minEscrowSlack(), 0, "a call left an escrow below the holders' claim at the supply ratio");
    }

    /// @dev At the tightest state, no fiat in the pool or the parked book and no headroom, the claim exceeds the
    /// floored escrow by the rounding of the escrow's floor and the claim's ceiling: two units at most, for supplies up
    /// to a billion dollars and a supply ratio from a tenth to a million
    function test_fuzz_claimExceedsAnEmptyHeadroomEscrowByAtMostTwoUnits(uint256 supplyR, uint256 ratioSeed)
        public
        pure
    {
        supplyR = bound(supplyR, 1e18, 1e27);
        uint256 ratio = bound(ratioSeed, 1e17, 1e24);
        uint256 supplyF = Math.mulDiv(supplyR, ratio, 1e18);
        uint256 escrow = supplyR / 1e12;
        uint256 floored = Math.mulDiv(supplyF, 1e18, supplyR);
        uint256 claim = Math.mulDiv(supplyF, 1e6, floored, Math.Rounding.Ceil);
        assertLe(claim, escrow + 2, "the claim outruns the escrow by more than two units");
    }

    /// @dev A closed currency holds no position, parked book, fee book or hub, and its escrow with its cut covers the
    /// fiat the holders still hold at the locked rate. Every claim pays the claim at that rate less the cut and takes
    /// the same from the escrow
    function invariant_closedCurrencies() public view {
        bytes32[] memory closed = handler.closedList();
        for (uint256 i = 0; i < closed.length; i++) {
            DataTypes.Currency memory c = meta.currency(closed[i]);
            assertEq(c.xR + c.zR + c.zF + c.qU + c.hU, 0, "a closed currency still holds a position or a book");
            assertEq(c.rt.totalSupply(), 0, "a closed currency still has redemption tokens");
            assertEq(c.ft.balanceOf(address(meta)), 0, "the core still holds fiat of a closed currency");
            assertGe(
                c.sU + c.sLossU,
                Math.mulDiv(c.ft.totalSupply(), 1e6, c.lockedD),
                "the escrow and its cut do not cover the holders' fiat at the locked rate"
            );
        }
        assertEq(handler.claimBreaches(), 0, "a claim paid or took other than the locked rate and the cut say");
        assertEq(handler.closeBreaches(), 0, "a close lowered the spot NAV");
        assertLe(
            handler.maxCloseGain(),
            handler.ROUNDING_UNITS_PER_CURRENCY() * handler.currencyCount(),
            "a close raised the spot NAV past rounding"
        );
    }

    /// @dev The removal bound: every live currency's pool holds at least the redemption tokens an exit of all the
    /// circulating fiat buys from it, and the core's residual depth is the reserve above that figure. A removal that
    /// lands leaves the pool at or above what the exit needed before it
    function invariant_removalBound() public view {
        bytes32[] memory live = handler.liveList();
        for (uint256 i = 0; i < live.length; i++) {
            (uint256 exitR, uint256 xR) = handler.fullExit(live[i]);
            assertGe(xR, exitR, "the pool holds fewer redemption tokens than an exit of all circulating fiat buys");
            assertEq(meta.residualDepth(live[i]), xR - exitR, "the residual depth is not the reserve above the exit");
        }
        assertEq(handler.removalBreaches(), 0, "a removal left the pool under what a full exit needed before it");
    }

    /// @dev The theta door closes a currency once its breach has run a full grace window: a close that fell due and was
    /// not made counts as a miss
    function invariant_thetaClose() public view {
        assertEq(handler.thetaCloseMisses(), 0, "a close fell due and the theta door did not make it");
    }

    /// @dev Contraction never reprices: every contraction that lands leaves the protocol rate, the fiat supply over the
    /// redemption supply, where it was, to the rounding of the exercise
    function invariant_contractionNeverReprices() public view {
        assertEq(handler.repricedContractions(), 0, "a contraction moved the protocol rate past the exit's rounding");
    }

    /// @dev The Guardian's pause and its lifting move no book and no price
    function invariant_pauseMovesNothing() public view {
        assertEq(handler.pauseBreaches(), 0, "a pause or its lifting moved a book or the vault's price");
    }

    /// @dev No action reverted but for the refusals the design makes by name
    function invariant_noHandlerCallReverts() public view {
        assertEq(
            handler.handlerReverts(),
            0,
            string.concat(
                "a handler call reverted: ",
                _nameOf(handler.firstRevertAction()),
                " with ",
                vm.toString(bytes4(handler.firstRevertData()))
            )
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The opening script                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _closedCount() internal view returns (uint256 n) {
        bytes32[] memory all = handler.idList();
        for (uint256 i = 0; i < all.length; i++) {
            if (meta.currency(all[i]).terminated) n++;
        }
    }

    /// @dev Every hub back in the float and every idle dollar but the buffer floor in the venue: the most a loss can
    /// take, and a loss past the vault's books
    function _concentrated() internal {
        bytes32[] memory all = handler.idList();
        for (uint256 i = 0; i < all.length; i++) {
            uint256 hub = meta.currency(all[i]).hU;
            if (hub != 0 && !meta.currency(all[i]).terminated) handler.pullFromHub(hub, i);
        }
        for (uint256 k = 0; k < 30; k++) {
            handler.deployIdle(20_000e6);
        }
    }

    /// @dev The rent books and the escrows summed over every currency, closed ones included
    function _books() internal view returns (uint256 rent, uint256 rentCut, uint256 claims, uint256 claimsCut) {
        bytes32[] memory all = handler.idList();
        for (uint256 i = 0; i < all.length; i++) {
            DataTypes.Currency memory c = meta.currency(all[i]);
            rent += c.bU;
            rentCut += c.bLossU;
            claims += c.sU;
            claimsCut += c.sLossU;
        }
    }

    /// @dev A loss past every claim closes every currency and cuts the rent and then the closed currencies' claims,
    /// each in proportion to its own book. The dollars left are all held, and every claim pays its share of them
    function test_forced_aLossPastEveryClaimClosesEveryCurrencyAndCutsRentAndClaims() public {
        _concentrated();
        (uint256 rent0,,,) = _books();
        assertGt(rent0, 0, "the Guarantors have rent to lose");

        handler.loseAndMarkBps(9_000);

        assertEq(_closedCount(), handler.currencyCount(), "every currency is closed");
        (uint256 rent1, uint256 rentCut1,, uint256 claimsCut1) = _books();
        assertEq(rent1, 0, "the whole rent is written down");
        assertEq(rentCut1, rent0, "and lands on the lost side");
        assertGt(claimsCut1, 0, "the closed currencies' claims are cut");
        assertEq(handler.lastUnmet(), 0, "the raise places the whole loss");
        assertEq(handler.maxUnbackedAfterMark(), 0, "the books but the vault's are held");
        this.invariant_custody();
        this.invariant_closedCurrencies();
        this.invariant_solvency();
        this.invariant_noHandlerCallReverts();

        uint256 claimsBefore = handler.landed(MoneyFlowHandler.claimFiat.selector);
        handler.claimFiat(1, 0);
        handler.claimFiat(1, 1);
        assertGt(handler.landed(MoneyFlowHandler.claimFiat.selector), claimsBefore, "a claim pays on a cut escrow");
        this.invariant_closedCurrencies();
        this.invariant_nav();
    }

    /// @dev A loss the live currencies cannot raise stays pending and the books stay short by it. Past the window the
    /// next mark closes the currencies, and what they release to the float covers the loss
    function test_forced_aPendingLossThatLapsesClosesTheCurrenciesAndTheirTakeCoversIt() public {
        _concentrated();
        (uint256 rent0,,,) = _books();
        uint256 closed0 = _closedCount();

        handler.loseAndMarkBps(PENDING_LOSS_BPS);
        assertGt(handler.lastUnmet(), rent0, "the raise leaves a loss past the rent unplaced");
        assertEq(handler.lastUnmet(), handler.unbacked(), "and the books are short by exactly that");
        assertEq(_closedCount(), closed0, "no currency is closed yet");
        assertGt(meta.pendingLossSince(), 0, "the loss is on record as pending");
        this.invariant_custody();

        vm.warp(vm.getBlockTimestamp() + PENDING_LOSS_WINDOW + 1);
        handler.mark();

        assertGt(_closedCount(), closed0, "past the window the raise closes currencies");
        (uint256 rent1, uint256 rentCut1,,) = _books();
        assertEq(rent1, rent0, "the closes' take covers the loss and the rent is kept");
        assertEq(rentCut1, 0, "nothing lands on the lost side");
        assertEq(meta.pendingLossSince(), 0, "the record is cleared");
        assertLe(handler.unbacked(), handler.shortfallLevel(), "the part inside the vault's claim stays unbooked");
        handler.mark();
        assertEq(handler.unbacked(), 0, "and the next mark books it");
        assertEq(handler.maxUnbackedAfterMark(), 0, "the books but the vault's are held");
        this.invariant_custody();
        this.invariant_closedCurrencies();
        this.invariant_nav();
    }

    /// @dev A per-run count would fail on runs that never draw an action, so the script drives each once and the
    /// campaign runs from the state it leaves
    function test_prelude_drivesEveryAction() public view {
        for (uint256 i = 0; i < actions.length; i++) {
            assertGt(handler.landed(actions[i]), 0, "an action never landed in the opening script");
        }
        assertEq(handler.handlerReverts(), 0, "an opening action reverted");
    }

    /// @dev A removal that lands takes redemption tokens out of the pool and leaves it holding at least the full exit
    /// read before the call
    function test_removeDepth_aLandedRemovalKeepsTheFullExit() public {
        bytes32 id = ids[0];
        (uint256 exitBefore, uint256 xBefore) = handler.fullExit(id);
        uint256 landedBefore = handler.landed(MoneyFlowHandler.removeDepth.selector);

        handler.removeDepth(REMOVAL_SEED, 0);

        assertEq(handler.landed(MoneyFlowHandler.removeDepth.selector), landedBefore + 1, "the removal landed");
        (, uint256 xAfter) = handler.fullExit(id);
        assertLt(xAfter, xBefore, "the removal took redemption tokens out of the pool");
        assertGe(xAfter, exitBefore, "the pool kept the redemption tokens a full exit needed");
        assertEq(handler.removalBreaches(), 0, "the removal is not counted as a breach");
        this.invariant_removalBound();
    }

    /// @dev The slot of the hook's reserve ledger for a pool: its `reservesOf` mapping, whose entry packs the two
    /// legs in key order, the first in the low half
    function _hookReservesSlot(bytes32 poolId) internal pure returns (bytes32) {
        return keccak256(abi.encode(poolId, HOOK_RESERVES_SLOT));
    }

    /// @dev The slot the mutant writes holds the ledger the hook reports
    function test_layout_theHookReservesSitAtTheSlotTheMutantWrites() public view {
        DataTypes.Currency memory c = meta.currency(ids[0]);
        bytes32 poolId = PoolId.unwrap(PoolIdLibrary.toId(c.vpammKey));
        (uint256 r0, uint256 r1) = IvpAMMHook(address(c.vpammKey.hooks)).reserves(PoolId.wrap(poolId));
        bytes32 word = vm.load(address(c.vpammKey.hooks), _hookReservesSlot(poolId));
        assertEq(uint256(word) & type(uint128).max, r0, "reserve0");
        assertEq(uint256(word) >> 128, r1, "reserve1");
    }

    /// @dev A writer that drains the pool by a path the removal guard does not see: the hook's ledger is written down
    /// to a fifth of each leg. The pool then holds fewer redemption tokens than the full exit read before the drain
    function test_mutant_removalBound_aDrainBelowTheFullExitBeforeIt() public {
        bytes32 id = ids[0];
        DataTypes.Currency memory c = meta.currency(id);
        (uint256 exitBefore, uint256 xBefore) = handler.fullExit(id);
        handler.checkRemoval(id, exitBefore);
        this.invariant_removalBound();

        (uint256 r0, uint256 r1) = IvpAMMHook(address(c.vpammKey.hooks)).reserves(PoolIdLibrary.toId(c.vpammKey));
        assertLt(xBefore / 5, exitBefore, "a fifth of the pool is under the full exit");
        bytes32 slot = _hookReservesSlot(PoolId.unwrap(PoolIdLibrary.toId(c.vpammKey)));
        vm.store(address(c.vpammKey.hooks), slot, bytes32((r1 / 5 << 128) | (r0 / 5)));
        handler.checkRemoval(id, exitBefore);

        assertEq(handler.removalBreaches(), 1, "the drain is counted");
        vm.expectRevert(_failedCheck("a removal left the pool under what a full exit needed before it", 1, " != ", 0));
        this.invariant_removalBound();
    }

    /// @dev A residual depth the core reads other than as the reserve above the full exit
    function test_mutant_removalBound_aResidualDepthThatIsNotTheReserveAboveTheExit() public {
        bytes32 id = ids[0];
        this.invariant_removalBound();
        (uint256 exitR, uint256 xR) = handler.fullExit(id);

        vm.mockCall(address(meta), abi.encodeCall(meta.residualDepth, (id)), abi.encode(xR - exitR + 1));

        vm.expectRevert(
            _failedCheck("the residual depth is not the reserve above the exit", xR - exitR + 1, " != ", xR - exitR)
        );
        this.invariant_removalBound();
    }

    function test_second_aLossOnTheSecondVenueMovesOnlyItsMark() public {
        ERC4626Adapter second = handler.second();
        uint256 firstMark = meta.aycMarked(address(adapter));
        uint256 secondMark = meta.aycMarked(address(second));
        assertGt(secondMark, 0, "the opening script left the second venue empty");
        // A loss first sets against the gain the marks have not recognized anywhere, which moves no mark
        for (uint256 k = 0; k < SECOND_LOSS_ROUNDS && meta.aycMarked(address(second)) == secondMark; k++) {
            handler.loseAndMark(handler.SECOND_VENUE() | (second.valuationInUSDC() / SECOND_LOSS_DIVISOR));
        }
        assertEq(meta.aycMarked(address(adapter)), firstMark, "a loss on the second venue moved the first's mark");
        assertLt(meta.aycMarked(address(second)), secondMark, "the second venue's loss was not marked");
        invariant_custody();
        invariant_solvency();
        invariant_nav();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Mutants                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The revert data of a failed forge-std comparison: the check's label, the two sides and the relation that
    /// failed, so a mutant is pinned to the check it must trip
    function _failedCheck(string memory label, uint256 left, string memory relation, uint256 right)
        internal
        pure
        returns (bytes memory)
    {
        return bytes(string.concat(label, ": ", vm.toString(left), relation, vm.toString(right)));
    }

    // Each mutant writes one fault into the core's ledgers and expects the invariant to fail on it, after the
    // invariant has passed on the clean state. They test the suite's own checks, so a fault no `src/` guard rejects
    // is written by hand.

    function _layoutSlot(string memory label) internal view returns (uint256) {
        string memory json = vm.readFile("out/MetaVifi.sol/MetaVifi.json");
        return
            vm.parseUint(
                vm.parseJsonString(json, string.concat(".storageLayout.storage[?(@.label=='", label, "')].slot"))
            );
    }

    function _currencySlot(bytes32 id, uint256 offset) internal view returns (bytes32) {
        return bytes32(uint256(keccak256(abi.encode(id, _layoutSlot("currencies")))) + offset);
    }

    function _write(bytes32 slot, uint256 value) internal {
        vm.store(address(meta), slot, bytes32(value));
    }

    /// @dev The offsets the mutants write at hold the fields the invariants read
    function test_layout_theCurrencyFieldsSitAtTheOffsetsTheMutantsWrite() public view {
        DataTypes.Currency memory c = meta.currency(ids[0]);
        assertEq(uint256(vm.load(address(meta), _currencySlot(ids[0], SU_OFFSET))), c.sU, "sU");
        assertEq(uint256(vm.load(address(meta), _currencySlot(ids[0], ZF_OFFSET))), c.zF, "zF");
        assertEq(uint256(vm.load(address(meta), _currencySlot(ids[0], XR_OFFSET))), c.xR, "xR");
        assertEq(uint256(vm.load(address(meta), _currencySlot(ids[0], QU_OFFSET))), c.qU, "qU");
        assertEq(uint256(vm.load(address(meta), bytes32(_layoutSlot("aU")))), meta.aU(), "aU");
    }

    /// @dev A dollar booked to the float with no USDC behind it, the smallest that clears the venue's unit of rounding
    function test_mutant_custody_aBookedDollarWithNoUsdcBehindIt() public {
        handler.mark();
        this.invariant_custody();

        uint256 slack = handler.held() - handler.booked();
        _write(bytes32(_layoutSlot("aU")), meta.aU() + slack + AYC_ROUNDING_DUST + 1);

        assertGt(handler.booked(), handler.held() + AYC_ROUNDING_DUST, "the fault books past the backing");
        vm.expectRevert(
            _failedCheck(
                "booked dollars exceed what the core holds and the venue lost",
                handler.booked(),
                " > ",
                handler.held() + handler.pendingLoss() + AYC_ROUNDING_DUST
            )
        );
        this.invariant_custody();
    }

    /// @dev A call that takes a hundred dollars out of the float with no fee or loss behind it: the holders'
    /// price falls and nothing explains it
    function test_mutant_nav_aHundredDollarsLeaveTheFloorWithNoFeeBehindThem() public {
        this.invariant_nav();

        MoneyFlowHandler.Snap memory before = handler.snapshot();
        _write(bytes32(_layoutSlot("aU")), meta.aU() - 100e6);
        handler.settle(MoneyFlowHandler.warp.selector, before, 0, 0, 0);

        assertEq(handler.navBreaches(), 1, "the call breaks the price rule");
        vm.expectRevert(
            bytes(
                string.concat(
                    "a call lowered the vault's price past what the fees and losses explain: warp fell ",
                    vm.toString(handler.firstBreachFall()),
                    " WAD, allowed ",
                    vm.toString(handler.firstBreachAllowed()),
                    ": 1 != 0"
                )
            )
        );
        this.invariant_nav();
    }

    /// @dev The price rule's message for the first breach of an action
    function _navBreach(string memory action) internal view returns (bytes memory) {
        return bytes(
            string.concat(
                "a call lowered the vault's price past what the fees and losses explain: ",
                action,
                " fell ",
                vm.toString(handler.firstBreachFall()),
                " WAD, allowed ",
                vm.toString(handler.firstBreachAllowed()),
                ": 1 != 0"
            )
        );
    }

    /// @dev A depth call may move the vault's price by the core's own cap on the movement of nav(), and by no more:
    /// a movement of the cap passes, and three caps more break the rule
    function test_mutant_nav_aDepthCallMovesTheVaultPastTheCoresCap() public {
        MoneyFlowHandler.Snap memory before = handler.snapshot();
        uint256 cap = handler.depthChannel(before);
        _write(bytes32(_layoutSlot("aU")), meta.aU() - cap);
        handler.settle(MoneyFlowHandler.addDepth.selector, before, cap, 0, 0);
        assertEq(handler.navBreaches(), 0, "a movement inside the cap is allowed");

        _write(bytes32(_layoutSlot("aU")), meta.aU() - 3 * cap);
        handler.settle(MoneyFlowHandler.addDepth.selector, before, cap, 0, 0);

        assertEq(handler.navBreaches(), 1, "a movement past the cap breaks the rule");
        vm.expectRevert(_navBreach("addDepth"));
        this.invariant_nav();
    }

    /// @dev A depth add of a whole hub, the most the handler draws, moves nav() by more than the core's cap of
    /// `depthNavCapBps` and is refused with the one error the core names for it. The doors are shut, so the room the
    /// desk's capacity leaves does not limit the draw. The handler counts the refusal as a designed one, which only
    /// `Core__DepthNavExceeded` is for an add
    function test_depth_anAddPastTheNavCapIsRefusedByName() public {
        handler.post(0, 0, 0);
        uint256 landedBefore = handler.landed(MoneyFlowHandler.addDepth.selector);
        uint256 hubBefore = meta.currency(ids[0]).hU;

        handler.addDepth(handler.DEPTH_STEPS() - 1, 0);

        assertEq(handler.refused(MoneyFlowHandler.addDepth.selector), 1, "refused by name");
        assertEq(handler.landed(MoneyFlowHandler.addDepth.selector), landedBefore, "and not landed");
        assertEq(handler.handlerReverts(), 0, "no other refusal");
        assertEq(meta.currency(ids[0]).hU, hubBefore, "the hub is untouched");
    }

    /// @dev A forward desk fill is clipped to the desk's band on nav(): a 30,000 USDC trade with the forward door
    /// posted fills a few hundred dollars. A band 100 times wider lets the desk take its whole capacity, over 24,000
    function test_desk_aLargeTradeIsClippedToTheDesksBand() public {
        handler.setFloor(0, 0);
        handler.post(1, 1, 0);
        assertGt(meta.otc(ids[0]).pFwd, 0, "the forward door is posted");
        uint256 hubBefore = meta.currency(ids[0]).hU;
        fundUSDC(address(router), 30_000e6);

        router.expansion(ids[0], 30_000e6, address(router));

        uint256 taken = meta.currency(ids[0]).hU - hubBefore;
        assertGt(taken, 0, "the desk filled part of the trade");
        assertLt(taken, 2_000e6, "and the band kept it to a small part");
    }

    /// @dev A desk fill may move the vault's price by the desk's bound on nav(), half the depth cap: a movement of the
    /// depth cap breaks the rule on a call that only the desk explains
    function test_mutant_nav_aDeskFillMovesTheVaultPastTheDesksBound() public {
        MoneyFlowHandler.Snap memory before = handler.snapshot();
        uint256 deskCap = handler.deskChannel(before);
        _write(bytes32(_layoutSlot("aU")), meta.aU() - deskCap);
        handler.settle(MoneyFlowHandler.contraction.selector, before, deskCap, 0, 0);
        assertEq(handler.navBreaches(), 0, "a movement inside the desk's bound is allowed");

        _write(bytes32(_layoutSlot("aU")), meta.aU() - handler.depthChannel(before));
        handler.settle(MoneyFlowHandler.contraction.selector, before, deskCap, 0, 0);

        assertEq(handler.navBreaches(), 1, "a movement past the desk's bound breaks the rule");
        vm.expectRevert(_navBreach("contraction"));
        this.invariant_nav();
    }

    /// @dev A Guarantor's deposit moves no dollar: a hundred dollars leaving the float on a call that only adds
    /// liquidity break the rule, which allows rounding alone
    function test_mutant_nav_aGuarantorDepositThatCostsTheVaultADollar() public {
        MoneyFlowHandler.Snap memory before = handler.snapshot();
        handler.guarantorAdd(100, 0);
        assertEq(handler.navBreaches(), 0, "the real deposit moves nothing");

        _write(bytes32(_layoutSlot("aU")), meta.aU() - 100e6);
        handler.settle(MoneyFlowHandler.guarantorAdd.selector, before, 0, 0, 0);

        assertEq(handler.navBreaches(), 1, "a lost hundred dollars break the rule");
        vm.expectRevert(_navBreach("guarantorAdd"));
        this.invariant_nav();
    }

    /// @dev The opening script runs one reverse cycle: a downward print lowers the rate the bound reads, a contraction
    /// lifts the street price toward its high, the reverse door is posted at the lowest price the setter accepts, and
    /// the desk fills the contraction that follows. The campaign starts from a state that has booked a reverse fill,
    /// so a fault in that booking is visible to every invariant from the first call
    function test_prelude_theDeskFillsAContractionAtItsReverseDoor() public view {
        assertGt(meta.otc(ids[1]).pRev, 0, "the reverse door is posted");
        assertEq(handler.deskReverseFills(), 1, "the desk filled the contraction");
        assertEq(handler.deskFeeBreaches(), 0, "at the fee the rate charges");
        this.invariant_expansionBooks();
        this.invariant_nav();
        this.invariant_noHandlerCallReverts();
    }

    /// @dev One unit of the desk's fee missing from the vault's book after an expansion the desk filled part of
    function test_mutant_expansionBooks_aDeskFeeNotBooked() public {
        handler.setFloor(1e17, 0);
        handler.post(1, 1, 0); // each door the setter accepts, at its lowest legal price, from the next block
        assertGt(meta.otc(ids[0]).pFwd, 0, "the forward door is posted");
        fundUSDC(address(router), 5_000e6); // sets the balance, so it comes before the trade is measured
        MoneyFlowHandler.Snap memory s = handler.snapshot();
        MoneyFlowHandler.Trade memory t = handler.beginTrade(ids[0]);
        router.expansion(ids[0], 5_000e6, address(router));
        _write(_currencySlot(ids[0], QU_OFFSET), meta.currency(ids[0]).qU - 1);
        uint256 fillsBefore = handler.deskFills();
        handler.endTrade(t, s);

        assertGt(handler.deskFills(), fillsBefore, "the desk filled part of the trade");
        assertEq(handler.feeBreaches(), 1, "the fee books are one unit short");
        vm.expectRevert(bytes("an expansion booked a fee other than the rate charges: 1 != 0"));
        this.invariant_expansionBooks();
    }

    /// @dev One unit of the fee missing from the vault's book after an expansion
    function test_mutant_expansionBooks_aFeeNotBooked() public {
        this.invariant_expansionBooks();

        MoneyFlowHandler.Snap memory s = handler.snapshot();
        fundUSDC(address(router), 1_000e6); // sets the balance, so it comes before the trade is measured
        MoneyFlowHandler.Trade memory t = handler.beginTrade(ids[0]);
        router.expansion(ids[0], 1_000e6, address(router));
        _write(_currencySlot(ids[0], QU_OFFSET), meta.currency(ids[0]).qU - 1);
        handler.endTrade(t, s);

        assertEq(handler.feeBreaches(), 1, "the fee books are one unit short");
        vm.expectRevert(bytes("an expansion booked a fee other than the rate charges: 1 != 0"));
        this.invariant_expansionBooks();
    }

    /// @dev Headroom spent past the subsidy bound: at a funding rate of 1 the bound is a unit of rounding
    function test_mutant_expansionBooks_headroomSpentPastTheSubsidyBound() public {
        vm.mockCall(gate, abi.encodeCall(IRateSource.rate, (ids[0])), abi.encode(lens.pR(ids[0])));
        this.invariant_expansionBooks();

        MoneyFlowHandler.Snap memory s = handler.snapshot();
        fundUSDC(address(router), 1_000e6); // sets the balance, so it comes before the trade is measured
        MoneyFlowHandler.Trade memory t = handler.beginTrade(ids[0]);
        assertEq(t.lambda0, 1e18, "the funding rate is 1");
        router.expansion(ids[0], 1_000e6, address(router));
        _write(_currencySlot(ids[0], SU_OFFSET), meta.currency(ids[0]).sU - 5);
        handler.endTrade(t, s);

        assertEq(handler.subsidyBreaches(), 1, "five units of headroom went where no subsidy is due");
        vm.expectRevert(bytes("an expansion spent more headroom than the funding rate allows: 1 != 0"));
        this.invariant_expansionBooks();
    }

    /// @dev A leak while a venue loss is unmarked: the books sit above what the core holds and the venue lost by two
    /// units, so the custody check, which waits only for the loss, fails
    function test_mutant_custody_aLeakWhileALossIsUnmarked() public {
        handler.loseOnly(100e6);
        assertTrue(handler.dirty(), "the loss is unmarked");
        this.invariant_custody();

        uint256 over = handler.held() + handler.pendingLoss() + AYC_ROUNDING_DUST + 2;
        _write(bytes32(_layoutSlot("aU")), meta.aU() + over - handler.booked());

        assertGt(handler.booked(), handler.held() + handler.pendingLoss() + AYC_ROUNDING_DUST, "past the loss");
        vm.expectRevert(
            _failedCheck(
                "booked dollars exceed what the core holds and the venue lost",
                handler.booked(),
                " > ",
                handler.held() + handler.pendingLoss() + AYC_ROUNDING_DUST
            )
        );
        this.invariant_custody();
    }

    /// @dev The one case the price rule leaves out (owner ruling 2026-12-07): the oracle rate above the protocol
    /// rate, where an expansion re-prices the protocol rate and the vault's price moves by other than the fee share.
    /// The call is counted as left out and the rule holds. The direction of the move depends on the pool. The desk's
    /// doors are shut, so the expansion runs through VARQ alone
    function test_expansion_oracleAboveTheProtocolRateIsLeftOutOfThePriceRule() public {
        handler.post(0, 0, 0);
        vm.mockCall(gate, abi.encodeCall(IRateSource.rate, (ids[0])), abi.encode(lens.pR(ids[0]) * 101 / 100));
        assertGt(meta.currency(ids[0]).rateSource.rate(ids[0]), lens.pR(ids[0]), "the oracle is above the rate");

        uint256 nav0 = meta.nav() / USDC_TO_WAD;
        uint256 qU0 = meta.currency(ids[0]).qU;
        uint256 repriced0 = handler.repricedExpansions();
        handler.expansion(1_404e6, 0, false);

        assertEq(handler.repricedExpansions(), repriced0 + 1, "the expansion is counted as left out");
        assertTrue(
            meta.nav() / USDC_TO_WAD - nav0 != meta.currency(ids[0]).qU - qU0,
            "the vault's value moved by other than its fee share"
        );
        this.invariant_nav();
    }

    /// @dev At an oracle rate equal to the protocol rate nothing is left out: the same expansion raises the price
    /// by the fee share, and the rule measures it
    function test_expansion_oracleAtTheProtocolRateIsMeasured() public {
        handler.post(0, 0, 0);
        vm.mockCall(gate, abi.encodeCall(IRateSource.rate, (ids[0])), abi.encode(lens.pR(ids[0])));
        handler.contraction(10, 3000000, false);

        uint256 before = vault.sharePrice();
        uint256 settledBefore = handler.maxFallUnits();
        uint256 repriced0 = handler.repricedExpansions();
        handler.expansion(1_404e6, 0, false);

        assertEq(handler.repricedExpansions(), repriced0, "nothing is left out");
        assertGt(vault.sharePrice(), before, "the price rose by the fee share");
        assertEq(handler.maxFallUnits(), settledBefore, "and the rule saw no fall");
        this.invariant_nav();
    }

    /// @dev A venue loss no mark has booked leaves the books above what the core holds, and the custody check waits
    /// for the mark; the mark then books the loss, and the price falls by it and no more
    function test_loseOnly_theCustodyCheckWaitsForTheMark() public {
        handler.warp(AYC_GAIN_ELAPSED_CAP);
        handler.mark(); // books the venue's gain, so the loss below is not hidden behind it
        handler.loseOnly(100e6);

        assertTrue(handler.dirty(), "the loss is unmarked");
        assertGt(handler.booked(), handler.held() + AYC_ROUNDING_DUST, "the books are above what the core holds");
        this.invariant_custody();

        handler.mark();

        assertFalse(handler.dirty(), "the mark booked the loss");
        assertLe(handler.booked(), handler.held() + AYC_ROUNDING_DUST, "the books are backed again");
        this.invariant_custody();
        this.invariant_nav();
    }

    /// @dev A currency whose escrow is one unit below its redemption supply
    /// @dev The check bites at its boundary: an escrow equal to the claim passes, one unit below it fails. A small
    /// shortfall in the escrow's credit does not reach it, because the escrow stands far above the claim
    function test_mutant_escrowCoversClaimsAtPR_anEscrowOneUnitBelowTheClaim() public {
        this.invariant_escrowCoversClaimsAtPR();

        uint256 escrow = meta.currency(ids[0]).sU;
        int256 slack = handler.escrowSlack(ids[0]);
        assertGt(slack, 0, "the escrow stands above the claim");
        _write(_currencySlot(ids[0], SU_OFFSET), uint256(int256(escrow) - slack));
        assertEq(handler.escrowSlack(ids[0]), 0, "the escrow equals the claim");
        this.invariant_escrowCoversClaimsAtPR();

        _write(_currencySlot(ids[0], SU_OFFSET), uint256(int256(escrow) - slack) - 1);
        vm.expectRevert(
            abi.encodeWithSignature(
                "Error(string)", "the escrow is below the holders' claim at the supply ratio: -1 < 0"
            )
        );
        this.invariant_escrowCoversClaimsAtPR();
    }

    function test_mutant_solvency_anEscrowOneUnitShort() public {
        this.invariant_solvency();

        DataTypes.Currency memory c = meta.currency(ids[0]);
        _write(_currencySlot(ids[0], SU_OFFSET), c.rt.totalSupply() / USDC_TO_WAD - 1);

        assertLt(meta.currency(ids[0]).sU, c.rt.totalSupply() / USDC_TO_WAD, "the fault leaves the escrow short");
        vm.expectRevert(
            _failedCheck(
                "the escrow is below the redemption supply",
                meta.currency(ids[0]).sU,
                " < ",
                c.rt.totalSupply() / USDC_TO_WAD
            )
        );
        this.invariant_solvency();
    }

    /// @dev A leak the venue's unmarked gain hides from the books: the float pays out one unit more than it books, as
    /// a claim that debits one unit too little would, and the mark then recognizes less gain than the venue holds
    function test_mutant_custody_aLeakHiddenBehindTheUnmarkedGain() public {
        handler.warp(AYC_GAIN_ELAPSED_CAP);
        handler.mark();
        handler.warp(AYC_GAIN_ELAPSED_CAP);
        handler.mark();
        this.invariant_custody();

        uint256 limit = _unrecognizedBound();
        handler.warp(AYC_GAIN_ELAPSED_CAP); // the venue's gain stays inside the rate allowance, so the mark would book it but for the leak
        _write(bytes32(_layoutSlot("aU")), meta.aU() + limit + 1);
        assertGt(
            handler.held() - handler.booked(),
            limit + 1,
            "the venue's unmarked gain covers the leak, so the books alone do not show it"
        );
        handler.mark();

        assertEq(handler.maxUnbackedAfterMark(), 0, "the books are backed after the mark");
        assertGt(handler.maxUnrecognizedAfterMark(), limit, "the mark left the leak as unrecognized gain");
        vm.expectRevert(
            bytes(
                string.concat(
                    "a mark left venue gain unrecognized beyond rounding: ",
                    vm.toString(handler.maxUnrecognizedAfterMark()),
                    " > ",
                    vm.toString(limit)
                )
            )
        );
        this.invariant_custody();
    }

    /// @dev A pooled redemption token the ledger does not count
    function test_mutant_locations_aRedemptionTokenTheLedgerForgot() public {
        this.invariant_locations();

        DataTypes.Currency memory c = meta.currency(ids[1]);
        _write(_currencySlot(ids[1], XR_OFFSET), c.xR + 1);

        assertEq(meta.currency(ids[1]).xR, c.rt.balanceOf(Addresses.POOL_MANAGER) + 1, "the ledger is one token ahead");
        vm.expectRevert(
            bytes(
                string.concat(
                    "X_R is not what the PoolManager holds: ", vm.toString(c.xR + 1), " != ", vm.toString(c.xR)
                )
            )
        );
        this.invariant_locations();
    }

    /// @dev Parked fiat the core does not hold
    function test_mutant_locations_parkedFiatTheCoreDoesNotHold() public {
        this.invariant_locations();

        DataTypes.Currency memory c = meta.currency(ids[1]);
        uint256 held = c.ft.balanceOf(address(meta));
        _write(_currencySlot(ids[1], ZF_OFFSET), held + 1);

        assertGt(meta.currency(ids[1]).zF, held, "the ledger parks one token more than the core holds");
        vm.expectRevert(
            bytes(string.concat("Z_F is not what the core holds: ", vm.toString(held), " != ", vm.toString(held + 1)))
        );
        this.invariant_locations();
    }

    /// @dev Fiat the core holds and does not park, as a sweep that took fiat in and booked none of it leaves it
    function test_mutant_locations_heldFiatTheLedgerDoesNotPark() public {
        this.invariant_locations();

        DataTypes.Currency memory c = meta.currency(ids[0]);
        vm.prank(address(router));
        c.ft.transfer(address(meta), 1);

        vm.expectRevert(
            bytes(string.concat("Z_F is not what the core holds: ", vm.toString(c.zF + 1), " != ", vm.toString(c.zF)))
        );
        this.invariant_locations();
    }

    /// @dev Fiat sent to a hook is swept into the parked book in full, and the books and the locations hold. A sweep
    /// that books nothing of it is seen by the sweep's own check
    function test_sweep_takesTheDonatedFiatIntoTheParkedBook() public {
        uint256 zF0 = meta.currency(ids[0]).zF;
        handler.donate(500, 0);
        assertGt(handler.donated(ids[0]), 0, "fiat reaches the hook");

        handler.sweep(0);

        assertEq(handler.sweepBreaches(), 0, "the sweep booked what it took, and what was sent");
        assertGt(meta.currency(ids[0]).zF, zF0, "the sweep moved fiat into the parked book");
        assertEq(handler.donated(ids[0]), 0, "the donation is taken");
        this.invariant_locations();
    }

    /// @dev A refusal that is no designed one: a deposit the vault refuses with an error the handler does not name
    function test_mutant_noHandlerCallReverts_anUnnamedRefusal() public {
        this.invariant_noHandlerCallReverts();

        vm.mockCallRevert(
            address(vault),
            abi.encodeWithSelector(IERC4626.deposit.selector),
            abi.encodeWithSelector(Errors.Vault__ZeroShares.selector)
        );
        handler.deposit(10_000e6, 1);

        assertEq(handler.handlerReverts(), 1, "the deposit counts as a revert");
        assertEq(handler.firstRevertAction(), MoneyFlowHandler.deposit.selector, "and it is the deposit");
        assertEq(bytes4(handler.firstRevertData()), Errors.Vault__ZeroShares.selector, "refused for no shares");
        vm.expectRevert(
            _failedCheck(
                string.concat("a handler call reverted: deposit with ", vm.toString(Errors.Vault__ZeroShares.selector)),
                1,
                " != ",
                0
            )
        );
        this.invariant_noHandlerCallReverts();
    }

    /// @dev The pause refuses a deposit by name while it stands, which is a designed refusal and no failure
    function test_pause_aDepositRefusedWhilePausedIsDesigned() public {
        meta.pause(true, bytes32(0), 1 days);
        handler.deposit(10_000e6, 1);

        assertEq(handler.refused(MoneyFlowHandler.deposit.selector), 1, "the deposit is refused by name");
        assertEq(handler.handlerReverts(), 0, "and that is no failure");
        this.invariant_noHandlerCallReverts();
    }

    /// @dev The pause's error with no pause standing is no designed refusal: the handler cannot excuse a refusal by
    /// the pause when none holds
    function test_mutant_noHandlerCallReverts_aPauseRefusalWithNoPause() public {
        vm.mockCallRevert(
            address(vault),
            abi.encodeWithSelector(IERC4626.deposit.selector),
            abi.encodeWithSelector(Errors.Vault__ProtocolPaused.selector)
        );
        handler.deposit(10_000e6, 1);

        assertEq(handler.handlerReverts(), 1, "the refusal counts as a revert");
        assertEq(bytes4(handler.firstRevertData()), Errors.Vault__ProtocolPaused.selector, "refused by the pause");
    }

    /// @dev Rent is refused by name while a loss past the vault's claim waits for a mark, and paid once it is booked
    function test_claimRent_refusedWhileALossIsUnbookedIsDesigned() public {
        // The shrunk sequence of the nightly run that found the refusal
        handler.loseAndMark(153267);
        handler.gainAndMark(7462971589118927544373182508738333252000047747606317840340286480276107822206);
        handler.expansion(20368, 24460000, false);
        handler.warp(31354931755624933654031447922210259146857421806447843296373930569683382247534);
        handler.gainAndMark(12e18);
        handler.loseOnly(1234567891);
        handler.warp(1254586408320235902768243191927235682949174941241143);
        handler.deposit(115730000, 8230);
        handler.bigLossAndMark(8e15);
        handler.loseOnly(115e6);
        assertTrue(handler.dirty(), "the last loss is not booked");

        handler.claimRent(585255456898487325112748164, 11886);
        assertEq(handler.refused(MoneyFlowHandler.claimRent.selector), 1, "the rent is refused by name");
        assertEq(handler.handlerReverts(), 0, "and that is no failure");

        handler.mark();
        uint256 landed = handler.landed(MoneyFlowHandler.claimRent.selector);
        handler.claimRent(585255456898487325112748164, 11886);
        assertEq(handler.landed(MoneyFlowHandler.claimRent.selector), landed + 1, "the rent is paid after the mark");
        this.invariant_noHandlerCallReverts();
    }

    /// @dev The same refusal with every loss booked is no designed one
    function test_mutant_noHandlerCallReverts_aRentRefusalWithNoLoss() public {
        assertFalse(handler.dirty(), "no loss waits");
        assertEq(handler.shortfallLevel(), 0, "and none is left over");
        vm.mockCallRevert(
            address(meta),
            abi.encodeWithSelector(meta.claimRent.selector),
            abi.encodeWithSelector(Errors.Core__RentWaitsForWriteDown.selector, 1)
        );
        handler.claimRent(0, 0);

        assertEq(handler.handlerReverts(), 1, "the refusal counts as a revert");
        assertEq(bytes4(handler.firstRevertData()), Errors.Core__RentWaitsForWriteDown.selector, "refused for a loss");
    }

    /// @dev An exact-out sale paid after the swap is refused when it needs more fiat than the PoolManager holds, and
    /// the same fiat paid before the swap sells
    function test_contraction_anUnpaidSaleOverThePoolManagersFiatIsDesigned() public {
        // The shrunk sequence that found the refusal, under the nightly run's seed
        handler.fulfillEpoch();
        handler.post(400_000e6, 101001153, 25_000e6);
        handler.warp(2);
        handler.loseAndMark(277438461);
        handler.bigLossAndMark(44057029748109242508640113399835509992438273479805905368023556109541528567808);
        handler.warp(4);
        handler.mark();
        handler.deposit(15701341902, 50855955893699930462705823142181335593266659023211493080774442790110000840711);
        handler.genesis(51777566130785704470316);
        handler.expansion(102042298241827086910355127273957765812517829662845091536639, 50862339, false);

        uint256 which = 92744214432802318229498480179383739341354913439479281337825437731158657865090;
        handler.contraction(1426221557, which, true);
        assertEq(handler.refused(MoneyFlowHandler.contraction.selector), 1, "the sale is refused by name");
        assertEq(handler.handlerReverts(), 0, "and that is no failure");

        bytes32[] memory all = handler.idList();
        // The handler trades the first live currency from the one drawn
        while (meta.currency(all[which % all.length]).terminated) which++;
        bytes32 id = all[which % all.length];
        IERC20 ft = IERC20(address(meta.currency(id).ft));
        uint256 sale = ft.balanceOf(Addresses.POOL_MANAGER) + 1;
        assertGe(ft.balanceOf(address(router)), sale, "the router holds more fiat than the PoolManager");
        assertGt(router.contraction(id, sale, address(router)), 0, "the sale lands when it is paid first");
        this.invariant_noHandlerCallReverts();
    }

    /// @dev The same error for an amount the PoolManager does hold is no designed refusal
    function test_mutant_noHandlerCallReverts_aShortSaleThePoolManagerCanPay() public {
        handler.expansion(20_000e6, 0, false);
        IERC20 ft = IERC20(address(meta.currency(ids[0]).ft));
        uint256 held = ft.balanceOf(Addresses.POOL_MANAGER);
        bytes memory short_ =
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, Addresses.POOL_MANAGER, held, held);
        bytes memory taken = abi.encodeWithSelector(
            CustomRevert.WrappedError.selector, address(ft), IERC20.transfer.selector, short_, bytes("")
        );
        vm.mockCallRevert(
            address(router),
            abi.encodeWithSelector(TestSwapper.contract_.selector),
            abi.encodeWithSelector(CustomRevert.WrappedError.selector, address(1), bytes4(0), taken, bytes(""))
        );
        handler.contraction(100, 0, true);

        assertEq(handler.refused(MoneyFlowHandler.contraction.selector), 0, "it is not excused");
        assertEq(handler.handlerReverts(), 1, "the refusal counts as a revert");
    }

    /// @dev A pause that moved a book is caught: the handler reads the books before and after
    function test_pause_aLiftedPauseMovesNothing() public {
        handler.guardianPause(1, 0);
        handler.guardianPause(4, 0);
        assertEq(handler.pauseBreaches(), 0, "a pause and its lifting move no book and no price");
        assertGt(handler.landed(MoneyFlowHandler.guardianPause.selector), 2, "both landed");
    }

    /// @dev The opening script creates two currencies through the keeper and closes each, by the Curator's declaration
    /// and by the theta door. The first is closed and the census sees its holders: the Issuer's seed sits in its ssAMM
    /// hook's claim
    function test_prelude_createsTwoCurrenciesAndClosesBoth() public view {
        assertEq(handler.landed(MoneyFlowHandler.genesis.selector), 2, "both genesis calls landed");
        assertEq(handler.genesisCount(), 2, "two currencies were created");
        assertEq(handler.handlerReverts(), 0, "nothing reverted");
        bytes32[] memory all = handler.idList();
        assertEq(all.length, CURRENCY_COUNT + 2, "the new currencies are listed");
        assertEq(all[CURRENCY_COUNT], keccak256(bytes(genesisName(0))), "under the first run-time name");
        assertEq(all[CURRENCY_COUNT + 1], keccak256(bytes(genesisName(1))), "and the second");
        DataTypes.Currency memory first = meta.currency(all[CURRENCY_COUNT]);
        assertEq(address(first.ssammKey.hooks), genesisssAMMHooks[0], "on the first hook pair mined at setUp");
        assertTrue(first.terminated, "the Curator closed the first");
        assertTrue(meta.currency(all[CURRENCY_COUNT + 1]).terminated, "the theta door closed the second");
        assertEq(handler.liveCount(), CURRENCY_COUNT, "the fixture's currencies are live");
        assertGt(handler.census(all[CURRENCY_COUNT + 1]), 0, "the second one's holders are in the census");
        this.invariant_partition();
    }

    /// @dev Every invariant of the campaign, so a test can run them after a script of its own
    function _allInvariants() internal view {
        invariant_custody();
        invariant_expansionBooks();
        invariant_solvency();
        invariant_locations();
        invariant_partition();
        invariant_nav();
        invariant_escrowCoversClaimsAtPR();
        invariant_closedCurrencies();
        invariant_removalBound();
        invariant_thetaClose();
        invariant_contractionNeverReprices();
        invariant_pauseMovesNothing();
        invariant_noHandlerCallReverts();
    }

    /// @dev The theta door closed a currency in the opening script. The campaign goes on after the close: its holders
    /// claim at the locked rate, the vault takes deposits and marks, the live currencies trade, and every money
    /// invariant holds throughout
    function test_thetaClose_theCampaignKeepsActingAfterTheClose() public {
        bytes32 closed = handler.idList()[CURRENCY_COUNT + 1];
        DataTypes.Currency memory c = meta.currency(closed);
        assertEq(handler.landed(MoneyFlowHandler.thetaClose.selector), 1, "the door closed a currency");
        assertTrue(c.terminated, "it is closed");
        assertEq(handler.thetaCloseMisses(), 0, "and no due close was missed");
        _allInvariants();

        uint256 claimed = handler.landed(MoneyFlowHandler.claimFiat.selector);
        handler.claimFiat(3, CURRENCY_COUNT + 1);
        assertEq(handler.landed(MoneyFlowHandler.claimFiat.selector), claimed + 1, "a holder claims on the closed one");
        handler.deposit(20_000e6, 2);
        handler.expansion(10_000e6, 0, false);
        handler.contraction(50, 0, false);
        handler.mark();
        handler.warp(1 days);
        handler.fulfillEpoch();
        handler.redeem(0, 1);
        _allInvariants();
    }

    /// @dev A contraction that lands leaves the protocol rate within the exit's rounding
    function test_contraction_leavesTheProtocolRateWhereItWas() public {
        uint256 landedBefore = handler.landed(MoneyFlowHandler.contraction.selector);
        handler.contraction(50, 0, false);
        assertEq(handler.landed(MoneyFlowHandler.contraction.selector), landedBefore + 1, "the contraction landed");
        assertEq(handler.repricedContractions(), 0, "it did not reprice");
        emit log_named_uint("largest protocol-rate move, WAD wei", handler.maxContractionDrift());
        this.invariant_contractionNeverReprices();
    }

    /// @dev Fiat burned from the parked book with no redemption token behind it: the protocol rate moves by far more
    /// than any exit's rounding
    function test_mutant_contractionNeverReprices_aBurnOfParkedFiatWithNoRedemptionTokens() public {
        bytes32 id = ids[0];
        DataTypes.Currency memory c = meta.currency(id);
        handler.stashSupplies(id);
        handler.checkNoReprice(id);
        this.invariant_contractionNeverReprices();

        uint256 burned = c.zF / 2;
        assertGt(burned, 0, "the core parks fiat to burn");
        vm.prank(address(meta));
        c.ft.burn(address(meta), burned);
        handler.checkNoReprice(id);

        assertEq(handler.repricedContractions(), 1, "the move is counted");
        vm.expectRevert(_failedCheck("a contraction moved the protocol rate past the exit's rounding", 1, " != ", 0));
        this.invariant_contractionNeverReprices();
    }

    /// @dev A door that reports a breach still curing after a full grace window: the close it was due to make is
    /// counted as a miss, and the invariant fails on it
    function test_mutant_thetaClose_aDueCloseTheDoorDoesNotMake() public {
        _allInvariants();
        vm.mockCall(
            address(keeper),
            abi.encodeCall(keeper.enforceTermination, (ids[0])),
            abi.encode(DataTypes.ThetaOutcome.Curing, uint256(0))
        );

        handler.thetaClose(0);

        assertEq(handler.thetaCloseMisses(), 1, "the miss is counted");
        assertFalse(meta.currency(ids[0]).terminated, "and the currency is still live");
        vm.expectRevert(_failedCheck("a close fell due and the theta door did not make it", 1, " != ", 0));
        this.invariant_thetaClose();
    }

    /// @dev A genesis past the cap is left out, and nothing moves
    function test_genesis_stopsAtTheCap() public {
        handler.genesis(100_000e6);
        assertEq(handler.genesisCount(), GENESIS_CAP, "the last currency was created");
        uint256 aU0 = meta.aU();

        handler.genesis(100_000e6);

        assertEq(handler.genesisCount(), GENESIS_CAP, "no more");
        assertEq(handler.landed(MoneyFlowHandler.genesis.selector), GENESIS_CAP, "and no call landed");
        assertEq(meta.aU(), aU0, "the float is untouched");
        assertEq(handler.handlerReverts(), 0, "nothing reverted");
        this.invariant_partition();
        this.invariant_nav();
    }

    /// @dev A parked fiat book one token below what the core holds: the books then count that token as circulating,
    /// and no holder holds it
    function test_mutant_partition_aParkedBookOneTokenShort() public {
        this.invariant_partition();

        DataTypes.Currency memory c = meta.currency(ids[0]);
        _write(_currencySlot(ids[0], ZF_OFFSET), c.zF - FIAT_UNIT);

        uint256 gap = _circulatingFt(ids[0]) - handler.census(ids[0]);
        assertGt(gap, PARTITION_DUST, "the books count a token more than the holders hold");
        vm.expectRevert(
            bytes(
                string.concat(
                    "the books count circulating fiat no holder holds: ",
                    vm.toString(gap),
                    " > ",
                    vm.toString(PARTITION_DUST)
                )
            )
        );
        this.invariant_partition();
    }

    /// @dev A fiat leg a Guarantor's exit cannot pay, because the token refuses the transfer, stays in the census: the
    /// hook holds it in its claim for the Guarantor, so the census and the books do not move
    function test_partition_aHeldFiatLegStaysInTheCensus() public {
        address guarantor = makeAddr("moneyFlowGuarantorA");
        DataTypes.Currency memory c = meta.currency(ids[0]);
        ssAMMHook hook = ssAMMHook(address(c.ssammKey.hooks));
        handler.guarantorRequest(100, 0);
        assertGt(hook.pendingShares(guarantor), 0, "the Guarantor asked to leave");
        vm.mockCallRevert(address(c.ft), abi.encodeWithSelector(IERC20.transfer.selector, guarantor), "");
        uint256 counted = _circulatingFt(ids[0]);
        uint256 held = handler.census(ids[0]);

        handler.guarantorRemove(100, 0);

        (uint256 held0, uint256 held1) = hook.escrowOf(guarantor);
        assertGt(V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft) ? held0 : held1, 0, "the fiat leg is held");
        assertEq(handler.handlerReverts(), 0, "the exit landed");
        assertEq(handler.census(ids[0]), held, "the census still counts the held leg");
        assertEq(_circulatingFt(ids[0]), counted, "and so do the books");
        this.invariant_partition();
    }
}

/// @notice A forced close inside a mark, replayed from the opening state of a campaign with no theta band, so the
/// opening script's theta door closes nothing
contract MoneyFlowForcedCloseNavTest is MoneyFlowFixture {
    uint256 internal constant SECOND_VENUE_CAP = 10_000e6;

    MoneyFlowHandler internal handler;

    function setUp() public override {
        super.setUp();
        address[3] memory holders = [lp, makeAddr("moneyFlowHolderA"), makeAddr("moneyFlowHolderB")];
        handler = new MoneyFlowHandler(meta, vault, keeper, adapter, router, lens, gate, ids, holders);
        handler.setGenesisKit(_genesisKit());
        ERC4626Adapter second = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(second),
            DataTypes.AdmissionParams(
                SECOND_VENUE_CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        handler.setSecond(second);
        governance.grantRole(governance.ALLOCATOR_ROLE(), address(handler), 0);
        governance.grantRole(governance.CURATOR_ROLE(), address(handler), 0);
        governance.grantRole(governance.GUARDIAN_ROLE(), address(handler), 0);
        handler.prelude();
    }

    /// @dev A large venue loss leaves part of itself pending. Past the window the next mark closes a currency and
    /// locks its fiat at spot, above the exit value `nav()` counted it at
    function test_mark_aForcedCloseLowersThePriceByNoMoreThanItsSpotGap() public {
        handler.post(1327569686, 86400, 10430);
        handler.print(14223, 101011662, false);
        handler.loseOnly(18808);
        handler.requestRedeem(5029, 9000);
        handler.loseOnly(14394);
        handler.loseOnly(18446744073709551615);
        handler.requestRedeem(
            15299039035129380061914973834454227460337409489645257075065160889493164810505, 64328614475064468706917027
        );
        handler.mark();
        handler.convertExcessHeadroom(2224400148079341606113240202247441453194099);
        handler.addDepth(48245128341838383838113, 330);
        handler.bigLossAndMark(24990369126000000000000);
        handler.warp(100000000);
        assertGt(meta.pendingLossSince(), 0, "a loss is on record as pending");
        assertGt(handler.carriedLoss(), 0, "and part of it stands unbooked");
        assertEq(handler.navBreaches(), 0, "no call has broken the price rule yet");
        uint256 closed = handler.closedList().length;

        handler.mark();

        assertEq(handler.navBreaches(), 0, "the price fell past the spot gap of the close");
        assertEq(handler.closedList().length, closed + 1, "the mark closes a currency");
    }
}
