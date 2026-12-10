// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {HolderCutFixture} from "test/utils/HolderCutFixture.sol";
import {BackingBound} from "test/BackingBound.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, AYC_ROUNDING_DUST, USDC_TO_WAD} from "src/MetaVifi.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice One currency, two redeemers, two vFiat holders and a Guarantor against the real core, vault and keeper,
/// with a Morpho venue that loses and gains. Every action is bounded to what the core accepts. A refusal the design
/// makes by name is counted apart, and any other revert counts as a handler revert, which fails the campaign
/// @dev The ghosts keep what the invariants cannot read back from the core: whether a call moved a book it must not
/// move, and whether a claim was paid the share the ledger fixed. A violation sets a flag, and the invariant reads it
contract HolderCutHandler is Test {
    uint256 internal constant SHARES_PER_UNIT = 1e12; // one raw USDC unit of shares in an 18 decimal vault
    uint256 internal constant MIN_LOSS = 1e6;
    uint256 internal constant MAX_GAIN = 60_000e6;
    uint256 internal constant MAX_WARP = 45 days;
    bytes4 internal constant PURSE_WAITS = bytes4(keccak256("Core__ManagerFeeWaitsForReservation(uint256,uint256)"));
    bytes4 internal constant RENT_WAITS = bytes4(keccak256("Core__RentWaitsForWriteDown(uint256)"));
    // The loss the rent gate lets through: two raw units for each registered currency, and one is registered here.
    uint256 internal constant RENT_GATE_TOLERANCE = 2;
    // How far the handler's own estimate of the loss past the Vault claim can sit from the core's, in raw units.
    uint256 internal constant RENT_GATE_MARGIN = 10;
    bytes4 internal constant ZERO_ASSETS = bytes4(keccak256("Vault__ZeroAssets()"));
    bytes4 internal constant FRICTION_TOO_HIGH = bytes4(keccak256("Vault__ClaimFrictionTooHigh(uint256)"));

    MetaVifi internal meta;
    VifiUSDC internal vault;
    VifiKeeper internal keeper;
    ERC4626Adapter internal adapter;
    bytes32 internal id;
    address internal admin;
    address internal issuer;
    address internal feeTo = makeAddr("handlerFeeTo");
    address[2] internal holders;
    address[2] internal redeemers;
    IERC20 internal usdc = IERC20(Addresses.USDC);
    IERC4626 internal morpho = IERC4626(Addresses.MORPHO_PRIME_USDC);

    /// @dev A loss is dirty from the venue's loss until the next mark. Between the two the books are not backed, by design
    bool public dirty;
    uint256 public escrowAtClose; // sU + sLossU at the first sight of the closed currency
    uint256 public retiredByClaims; // what the claims took out of the escrow and the cut together

    bool public reservationMoved;
    bool public purseMoved;
    bool public cutShrank;
    bool public bookedWhileLive;
    bool public claimMismatch;
    bool public purseGateMismatch;
    bool public refusedWithoutALoss;
    bool public rentPaidAheadOfACut;
    bool public rentRefusedWithoutAGate;
    uint256 public handlerReverts;
    uint256 public refusedByFriction;
    uint256 public refusedByVenue;
    uint256 public claims;
    uint256 public refusedClaims;
    uint256 public collects;
    uint256 public refusedPurse;
    uint256 public rentClaims;
    uint256 public rentPaidOut;
    uint256 public refusedRent;
    uint256 public redeems;
    uint256 public refusedRedeems;
    uint256 public cutsBooked;
    uint256 public deepTails;
    uint256 public gains;
    uint256 public warps;
    uint256 public marks;

    struct Pre {
        uint256 cut;
        uint256 reserved;
        uint256 purse;
    }

    constructor(
        MetaVifi _meta,
        VifiUSDC _vault,
        VifiKeeper _keeper,
        ERC4626Adapter _adapter,
        bytes32 _id,
        address _admin,
        address _issuer,
        address[2] memory _holders,
        address[2] memory _redeemers
    ) {
        meta = _meta;
        vault = _vault;
        keeper = _keeper;
        adapter = _adapter;
        id = _id;
        admin = _admin;
        issuer = _issuer;
        holders = _holders;
        redeemers = _redeemers;
    }

    /*  reads  */

    function unbooked() public view returns (uint256) {
        bytes32[] memory ids = new bytes32[](1);
        ids[0] = id;
        uint256 booked = BackingBound.mU(meta, ids);
        uint256 held = BackingBound.valueAum(meta);
        return booked > held ? booked - held : 0;
    }

    function _pre() internal view returns (Pre memory p) {
        p.cut = meta.currency(id).sLossU;
        p.reserved = meta.aResU();
        p.purse = meta.tU();
    }

    /// @dev The loss past the Vault claim, from the handler's own reads of the books and the venue: the unbooked loss
    /// less the unreserved float, and less a live currency's hub, fee book and headroom
    function _pastVaultClaimEstimate() internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 vaultClaim = meta.aU() - meta.aResU();
        if (!c.terminated) vaultClaim += c.hU + c.qU + c.sU - c.rt.totalSupply() / USDC_TO_WAD;
        uint256 residual = unbooked();
        return residual > vaultClaim ? residual - vaultClaim : 0;
    }

    function _post(Pre memory p, bool reserveMayMove, bool purseMayMove, bool cutMayFall) internal {
        DataTypes.Currency memory c = meta.currency(id);
        if (!cutMayFall && c.sLossU < p.cut) cutShrank = true;
        if (!reserveMayMove && meta.aResU() != p.reserved) reservationMoved = true;
        if (!purseMayMove && meta.tU() != p.purse) purseMoved = true;
        if (c.sLossU != 0 && !c.terminated) bookedWhileLive = true;
        if (c.terminated && escrowAtClose == 0) escrowAtClose = c.sU + c.sLossU;
        if (c.terminated && c.sLossU > p.cut) cutsBooked++;
        if (c.terminated && c.sU == 0 && c.bU == 0 && unbooked() > AYC_ROUNDING_DUST) deepTails++;
    }

    function _selector(bytes memory reason) internal pure returns (bytes4 s) {
        if (reason.length >= 4) s = bytes4(reason);
    }

    /// @dev A payout that needs a venue withdrawal can be refused for a reason that is not the cut's: the venue
    /// cannot pay now, or the friction of its withdrawal does not fit the free float that the reservation leaves
    function _payoutLimit(bytes4 s) internal returns (bool) {
        if (s == Errors.Core__VenueCannotPay.selector) {
            refusedByVenue++;
            return true;
        }
        if (s == Errors.Core__FrictionExceedsFloat.selector) {
            refusedByFriction++;
            return true;
        }
        return false;
    }

    /*  the actions  */

    function _venueLoss(uint256 loss) internal {
        uint256 shares = Math.min(morpho.convertToShares(loss), IERC20(address(morpho)).balanceOf(address(adapter)));
        vm.prank(address(adapter));
        IERC20(address(morpho)).transfer(address(0xdead), shares);
    }

    function _venueGain(uint256 amount) internal {
        deal(address(usdc), address(this), amount);
        usdc.approve(address(morpho), amount);
        morpho.deposit(amount, address(adapter));
    }

    /// @dev Two marks: the first can raise and book, the second books the Vault's take that the first left in the float
    function _mark() internal {
        Pre memory p = _pre();
        try keeper.markYield() {}
        catch {
            handlerReverts++;
        }
        try keeper.markYield() {}
        catch {
            handlerReverts++;
        }
        marks++;
        dirty = false;
        _post(p, false, false, false);
    }

    function loseAndMark(uint256 seed) external {
        uint256 valuation = adapter.valuationInUSDC();
        if (valuation < MIN_LOSS) return;
        _venueLoss(bound(seed, MIN_LOSS, valuation));
        _mark();
    }

    /// @dev A loss with no mark after it: claims see a loss that no raise has booked
    function loseOnly(uint256 seed) external {
        uint256 valuation = adapter.valuationInUSDC();
        if (valuation < MIN_LOSS) return;
        _venueLoss(bound(seed, MIN_LOSS, Math.min(valuation, valuation / 20 + MIN_LOSS)));
        dirty = true;
    }

    /// @dev A loss of an exact size with no mark after it
    function loseOnlyExact(uint256 loss) external {
        _venueLoss(loss);
        dirty = true;
    }

    function loseAndMarkExact(uint256 loss) external {
        _venueLoss(loss);
        _mark();
    }

    function gainAndMark(uint256 seed) external {
        _venueGain(bound(seed, MIN_LOSS, MAX_GAIN));
        gains++;
        _mark();
    }

    function mark() external {
        _mark();
    }

    function warp(uint256 seed) external {
        vm.warp(block.timestamp + bound(seed, 1 hours, MAX_WARP));
        warps++;
    }

    function claimFiat(uint256 seed) external {
        address holder = holders[seed % 2];
        DataTypes.Currency memory c = meta.currency(id);
        if (!c.terminated) return;
        uint256 balance = c.ft.balanceOf(holder);
        if (balance == 0) return;
        uint256 fiat = seed % 3 == 0 ? balance : bound(seed >> 8, 1, balance);
        uint256 claim = Math.mulDiv(fiat, 1e18, c.lockedD) / USDC_TO_WAD;
        uint256 owed = c.sU + c.sLossU;
        Pre memory p = _pre();
        vm.prank(holder);
        try meta.claimFiat(id, fiat) returns (uint256 paid) {
            claims++;
            DataTypes.Currency memory d = meta.currency(id);
            uint256 expected = owed == 0 ? 0 : Math.mulDiv(claim, c.sU, owed);
            if (paid != expected || d.sU != c.sU - paid || d.sLossU != c.sLossU - (claim - paid)) claimMismatch = true;
            retiredByClaims += claim;
        } catch (bytes memory reason) {
            // The design refuses a claim only while a loss past the rent is unbooked, so some loss must stand.
            if (_selector(reason) == Errors.Core__ForcedRealizationRequired.selector) {
                refusedClaims++;
                if (unbooked() == 0) refusedWithoutALoss = true;
            } else if (!_payoutLimit(_selector(reason))) {
                handlerReverts++;
            }
        }
        _post(p, false, false, true);
    }

    /// @dev The gate refuses a rent claim while rent stands and a loss past the Vault claim is unbooked. The handler
    /// reads both itself: a claim paid while the estimate is past the tolerance and its margin is a claim paid ahead
    /// of a cut, and a refusal with no rent or no loss standing is a refusal with nothing to protect
    function claimRent() external {
        Pre memory p = _pre();
        bool gateStands =
            meta.currency(id).bU != 0 && _pastVaultClaimEstimate() > RENT_GATE_TOLERANCE + RENT_GATE_MARGIN;
        bool nothingToProtect = meta.currency(id).bU == 0 || unbooked() == 0;
        try meta.claimRent(id, issuer) returns (uint256 paid) {
            rentClaims++;
            if (paid != 0) rentPaidOut++;
            if (gateStands) rentPaidAheadOfACut = true;
        } catch (bytes memory reason) {
            if (_selector(reason) == RENT_WAITS) {
                refusedRent++;
                if (nothingToProtect) rentRefusedWithoutAGate = true;
            } else if (!_payoutLimit(_selector(reason))) {
                handlerReverts++;
            }
        }
        _post(p, false, false, false);
    }

    function collect(uint256 seed) external {
        uint256 purse = meta.tU();
        if (purse == 0) return;
        uint256 amount = bound(seed, 1, purse);
        Pre memory p = _pre();
        bool gate = meta.aResU() != 0 && meta.maxDraw() < meta.aResU();
        uint256 drawable = meta.maxDraw();
        uint256 reserved = meta.aResU();
        vm.prank(admin);
        try meta.collectManagerFee(feeTo, amount) {
            collects++;
            if (gate) purseGateMismatch = true;
            if (meta.tU() != purse - amount) purseMoved = true;
        } catch (bytes memory reason) {
            if (_selector(reason) == PURSE_WAITS) {
                refusedPurse++;
                if (!gate || keccak256(reason) != keccak256(abi.encodeWithSelector(PURSE_WAITS, drawable, reserved))) {
                    purseGateMismatch = true;
                }
            } else if (_payoutLimit(_selector(reason))) {
                if (gate) purseGateMismatch = true;
            } else {
                handlerReverts++;
            }
        }
        _post(p, false, true, false);
    }

    function redeem(uint256 seed) external {
        address who = redeemers[seed % 2];
        uint256 claimable = vault.maxRedeem(who);
        if (claimable < SHARES_PER_UNIT) return;
        uint256 shares = seed % 3 == 0 ? claimable : bound(seed >> 8, SHARES_PER_UNIT, claimable);
        Pre memory p = _pre();
        vm.prank(who);
        try vault.redeem(shares, who, who) {
            redeems++;
        } catch (bytes memory reason) {
            // A partial claim worth under one unit, or one that lost more than the vault tolerates to venue rounding
            bytes4 s = _selector(reason);
            if (s == ZERO_ASSETS || s == FRICTION_TOO_HIGH) refusedRedeems++;
            else if (!_payoutLimit(s)) handlerReverts++;
        }
        _post(p, true, false, false);
    }

    /// @dev The opening script, run once at setUp so every path is driven whatever the campaign draws: a rent claim
    /// paid, a loss that the rent claim waits for, a cut, claims, a refusal on an unbooked loss, a deep tail with the
    /// purse waiting, and a recovery
    function prelude(uint256 lossIntoTheClaims) external {
        this.claimRent();
        this.collect(1);
        this.redeem(0);
        this.loseOnlyExact(lossIntoTheClaims);
        this.claimRent();
        this.mark();
        this.claimFiat(0);
        this.claimFiat(1);
        this.claimRent();
        this.collect(2);
        this.loseOnly(5e6);
        this.claimFiat(3);
        this.mark();
        this.warp(7 days);
        this.gainAndMark(10_000e6);
        this.loseAndMarkExact(adapter.valuationInUSDC());
        this.collect(3);
        this.claimFiat(4);
        this.gainAndMark(MAX_GAIN);
        this.redeem(1);
    }
}

