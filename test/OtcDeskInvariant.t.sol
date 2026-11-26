// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Vm} from "@forge-std/Vm.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";

/// @notice One actor, two cores. Every action runs on both: the desk-on core, where the Allocator posts door
/// prices and the Curator posts the forward floor, and a desk-off core in the same state. The ghosts keep the
/// actor's result on each core, valued at the start price, and the allowance the design accepts for the desk-on one
/// @dev The desk serves parked assets at the spot price, so a trader it fills avoids the pool's price impact by
/// design. The actor's result with the desk on may exceed its result with the desk off by three terms only: the
/// spot saving, measured as what the desk-off core's same action gave up and carried over to later actions as the
/// size of each times the gap between the two cores' street prices; the forward-pump residual, the capacity bought
/// above the start price; and the held-push time allowance. The rules the desk keeps on every fill are checked
/// fill by fill, so a small mutation is not hidden by the allowance
contract OtcDeskHandler is Test {
    using PoolIdLibrary for PoolKey;

    struct World {
        MetaVifi core;
        TestSwapper router;
        bytes32 id;
    }

    World[2] internal w; // 0 desk on, 1 desk off
    address internal immutable i_rateSource;
    uint256 internal immutable i_s0;
    uint256 internal immutable i_oR0;
    uint256 internal immutable i_gamma;
    uint256 internal immutable i_genesisZF;
    uint256 internal constant START_USDC = 10_000_000e6;
    uint256 internal constant MAX_BUY = 40_000e6;
    uint256 internal constant MAX_WARP = 200 days;
    uint256 internal constant MAX_PRINT_BPS = 500;
    uint256 internal constant MAX_FLOOR = 0.9e18;
    uint256 internal constant TAU_BPS = 10;
    uint256 internal constant DECAY = 7 days;

    /// @dev The actor's cumulative purchases, and what the desk-on core may owe above the no-profit line
    uint256 internal bought;
    uint256 internal lastTime;
    uint256 public timeAllowance; // USDC 6 dp, the held-push bound
    uint256 public pumpAllowance; // USDC 6 dp, forward capacity bought above the start price
    uint256 public spotAllowance; // USDC 6 dp, the spot saving on filled actions and its carry-over
    uint256 public ops;
    bool public fillOffTheVaultsSide;
    bool public fillChangedSupply;
    bool public forwardPastTheFloor;
    bool public reverseUnderTheMark;
    uint256 public fills;
    uint256 public forwardFills;
    uint256 public reverseFills;
    uint256 public reverseOverBlockFills;

    constructor(World memory on, World memory off, address rateSource, uint256 gamma, uint256 genesisZF) {
        w[0] = on;
        w[1] = off;
        i_rateSource = rateSource;
        i_gamma = gamma;
        i_genesisZF = genesisZF;
        i_s0 = _street(0);
        i_oR0 = on.core.currency(on.id).rateSource.rate(on.id);
        lastTime = vm.getBlockTimestamp();
        for (uint256 i = 0; i < 2; i++) {
            deal(Addresses.USDC, address(w[i].router), START_USDC, true);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Reads                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _pR(uint256 i) internal view returns (uint256) {
        DataTypes.Currency memory c = w[i].core.currency(w[i].id);
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    function _rho(uint256 i) internal view returns (uint256) {
        DataTypes.Currency memory c = w[i].core.currency(w[i].id);
        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(w[i].core.poolManager(), c.vpammKey.toId());
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, 1 << 96);
        uint256 raw = Math.mulDiv(priceX96, 1e18, 1 << 96);
        return c.ftIsCurrency0 ? (1e36 / raw) : raw;
    }

    function _street(uint256 i) internal view returns (uint256) {
        return _pR(i) + _rho(i);
    }

    function _mintPrice(uint256 i) internal view returns (uint256) {
        DataTypes.Currency memory c = w[i].core.currency(w[i].id);
        uint256 rate = c.rateSource.rate(w[i].id);
        uint256 fr = Math.mulDiv(_pR(i), 1e18, rate);
        return rate + Math.mulDiv(fr, _rho(i), 1e18);
    }

    function _fiat(uint256 i) internal view returns (uint256) {
        return w[i].core.currency(w[i].id).ft.balanceOf(address(w[i].router));
    }

    function _usdc(uint256 i) internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(w[i].router));
    }

    function _parked(uint256 i) internal view returns (uint256) {
        return w[i].core.currency(w[i].id).zF;
    }

    /// @dev The actor's result on world i at the start price, USDC 6 dp
    function result(uint256 i) public view returns (int256) {
        return int256(_usdc(i)) - int256(START_USDC) + int256(Math.mulDiv(_fiat(i), 1e6, i_s0));
    }

    /// @dev What the design accepts the desk-on result to exceed the no-profit line by, USDC 6 dp
    function allowance() public view returns (uint256) {
        return timeAllowance + pumpAllowance + spotAllowance;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Accounting                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Time that passes with a position open adds to what the desk-on core may owe: the held-push bound,
    /// `(inventory + push) x gamma x hold / T`, with the inventory at the start price and the push the actor's
    /// cumulative purchases
    function _accrue() internal {
        uint256 nowT = vm.getBlockTimestamp();
        uint256 dt = nowT - lastTime;
        lastTime = nowT;
        if (dt == 0) return;
        uint256 exposure = Math.mulDiv(_fiat(0), 1e6, i_s0) + bought;
        timeAllowance += Math.mulDiv(exposure, i_gamma * dt, 1e18 * DECAY);
    }

    /// @dev Reads the fills one call made on world i and checks that each is on the vault's side and within a band
    /// of the price read before the call, that a reverse fill is not under the decayed mark, and that a call the
    /// desk filled whole left the supply alone. Returns whether the call made a fill
    function _check(uint256 i, uint256 sPre, uint256 mpPre, uint256 supplyBefore, bool ok)
        internal
        returns (bool deskFilled)
    {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        // The recorder keeps the logs of a call that reverted, so a failed call counts no fill.
        if (!ok) return false;
        bytes32 topic = keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)");
        for (uint256 k = 0; k < logs.length; k++) {
            if (logs[k].emitter != address(w[i].core) || logs[k].topics.length == 0 || logs[k].topics[0] != topic) {
                continue;
            }
            bool forward = uint256(logs[k].topics[2]) != 0;
            (uint256 fmr, uint256 amountIn, uint256 filled,,) =
                abi.decode(logs[k].data, (uint256, uint256, uint256, uint256, uint256));
            fills++;
            deskFilled = true;
            uint256 low = mpPre < sPre ? mpPre : sPre;
            if (forward) {
                forwardFills++;
                // at or below the mint price, and within a band of the lower of the two prices
                if (fmr > mpPre || fmr * (10_000 + TAU_BPS) < low * 10_000) fillOffTheVaultsSide = true;
                if (i == 0 && fmr > i_s0) pumpAllowance += Math.mulDiv(filled, fmr - i_s0, i_s0);
            } else {
                reverseFills++;
                // at or above the street price, and within a band of it
                if (fmr < sPre || fmr * (10_000 - TAU_BPS) > sPre * 10_000) fillOffTheVaultsSide = true;
                _checkMark(i, sPre);
            }
            if (filled == amountIn && w[i].core.currency(w[i].id).ft.totalSupply() != supplyBefore) {
                fillChangedSupply = true;
            }
        }
    }

    /// @dev A reverse fill needs the block's price within one fee of the mark, decayed by one fee per period
    function _checkMark(uint256 i, uint256 sPre) internal {
        DataTypes.OtcSnapshot memory snap = w[i].core.otcSnapshot(w[i].id);
        if (sPre > snap.sBlock) reverseOverBlockFills++;
        // forge-lint: disable-next-line(unsafe-typecast) , the stored time is the low 32 bits of a timestamp
        uint256 age = uint32(vm.getBlockTimestamp()) - snap.markTime;
        uint256 cut = Math.mulDiv(snap.mark, i_gamma * age, 1e18 * DECAY);
        uint256 decayed = cut >= snap.mark ? 0 : snap.mark - cut;
        if (uint256(snap.sBlock) * 1e18 < decayed * (1e18 - i_gamma)) reverseUnderTheMark = true;
    }

    /// @dev A forward fill never takes the parked fiat under the floor: after a purchase the parked fiat is at
    /// least the lower of what it was and the floor level
    function _checkFloor(uint256 parkedBefore) internal {
        uint256 level = Math.mulDiv(w[0].core.otc(w[0].id).floorZF, i_genesisZF, 1e18);
        uint256 held = parkedBefore < level ? parkedBefore : level;
        if (_parked(0) < held) forwardPastTheFloor = true;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Handlers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev What the desk-on core may have given over the desk-off core's same action, USDC 6 dp. An action the
    /// desk filled is allowed what it measurably gave: the spot saving. Any action is allowed its size times the
    /// relative gap between the two cores' street prices before it: a fill spares the pool, so the prices part, and
    /// the same trade at a different price is worth a different amount at the start price
    function _allow(bool filled, uint256 measured, uint256 size, uint256 gapWad) internal {
        uint256 carry = Math.mulDiv(size, gapWad, 1e18);
        spotAllowance += filled && measured > carry ? measured : carry;
    }

    /// @dev The relative gap between the two cores' street prices, WAD
    function _priceGap() internal view returns (uint256) {
        uint256 on = _street(0);
        uint256 off = _street(1);
        return Math.mulDiv(on > off ? on - off : off - on, 1e18, off);
    }

    /// @dev Buys fiat with USDC on both cores, exact-in or exact-out. What the desk-off core's same purchase gave
    /// up is measured when the desk-on core filled: the extra fiat for the same USDC, or the USDC spared for the
    /// same fiat, at the start price
    function buy(uint256 seed, bool exactOut) external {
        _accrue();
        ops++;
        uint256 usd = bound(seed, 1e6, MAX_BUY);
        uint256 target = Math.mulDiv(usd, _street(0), 1e6); // the exact-out fiat, the same on both cores
        uint256 gapBefore = _priceGap();
        uint256[2] memory fiatGot;
        uint256[2] memory usdSpent;
        bool onFilled;
        for (uint256 i = 0; i < 2; i++) {
            uint256 sPre = _street(i);
            uint256 mpPre = _mintPrice(i);
            uint256 supply = w[i].core.currency(w[i].id).ft.totalSupply();
            uint256 fiatBefore = _fiat(i);
            uint256 usdBefore = _usdc(i);
            uint256 parkedBefore = _parked(i);
            bool ok;
            vm.recordLogs();
            if (exactOut) {
                try w[i].router.expand(w[i].id, int256(target), address(w[i].router)) {
                    ok = true;
                } catch {}
            } else {
                try w[i].router.expansion(w[i].id, usd, address(w[i].router)) {
                    ok = true;
                } catch {}
            }
            bool filled = _check(i, sPre, mpPre, supply, ok);
            if (i == 0) {
                onFilled = filled;
                _checkFloor(parkedBefore);
            }
            fiatGot[i] = _fiat(i) - fiatBefore;
            usdSpent[i] = usdBefore - _usdc(i);
        }
        bought += usd;
        uint256 measured;
        if (exactOut) {
            measured = usdSpent[1] > usdSpent[0] ? usdSpent[1] - usdSpent[0] : 0;
        } else {
            measured = fiatGot[0] > fiatGot[1] ? Math.mulDiv(fiatGot[0] - fiatGot[1], 1e6, i_s0) : 0;
        }
        _allow(onFilled, measured, usd, gapBefore);
    }

    /// @dev Sells a share of the fiat the actor holds on both cores, the same amount on each, exact-in or
    /// exact-out. What the desk-off core's same sale gave up is measured when the desk-on core filled
    function sell(uint256 seed, bool exactOut) external {
        _accrue();
        ops++;
        uint256 pct = bound(seed, 1, 100);
        uint256 fiat = Math.mulDiv(_fiat(0) < _fiat(1) ? _fiat(0) : _fiat(1), pct, 100);
        if (fiat == 0) return;
        // a USDC target worth about half the fiat, so the exit does not run past the actor's balance
        uint256 target = Math.mulDiv(fiat, 1e6, _street(0)) / 2;
        if (exactOut && target == 0) return;
        uint256 gapBefore = _priceGap();
        uint256[2] memory usdGot;
        uint256[2] memory fiatSpent;
        bool onFilled;
        for (uint256 i = 0; i < 2; i++) {
            uint256 sPre = _street(i);
            uint256 mpPre = _mintPrice(i);
            uint256 supply = w[i].core.currency(w[i].id).ft.totalSupply();
            uint256 fiatBefore = _fiat(i);
            uint256 usdBefore = _usdc(i);
            bool ok;
            vm.recordLogs();
            if (exactOut) {
                try w[i].router.contract_(w[i].id, int256(target), address(w[i].router)) {
                    ok = true;
                } catch {}
            } else {
                try w[i].router.contraction(w[i].id, fiat, address(w[i].router)) {
                    ok = true;
                } catch {}
            }
            bool filled = _check(i, sPre, mpPre, supply, ok);
            if (i == 0) onFilled = filled;
            usdGot[i] = _usdc(i) - usdBefore;
            fiatSpent[i] = fiatBefore - _fiat(i);
        }
        uint256 measured;
        if (exactOut) {
            measured = fiatSpent[1] > fiatSpent[0] ? Math.mulDiv(fiatSpent[1] - fiatSpent[0], 1e6, i_s0) : 0;
        } else {
            measured = usdGot[0] > usdGot[1] ? usdGot[0] - usdGot[1] : 0;
        }
        _allow(onFilled, measured, Math.mulDiv(fiat, 1e6, i_s0), gapBefore);
    }

    function nextBlock() external {
        _accrue();
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + 2);
    }

    /// @dev Time passes, up to 200 days, and the rate stays fresh
    function warp(uint256 seed) external {
        _accrue();
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + bound(seed, 1, MAX_WARP));
        _accrue();
    }

    /// @dev The Allocator posts, reposts, or switches off the doors of the desk-on core. Each price is zero or a
    /// share of the live street price between one half and three times it
    function post(uint256 seedF, uint256 seedR) external {
        uint256 s = _street(0);
        uint256 pFwd = _price(seedF, s);
        uint256 pRev = _price(seedR, s);
        try w[0].core.setOtcPrices(w[0].id, pFwd, pRev) {} catch {}
    }

    function _price(uint256 seed, uint256 s) internal pure returns (uint256) {
        uint256 pick = seed % 5;
        if (pick == 0) return 0;
        return Math.mulDiv(s, 5_000 + (seed / 5) % 25_001, 10_000); // 50 to 300 percent
    }

    /// @dev The Curator sets the forward floor of the desk-on core, from nothing to 90 percent of the genesis
    /// parked fiat
    function setFloor(uint256 seed) external {
        try w[0].core.setOtcFloors(w[0].id, bound(seed, 0, MAX_FLOOR), 0) {} catch {}
    }

    /// @dev An oracle print up to MAX_PRINT_BPS either way of the start rate, on both cores, which share the
    /// rate source. Moves above the gate's band stand in for a wrong print
    function print(uint256 seed, bool down) external {
        uint256 b = bound(seed, 0, MAX_PRINT_BPS);
        uint256 rate = Math.mulDiv(i_oR0, down ? 10_000 - b : 10_000 + b, 10_000);
        vm.mockCall(i_rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(rate));
    }

    /// @dev A fixed opening script, so every run has driven every rule whatever the seed. Both doors fill, a month
    /// passes, and a push then a sale follow. A fall of the street price is then outwaited, and a sale in the same
    /// block as an earlier one fills over the block's price. A held push is offered to the reverse door. The
    /// forward door fills against a floor, and again with the mint price under the street price
    function prelude() external {
        uint256 s = _street(0);
        w[0].core.setOtcPrices(w[0].id, s / 2, s / 2);
        this.nextBlock();
        this.buy(400e6, false);
        this.nextBlock();
        this.sell(20, false);
        this.nextBlock();
        this.buy(2_000e6, true);
        this.warp(30 days);
        s = _street(0);
        w[0].core.setOtcPrices(w[0].id, s / 2, s / 2);
        this.nextBlock();
        this.sell(50, true);
        this.nextBlock();
        this.sell(30, false);

        // A fall is outwaited until the reverse door is open again; a first sale with the door off lifts the street
        // price inside the band, and a second in the same block fills over the block's price.
        this.nextBlock();
        w[0].core.setOtcPrices(w[0].id, 0, 0);
        this.buy(8_000e6, false);
        this.warp(60 days);
        this.nextBlock();
        this.sell(3, false);
        s = _street(0);
        w[0].core.setOtcPrices(w[0].id, 0, s / 2);
        this.sell(3, false);

        // A push is made and offered to the reverse door at once; the door is shut while the push is young.
        this.nextBlock();
        this.buy(3_000e6, false);
        this.nextBlock();
        s = _street(0);
        w[0].core.setOtcPrices(w[0].id, 0, s / 2);
        this.sell(100, false);

        // The forward door with a floor that binds: a large purchase may not take the parked fiat under it.
        this.nextBlock();
        w[0].core.setOtcFloors(w[0].id, MAX_FLOOR, 0);
        s = _street(0);
        w[0].core.setOtcPrices(w[0].id, s / 2, 0);
        this.buy(MAX_BUY, false);
        w[0].core.setOtcFloors(w[0].id, 0, 0);

        // The forward door with the mint price under the street price: the fill clears at the mint price.
        this.nextBlock();
        this.print(300, true);
        this.buy(500e6, false);
        this.print(0, false);
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract OtcDeskInvariantTest is OtcDeskFixture {
    OtcDeskHandler internal handler;

    function setUp() public override {
        super.setUp(); // the desk-on core, with its currency and funded hub
        VifiGovernance onGovernance = governance;
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
        OtcDeskHandler.World memory on = OtcDeskHandler.World({core: meta, router: router, id: id});

        MetaVifi offCore = _deployGovernedCore(RR_MAX);
        TestSwapper offRouter = new TestSwapper(Addresses.POOL_MANAGER, address(offCore));
        offCore.setVault(lp);
        ViFiFactory offFactory = _deployFactory(offCore);
        offCore.setFactory(address(offFactory));
        _deployKeeper(offCore, offFactory);
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(offCore), GENESIS_FLOAT);
        offCore.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        bytes32 offId = _createCurrency("NGN", PROVISION, GAMMA_20BPS, ALPHA_BPS);
        offCore.pushToHub(offId, HUB);
        OtcDeskHandler.World memory off = OtcDeskHandler.World({core: offCore, router: offRouter, id: offId});

        handler = new OtcDeskHandler(on, off, rateSource, GAMMA_20BPS, _genesisZF(id));
        onGovernance.grantRole(onGovernance.ALLOCATOR_ROLE(), address(handler), 0);
        onGovernance.grantRole(onGovernance.CURATOR_ROLE(), address(handler), 0);
        handler.prelude();
        bytes4[] memory selectors = new bytes4[](7);
        selectors[0] = OtcDeskHandler.buy.selector;
        selectors[1] = OtcDeskHandler.sell.selector;
        selectors[2] = OtcDeskHandler.nextBlock.selector;
        selectors[3] = OtcDeskHandler.warp.selector;
        selectors[4] = OtcDeskHandler.post.selector;
        selectors[5] = OtcDeskHandler.print.selector;
        selectors[6] = OtcDeskHandler.setFloor.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetSender(makeAddr("invariantSender"));
    }

    /// @dev The opening script drove the doors, the floor and the reverse fill over the block's price, so the
    /// campaign never runs without them
    function test_prelude_drivesEveryRule() public view {
        assertGt(handler.forwardFills(), 0, "a forward fill");
        assertGt(handler.reverseFills(), 0, "a reverse fill");
        assertGt(handler.reverseOverBlockFills(), 0, "a reverse fill over the block's price");
    }

    /// @dev One actor, valued at the start price, gains no more with the desk on than with it off beyond three
    /// terms: the saving on forward fills, which the desk serves at the spot price where the core's purchase pays
    /// the pool's price impact; the forward-pump residual; and the held-push time allowance. Zero is the line
    /// when the desk-off result is a loss. A few units cover rounding on each action
    function invariant_otc_actorNeverBeatsDeskOffBeyondTheAllowance() public view {
        int256 on = handler.result(0);
        int256 off = handler.result(1);
        int256 line = off > 0 ? off : int256(0);
        int256 slack = int256(handler.allowance()) + int256(handler.ops() * 10) + 10;
        assertLe(on, line + slack, "the desk added profit over the no-desk result");
    }

    /// @dev Every fill clears on the vault's side and within a band of the price at the call
    function invariant_otc_everyFillClearsOnTheVaultsSide() public view {
        assertFalse(handler.fillOffTheVaultsSide(), "a fill cleared on the wrong side or past a band");
    }

    /// @dev A fill the desk takes whole does not change the fiat supply
    function invariant_otc_aFillDoesNotChangeTheSupply() public view {
        assertFalse(handler.fillChangedSupply(), "a fill changed the supply");
    }

    /// @dev No forward fill takes the parked fiat under the Curator's floor
    function invariant_otc_noForwardFillPastTheFloor() public view {
        assertFalse(handler.forwardPastTheFloor(), "a forward fill took the parked fiat under the floor");
    }

    /// @dev No reverse fill clears while the block's price is more than one fee under the decayed mark
    function invariant_otc_noReverseFillUnderTheMark() public view {
        assertFalse(handler.reverseUnderTheMark(), "a reverse fill cleared under the decayed mark");
    }
}
