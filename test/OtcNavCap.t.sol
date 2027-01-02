// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Vm} from "@forge-std/Vm.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SignedMath} from "@openzeppelin/contracts/utils/math/SignedMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {IVARQCallback} from "src/interfaces/IVARQCallback.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {OtcRawPost} from "test/utils/OtcRawPost.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice The desk's cap on its standing effect on nav(), on the Base fork. The test side recomputes the effect
/// from the two stored numbers with its own reading of the pool, so the library is checked against a second
/// implementation of the same definition, and the definition against nav() itself
/// @dev The effect of a currency's desk fills is the net USDC they booked to the hub less the rise in the exit value
/// of the circulating fiat that the net fiat they sold caused. After a fill, each currency's effect and their sum
/// over the live currencies must sit in the cap's band or between their value before the fill and zero
contract OtcNavCapTest is OtcDeskFixture {
    /// @dev The buy made while the first currency's fiat is borrowed, and the USDC that pays for the whole trip
    uint256 internal constant LOCKED_BUY = 500e6; // 6d
    uint256 internal constant LOCKED_FUNDS = 200_000e6; // 6d
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    uint256 internal constant BPS = 10_000;
    /// @dev The ruled cap, bps of nav(), written here so a change to the library's constant is seen
    uint256 internal constant CAP_BPS = 5;
    uint256 internal constant WAD_TO_USDC = 1e12;
    /// @dev Raw USDC units of slack for the rounding of a fill and of the exit value
    int256 internal constant UNITS = 3;
    /// @dev USDC the holder buys through VARQ before the desk opens, so the router holds fiat to sell
    uint256 internal constant HOLDER_BUY = 30_000e6;
    /// @dev A request far above any fill the cap allows, USDC 6 dp
    uint256 internal constant LARGE = 20_000e6;
    uint256 internal constant FUZZ_STEPS = 6;
    uint256 internal constant ONE_MINUTE = 60;
    /// @dev The number of live currencies the stress test runs with: the most the registry admits
    uint256 internal constant STRESS_CURRENCIES = 8;
    /// @dev The most gas one more live currency may add to a desk fill; it adds about 60,700
    uint256 internal constant GAS_PER_CURRENCY_MAX = 65_000;
    /// @dev The top-edge state: USDC a seller buys its first fiat with, the USDC of the first touch that records
    /// the block's price, and the depth the second currency's pool gets once its genesis fiat is out
    uint256 internal constant SELLER_BUY = 500e6;
    uint256 internal constant FIRST_TOUCH = 1e6;
    uint256 internal constant TOP_EDGE_DEPTH = 1_000_000e6;
    /// @dev The pusher lowers the street price by under this many bps, inside the door's 10 bps band
    uint256 internal constant PUSH_BPS = 9;
    /// @dev The fiat value, in USDC, under which the second currency's genesis circulation counts as removed
    uint256 internal constant GENESIS_DUST = 10e6;
    /// @dev The USDC an exact-out sale asks for: a little under what the seller's whole balance fetches
    uint256 internal constant EXACT_OUT_TARGET = 6_900e6;
    /// @dev The most a seller's payout through the desk and VARQ may fall short of its payout through VARQ alone,
    /// in bps of the second: the door's own price gap, not the clip's
    uint256 internal constant SELLER_SHORTFALL_BPS = 1;
    /// @dev How close the clip must stay to the largest in-band fill, in parts of it per ten thousand
    uint256 internal constant CLIP_TOLERANCE_BPS = 1;
    /// @dev The fiat a holder keeps when it drains a currency, WAD, worth less than one raw USDC unit
    uint256 internal constant DUST_KEPT = 1e12;
    /// @dev The float the vault draws to shrink the cap, USDC 6 dp
    uint256 internal constant CAP_SHRINKING_DRAW = 10_000e6;
    /// @dev A rate near the gate's ceiling, fiat per USD, WAD
    uint256 internal constant HUGE_RATE = 99_000e18;
    /// @dev A genesis provision, and what a holder then buys, far past any real currency's size, USDC 6 dp
    uint256 internal constant HUGE_PROVISION = 10_000_000_000e6;
    uint256 internal constant HUGE_BUY = 5_000_000_000e6;
    /// @dev A rate near 1.35 fiat per USD, WAD
    uint256 internal constant LOW_RATE = 1.35e18;
    /// @dev The fiat kept of the Issuer's, wei, beside the few hundred the ssAMM locks
    uint256 internal constant ISSUER_FIAT_KEPT = 100;
    /// @dev A buy far larger than one raw unit of room allows, USDC 6 dp
    uint256 internal constant SMALL_BUY = 100e6;

    bytes32[] internal live;

    /// @dev One fill's reading: what the desk took and gave, and the currency's effect around it
    struct Fill {
        uint256 requested;
        uint256 filled;
        uint256 fee;
        uint256 moved;
        int256 dBefore;
        int256 dAfter;
        int256 cap;
    }

    function setUp() public override {
        super.setUp();
        live.push(id);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The test's own reading                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The two stored numbers: the net fiat the desk sold, WAD, and the net USDC it booked to the hub, 6 dp
    function _net(bytes32 ccy) internal view returns (int256 fiat, int256 usdc) {
        bytes32 slot = keccak256(abi.encode(ccy, uint256(OtcLib.OTC_STORAGE_LOCATION) + 1));
        uint256 w = uint256(vm.load(address(meta), slot));
        // forge-lint: disable-next-line(unsafe-typecast) , the two halves of the word are the two int128 fields
        fiat = int256(int128(uint128(w)));
        // forge-lint: disable-next-line(unsafe-typecast) , the two halves of the word are the two int128 fields
        usdc = int256(int128(uint128(w >> 128)));
    }

    function _setNet(bytes32 ccy, int256 fiat, int256 usdc) internal {
        bytes32 slot = keccak256(abi.encode(ccy, uint256(OtcLib.OTC_STORAGE_LOCATION) + 1));
        // forge-lint: disable-next-line(unsafe-typecast) , test values are far inside int128
        uint256 w = uint256(uint128(int128(fiat))) | (uint256(uint128(int128(usdc))) << 128);
        vm.store(address(meta), slot, bytes32(w));
    }

    function _curve(DataTypes.Currency memory c) internal view returns (uint256 xR, uint256 yF, uint256 pooledF) {
        (xR, yF) = VpammReads.reserves(c.vpammKey, c.ftIsCurrency0);
        pooledF = yF;
    }

    function _exitV(uint256 circ, uint256 xR, uint256 yF, uint256 pr) internal pure returns (uint256) {
        if (circ == 0) return 0;
        return Math.ceilDiv(ExitMath.optimalR(circ, xR, yF, pr), WAD_TO_USDC) * WAD_TO_USDC;
    }

    /// @dev One currency's equity at exit value, WAD, as nav() adds it
    function _equity(bytes32 ccy) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(ccy);
        (uint256 xR, uint256 yF, uint256 pooledF) = _curve(c);
        uint256 circ = c.ft.totalSupply() - pooledF - c.zF;
        uint256 e = _exitV(circ, xR, yF, _pR(meta, ccy));
        uint256 assets = (c.sU + c.hU + c.qU) * WAD_TO_USDC;
        return assets > e ? assets - e : 0;
    }

    /// @dev One currency's desk effect, USDC 6 dp: the net USDC less the exit value the net fiat added
    function _effect(bytes32 ccy) internal view returns (int256) {
        DataTypes.Currency memory c = meta.currency(ccy);
        (int256 fiat, int256 usdc) = _net(ccy);
        (uint256 xR, uint256 yF, uint256 pooledF) = _curve(c);
        uint256 circ = c.ft.totalSupply() - pooledF - c.zF;
        // forge-lint: disable-next-line(unsafe-typecast) , circ is far inside int256
        if (int256(circ) < fiat) return 0; // undefined: the desk fills nothing, and the test reads zero
        uint256 pr = _pR(meta, ccy);
        uint256 eNow = _exitV(circ, xR, yF, pr);
        // forge-lint: disable-next-line(unsafe-typecast) , circ is far inside int256
        uint256 eBase = _exitV(uint256(int256(circ) - fiat), xR, yF, pr);
        // forge-lint: disable-next-line(unsafe-typecast) , the exit values are far inside int256
        return usdc - (int256(eNow) - int256(eBase)) / int256(WAD_TO_USDC);
    }

    function _sumEffect() internal view returns (int256 total) {
        for (uint256 i = 0; i < live.length; i++) {
            if (!meta.currency(live[i]).terminated) total += _effect(live[i]);
        }
    }

    function _navUsd() internal view returns (uint256) {
        return meta.nav() / WAD_TO_USDC;
    }

    function _cap() internal view returns (int256) {
        // forge-lint: disable-next-line(unsafe-typecast) , nav is far inside int256
        return int256(_navUsd() * CAP_BPS / BPS);
    }

    /// @dev What nav() should read, rebuilt from the books and the test's own exit values, WAD
    function _navRebuilt() internal view returns (uint256 total) {
        total = meta.aU() * WAD_TO_USDC;
        uint256 n = _registryLength();
        for (uint256 i = 0; i < n; i++) {
            bytes32 ccy = meta.currencyIds(i);
            if (!meta.currency(ccy).terminated) total += _equity(ccy);
        }
    }

    function _registryLength() internal view returns (uint256 n) {
        while (true) {
            try meta.currencyIds(n) returns (bytes32) {
                n++;
            } catch {
                return n;
            }
        }
    }

    function _max(int256 a, int256 b) internal pure returns (int256) {
        return SignedMath.max(a, b);
    }

    function _min(int256 a, int256 b) internal pure returns (int256) {
        return SignedMath.min(a, b);
    }

    /// @dev After a fill, each quantity sits in the band or between its old value and zero
    function _assertBand(int256 d0, int256 s0, int256 cap0, string memory what) internal view {
        int256 d1 = _effect(id);
        int256 s1 = _sumEffect();
        assertLe(d1, _max(cap0, d0) + UNITS, string.concat(what, ": the currency's effect, top"));
        assertGe(d1, _min(-cap0, d0) - UNITS, string.concat(what, ": the currency's effect, bottom"));
        assertLe(s1, _max(cap0, s0) + UNITS, string.concat(what, ": the sum, top"));
        assertGe(s1, _min(-cap0, s0) - UNITS, string.concat(what, ": the sum, bottom"));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Actions                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _open(bytes32 ccy) internal {
        uint256 s = _street(ccy);
        OtcRawPost.post(address(meta), ccy, s / 2, s / 2);
    }

    function _shut(bytes32 ccy) internal {
        meta.setOtcPrices(ccy, 0, 0);
    }

    /// @dev The router buys fiat through VARQ with the desk shut, waits out the reverse mark and opens the desk
    function _holderWithFiat(bytes32 ccy, uint256 usdc) internal {
        _shut(ccy);
        _nextBlock();
        _buy(ccy, usdc);
        DataTypes.OtcSnapshot memory sn = meta.otcSnapshot(ccy);
        uint256 street = _street(ccy);
        if (sn.mark > street) {
            uint256 decay =
                Math.mulDiv(uint256(sn.mark) - street, 1e18 * DECAY, uint256(sn.mark) * meta.currency(ccy).gamma);
            vm.warp(uint256(sn.markTime) + decay + 1 days);
        }
        vm.roll(block.number + 1);
        _open(ccy);
    }

    function _buy(bytes32 ccy, uint256 usdc) internal returns (uint256 fiat) {
        fundUSDC(address(router), usdc);
        fiat = router.expansion(ccy, usdc, address(router));
    }

    function _held(bytes32 ccy) internal view returns (uint256) {
        return meta.currency(ccy).ft.balanceOf(address(router));
    }

    /// @dev Parses the desk's fill event out of the recorded logs; zero when the desk did not fill
    function _readFill(bool forward) internal returns (uint256 filled, uint256 moved, uint256 fee) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 topic = keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)");
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic && (logs[i].topics[2] != 0) == forward) {
                (,, filled, moved, fee) = abi.decode(logs[i].data, (uint256, uint256, uint256, uint256, uint256));
            }
        }
    }

    function _fillForward(bytes32 ccy, uint256 usdc) internal returns (Fill memory f) {
        f.requested = usdc;
        f.cap = _cap();
        f.dBefore = _effect(ccy);
        fundUSDC(address(router), usdc);
        vm.recordLogs();
        router.expansion(ccy, usdc, address(router));
        (f.filled, f.moved, f.fee) = _readFill(true);
        f.dAfter = _effect(ccy);
    }

    function _fillReverse(bytes32 ccy, uint256 fiat) internal returns (Fill memory f) {
        f.requested = fiat;
        f.cap = _cap();
        f.dBefore = _effect(ccy);
        vm.recordLogs();
        router.contraction(ccy, fiat, address(router));
        (f.filled, f.moved, f.fee) = _readFill(false);
        f.dAfter = _effect(ccy);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The definition and nav()                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_cap_isFiveBps() public pure {
        assertEq(OtcLib.NAV_CAP_BPS, CAP_BPS, "the library's cap is the ruled 5 bps");
    }

    /// @dev The test's rebuild of nav() agrees with the core to the wei, before and after a desk fill, so the
    /// exit values the effect is built from are the ones nav() uses
    function test_nav_isRebuiltFromTheBooksToTheWei() public {
        assertEq(_navRebuilt(), meta.nav(), "at genesis");
        _open(id);
        _nextBlock();
        Fill memory f = _fillForward(id, 500e6);
        assertGt(f.filled, 0, "not vacuous: the desk filled");
        assertEq(_navRebuilt(), meta.nav(), "after a forward fill");
    }

    /// @dev The effect is what the fill added to nav(), less the fee share the fill booked to the vault
    function test_effect_isTheNavChangeLessTheFeeShare() public {
        _open(id);
        _nextBlock();
        uint256 nav0 = meta.nav();
        uint256 q0 = meta.currency(id).qU;
        Fill memory f = _fillForward(id, 500e6);
        assertGt(f.filled, 0, "not vacuous: the desk filled");
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        int256 navChange = (int256(meta.nav()) - int256(nav0)) / int256(WAD_TO_USDC);
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        int256 feeShare = int256(meta.currency(id).qU) - int256(q0);
        assertGt(feeShare, 0, "not vacuous: the vault booked a fee share");
        assertApproxEqAbs(f.dAfter, navChange - feeShare, uint256(UNITS), "the effect is the nav change without fees");
        assertEq(f.dBefore, 0, "a fresh desk starts at zero");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The clip, one door                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A request far past the cap fills up to the cap and the rest is minted through VARQ in the same call
    function test_forward_clipsAtTheCapAndTheRestRunsThroughVarq() public {
        _open(id);
        _nextBlock();
        uint256 rho0 = _rho(meta, id);
        uint256 supply0 = meta.currency(id).ft.totalSupply();
        Fill memory f = _fillForward(id, LARGE);
        assertGt(f.filled, 0, "the desk filled");
        assertLt(f.filled, LARGE, "and the cap clipped it");
        assertLe(f.dAfter, f.cap, "the effect is inside the cap");
        assertGe(f.dAfter, f.cap - UNITS * 10, "and the fill used the room");
        assertNotEq(_rho(meta, id), rho0, "the rest went through VARQ");
        assertGt(meta.currency(id).ft.totalSupply(), supply0, "which minted");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(router)), 0, "the whole input was taken");
    }

    function test_reverse_clipsAtTheCapAndTheRestRunsThroughVarq() public {
        _holderWithFiat(id, HOLDER_BUY);
        _nextBlock();
        uint256 sell = _held(id);
        uint256 rho0 = _rho(meta, id);
        Fill memory f = _fillReverse(id, sell);
        assertGt(f.filled, 0, "the desk filled");
        assertLt(f.filled, sell, "and the cap clipped it");
        assertGe(f.dAfter, -f.cap - UNITS, "the effect is inside the cap");
        assertLe(f.dAfter, -f.cap + UNITS * 10, "and the fill used the room");
        assertNotEq(_rho(meta, id), rho0, "the rest went through the exit");
        assertEq(_held(id), 0, "the whole input was taken");
    }

    /// @dev The clip is the largest fill that keeps the effect at or under the top of the band: a test-side
    /// bisection on the booking arithmetic finds the same size, within a few units
    function test_forward_clipIsTheLargestFill() public {
        _open(id);
        _nextBlock();
        int256 hi = _max(_cap(), _effect(id));
        uint256 want = _bisectForward(id, hi, LARGE);
        Fill memory f = _fillForward(id, LARGE);
        assertLe(f.filled, want, "the clip never rounds up");
        assertGe(f.filled + 100, want, "and stops within a hundred raw units of the largest fill");
        emit log_named_uint("forward: raw USDC units under the largest fill", want - f.filled);
    }

    function test_reverse_clipIsTheLargestFill() public {
        _holderWithFiat(id, HOLDER_BUY);
        _nextBlock();
        int256 lo = _min(-_cap(), _effect(id));
        uint256 sell = _held(id);
        uint256 want = _bisectReverse(id, lo, sell);
        Fill memory f = _fillReverse(id, sell);
        assertLe(f.filled, want, "the clip never rounds up");
        assertLe(f.dAfter - lo, 5, "and leaves at most five raw units of room");
        emit log_named_int("reverse: raw USDC units of effect left above the bottom", f.dAfter - lo);
        emit log_named_uint("reverse: fiat wei under the largest fill", want - f.filled);
    }

    /// @dev The test-side effect after a forward fill of `usdc` at the clearing price the desk will use
    function _afterForward(bytes32 ccy, uint256 usdc) internal view returns (int256) {
        DataTypes.Currency memory c = meta.currency(ccy);
        (int256 fiat, int256 usdcNet) = _net(ccy);
        (uint256 xR, uint256 yF, uint256 pooledF) = _curve(c);
        uint256 circ = c.ft.totalSupply() - pooledF - c.zF;
        uint256 pr = _pR(meta, ccy);
        uint256 net = usdc - Math.mulDiv(usdc, c.gamma, 1e18, Math.Rounding.Ceil);
        uint256 ft = Math.mulDiv(net * WAD_TO_USDC, _forwardClearing(ccy), 1e18);
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        uint256 eBase = _exitV(uint256(int256(circ) - fiat), xR, yF, pr);
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        return usdcNet + int256(net) - (int256(_exitV(circ + ft, xR, yF, pr)) - int256(eBase)) / int256(WAD_TO_USDC);
    }

    function _bisectForward(bytes32 ccy, int256 hi, uint256 top) internal view returns (uint256 lo) {
        uint256 up = top;
        while (up - lo > 1) {
            uint256 mid = (lo + up) / 2;
            if (_afterForward(ccy, mid) <= hi) lo = mid;
            else up = mid;
        }
    }

    /// @dev The test-side effect after a reverse fill of `fiat` at the live street price
    function _afterReverse(bytes32 ccy, uint256 fiat) internal view returns (int256) {
        return _afterReverseAt(ccy, fiat, _street(ccy));
    }

    /// @dev The test-side effect after a reverse fill of `fiat` at the clearing price `price`
    function _afterReverseAt(bytes32 ccy, uint256 fiat, uint256 price) internal view returns (int256) {
        int256 fiatNet;
        int256 usdcNet;
        uint256 xR;
        uint256 yF;
        uint256 circ;
        {
            DataTypes.Currency memory c = meta.currency(ccy);
            (fiatNet, usdcNet) = _net(ccy);
            uint256 pooledF;
            (xR, yF, pooledF) = _curve(c);
            circ = c.ft.totalSupply() - pooledF - c.zF;
        }
        uint256 pr = _pR(meta, ccy);
        uint256 gross = Math.mulDiv(fiat, 1e18, price) / WAD_TO_USDC;
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        uint256 eBase = _exitV(uint256(int256(circ) - fiatNet), xR, yF, pr);
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        return usdcNet - int256(gross) - (int256(_exitV(circ - fiat, xR, yF, pr)) - int256(eBase)) / int256(WAD_TO_USDC);
    }

    function _bisectReverse(bytes32 ccy, int256 lo, uint256 top) internal view returns (uint256 best) {
        uint256 up = top;
        while (up - best > 1) {
            uint256 mid = (best + up) / 2;
            if (_afterReverse(ccy, mid) >= lo) best = mid;
            else up = mid;
        }
    }

    /// @dev A request under the room is filled whole and leaves the effect where the test-side model puts it
    function test_forward_aSmallFillIsWholeAndMatchesTheModel() public {
        _open(id);
        _nextBlock();
        uint256 want = 200e6;
        int256 model = _afterForward(id, want);
        Fill memory f = _fillForward(id, want);
        assertEq(f.filled, want, "the desk filled the whole request");
        assertEq(f.dAfter, model, "the effect is the model's, to the unit");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The signed band: the swing                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A holder's reverse sale takes the effect to the bottom of the band, and a forward buy in the next
    /// block takes it to the top: nav() moves by twice the cap between the two, and no further
    function test_swing_theEffectTravelsTheWholeBandAndNoFurther() public {
        _holderWithFiat(id, HOLDER_BUY);
        _nextBlock();
        uint256 nav0 = meta.nav();
        Fill memory down = _fillReverse(id, _held(id));
        assertLe(down.dAfter, -down.cap + UNITS * 10, "the sale took the effect to the bottom");
        _nextBlock();
        Fill memory up = _fillForward(id, LARGE);
        assertGe(up.dAfter, up.cap - UNITS * 10, "the buy took it to the top");
        assertLe(up.dAfter, up.cap, "and not past it");
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        int256 travel = up.dAfter - down.dAfter;
        assertLe(travel, up.cap + down.cap + UNITS, "the effect travelled at most twice the cap");
        assertGe(travel, up.cap + down.cap - UNITS * 20, "and that is the whole width of the band");
        assertGt(meta.nav(), nav0 - 1, "nav() ends above its start by the fees and the VARQ legs");
    }

    /// @dev Fills in a block at the same price: a forward fill and the reverse fill of its fiat leave the effect
    /// at the spread between the two clearing prices, not at the fee
    function test_roundTrip_leavesOnlyThePriceSpread() public {
        _open(id);
        _nextBlock();
        Fill memory a = _fillForward(id, 400e6);
        assertEq(a.filled, 400e6, "the buy was whole");
        _nextBlock();
        uint256 fiat = _held(id);
        Fill memory b = _fillReverse(id, fiat);
        assertEq(b.filled, fiat, "the sale was whole");
        // A forward fill clears at the lower of the street and mint prices and a reverse fill at the higher of
        // the block and live street prices. With both equal, only the fee round trip remains in the books
        assertLe(SignedMath.abs(b.dAfter), 400e6 * 2 * meta.currency(id).gamma / 1e18, "inside two fees");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The bound, fuzzed                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Over any sequence of forward and reverse requests of any size, in any order, every fill leaves the
    /// currency's effect and the sum in the band or between their old value and zero
    /// @dev Unoptimized, 1,000 runs took 24.4 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_theBandHoldsOverAnySequence(uint256 seed) public {
        _holderWithFiat(id, HOLDER_BUY);
        uint256 sizes = seed;
        for (uint256 i = 0; i < FUZZ_STEPS; i++) {
            _nextBlock();
            uint256 pick = uint256(keccak256(abi.encode(sizes, i)));
            int256 d0 = _effect(id);
            int256 s0 = _sumEffect();
            int256 cap0 = _cap();
            bool forward = pick % 2 == 0 || _held(id) == 0;
            if (forward) {
                _fillForward(id, bound(pick >> 8, 1e6, LARGE));
            } else {
                _fillReverse(id, bound(pick >> 8, 1e18, _held(id)));
            }
            _assertBand(d0, s0, cap0, forward ? "forward" : "reverse");
        }
    }

    /// @dev The same bound with two live currencies, over any sequence of forward and reverse requests of any size on
    /// either one: after every fill each currency's effect, and their sum, sit in the band or between their old value
    /// and zero
    /// @dev Each run opens a second currency on the fork and makes six fills: 256 runs took 21 seconds, so the run
    /// count is capped per profile
    /// forge-config: default.fuzz.runs = 32
    /// forge-config: pr.fuzz.runs = 1000
    /// forge-config: ci.fuzz.runs = 1000
    /// forge-config: nightly.fuzz.runs = 5000
    function test_fuzz_theBandHoldsPerCurrencyAndSummedOverTwoCurrencies(uint256 seed) public {
        bytes32 id2 = _second();
        _holderWithFiat(id, HOLDER_BUY);
        _holderWithFiat(id2, HOLDER_BUY);
        for (uint256 i = 0; i < FUZZ_STEPS; i++) {
            _nextBlock();
            uint256 pick = uint256(keccak256(abi.encode(seed, i)));
            bytes32 ccy = pick % 2 == 0 ? id : id2;
            int256[2] memory before_ = [_effect(id), _effect(id2)];
            int256 s0 = _sumEffect();
            int256 cap0 = _cap();
            bool forward = (pick >> 1) % 2 == 0 || _held(ccy) == 0;
            if (forward) {
                _fillForward(ccy, bound(pick >> 8, 1e6, LARGE));
            } else {
                _fillReverse(ccy, bound(pick >> 8, 1e18, _held(ccy)));
            }
            for (uint256 k = 0; k < live.length; k++) {
                int256 e1 = _effect(live[k]);
                assertLe(e1, _max(cap0, before_[k]) + UNITS, "a currency's effect, top");
                assertGe(e1, _min(-cap0, before_[k]) - UNITS, "a currency's effect, bottom");
            }
            assertLe(_sumEffect(), _max(cap0, s0) + UNITS, "the sum, top");
            assertGe(_sumEffect(), _min(-cap0, s0) - UNITS, "the sum, bottom");
        }
    }

    /// @dev A fill that moves the effect toward zero is never clipped: after the effect sits at the top, a reverse
    /// fill of any size up to the room below it is whole
    function test_reducingFill_isNeverClipped() public {
        _open(id);
        _nextBlock();
        // sized to the room, so the desk fills it whole and no VARQ leg moves the street price under the reverse door
        _fillForward(id, _bisectForward(id, _max(_cap(), _effect(id)), LARGE));
        assertGt(_effect(id), 0, "not vacuous: the effect is positive");
        _nextBlock();
        uint256 fiat = _held(id) / 20;
        Fill memory f = _fillReverse(id, fiat);
        assertEq(f.filled, fiat, "a reverse fill that reduces the effect is whole");
        assertLt(f.dAfter, f.dBefore, "and it did reduce it");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                A drifted effect, fail closed               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The effect follows the curve and the protocol rate between fills, so it can sit past the cap with no
    /// fill. A same-direction fill then gets none of the room, and a fill back toward zero is whole. The test
    /// writes the stored USDC to put the effect there
    function test_drift_pastTheCapASameDirectionFillGetsNothing() public {
        _open(id);
        _nextBlock();
        // forge-lint: disable-next-line(unsafe-typecast) , the cap is a small positive number
        _setNet(id, 0, 3 * _cap());
        int256 d0 = _effect(id);
        assertGt(d0, _cap(), "not vacuous: the effect is past the cap");
        Fill memory f = _fillForward(id, 200e6);
        assertEq(f.filled, 0, "a forward fill gets no room");
        assertEq(f.dAfter, d0, "and leaves the effect alone");
        assertGt(_held(id), 0, "the request still ran through VARQ");
    }

    function test_drift_pastTheCapAFillBackTowardZeroIsNotRefused() public {
        _holderWithFiat(id, HOLDER_BUY);
        _nextBlock();
        // forge-lint: disable-next-line(unsafe-typecast) , the cap is a small positive number
        _setNet(id, 0, 3 * _cap());
        int256 d0 = _effect(id);
        uint256 fiat = _held(id) / 100;
        Fill memory f = _fillReverse(id, fiat);
        assertGt(f.filled, 0, "the desk filled");
        assertLt(f.dAfter, d0, "and moved the effect toward zero");
    }

    /// @dev A circulating supply below the net fiat the desk sold leaves the effect undefined: the desk fills
    /// neither way, nothing reverts, and VARQ serves the whole request. The test writes the stored fiat to put
    /// the core there
    function test_undefined_theDeskFailsClosedBothWays() public {
        _holderWithFiat(id, HOLDER_BUY);
        _nextBlock();
        _makeUndefined(id);
        (int256 fiatBuy, int256 usdcBuy) = _net(id);

        uint256 held0 = _held(id);
        Fill memory buy = _fillForward(id, 500e6);
        assertEq(buy.filled, 0, "no forward fill");
        assertGt(_held(id), held0, "the buy still reached VARQ");
        (int256 fiatAfterBuy, int256 usdcAfterBuy) = _net(id);
        assertEq(fiatAfterBuy, fiatBuy, "the buy left the stored fiat alone");
        assertEq(usdcAfterBuy, usdcBuy, "and the stored USDC");
        _nextBlock();
        // the VARQ mint put fiat into circulation, so the effect is defined again until the net is reset
        _makeUndefined(id);
        (int256 fiatSell, int256 usdcSell) = _net(id);
        Fill memory sell = _fillReverse(id, _held(id) / 2);
        assertEq(sell.filled, 0, "no reverse fill");
        (int256 fiatAfter, int256 usdcAfter) = _net(id);
        assertEq(fiatAfter, fiatSell, "the sale left the stored fiat alone");
        assertEq(usdcAfter, usdcSell, "and the stored USDC");
    }

    /// @dev A later currency in the registry with no defined effect shuts the earlier currency's desk both ways, even
    /// when a reverse fill toward zero would have room
    function test_undefined_aLaterCurrencyShutsThisDesk() public {
        bytes32 id2 = _second();
        assertEq(meta.currencyIds(0), id, "the filling currency is read first");
        assertEq(meta.currencyIds(1), id2, "the undefined one second");
        _holderWithFiat(id, HOLDER_BUY);
        _nextBlock();
        // a whole forward fill gives the first currency a positive effect, so a reverse fill toward zero has room
        Fill memory first = _fillForward(id, 200e6);
        assertEq(first.filled, 200e6, "not vacuous: the desk filled while every effect was defined");
        _nextBlock();
        _makeUndefined(id2);
        uint256 fiat = _held(id) / 50;

        uint256 snap = vm.snapshotState();
        _setNet(id2, 0, 0);
        Fill memory control = _fillReverse(id, fiat);
        assertGt(control.filled, 0, "control: the same sale fills when every effect is defined");
        vm.revertToState(snap);

        Fill memory sell = _fillReverse(id, fiat);
        assertEq(sell.filled, 0, "no reverse fill while another currency is undefined");
        _nextBlock();
        Fill memory buy = _fillForward(id, 200e6);
        assertEq(buy.filled, 0, "no forward fill while another currency is undefined");
    }

    /// @dev The per-fill read loops over every registered currency. With STRESS_CURRENCIES live currencies a desk
    /// fill still works and each further currency adds no more than GAS_PER_CURRENCY_MAX gas
    function test_stress_aFillReadsEveryLiveCurrencyAtTheTestedMaximum() public {
        _open(id);
        _nextBlock();
        // the first fill writes the stored pair for the first time, which costs more than any later fill
        _deskFillGas(200e6);
        _addNumbered(2);
        _nextBlock();
        (uint256 gasTwo,) = _deskFillGas(200e6);
        emit log_named_uint("GAS|desk fill, 2 live currencies", gasTwo);
        uint256 gasMax;
        for (uint256 n = 3; n <= STRESS_CURRENCIES; n++) {
            _addNumbered(n);
            _nextBlock();
            gasMax = _stressFill(n, gasTwo);
        }
        emit log_named_uint("GAS|desk fill, STRESS_CURRENCIES live currencies", gasMax);
        assertEq(_registryLength(), STRESS_CURRENCIES, "the registry holds the tested number of currencies");
    }

    /// @dev Registers one more live currency with a funded hub and a fresh rate
    function _addNumbered(uint256 n) internal {
        string memory name = string.concat("STR", vm.toString(n));
        rateSource = _gateFor(name);
        _fillFloat(GENESIS_FLOAT);
        bytes32 extra = _createCurrency(name, PROVISION, GAMMA_20BPS, ALPHA_BPS);
        meta.pushToHub(extra, HUB);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
    }

    /// @dev A desk fill with n live currencies: it fills, and the gas is within the per-currency bound
    function _stressFill(uint256 n, uint256 gasTwo) internal returns (uint256 gasN) {
        uint256 filled;
        (gasN, filled) = _deskFillGas(200e6);
        _logGas(n, gasN);
        assertGt(filled, 0, "the desk fills with this many live currencies");
        assertLe(gasN, gasTwo + (n - 2) * GAS_PER_CURRENCY_MAX, "each live currency adds a bounded read");
    }

    function _logGas(uint256 n, uint256 gasUsed) internal {
        emit log_named_uint("GAS|live currencies", n);
        emit log_named_uint("GAS|desk fill gas", gasUsed);
    }

    /// @dev One desk-only forward fill of the first currency through the router: the gas of the call and the USDC
    /// the desk filled
    function _deskFillGas(uint256 usdc) internal returns (uint256 gasUsed, uint256 filled) {
        fundUSDC(address(router), usdc);
        vm.recordLogs();
        router.expansion(id, usdc, address(router));
        gasUsed = vm.lastCallGas().gasTotalUsed;
        (filled,,) = _readFill(true);
    }

    /// @dev Writes the stored fiat one wei above the circulating fiat, the state a currency reaches when the fiat its
    /// desk sold has left through ordinary exits and more with it
    function _makeUndefined(bytes32 ccy) internal {
        DataTypes.Currency memory c = meta.currency(ccy);
        (,, uint256 pooledF) = _curve(c);
        uint256 circ = c.ft.totalSupply() - pooledF - c.zF;
        // forge-lint: disable-next-line(unsafe-typecast) , the supply is far inside int256
        _setNet(ccy, int256(circ) + 1, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Several currencies                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _second() internal returns (bytes32 id2) {
        rateSource = _gateFor("NGNB");
        _fillFloat(GENESIS_FLOAT);
        id2 = _createCurrency("NGNB", PROVISION, GAMMA_20BPS, ALPHA_BPS);
        meta.pushToHub(id2, HUB);
        live.push(id2);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
        _open(id2);
        _nextBlock();
    }

    /// @dev One currency at the top of the band leaves the second none of the sum's room: a forward fill there
    /// gets nothing, while a fill that lowers the sum is not refused
    function test_twoCurrencies_theSumBoundsAForwardFillInTheSecond() public {
        bytes32 id2 = _second();
        _open(id);
        Fill memory a = _fillForward(id, LARGE);
        assertGe(a.dAfter, a.cap - UNITS * 10, "the first currency is at the top");
        _nextBlock();
        int256 sum0 = _sumEffect();
        Fill memory b = _fillForward(id2, LARGE);
        // The first fill raised nav(), and with it the cap, by a little; that is all the room the sum leaves
        assertLt(b.filled, LARGE / 100, "the sum leaves the second currency almost no forward room");
        assertLe(_sumEffect(), b.cap + UNITS, "the sum stays inside the cap");
        assertGe(_sumEffect(), sum0, "and a forward fill did not lower it");
    }

    function test_twoCurrencies_aReverseFillInTheSecondIsWholeRoomDownToTheBottom() public {
        bytes32 id2 = _second();
        _open(id);
        _fillForward(id, LARGE);
        _nextBlock();
        // the router buys the second currency's fiat through VARQ with its door shut, then sells it to the desk
        _shut(id2);
        _buy(id2, 5_000e6);
        DataTypes.OtcSnapshot memory sn = meta.otcSnapshot(id2);
        uint256 street = _street(id2);
        if (sn.mark > street) {
            vm.warp(
                uint256(sn.markTime)
                    + Math.mulDiv(uint256(sn.mark) - street, 1e18 * DECAY, uint256(sn.mark) * meta.currency(id2).gamma)
                    + 1 days
            );
        }
        vm.roll(block.number + 1);
        _open(id2);
        int256 sum0 = _sumEffect();
        Fill memory f = _fillReverse(id2, meta.currency(id2).ft.balanceOf(address(router)) / 4);
        assertGt(f.filled, 0, "the second currency's reverse fill filled");
        assertLt(_sumEffect(), sum0, "and lowered the sum");
    }

    /// @dev A terminated currency leaves nav() and the sum, whatever its stored effect, so it takes none of the
    /// room the live currencies share
    function test_terminated_aClosedCurrencyLeavesTheSum() public {
        bytes32 id2 = _second();
        _open(id);
        Fill memory a = _fillForward(id, LARGE);
        assertGt(a.dAfter, 0, "not vacuous: the first currency has a standing effect");
        (int256 fiatBefore, int256 usdcBefore) = _net(id);
        meta.cosignTermination(id);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated, "the first currency closed");
        (int256 fiatAfter, int256 usdcAfter) = _net(id);
        assertEq(fiatAfter, fiatBefore, "the stored fiat is not touched by the closing");
        assertEq(usdcAfter, usdcBefore, "nor the stored USDC");

        _nextBlock();
        Fill memory b = _fillForward(id2, LARGE);
        assertGt(b.filled, 0, "the second currency has its room: the closed one is not in the sum");
        assertLe(b.dAfter, b.cap, "inside its own cap");
        assertEq(_navRebuilt(), meta.nav(), "and nav() still rebuilds without the closed currency");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             A forward buy of a drained currency            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The first currency's holders leave until the fiat in circulation is worth less than one raw USDC unit,
    /// which its exit value rounds up to. A second currency then takes the whole sum's room, and the vault draws a
    /// little float, so the cap shrinks under that currency's effect and the first has no room at all
    function _drainedWithNoRoom() internal returns (bytes32 id2) {
        _drain(id, DUST_KEPT);
        id2 = _second();
        _fillForward(id2, LARGE);
        vm.prank(lp);
        meta.drawFloat(CAP_SHRINKING_DRAW);
        _nextBlock();
        assertGt(_effect(id2), _cap(), "the second currency's effect is past the cap");
        assertLt(_circulationUsd(id), 1, "the first currency's circulation is dust");
        _open(id);
    }

    /// @dev The Issuer leaves the pool and a holder sells all of the Issuer's fiat but `kept` wei back
    function _drain(bytes32 ccy, uint256 kept) internal {
        DataTypes.Currency memory c = meta.currency(ccy);
        _exitGenesisBook(meta, ccy);
        uint256 held = c.ft.balanceOf(issuer);
        TestSwapper holder = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        vm.prank(issuer);
        c.ft.transfer(address(holder), held);
        holder.contraction(ccy, held - kept, address(holder));
    }

    /// @dev Buys the drained currency with its forward door open and checks that the desk takes none of the buy
    function _assertTheDeskStaysOut() internal {
        (int256 fiat0, int256 usdc0) = _net(id);
        uint256 held0 = _held(id);
        Fill memory f = _fillForward(id, LARGE);
        assertEq(f.filled, 0, "the desk fills nothing");
        (int256 fiat1, int256 usdc1) = _net(id);
        assertEq(fiat1, fiat0, "the desk sold no fiat");
        assertEq(usdc1, usdc0, "and booked no USDC");
        assertGt(_held(id), held0, "the buy is served through VARQ");
    }

    /// @dev The same buy while the currency has room, to show the door is open and the desk would fill
    function _assertTheDeskFillsWithRoom() internal {
        uint256 checkpoint = vm.snapshotState();
        vm.prank(lp);
        IERC20(Addresses.USDC).approve(address(meta), CAP_SHRINKING_DRAW);
        vm.prank(lp);
        meta.putFloat(CAP_SHRINKING_DRAW);
        _fillFloat(TOP_EDGE_DEPTH);
        Fill memory f = _fillForward(id, LARGE);
        assertGt(f.filled, 0, "not vacuous: with room the desk fills this buy");
        vm.revertToState(checkpoint);
    }

    /// @dev With the oracle at the protocol rate the forward price is the live street price, and the quadratic for
    /// the band's edge has no real root: the desk takes nothing, and the buy does not revert
    function test_forward_aDrainedCurrencyWithNoRoomAndNoRootIsServedByVarq() public {
        _drainedWithNoRoom();
        assertGt(_forwardPrice(id), _pR(meta, id), "the price is over the protocol rate");
        _assertTheDeskFillsWithRoom();
        _assertTheDeskStaysOut();
    }

    /// @dev With the oracle a tenth under the protocol rate the mint price, and so the forward price, is under the
    /// protocol rate, and the root's other form does not apply: the desk takes nothing, and the buy does not revert
    function test_forward_aDrainedCurrencyWithNoRoomPricedUnderTheProtocolRateIsServedByVarq() public {
        _drainedWithNoRoom();
        _mockOracleRate(address(oracleGate), id, _pR(meta, id) * 9 / 10);
        assertLt(_forwardPrice(id), _pR(meta, id), "the price is under the protocol rate");
        _assertTheDeskFillsWithRoom();
        _assertTheDeskStaysOut();
    }

    /// @dev Around the two states above: any oracle from a tenth under the protocol rate up to it, and any buy. The
    /// desk never passes the room, which is none
    /// forge-config: default.fuzz.runs = 8
    /// forge-config: pr.fuzz.runs = 128
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 2000
    function test_fuzz_forward_aDrainedCurrencyWithNoRoomNeverPassesIt(uint256 rateBps, uint256 usdc) public {
        rateBps = bound(rateBps, 9_000, BPS);
        usdc = bound(usdc, 1, LARGE);
        _drainedWithNoRoom();
        _mockOracleRate(address(oracleGate), id, _pR(meta, id) * rateBps / BPS);
        Fill memory f = _fillForward(id, usdc);
        assertLe(f.dAfter, 0, "no room, and none taken");
    }

    /// @dev The price a forward fill clears at in a new block: the lower of the street and mint prices
    function _forwardPrice(bytes32 ccy) internal view returns (uint256) {
        return Math.min(_street(ccy), _mintPrice(ccy));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             A first answer past the band's edge            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A currency near 1.35 per dollar with a premium of 5 bps, drained to 600 wei of fiat, and one raw USDC
    /// unit of room left to it by the others
    function _drainedWithOneUnitOfRoom() internal returns (bytes32 low) {
        low = _currencyAt("LOW", LOW_RATE, LOW_RATE / 2_000, PROVISION);
        _drain(low, ISSUER_FIAT_KEPT);
        bytes32 id2 = _second();
        _fillForward(id2, LARGE);
        _nextBlock();
        _setCapTo(_sumEffect() + 1);
        _nextBlock();
        assertEq(_cap() - _sumEffect(), 1, "one raw unit of room");
        _open(low);
    }

    /// @dev The band's edge is solved in wei and the exit value is booked in whole raw units, so the solver's first
    /// fill is measured again and cut when it lands past the edge. With the oracle a few wei under the protocol rate
    /// the first fill measures past one raw unit of room; the desk still fills the part the cut leaves
    function test_forward_aFirstFillPastTheRoomIsCutBackIntoIt() public {
        bytes32 low = _drainedWithOneUnitOfRoom();

        uint256 checkpoint = vm.snapshotState();
        uint256[3] memory under = [uint256(1), 10, 30];
        for (uint256 i = 0; i < under.length; i++) {
            _mockOracleRate(address(oracleGate), low, _pR(meta, low) - under[i]);
            assertGt(_afterForward(low, SMALL_BUY), 1, "not vacuous: the whole buy does not fit in the room");
            Fill memory f = _fillForward(low, SMALL_BUY);
            assertGt(f.filled, 0, "the desk fills a part");
            assertLt(f.filled, SMALL_BUY, "not all of it");
            assertLe(f.dAfter, 1, "and stays inside the room");
            vm.revertToState(checkpoint);
        }
    }

    /// @dev Around that state: any oracle up to 1,000 wei under the protocol rate and any buy up to 1,000 USDC. The
    /// buy never reverts and never passes the room. Each case creates two currencies, so the run counts are capped
    /// forge-config: default.fuzz.runs = 8
    /// forge-config: pr.fuzz.runs = 128
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 2000
    function test_fuzz_forward_aRoomOfOneUnitIsNeverPassed(uint256 under, uint256 usdc) public {
        under = bound(under, 1, 1_000);
        usdc = bound(usdc, 1, 10 * SMALL_BUY);
        bytes32 low = _drainedWithOneUnitOfRoom();
        _mockOracleRate(address(oracleGate), low, _pR(meta, low) - under);
        Fill memory f = _fillForward(low, usdc);
        assertLe(f.dAfter, 1, "inside the room");
    }

    /// @dev Moves the float so nav() puts the cap at `cap` raw USDC units
    function _setCapTo(int256 cap) internal {
        // forge-lint: disable-next-line(unsafe-typecast) , the cap asked for is positive
        uint256 want = uint256(cap) * BPS / CAP_BPS + 1_000;
        uint256 nav_ = _navUsd();
        if (nav_ > want) {
            vm.prank(lp);
            meta.drawFloat(nav_ - want);
        } else {
            _fillFloat(want - nav_);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              A currency past the solver's size             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A currency near the gate's highest rate, 99,000 fiat per dollar, with a premium of half the rate and
    /// ten billion dollars of genesis provision
    function _hugeCurrency() internal returns (bytes32 big) {
        big = _currencyAt("BIG", HUGE_RATE, HUGE_RATE / 2, HUGE_PROVISION);
        meta.pushToHub(big, HUGE_PROVISION / 4);
    }

    /// @dev Registers a rate with the gate and creates a currency at it
    function _currencyAt(string memory name, uint256 rate, uint256 premium, uint256 provision)
        internal
        returns (bytes32 ccy)
    {
        ccy = keccak256(bytes(name));
        oracleGate.registerCurrency(ccy, rate, DataTypes.OracleGuardParams(1_000, 2_500, 1 days, 1 days, 3 days));
        oracleGate.bindProofRequest(
            ccy,
            DataTypes.RateProofRequestParams(
                address(this), DataTypes.SourceDateFormat.MonthNameDayYear, 7 days, "https://test.example/", ccy
            )
        );
        _fillFloat(2 * provision);
        fundUSDC(issuer, provision);
        assertEq(_createCurrency(name, provision, GAMMA_20BPS, ALPHA_BPS, premium), ccy, "the gate's id");
        live.push(ccy);
    }

    /// @dev The band's edge is the root of a quadratic in the currency's own amounts. Past the size the solver
    /// accepts, the desk does not size a clipped fill: it takes none of the sale, and VARQ serves all of it. A sale
    /// that needs no clipping is still filled whole
    function test_reverse_aCurrencyPastTheSolversSizeIsServedByVarq() public {
        bytes32 big = _hugeCurrency();
        _holderWithFiat(big, HUGE_BUY);
        uint256 held = _held(big);

        uint256 checkpoint = vm.snapshotState();
        Fill memory small = _fillReverse(big, held / 1_000_000);
        assertEq(small.filled, small.requested, "a sale inside the band is filled whole");
        vm.revertToState(checkpoint);

        uint256 hubPays = Math.mulDiv(_street(big), _hU(big), 1e6);
        assertLt(_afterReverse(big, Math.min(held, hubPays)), -_cap(), "not vacuous: the sale needs clipping");
        (int256 fiat0, int256 usdc0) = _net(big);
        Fill memory f = _fillReverse(big, held);
        assertEq(f.filled, 0, "the desk fills nothing");
        (int256 fiat1, int256 usdc1) = _net(big);
        assertEq(fiat1, fiat0, "the desk bought no fiat");
        assertEq(usdc1, usdc0, "and paid no USDC");
        assertLt(_held(big), held, "the sale is served through VARQ");
    }

    /// @dev Around that sale: any part of the holder's fiat. The sale never reverts, and the currency's effect never
    /// falls under the bottom of its room
    /// forge-config: default.fuzz.runs = 8
    /// forge-config: pr.fuzz.runs = 128
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 2000
    function test_fuzz_reverse_aCurrencyPastTheSolversSizeStaysInBand(uint256 fiat) public {
        bytes32 big = _hugeCurrency();
        _holderWithFiat(big, HUGE_BUY);
        fiat = bound(fiat, 1e18, _held(big));
        Fill memory f = _fillReverse(big, fiat);
        assertGe(f.dAfter, -f.cap - UNITS, "at or above the bottom");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Token orders                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The clip, the bound and the effect read the same on a currency whose fiat is the pool's currency0 and
    /// on one whose fiat is currency1. The fork fixture picks the order by the token addresses, so the test
    /// creates currencies until it holds one of each, up to four
    function test_tokenOrders_theBandHoldsInBoth() public {
        bool seen0;
        bool seen1;
        string[4] memory names = ["NGNB", "NGNC", "NGND", "NGNE"];
        bytes32[] memory picked = new bytes32[](2);
        bool first = meta.currency(id).ftIsCurrency0;
        if (first) seen0 = true;
        else seen1 = true;
        picked[0] = id;
        for (uint256 i = 0; i < names.length && !(seen0 && seen1); i++) {
            rateSource = _gateFor(names[i]);
            _fillFloat(GENESIS_FLOAT);
            bytes32 other = _createCurrency(names[i], PROVISION, GAMMA_20BPS, ALPHA_BPS);
            meta.pushToHub(other, HUB);
            vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
            bool order = meta.currency(other).ftIsCurrency0;
            if (order != first) {
                picked[1] = other;
                if (order) seen0 = true;
                else seen1 = true;
            }
        }
        emit log_named_uint("currency0 order seen", seen0 ? 1 : 0);
        emit log_named_uint("currency1 order seen", seen1 ? 1 : 0);
        assertTrue(seen0 && seen1, "both token orders were created");
        uint256 snap = vm.snapshotState();
        for (uint256 k = 0; k < picked.length; k++) {
            vm.revertToState(snap);
            snap = vm.snapshotState();
            bytes32 ccy = picked[k];
            live = new bytes32[](0);
            live.push(ccy);
            _open(ccy);
            _nextBlock();
            int256 cap0 = _cap();
            Fill memory f = _fillForward(ccy, LARGE);
            emit log_named_uint("order currency0 (1 = yes)", meta.currency(ccy).ftIsCurrency0 ? 1 : 0);
            emit log_named_uint("filled", f.filled);
            emit log_named_int("effect after", f.dAfter);
            emit log_named_int("cap", cap0);
            assertGt(f.filled, 0, "the desk filled");
            assertLt(f.filled, LARGE, "and clipped");
            assertLe(f.dAfter, cap0 + UNITS, "inside the cap, to the unit");
            assertGe(f.dAfter, cap0 - UNITS * 10, "using the room");
            assertEq(_navRebuilt(), meta.nav(), "the rebuild agrees with nav()");
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Exact-out entries                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev An exact-out expansion inside the room is filled by the desk alone; the stored pair matches the
    /// books to the unit after the surplus is trimmed back to the parked book
    function test_exactOut_forwardBooksMatchTheStoredPair() public {
        _open(id);
        _nextBlock();
        DataTypes.Currency memory before_ = meta.currency(id);
        (int256 fiat0, int256 usdc0) = _net(id);
        uint256 target = 300_000e18;
        fundUSDC(address(router), LARGE);
        router.expand(id, int256(target), address(router));
        DataTypes.Currency memory after_ = meta.currency(id);
        (int256 fiat1, int256 usdc1) = _net(id);
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        assertEq(usdc1 - usdc0, int256(after_.hU) - int256(before_.hU), "the stored USDC is the hub's change");
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        assertEq(fiat1 - fiat0, int256(before_.zF) - int256(after_.zF), "the stored fiat is the parked book's fall");
        assertEq(_held(id), target, "the buyer got exactly the target");
    }

    /// @dev An exact-out expansion past the room is clipped and the rest runs through VARQ; the band holds
    function test_exactOut_forwardPastTheRoomIsClipped() public {
        _open(id);
        _nextBlock();
        int256 d0 = _effect(id);
        int256 cap0 = _cap();
        fundUSDC(address(router), 3 * LARGE);
        router.expand(id, int256(30_000_000e18), address(router));
        assertEq(_held(id), 30_000_000e18, "the buyer got exactly the target");
        int256 d1 = _effect(id);
        assertLe(d1, _max(cap0, d0) + UNITS, "the effect is inside the cap");
        assertGe(d1, cap0 - UNITS * 10, "and the desk used the room");
    }

    function test_exactOut_reverseBooksMatchTheStoredPair() public {
        _holderWithFiat(id, HOLDER_BUY);
        _nextBlock();
        DataTypes.Currency memory before_ = meta.currency(id);
        (int256 fiat0, int256 usdc0) = _net(id);
        uint256 usdcTarget = 200e6;
        router.contract_(id, int256(usdcTarget), address(router));
        DataTypes.Currency memory after_ = meta.currency(id);
        (int256 fiat1, int256 usdc1) = _net(id);
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        assertEq(usdc1 - usdc0, int256(after_.hU) - int256(before_.hU), "the stored USDC is the hub's change");
        // forge-lint: disable-next-line(unsafe-typecast) , the figures are far inside int256
        assertEq(fiat1 - fiat0, int256(before_.zF) - int256(after_.zF), "the stored fiat is the parked book's rise");
    }

    function test_exactOut_reversePastTheRoomIsClipped() public {
        _holderWithFiat(id, HOLDER_BUY);
        _nextBlock();
        int256 d0 = _effect(id);
        int256 cap0 = _cap();
        router.contract_(id, int256(4_000e6), address(router));
        int256 d1 = _effect(id);
        assertGe(d1, _min(-cap0, d0) - UNITS, "the effect is inside the cap");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Setters leave the pair alone             */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_setters_neverWriteTheStoredPair() public {
        _open(id);
        _nextBlock();
        _fillForward(id, LARGE);
        (int256 fiat0, int256 usdc0) = _net(id);
        assertTrue(fiat0 != 0 && usdc0 != 0, "not vacuous: the pair is set");
        _shut(id);
        _open(id);
        meta.setOtcFloors(id, 0.5e18, 0.5e18);
        OtcRawPost.post(address(meta), id, 0, _street(id) / 2);
        (int256 fiat1, int256 usdc1) = _net(id);
        assertEq(fiat1, fiat0, "the stored fiat");
        assertEq(usdc1, usdc0, "the stored USDC");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Layout and gas records                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The library reads the core's float and registry by slot; this pins the two slots to the compiled
    /// layout, which the core's append-only storage never moves
    function test_layout_theLibraryReadsTheCoresFloatAndRegistrySlots() public view {
        string memory json = vm.readFile("out/MetaVifi.sol/MetaVifi.json");
        string memory aU = vm.parseJsonString(json, ".storageLayout.storage[?(@.label=='aU')].slot");
        string memory ids = vm.parseJsonString(json, ".storageLayout.storage[?(@.label=='currencyIds')].slot");
        assertEq(vm.parseUint(aU), OtcLib.FLOAT_SLOT, "the float slot");
        assertEq(vm.parseUint(ids), OtcLib.CURRENCY_IDS_SLOT, "the registry slot");
    }

    /// @dev Gas of one desk-only fill with one live currency and with three, for the record
    function test_gas_aDeskFillWithOneAndThreeCurrencies() public {
        _open(id);
        _nextBlock();
        fundUSDC(address(router), 200e6);
        router.expansion(id, 200e6, address(router));
        Vm.Gas memory g1 = vm.lastCallGas();
        emit log_named_uint("GAS|desk-only forward fill, one currency", g1.gasTotalUsed);
        _second();
        bytes32 id3;
        rateSource = _gateFor("NGNC");
        _fillFloat(GENESIS_FLOAT);
        id3 = _createCurrency("NGNC", PROVISION, GAMMA_20BPS, ALPHA_BPS);
        meta.pushToHub(id3, HUB);
        _nextBlock();
        fundUSDC(address(router), 200e6);
        router.expansion(id, 200e6, address(router));
        Vm.Gas memory g3 = vm.lastCallGas();
        emit log_named_uint("GAS|desk-only forward fill, three currencies", g3.gasTotalUsed);
        assertGt(g3.gasTotalUsed, g1.gasTotalUsed, "each live currency adds reads");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             The top of the band, a reverse fill            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A seller of the second currency's fiat, the fiat it offers the desk, and the second currency
    struct TopEdgeSale {
        bytes32 ccy;
        TestSwapper seller;
        uint256 offered;
    }

    /// @dev The state a reverse sale reaches the top of the band from. The first currency's forward fill has used
    /// the sum's room, the second currency has no effect of its own, and the live street price sits under the
    /// block's, so the reverse door clears at the block's price. With `pushed` the seller holds the fiat of a push
    /// that lowered the street price as well as its own; without it the pusher keeps its fiat and the seller offers
    /// only the fiat it bought before
    function _topEdgeSale(bool pushed) internal returns (TopEdgeSale memory t) {
        t.ccy = _prepareSecondForSale();
        t.seller = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        TestSwapper pusher = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        _prepareSeller(t.ccy, t.seller);
        _pushStreetDown(t.ccy, pusher, pushed ? address(t.seller) : address(pusher));
        t.offered = meta.currency(t.ccy).ft.balanceOf(address(t.seller));
        _fillFirstAtTheTop();
    }

    /// @dev The second currency, with its genesis circulation bought out and a deep pool, and its desk shut
    function _prepareSecondForSale() internal returns (bytes32 b) {
        b = _second();
        _shut(b);
        (, uint256 rwaSeed) = factory.seedAmounts(b);
        fundCNGN(address(this), 100 * rwaSeed);
        IERC20(Addresses.CNGN).approve(address(router), type(uint256).max);
        for (uint256 i = 0; i < 100; i++) {
            if (_circulationUsd(b) < GENESIS_DUST) break;
            router.fiatToUsdc(b, rwaSeed, 0, address(router));
        }
        assertLt(_circulationUsd(b), GENESIS_DUST, "the genesis circulation is out");
        _fillFloat(TOP_EDGE_DEPTH);
        meta.pushToHub(b, TOP_EDGE_DEPTH);
        keeper.addDepth(b, TOP_EDGE_DEPTH, 1, type(uint160).max);
    }

    function _circulationUsd(bytes32 b) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(b);
        (,, uint256 pooledF) = _curve(c);
        return (c.ft.totalSupply() - pooledF - c.zF) * 1e6 / _street(b);
    }

    /// @dev The seller buys fiat through VARQ, and the reverse door opens for the second currency
    function _prepareSeller(bytes32 b, TestSwapper seller) internal {
        OtcRawPost.post(address(meta), b, 0, _street(b) / 2);
        fundUSDC(address(seller), SELLER_BUY);
        seller.expansion(b, SELLER_BUY, address(seller));
        assertGt(meta.currency(b).ft.balanceOf(address(seller)), 0, "the seller holds fiat");
    }

    /// @dev A new block's first touch records the street price; the pusher then buys fiat to the largest push that
    /// leaves the live price under PUSH_BPS below it, and keeps the fiat it bought at `to`
    function _pushStreetDown(bytes32 b, TestSwapper pusher, address to) internal {
        _open(id);
        _nextBlock();
        uint256 firstStreet = _street(b);
        _buy(b, FIRST_TOUCH);
        assertEq(meta.otcSnapshot(b).sBlock, firstStreet, "the block's price is the one before the push");
        uint256 checkpoint = vm.snapshotState();
        uint256 low = 1e6;
        uint256 high = 20_000e6;
        for (uint256 i = 0; i < 12; i++) {
            uint256 mid = (low + high) / 2;
            fundUSDC(address(pusher), mid);
            pusher.expansion(b, mid, to);
            uint256 observed = _street(b);
            vm.revertToState(checkpoint);
            if (observed < firstStreet && (firstStreet - observed) * BPS < firstStreet * PUSH_BPS) low = mid;
            else high = mid;
        }
        fundUSDC(address(pusher), low);
        pusher.expansion(b, low, to);
        uint256 liveStreet = _street(b);
        assertLt(liveStreet, firstStreet, "the pusher lowered the street price");
        assertLe((firstStreet - liveStreet) * BPS, firstStreet * TAU_BPS, "and the reverse door is still open");
    }

    /// @dev The first currency's forward fill, sized to the room, so the sum has almost none left
    function _fillFirstAtTheTop() internal {
        int256 cap0 = _cap();
        uint256 request = _bisectForward(id, cap0, LARGE);
        Fill memory a = _fillForward(id, request);
        assertEq(a.filled, request, "the first currency's forward fill was whole");
        assertGt(a.filled, 0, "and not empty");
        assertLe(_sumEffect(), _cap() + UNITS, "the desk started inside the band");
        assertGe(_sumEffect(), cap0 - 100_000, "with almost no room left");
        assertEq(_effect(live[1]), 0, "the second currency had no desk effect");
    }

    /// @dev The highest effect a fill of this currency may leave: the cap on it, and on the sum of all of them
    function _topOf(bytes32 ccy) internal view returns (int256) {
        int256 cap = _cap();
        int256 own = _effect(ccy);
        int256 others = _sumEffect() - own;
        return _min(_max(cap, own), _max(cap, own + others) - others);
    }

    /// @dev The price a reverse fill clears at, as the library takes it: the higher of the block's and the live
    function _reversePrice(bytes32 ccy) internal view returns (uint256) {
        uint256 block_ = meta.otcSnapshot(ccy).sBlock;
        uint256 live_ = _street(ccy);
        return block_ > live_ ? block_ : live_;
    }

    /// @dev The largest fiat at or under `top` whose effect, by the test's own reading, is at or under `hi`
    function _bisectTop(bytes32 ccy, int256 hi, uint256 top) internal view returns (uint256 best) {
        uint256 price = _reversePrice(ccy);
        uint256 up = top;
        while (up - best > 1) {
            uint256 mid = (best + up) / 2;
            if (_afterReverseAt(ccy, mid, price) <= hi) best = mid;
            else up = mid;
        }
    }

    /// @dev The seller's payout when the whole offer goes through VARQ with the desk shut
    function _varqOnlyPayout(TopEdgeSale memory t) internal returns (uint256 out) {
        uint256 checkpoint = vm.snapshotState();
        meta.setOtcPrices(t.ccy, 0, 0);
        out = t.seller.contraction(t.ccy, t.offered, address(t.seller));
        vm.revertToState(checkpoint);
    }

    /// @dev A reverse sale of all the seller's fiat, where the whole sale would leave the effect above the top of
    /// the band, ends at the top: the desk fills the part that stays in the band, the rest runs through VARQ, and
    /// the seller loses no more than the reverse door's own price gap against the all-VARQ payout
    function test_topEdge_aReverseSaleThatWouldCrossTheTopIsClippedToIt() public {
        TopEdgeSale memory t = _topEdgeSale(true);
        int256 hi = _topOf(t.ccy);
        int256 sum0 = _sumEffect();
        int256 cap0 = _cap();
        uint256 varqOut = _varqOnlyPayout(t);
        assertGt(_afterReverseAt(t.ccy, t.offered, _reversePrice(t.ccy)), hi, "not vacuous: the whole sale crosses");
        uint256 largest = _bisectTop(t.ccy, hi, t.offered);

        vm.recordLogs();
        uint256 out = t.seller.contraction(t.ccy, t.offered, address(t.seller));
        (uint256 filled,,) = _readFill(false);
        assertGt(filled, 0, "the desk filled a part");
        assertLt(filled, t.offered, "and not the whole sale");
        assertLe(_effect(t.ccy), hi + UNITS, "the effect ends at the top or under it, to the unit");
        assertLe(_sumEffect(), _max(cap0, sum0) + UNITS, "and so does the sum");

        assertGe(filled + largest * CLIP_TOLERANCE_BPS / BPS, largest, "the clip is within a part in ten thousand");
        assertLe(filled, largest + largest * CLIP_TOLERANCE_BPS / BPS, "of the largest in-band fill");
        assertGe(out * BPS, varqOut * (BPS - SELLER_SHORTFALL_BPS), "the seller is paid within a bp of all-VARQ");
        emit log_named_uint("offered, FT wei", t.offered);
        emit log_named_uint("desk filled, FT wei", filled);
        emit log_named_int("the second currency's effect after", _effect(t.ccy));
        emit log_named_int("its top", hi);
        emit log_named_uint("seller payout through desk and VARQ, raw USDC", out);
        emit log_named_uint("seller payout through VARQ alone, raw USDC", varqOut);
    }

    /// @dev The control: a seller that offers only the fiat it bought before the push is filled whole and ends in
    /// the band, as before
    function test_topEdge_aSellerOfOnlyItsOwnFiatIsFilledWhole() public {
        TopEdgeSale memory t = _topEdgeSale(false);
        int256 hi = _topOf(t.ccy);
        vm.recordLogs();
        t.seller.contraction(t.ccy, t.offered, address(t.seller));
        (uint256 filled,,) = _readFill(false);
        assertEq(filled, t.offered, "the seller's own fiat is filled whole");
        assertLe(_effect(t.ccy), hi + UNITS, "and the effect is at the top or under it, to the unit");
    }

    /// @dev An offer under the clip is filled whole, and two offers over it are cut to the same size: the clip is
    /// the room, not the offer. This holds in Cyfrin's state, where the effect rises from the first unit filled;
    /// where it first falls and then crosses the top, the clip depends on the search's bracket and so on the offer
    function test_topEdge_theClipSizeDoesNotDependOnTheOfferAboveIt() public {
        TopEdgeSale memory t = _topEdgeSale(true);
        int256 hi = _topOf(t.ccy);
        uint256 small = t.offered / 20;
        assertLe(_afterReverseAt(t.ccy, small, _reversePrice(t.ccy)), hi, "not vacuous: the small offer is in band");
        uint256 checkpoint = vm.snapshotState();
        vm.recordLogs();
        t.seller.contraction(t.ccy, small, address(t.seller));
        (uint256 filledSmall,,) = _readFill(false);
        assertEq(filledSmall, small, "an offer under the clip is filled whole");
        vm.revertToState(checkpoint);

        vm.recordLogs();
        t.seller.contraction(t.ccy, t.offered, address(t.seller));
        (uint256 filledAll,,) = _readFill(false);
        vm.revertToState(checkpoint);
        vm.recordLogs();
        t.seller.contraction(t.ccy, t.offered / 2, address(t.seller));
        (uint256 filledHalf,,) = _readFill(false);
        assertLt(filledAll, t.offered / 2, "not vacuous: half the balance is still over the clip");
        assertApproxEqAbs(
            filledHalf, filledAll, filledAll * CLIP_TOLERANCE_BPS / BPS, "the same clip, within the search's reach"
        );
    }

    /// @dev The exact-out entry takes the same clip: asking for more USDC than the room pays leaves the effect at
    /// or under the top
    function test_topEdge_anExactOutReverseEndsInBand() public {
        TopEdgeSale memory t = _topEdgeSale(true);
        int256 hi = _topOf(t.ccy);
        vm.recordLogs();
        t.seller.contract_(t.ccy, int256(EXACT_OUT_TARGET), address(t.seller));
        (uint256 filled,,) = _readFill(false);
        assertGt(filled, 0, "the desk filled a part");
        assertLe(_effect(t.ccy), hi + UNITS, "the effect ends at the top or under it, to the unit");
    }

    /// @dev Unoptimized, 256 runs took 20.8 seconds, so the default profile is capped at 32.
    /// forge-config: default.fuzz.runs = 32
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 1_000
    /// @dev Any offer from the seller, from one fiat unit to its whole balance, ends with the second currency's
    /// effect and the sum at or under the top of the band. Each case pushes a currency and sells through the desk
    /// and VARQ: 69.0 million gas on average, 256 cases in 17.3 seconds, so the profile's 10,000 (pr) and 25,000
    /// (ci) cases would take about 11 and 28 minutes, and nightly's 100,000 about 1.9 hours
    function test_fuzz_topEdge_anyOfferEndsInBand(uint256 offer) public {
        TopEdgeSale memory t = _topEdgeSale(true);
        int256 hi = _topOf(t.ccy);
        int256 sum0 = _sumEffect();
        int256 cap0 = _cap();
        offer = bound(offer, 1e18, t.offered);
        t.seller.contraction(t.ccy, offer, address(t.seller));
        assertLe(_effect(t.ccy), hi + UNITS, "the effect ends at the top or under it, to the unit");
        assertLe(_sumEffect(), _max(cap0, sum0) + UNITS, "and so does the sum");
    }

    /// @dev Gas of a reverse fill the clip cuts at the top, for the record
    function test_gas_aReverseFillClippedAtTheTop() public {
        TopEdgeSale memory t = _topEdgeSale(true);
        t.seller.contraction(t.ccy, t.offered, address(t.seller));
        Vm.Gas memory g = vm.lastCallGas();
        emit log_named_uint("GAS|reverse sale clipped at the top", g.gasTotalUsed);
    }

    /// @dev Gas of a reverse fill inside the band, for the record
    function test_gas_aReverseFillInBand() public {
        _holderWithFiat(id, HOLDER_BUY);
        _nextBlock();
        router.contraction(id, _held(id) / 20, address(router));
        Vm.Gas memory g = vm.lastCallGas();
        emit log_named_uint("GAS|reverse fill inside the band", g.gasTotalUsed);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             Fiat borrowed out of the PoolManager           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A trader borrows the first currency's fiat from the PoolManager and exits more than circulates, so the
    /// total supply drops under the pooled and parked fiat until the trader puts it back. A desk buy of a second
    /// currency inside that lock cannot value the first one: the desk fills none of it and VARQ serves it
    function test_forward_fiatBorrowedOutOfTheFirstCurrencyShutsTheDeskForTheSecond() public {
        bytes32 id2 = _second();
        uint256 snap = vm.snapshotState();
        vm.recordLogs();
        _buy(id2, LOCKED_BUY);
        (uint256 control,,) = _readFill(true);
        assertGt(control, 0, "not vacuous: the desk fills this buy outside the lock");
        vm.revertToState(snap);

        DataTypes.Currency memory c = meta.currency(id);
        (, uint256 yF) = VpammReads.reserves(c.vpammKey, c.ftIsCurrency0);
        uint256 circ = c.ft.totalSupply() - yF - c.zF;
        uint256 navBefore = meta.nav();
        uint256 borrow = circ + (c.ft.balanceOf(Addresses.POOL_MANAGER) - circ) / 2;
        LockedExit trader = new LockedExit(IPoolManager(Addresses.POOL_MANAGER), meta);
        fundUSDC(address(trader), LOCKED_FUNDS);

        vm.recordLogs();
        trader.run(id, borrow, id2, LOCKED_BUY);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        bytes32 topic = keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)");
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic) {
                assertTrue(logs[i].topics[1] != id2, "the desk takes none of the second currency's buy");
            }
        }
        assertGt(trader.supplyShort(), 0, "not vacuous: the supply was under the pooled and parked fiat");
        assertGt(meta.currency(id2).ft.balanceOf(address(trader)), 0, "VARQ served the buy");
        assertEq(c.ft.balanceOf(address(trader)), 0, "the borrowed fiat is repaid");
        assertLt(IERC20(Addresses.USDC).balanceOf(address(trader)), LOCKED_FUNDS, "the trader paid for the trip");
        assertGe(meta.nav(), navBefore, "and the shareholders lost nothing to it");
    }
}

/// @notice In one lock: borrows fiat from the PoolManager, exits it, buys a second currency, then buys the fiat back
/// exact-out and repays
contract LockedExit is IUnlockCallback, IVARQCallback {
    IPoolManager internal immutable pm;
    MetaVifi internal immutable meta;

    /// @dev How far the first currency's supply was under its pooled and parked fiat inside the lock
    uint256 public supplyShort;

    constructor(IPoolManager pm_, MetaVifi meta_) {
        pm = pm_;
        meta = meta_;
    }

    function run(bytes32 a, uint256 borrow, bytes32 b, uint256 usdcB) external {
        pm.unlock(abi.encode(a, borrow, b, usdcB));
    }

    function unlockCallback(bytes calldata payload) external returns (bytes memory) {
        (bytes32 a, uint256 borrow, bytes32 b, uint256 usdcB) =
            abi.decode(payload, (bytes32, uint256, bytes32, uint256));
        DataTypes.Currency memory c = meta.currency(a);
        address ft = address(c.ft);
        pm.take(V4Currency.wrap(ft), address(this), borrow);
        meta.contraction(a, -int256(borrow), address(this), "");
        (, uint256 yF) = VpammReads.reserves(c.vpammKey, c.ftIsCurrency0);
        supplyShort = yF + meta.currency(a).zF - c.ft.totalSupply();
        meta.expansion(b, -int256(usdcB), address(this), "");
        meta.expansion(a, int256(borrow), address(this), "");
        pm.sync(V4Currency.wrap(ft));
        IERC20(ft).transfer(address(pm), borrow);
        pm.settle();
        return "";
    }

    function varqCallback(bytes32, address token, uint256 owed, bytes calldata) external {
        require(msg.sender == address(meta), "LockedExit: not the core");
        IERC20(token).transfer(address(meta), owed);
    }
}