/// @notice The cut booked at the raise, the reservation and the purse, under any order of losses, gains, marks, claims,
/// redemptions and time. The invariants read the ghosts and the core
/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
/// forge-config: pr.invariant.runs = 60
/// forge-config: pr.invariant.depth = 60
/// forge-config: ci.invariant.runs = 100
/// forge-config: ci.invariant.depth = 60
contract HolderCutInvariantTest is HolderCutFixture {
    // The most a cut, a claim or the venue's share price can leave unbooked once a mark has run, in raw USDC units.
    uint256 internal constant BOOKED_TOLERANCE = 10;

    HolderCutHandler internal handler;

    function setUp() public override {
        super.setUp();
        _stage(EXPAND, EXPAND_SECOND, true);
        handler =
            new HolderCutHandler(meta, vault, keeper, adapter, id, address(this), issuer, [user, user2], [lp, dave]);
        uint256 loss = _lossIntoTheClaims(HOLDERS_LOSS);
        handler.prelude(loss);
        bytes4[] memory selectors = new bytes4[](9);
        selectors[0] = HolderCutHandler.loseAndMark.selector;
        selectors[1] = HolderCutHandler.loseOnly.selector;
        selectors[2] = HolderCutHandler.gainAndMark.selector;
        selectors[3] = HolderCutHandler.mark.selector;
        selectors[4] = HolderCutHandler.warp.selector;
        selectors[5] = HolderCutHandler.claimFiat.selector;
        selectors[6] = HolderCutHandler.claimRent.selector;
        selectors[7] = HolderCutHandler.collect.selector;
        selectors[8] = HolderCutHandler.redeem.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetSender(makeAddr("invariantSender"));
    }

    /// @dev The opening script drove every path, so the campaign never runs without one of them
    function test_prelude_drivesEveryPath() public view {
        assertGt(handler.cutsBooked(), 0, "a cut was booked");
        assertGt(handler.claims(), 0, "a claim was paid");
        assertGt(handler.refusedClaims(), 0, "a claim was refused on an unbooked loss");
        assertGt(handler.collects(), 0, "the purse was paid");
        assertGt(handler.refusedPurse(), 0, "the purse waited");
        assertGt(handler.rentClaims(), 0, "rent was claimed");
        assertGt(handler.rentPaidOut(), 0, "and paid, with no loss waiting");
        assertGt(handler.refusedRent(), 0, "a rent claim waited for the raise");
        assertGt(handler.redeems(), 0, "a redeemer was paid");
        assertGt(handler.deepTails(), 0, "a loss passed every claim");
        assertGt(handler.gains(), 0, "the venue gained");
        assertGt(handler.warps(), 0, "time passed");
        assertEq(handler.handlerReverts(), 0, "no action reverted");
    }

    /// @dev Only a termination can have booked a cut: a live currency's claims are never written off
    function invariant_noCutWhileTheCurrencyIsLive() public view {
        assertFalse(handler.bookedWhileLive(), "a cut was booked on a live currency");
        DataTypes.Currency memory c = meta.currency(id);
        assertTrue(c.terminated || c.sLossU == 0, "a live currency carries a cut");
    }

    /// @dev Nothing but a claim takes a cut back: a later gain, a later loss, a mark or a redemption leave it
    function invariant_theCutOnlyFallsByAClaim() public view {
        assertFalse(handler.cutShrank(), "something other than a claim lowered the cut");
    }

    /// @dev The reservation moves by a redemption alone, and the purse by a collection alone
    function invariant_theReservationAndThePurseAreNeverCut() public view {
        assertFalse(handler.reservationMoved(), "a mark, a raise or a claim moved the reservation");
        assertFalse(handler.purseMoved(), "something moved the purse beside a collection");
    }

    /// @dev A claim is paid the share the ledger fixed, and the whole claim leaves the escrow and the cut together
    function invariant_aClaimIsPaidTheLedgersShareAndRetiresWhole() public view {
        assertFalse(handler.claimMismatch(), "a claim was not paid the booked share or did not retire whole");
        DataTypes.Currency memory c = meta.currency(id);
        uint256 close = handler.escrowAtClose();
        if (close != 0) {
            assertLe(c.sU + c.sLossU, close, "the escrow and the cut together grew");
            assertEq(close - (c.sU + c.sLossU), handler.retiredByClaims(), "only claims retire the escrow and the cut");
        }
    }

    /// @dev The purse waits exactly while the float cannot cover the reservation, and says so with the figures
    function invariant_thePurseWaitsExactlyWhileTheFloatCannotCoverTheReservation() public view {
        assertFalse(handler.purseGateMismatch(), "the purse gate disagreed with maxDraw against the reservation");
    }

    /// @dev A claim is refused only while some loss stands
    function invariant_aClaimIsRefusedOnlyWhileALossStands() public view {
        assertFalse(handler.refusedWithoutALoss(), "a claim was refused with nothing unbooked");
    }

    /// @dev No rent is paid while a loss past the Vault claim is unbooked and rent stands for the raise to cut
    function invariant_noRentIsPaidWhileALossPastTheVaultClaimIsUnbooked() public view {
        assertFalse(handler.rentPaidAheadOfACut(), "a rent claim was paid ahead of the cut it escapes");
    }

    /// @dev A rent claim is refused only while rent stands and some loss stands
    function invariant_aRentClaimIsRefusedOnlyWhileRentAndALossStand() public view {
        assertFalse(handler.rentRefusedWithoutAGate(), "a rent claim was refused with nothing to protect");
    }

    /// @dev After a mark, a closed currency leaves nothing unbooked unless the loss passed every claim and all of the
    /// rent. A live currency's pending loss is the exception, and so is a loss no mark has seen yet
    function invariant_afterAMarkOnlyALossPastEveryClaimStaysUnbooked() public view {
        if (handler.dirty()) return;
        DataTypes.Currency memory c = meta.currency(id);
        if (!c.terminated) return;
        if (handler.unbooked() <= BOOKED_TOLERANCE) return;
        assertEq(c.sU, 0, "claims stand while a loss is unbooked");
        assertEq(c.bU, 0, "rent stands while a loss is unbooked");
    }

    /// @dev With nothing unbooked the redeemers are payable: the vault prices and its reservation is backed
    function invariant_withNothingUnbookedTheReservationIsBacked() public view {
        if (handler.dirty() || handler.unbooked() > AYC_ROUNDING_DUST) return;
        (uint256 reserved, uint256 backing, bool lossMarked) = meta.vaultLiquidity();
        assertTrue(lossMarked, "the vault does not price with nothing unbooked");
        assertEq(backing, reserved, "the reservation is not backed with nothing unbooked");
    }

    function invariant_noActionReverted() public view {
        assertEq(handler.handlerReverts(), 0, "a handler action reverted");
    }
}
