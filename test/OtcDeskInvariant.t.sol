// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {Vm} from "@forge-std/Vm.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SignedMath} from "@openzeppelin/contracts/utils/math/SignedMath.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {OtcRawPost} from "test/utils/OtcRawPost.sol";
import {OtcBoundsModel} from "test/utils/OtcBoundsModel.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Errors} from "src/utils/Errors.sol";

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
        MetaVifi metaVifi;
        TestSwapper router;
        bytes32 id;
    }

    /// @dev buy's readings on one core before the purchase, grouped in memory to stay under the stack limit
    struct BuyReads {
        uint256 sPre;
        uint256 mpPre;
        uint256 supply;
        uint256 fiatBefore;
        uint256 usdBefore;
        uint256 parkedBefore;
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
    bool public setterAcceptedPastABound; // the setter took a post the bounds model refuses
    uint256 public realPosts; // posts that went through the setter

    constructor(World memory on, World memory off, address rateSource, uint256 gamma, uint256 genesisZF) {
        w[0] = on;
        w[1] = off;
        i_rateSource = rateSource;
        i_gamma = gamma;
        i_genesisZF = genesisZF;
        i_s0 = _street(0);
        i_oR0 = on.metaVifi.currency(on.id).rateSource.rate(on.id);
        lastTime = vm.getBlockTimestamp();
        for (uint256 i = 0; i < 2; i++) {
            deal(Addresses.USDC, address(w[i].router), START_USDC, true);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Reads                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _pR(uint256 i) internal view returns (uint256) {
        DataTypes.Currency memory c = w[i].metaVifi.currency(w[i].id);
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    function _rho(uint256 i) internal view returns (uint256) {
        DataTypes.Currency memory c = w[i].metaVifi.currency(w[i].id);
        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(w[i].metaVifi.poolManager(), c.vpammKey.toId());
        if (c.ftIsCurrency0) {
            // the reciprocal of the price, from the sqrt price directly, rounded up
            return Math.ceilDiv(Math.mulDiv(1e18 << 96, 1 << 96, sqrtPriceX96, Math.Rounding.Ceil), sqrtPriceX96);
        }
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, 1 << 96);
        return Math.mulDiv(priceX96, 1e18, 1 << 96);
    }

    function _street(uint256 i) internal view returns (uint256) {
        return _pR(i) + _rho(i);
    }

    function _mintPrice(uint256 i) internal view returns (uint256) {
        DataTypes.Currency memory c = w[i].metaVifi.currency(w[i].id);
        uint256 rate = c.rateSource.rate(w[i].id);
        uint256 fr = Math.mulDiv(_pR(i), 1e18, rate);
        return rate + Math.mulDiv(fr, _rho(i), 1e18);
    }

    function _fiat(uint256 i) internal view returns (uint256) {
        return w[i].metaVifi.currency(w[i].id).ft.balanceOf(address(w[i].router));
    }

    function _usdc(uint256 i) internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(w[i].router));
    }

    function _parked(uint256 i) internal view returns (uint256) {
        return w[i].metaVifi.currency(w[i].id).zF;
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
            if (logs[k].emitter != address(w[i].metaVifi) || logs[k].topics.length == 0 || logs[k].topics[0] != topic) {
                continue;
            }
            (uint256 fmr, uint256 amountIn, uint256 filled,,) =
                abi.decode(logs[k].data, (uint256, uint256, uint256, uint256, uint256));
            fills++;
            deskFilled = true;
            if (uint256(logs[k].topics[2]) != 0) {
                uint256 low = mpPre < sPre ? mpPre : sPre;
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
            if (filled == amountIn && w[i].metaVifi.currency(w[i].id).ft.totalSupply() != supplyBefore) {
                fillChangedSupply = true;
            }
        }
    }

    /// @dev A reverse fill needs the block's price within one fee of the mark, decayed by one fee per period
    function _checkMark(uint256 i, uint256 sPre) internal {
        DataTypes.OtcSnapshot memory snap = w[i].metaVifi.otcSnapshot(w[i].id);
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
        uint256 level = Math.mulDiv(w[0].metaVifi.otc(w[0].id).floorZF, i_genesisZF, 1e18);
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
            BuyReads memory pre;
            pre.sPre = _street(i);
            pre.mpPre = _mintPrice(i);
            pre.supply = w[i].metaVifi.currency(w[i].id).ft.totalSupply();
            pre.fiatBefore = _fiat(i);
            pre.usdBefore = _usdc(i);
            pre.parkedBefore = _parked(i);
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
            bool filled = _check(i, pre.sPre, pre.mpPre, pre.supply, ok);
            if (i == 0) {
                onFilled = filled;
                _checkFloor(pre.parkedBefore);
            }
            fiatGot[i] = _fiat(i) - pre.fiatBefore;
            usdSpent[i] = pre.usdBefore - _usdc(i);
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
            uint256 supply = w[i].metaVifi.currency(w[i].id).ft.totalSupply();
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
        MetaVifi metaVifi = w[0].metaVifi;
        bytes32 id = w[0].id;
        if (OtcBoundsModel.allows(metaVifi, id, pFwd, pRev, s)) {
            metaVifi.setOtcPrices(id, pFwd, pRev); // the bounds allow it, so the setter must too: a revert fails the run
            realPosts++;
            return;
        }
        try metaVifi.setOtcPrices(id, pFwd, pRev) {
            setterAcceptedPastABound = true;
        } catch {}
        // Raw post. A price or a capacity the bounds refuse now is a state a valid post reaches later: a print raises
        // the reverse reference, forward fills and convertExcessHeadroom grow the hub, reverse fills grow the parked
        // fiat above the floor, and a post made with the door off leaves its capacity unchecked
        OtcRawPost.post(address(metaVifi), id, pFwd, pRev);
    }

    function _price(uint256 seed, uint256 s) internal pure returns (uint256) {
        uint256 pick = seed % 5;
        if (pick == 0) return 0;
        return Math.mulDiv(s, 5_000 + (seed / 5) % 25_001, 10_000); // 50 to 300 percent
    }

    /// @dev The Curator sets the forward floor of the desk-on core, from nothing to 90 percent of the genesis
    /// parked fiat
    function setFloor(uint256 seed) external {
        uint256 floorZF = bound(seed, 0, MAX_FLOOR);
        DataTypes.Currency memory c = w[0].metaVifi.currency(w[0].id);
        if (
            w[0].metaVifi.otc(w[0].id).pFwd == 0
                || OtcBoundsModel.forwardCapacity(c, floorZF) <= OtcBoundsModel.capOf(c)
        ) {
            w[0].metaVifi.setOtcFloors(w[0].id, floorZF, 0);
            return;
        }
        // Raw floor. A floor the setter refuses under a posted forward price is a state a valid floor reaches later,
        // once reverse fills have grown the parked fiat above it
        OtcRawPost.floors(address(w[0].metaVifi), w[0].id, floorZF);
    }

    /// @dev The Curator and the Allocator fit the desk to the cap: the hub back to a quarter of the provision and the
    /// forward floor to the lowest that leaves a quarter of it to sell, so the next posts can pass the setter
    function fit() external {
        MetaVifi metaVifi = w[0].metaVifi;
        bytes32 id = w[0].id;
        DataTypes.Currency memory c = metaVifi.currency(id);
        uint256 cap = OtcBoundsModel.capOf(c);
        if (c.hU > cap) metaVifi.pullFromHub(id, c.hU - cap);
        uint256 floorZF = OtcBoundsModel.floorAtCap(metaVifi, id);
        if (OtcBoundsModel.forwardCapacity(c, floorZF) <= cap) metaVifi.setOtcFloors(id, floorZF, 0);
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
        // The script posts past the setter, at half the street price and on the fixture's hub: states a valid post
        // reaches after later prints and fills, which the campaign then drives from
        uint256 s = _street(0);
        OtcRawPost.post(address(w[0].metaVifi), w[0].id, s / 2, s / 2);
        this.nextBlock();
        this.buy(400e6, false);
        this.nextBlock();
        this.sell(20, false);
        this.nextBlock();
        this.buy(2_000e6, true);
        this.warp(30 days);
        s = _street(0);
        OtcRawPost.post(address(w[0].metaVifi), w[0].id, s / 2, s / 2);
        this.nextBlock();
        this.sell(50, true);
        this.nextBlock();
        this.sell(30, false);

        // A fall is outwaited until the reverse door is open again; a first sale with the door off lifts the street
        // price inside the band, and a second in the same block fills over the block's price.
        this.nextBlock();
        OtcRawPost.post(address(w[0].metaVifi), w[0].id, 0, 0);
        this.buy(8_000e6, false);
        this.warp(60 days);
        this.nextBlock();
        this.sell(3, false);
        s = _street(0);
        OtcRawPost.post(address(w[0].metaVifi), w[0].id, 0, s / 2);
        this.sell(3, false);

        // A push is made and offered to the reverse door at once; the door is shut while the push is young.
        this.nextBlock();
        this.buy(3_000e6, false);
        this.nextBlock();
        s = _street(0);
        OtcRawPost.post(address(w[0].metaVifi), w[0].id, 0, s / 2);
        this.sell(100, false);

        // The forward door with a floor that binds: a large purchase may not take the parked fiat under it.
        this.nextBlock();
        OtcRawPost.floors(address(w[0].metaVifi), w[0].id, MAX_FLOOR);
        s = _street(0);
        OtcRawPost.post(address(w[0].metaVifi), w[0].id, s / 2, 0);
        this.buy(MAX_BUY, false);
        OtcRawPost.floors(address(w[0].metaVifi), w[0].id, 0);

        // The forward door with the mint price under the street price: the fill clears at the mint price.
        this.nextBlock();
        this.print(300, true);
        this.buy(500e6, false);
        this.print(0, false);

        // The desk is fitted to the cap and both doors are posted through the setter with in-bound prices: a
        // forward price at half the street price and a reverse price at one and a half times it.
        this.nextBlock();
        this.fit();
        this.post(1, 50_001);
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
        OtcDeskHandler.World memory on = OtcDeskHandler.World({metaVifi: meta, router: router, id: id});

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
        OtcDeskHandler.World memory off = OtcDeskHandler.World({metaVifi: offCore, router: offRouter, id: offId});

        handler = new OtcDeskHandler(on, off, rateSource, GAMMA_20BPS, _genesisZF(id));
        onGovernance.grantRole(onGovernance.ALLOCATOR_ROLE(), address(handler), 0);
        onGovernance.grantRole(onGovernance.CURATOR_ROLE(), address(handler), 0);
        handler.prelude();
        bytes4[] memory selectors = new bytes4[](8);
        selectors[7] = OtcDeskHandler.fit.selector;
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
        assertGt(handler.realPosts(), 0, "a post through the setter");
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

    /// @dev The setter refuses every post the bounds refuse: the handler calls it with prices outside them too and
    /// records an acceptance
    function invariant_otc_theSetterRefusesWhatTheBoundsRefuse() public view {
        assertFalse(handler.setterAcceptedPastABound(), "the setter accepted a post the bounds refuse");
    }

    /// @dev No reverse fill clears while the block's price is more than one fee under the decayed mark
    function invariant_otc_noReverseFillUnderTheMark() public view {
        assertFalse(handler.reverseUnderTheMark(), "a reverse fill cleared under the decayed mark");
    }
}

/// @notice One actor, a depositor and a vault-share holder, all against the same desk-on core and a real vault. After
/// every call the desk filled, each currency's desk effect, recomputed from the two stored numbers, sits in the cap's
/// band or between its value before the call and zero. The effect is read with the handler's own reading of the pool
/// and checked against nav() so the two definitions cannot drift apart
/// @dev No call is allowed to revert: every action is bounded to what the core and the vault accept, and a revert is
/// counted and fails the campaign
contract OtcCapHandler is Test {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    MetaVifi internal immutable i_metaVifi;
    VifiUSDC internal immutable i_vault;
    TestSwapper internal immutable i_router;
    bytes32 internal immutable i_id;
    address internal immutable i_rateSource;
    address internal immutable i_holder; // the vault-share holder, who redeems
    uint256 internal immutable i_oR0;

    address internal depositor = makeAddr("capDepositor");

    uint256 internal constant START_USDC = 10_000_000e6;
    uint256 internal constant MAX_BUY = 30_000e6;
    uint256 internal constant MAX_DEPOSIT = 60_000e6;
    uint256 internal constant MAX_EXACT_OUT = 4_000e6;
    uint256 internal constant MAX_WARP = 30 days;
    uint256 internal constant MAX_PRINT_BPS = 300;
    uint256 internal constant WAD_TO_USDC = 1e12;
    uint256 internal constant BPS = 10_000;
    uint256 internal constant DECAY = 7 days;
    int256 internal constant UNITS = 3;
    /// @dev The ruled cap, bps of nav(), written here so a change to the library's constant is seen
    uint256 internal constant CAP_BPS = 5;

    bool public bandBroken;
    bool public navMismatch;
    uint256 public reverts;
    bool public setterAcceptedPastABound; // the setter took a post the bounds model refuses
    uint256 public realPosts; // posts that went through the setter
    uint256 public vaultClosed; // settlements refused because a short epoch is still the settlement epoch
    uint256 public deskFills;
    uint256 public clippedForward;
    uint256 public clippedReverse;
    uint256 public deposits;
    uint256 public strikes;
    uint256 public ops;
    uint256 internal requestedShares;

    constructor(MetaVifi metaVifi, VifiUSDC vault, TestSwapper router, bytes32 id, address rateSource, address holder) {
        i_metaVifi = metaVifi;
        i_vault = vault;
        i_router = router;
        i_id = id;
        i_rateSource = rateSource;
        i_holder = holder;
        i_oR0 = metaVifi.currency(id).rateSource.rate(id);
        deal(Addresses.USDC, address(router), START_USDC, true);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The handler's own reading                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _net() internal view returns (int256 fiat, int256 usdc) {
        bytes32 slot = keccak256(abi.encode(i_id, uint256(OtcLib.OTC_STORAGE_LOCATION) + 1));
        uint256 w = uint256(vm.load(address(i_metaVifi), slot));
        // forge-lint: disable-next-line(unsafe-typecast) , the two halves of the word are the two int128 fields
        fiat = int256(int128(uint128(w)));
        // forge-lint: disable-next-line(unsafe-typecast) , the two halves of the word are the two int128 fields
        usdc = int256(int128(uint128(w >> 128)));
    }

    function _curve(DataTypes.Currency memory c) internal view returns (uint256 xR, uint256 yF, uint256 pooledF) {
        int24 lower = TickMath.minUsableTick(c.vpammKey.tickSpacing);
        int24 upper = TickMath.maxUsableTick(c.vpammKey.tickSpacing);
        PoolId pid = c.vpammKey.toId();
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        (uint160 sqrtP,,,) = pm.getSlot0(pid);
        (uint128 liq,,) = pm.getPositionInfo(pid, address(i_metaVifi), lower, upper, bytes32(0));
        uint256 amt0 = Math.mulDiv(liq, 1 << 96, sqrtP);
        uint256 amt1 = Math.mulDiv(liq, sqrtP, 1 << 96);
        (yF, xR) = c.ftIsCurrency0 ? (amt0, amt1) : (amt1, amt0);
        (uint256 r0, uint256 r1) = LiquidityAmounts.getAmountsForLiquidity(
            sqrtP, TickMath.getSqrtPriceAtTick(lower), TickMath.getSqrtPriceAtTick(upper), liq
        );
        pooledF = c.ftIsCurrency0 ? r0 : r1;
    }

    function _exitV(uint256 circ, uint256 xR, uint256 yF, uint256 pr) internal pure returns (uint256) {
        if (circ == 0) return 0;
        return Math.ceilDiv(ExitMath.optimalR(circ, xR, yF, pr), WAD_TO_USDC) * WAD_TO_USDC;
    }

    /// @dev The effect, USDC 6 dp, and the currency's equity at exit value, WAD
    function _read() internal view returns (int256 effect, uint256 equity) {
        DataTypes.Currency memory c = i_metaVifi.currency(i_id);
        (int256 fiat, int256 usdc) = _net();
        (uint256 xR, uint256 yF, uint256 pooledF) = _curve(c);
        uint256 circ = c.ft.totalSupply() - pooledF - c.zF;
        uint256 pr = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
        uint256 eNow = _exitV(circ, xR, yF, pr);
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        uint256 eBase = _exitV(uint256(int256(circ) - fiat), xR, yF, pr);
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        effect = usdc - (int256(eNow) - int256(eBase)) / int256(WAD_TO_USDC);
        uint256 assets = (c.sU + c.hU + c.qU) * WAD_TO_USDC;
        equity = assets > eNow ? assets - eNow : 0;
    }

    function _street() internal view returns (uint256) {
        DataTypes.Currency memory c = i_metaVifi.currency(i_id);
        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(i_metaVifi.poolManager(), c.vpammKey.toId());
        uint256 rho;
        if (c.ftIsCurrency0) {
            // the reciprocal of the price, from the sqrt price directly, rounded up
            rho = Math.ceilDiv(Math.mulDiv(1e18 << 96, 1 << 96, sqrtPriceX96, Math.Rounding.Ceil), sqrtPriceX96);
        } else {
            rho = Math.mulDiv(Math.mulDiv(sqrtPriceX96, sqrtPriceX96, 1 << 96), 1e18, 1 << 96);
        }
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply()) + rho;
    }

    function _fiat() internal view returns (uint256) {
        return i_metaVifi.currency(i_id).ft.balanceOf(address(i_router));
    }

    /// @dev What the call's recorded logs say about the desk: whether it filled, and whether the fill was smaller
    /// than the request
    function _desk(bool forward) internal returns (bool filled, bool clipped) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 topic = keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)");
        for (uint256 k = 0; k < logs.length; k++) {
            if (logs[k].emitter != address(i_metaVifi) || logs[k].topics.length == 0 || logs[k].topics[0] != topic) {
                continue;
            }
            if ((uint256(logs[k].topics[2]) != 0) != forward) continue;
            (, uint256 amountIn, uint256 done,,) =
                abi.decode(logs[k].data, (uint256, uint256, uint256, uint256, uint256));
            filled = true;
            clipped = done < amountIn;
        }
    }

    /// @dev After a call the desk filled: the effect sits in the band or between its old value and zero, with the
    /// cap taken from nav() before the call
    function _checkBand(int256 d0, int256 cap0) internal {
        (int256 d1,) = _read();
        if (d1 > SignedMath.max(cap0, d0) + UNITS || d1 < SignedMath.min(-cap0, d0) - UNITS) bandBroken = true;
    }

    function _checkNav() internal {
        (, uint256 equity) = _read();
        if (i_metaVifi.aU() * WAD_TO_USDC + equity != i_metaVifi.nav()) navMismatch = true;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Handlers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _before() internal returns (int256 d0, int256 cap0) {
        (d0,) = _read();
        // forge-lint: disable-next-line(unsafe-typecast) , nav is far inside int256
        cap0 = int256(i_metaVifi.nav() / WAD_TO_USDC * CAP_BPS / BPS);
        vm.recordLogs();
    }

    function _after(bool forward, int256 d0, int256 cap0) internal {
        (bool filled, bool clipped) = _desk(forward);
        if (filled) {
            deskFills++;
            if (clipped) {
                if (forward) clippedForward++;
                else clippedReverse++;
            }
            _checkBand(d0, cap0);
        }
        _checkNav();
    }

    function buy(uint256 seed, bool exactOut) external {
        ops++;
        uint256 usd = bound(seed, 1e6, MAX_BUY);
        (int256 d0, int256 cap0) = _before();
        if (exactOut) {
            try i_router.expand(i_id, int256(Math.mulDiv(usd, _street(), 1e6)), address(i_router)) {}
            catch {
                reverts++;
            }
        } else {
            try i_router.expansion(i_id, usd, address(i_router)) {}
            catch {
                reverts++;
            }
        }
        _after(true, d0, cap0);
    }

    function sell(uint256 seed, bool exactOut) external {
        ops++;
        uint256 fiat = Math.mulDiv(_fiat(), bound(seed, 1, 100), 100);
        if (fiat == 0) return;
        (int256 d0, int256 cap0) = _before();
        if (exactOut) {
            // a USDC target worth about half the fiat, so the exit does not run past the actor's balance
            uint256 target = Math.mulDiv(fiat, 1e6, _street()) / 2;
            // and no more than the pool can pay out in one exact-out exit
            if (target > MAX_EXACT_OUT) target = MAX_EXACT_OUT;
            if (target == 0) return;
            try i_router.contract_(i_id, int256(target), address(i_router)) {}
            catch {
                reverts++;
            }
        } else {
            try i_router.contraction(i_id, fiat, address(i_router)) {}
            catch {
                reverts++;
            }
        }
        _after(false, d0, cap0);
    }

    /// @dev A depositor joins the vault
    function deposit(uint256 seed) external {
        ops++;
        uint256 amount = bound(seed, 1_000e6, MAX_DEPOSIT);
        deal(Addresses.USDC, depositor, amount, true);
        vm.startPrank(depositor);
        IERC20(Addresses.USDC).approve(address(i_vault), amount);
        try i_vault.deposit(amount, depositor) {
            deposits++;
        } catch (bytes memory reason) {
            _vaultRefusal(reason);
        }
        vm.stopPrank();
        _checkNav();
    }

    /// @dev The share holder queues a part of its shares and anyone strikes the epoch once it is eligible
    function redeem(uint256 seed) external {
        ops++;
        uint256 shares = Math.mulDiv(i_vault.balanceOf(i_holder), bound(seed, 1, 20), 100);
        if (shares == 0) return;
        vm.startPrank(i_holder);
        try i_vault.requestRedeem(shares, i_holder, i_holder) {}
        catch (bytes memory reason) {
            _vaultRefusal(reason);
            vm.stopPrank();
            return;
        }
        vm.stopPrank();
        requestedShares += shares;
        strike();
    }

    /// @dev Waits for the epoch the request sits in to become eligible and settles every epoch up to it
    function strike() public {
        uint64 epoch = i_vault.openEpochIndex();
        (, uint64 eligible,,,,) = i_vault.epochAt(epoch);
        if (vm.getBlockTimestamp() < eligible) vm.warp(eligible);
        vm.roll(block.number + 1);
        try this.settleThrough(epoch) {
            strikes++;
        } catch (bytes memory reason) {
            _vaultRefusal(reason);
        }
        _checkNav();
    }

    function settleThrough(uint64 epoch) external {
        while (i_vault.settlementEpochIndex() <= epoch) i_vault.fulfillEpoch();
    }

    /// @dev The vault keeps a short epoch as its settlement epoch until the epoch is whole, which is the vault's own
    /// rule and not a failure of the desk. A purchase moves no theta, so it cannot shut the vault's entries: a
    /// pending-termination refusal here would be a failure, and counts like any other revert
    function _vaultRefusal(bytes memory reason) internal {
        bytes4 sel = bytes4(reason);
        if (sel == Errors.Vault__AlreadyFulfilled.selector) {
            vaultClosed++;
        } else {
            reverts++;
        }
    }

    function nextBlock() external {
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + 2);
    }

    function warp(uint256 seed) external {
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + bound(seed, 1, MAX_WARP));
    }

    /// @dev The Allocator posts, reposts or switches off the doors: each price is zero or between half and three
    /// times the live street price
    function post(uint256 seedF, uint256 seedR) external {
        uint256 s = _street();
        uint256 pFwd = _price(seedF, s);
        uint256 pRev = _price(seedR, s);
        if (OtcBoundsModel.allows(i_metaVifi, i_id, pFwd, pRev, s)) {
            try i_metaVifi.setOtcPrices(i_id, pFwd, pRev) {
                realPosts++;
            } catch {
                reverts++; // the bounds allow it, so a refusal is a failure
            }
            return;
        }
        try i_metaVifi.setOtcPrices(i_id, pFwd, pRev) {
            setterAcceptedPastABound = true;
        } catch {}
        // Raw post. A price or a capacity the bounds refuse now is a state a valid post reaches later: a print raises
        // the reverse reference, forward fills and convertExcessHeadroom grow the hub, reverse fills grow the parked
        // fiat above the floor, and a post made with the door off leaves its capacity unchecked
        OtcRawPost.post(address(i_metaVifi), i_id, pFwd, pRev);
    }

    /// @dev The Curator and the Allocator fit the desk to the cap, so the next posts can pass the setter
    function fit() external {
        DataTypes.Currency memory c = i_metaVifi.currency(i_id);
        uint256 cap = OtcBoundsModel.capOf(c);
        if (c.hU > cap) i_metaVifi.pullFromHub(i_id, c.hU - cap);
        uint256 floorZF = OtcBoundsModel.floorAtCap(i_metaVifi, i_id);
        if (OtcBoundsModel.forwardCapacity(c, floorZF) <= cap) i_metaVifi.setOtcFloors(i_id, floorZF, 0);
    }

    function _price(uint256 seed, uint256 s) internal pure returns (uint256) {
        if (seed % 5 == 0) return 0;
        return Math.mulDiv(s, 5_000 + (seed / 5) % 25_001, 10_000);
    }

    /// @dev An oracle print up to MAX_PRINT_BPS either way of the start rate
    function print(uint256 seed, bool down) external {
        uint256 b = bound(seed, 0, MAX_PRINT_BPS);
        uint256 rate = Math.mulDiv(i_oR0, down ? 10_000 - b : 10_000 + b, 10_000);
        vm.mockCall(i_rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(rate));
    }

    /// @dev A fixed opening script, so every run has driven a clipped forward fill, a clipped reverse fill, a
    /// deposit and a strike whatever the seed: the router buys fiat with the desk shut, the reverse mark decays,
    /// the desk opens, the router sells to the reverse door, buys from the forward door, a depositor joins, the
    /// holder redeems, and the router buys again
    function prelude() external {
        // The script posts past the setter, at half the street price and on the fixture's hub: states a valid post
        // reaches after later prints and fills, which the campaign then drives from
        uint256 s = _street();
        OtcRawPost.post(address(i_metaVifi), i_id, 0, 0);
        this.nextBlock();
        this.buy(MAX_BUY, false);
        DataTypes.OtcSnapshot memory sn = i_metaVifi.otcSnapshot(i_id);
        uint256 street = _street();
        if (sn.mark > street) {
            uint256 decay = Math.mulDiv(
                uint256(sn.mark) - street, 1e18 * DECAY, uint256(sn.mark) * i_metaVifi.currency(i_id).gamma
            );
            vm.warp(uint256(sn.markTime) + decay + 1 days);
        }
        this.nextBlock();
        s = _street();
        OtcRawPost.post(address(i_metaVifi), i_id, s / 2, s / 2);
        this.sell(100, false);
        this.nextBlock();
        this.buy(MAX_BUY, false);
        this.nextBlock();
        this.deposit(40_000e6);
        this.nextBlock();
        this.redeem(10);
        this.nextBlock();
        this.buy(MAX_BUY, true);

        // The desk is fitted to the cap and both doors are posted through the setter with in-bound prices
        this.nextBlock();
        this.fit();
        this.post(1, 50_001);
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract OtcCapInvariantTest is ForkFixture {
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant HUB = 25_000e6;
    uint256 internal constant GAMMA_20BPS = 0.002e18;

    OtcCapHandler internal handler;
    MetaVifi internal metaVifi;
    VifiUSDC internal vault;
    bytes32 internal id;

    function setUp() public override {
        super.setUp();
        metaVifi = _deployGovernedCore(RR_MAX);
        TestSwapper router = new TestSwapper(Addresses.POOL_MANAGER, address(metaVifi));
        vault = new VifiUSDC(address(metaVifi), Addresses.USDC, address(governance), 1 days, 2 days);
        metaVifi.setVault(address(vault));
        governance.bindVault(address(vault));
        ERC4626Adapter adapter = new ERC4626Adapter(address(metaVifi), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        metaVifi.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        ViFiFactory factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), GENESIS_FLOAT);
        vault.deposit(GENESIS_FLOAT, lp);
        vm.stopPrank();
        vault.setFees(25, 25, 0, 0);

        address gate = _gateFor("NGN");
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: gate,
                issuer: issuer,
                provision: PROVISION,
                premium: 66650670505745287797,
                buffer: 0.5e18,
                gamma: GAMMA_20BPS,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(1_000)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
        metaVifi.pushToHub(id, HUB);
        vm.mockCall(gate, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));

        handler = new OtcCapHandler(metaVifi, vault, router, id, gate, lp);
        governance.grantRole(governance.ALLOCATOR_ROLE(), address(handler), 0);
        governance.grantRole(governance.CURATOR_ROLE(), address(handler), 0);
        handler.prelude();
        bytes4[] memory selectors = new bytes4[](9);
        selectors[8] = OtcCapHandler.fit.selector;
        selectors[0] = OtcCapHandler.buy.selector;
        selectors[1] = OtcCapHandler.sell.selector;
        selectors[2] = OtcCapHandler.deposit.selector;
        selectors[3] = OtcCapHandler.redeem.selector;
        selectors[4] = OtcCapHandler.nextBlock.selector;
        selectors[5] = OtcCapHandler.warp.selector;
        selectors[6] = OtcCapHandler.post.selector;
        selectors[7] = OtcCapHandler.print.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetSender(makeAddr("capInvariantSender"));
    }

    /// @dev The opening script drove a clipped forward fill, a clipped reverse fill, a deposit and a strike, so the
    /// campaign never runs without them
    function test_cap_isFiveBps() public pure {
        assertEq(OtcLib.NAV_CAP_BPS, 5, "the library's cap is the ruled 5 bps");
    }

    function test_prelude_drivesTheCap() public view {
        assertGt(handler.clippedForward(), 0, "a clipped forward fill");
        assertGt(handler.clippedReverse(), 0, "a clipped reverse fill");
        assertGt(handler.deposits(), 0, "a deposit");
        assertGt(handler.strikes(), 0, "a strike");
        assertGt(handler.realPosts(), 0, "a post through the setter");
        assertEq(handler.reverts(), 0, "no handler call reverted");
    }

    /// @dev After every call the desk filled, the currency's effect is in the band or between its old value and zero
    function invariant_otc_theEffectStaysInTheBand() public view {
        assertFalse(handler.bandBroken(), "a fill left the effect outside the band");
    }

    /// @dev The handler's reading of the exit values agrees with nav() after every action
    function invariant_otc_navRebuildsFromTheBooks() public view {
        assertFalse(handler.navMismatch(), "nav() differs from the rebuild");
    }

    /// @dev The setter refuses every post the bounds refuse
    function invariant_otc_theSetterRefusesWhatTheBoundsRefuse() public view {
        assertFalse(handler.setterAcceptedPastABound(), "the setter accepted a post the bounds refuse");
    }

    /// @dev No handler call reverted: the cap never refuses a caller
    function invariant_otc_noHandlerCallReverts() public view {
        assertEq(handler.reverts(), 0, "a handler call reverted");
    }
}
