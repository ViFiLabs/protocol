// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {IOTCDesk} from "src/interfaces/core/IOTCDesk.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {PriceHookStub, SupplyStub, FreshRateStub, MetaVifiOtcProbe} from "test/utils/OtcProbe.sol";
import {OtcRawPost} from "test/utils/OtcRawPost.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Vm} from "@forge-std/Vm.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;
using CoreStateLib for MetaVifiOtcProbe;

/// @notice The OTC desk prices at the core's own street and mint prices: the Cyfrin #3, #6, #7 and #9
/// reproductions, the door and clearing rules, the reverse mark's decay, the setter's bounds and the
/// observer's edge cases
/// @dev Fork tests on a fee-bearing NGN currency with a funded hub. Time moves with `vm.warp`, and a warp past
/// the oracle's staleness window mocks the staleness read, so a long hold is not read as a stale rate
contract OtcPricingTest is OtcDeskFixture {
    /// @dev What a recorded `OtcFilled` carries
    struct Fill {
        bool forward;
        uint256 fmr;
        uint256 amountIn;
        uint256 filled;
        uint256 moved;
        uint256 fee;
    }

    bytes32 internal constant OTC_FILLED_TOPIC =
        keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)");

    /// @dev The two setter errors, by their signatures
    bytes4 internal constant PRICE_TOO_LOW = bytes4(keccak256("Core__OtcPriceTooLow(uint256,uint256)"));
    bytes4 internal constant FEE_TOO_LOW = bytes4(keccak256("Core__OtcFeeTooLow(uint256,uint256)"));

    /// @dev The most USDC one forward fill can be in this fixture with the desk's cap on its effect on nav(); the
    /// parked book alone would allow about 35,000
    uint256 internal constant MAX_CAPPED_FILL = 4_000e6;

    uint256 internal s0;
    uint256 internal oR0;

    function setUp() public virtual override {
        super.setUp();
        s0 = _street(id);
        oR0 = _oR(meta, id);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _fills(Vm.Log[] memory logs) internal pure returns (Fill[] memory out) {
        uint256 n;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == OTC_FILLED_TOPIC) n++;
        }
        out = new Fill[](n);
        uint256 k;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == OTC_FILLED_TOPIC) {
                out[k].forward = uint256(logs[i].topics[2]) != 0;
                (out[k].fmr, out[k].amountIn, out[k].filled, out[k].moved, out[k].fee) =
                    abi.decode(logs[i].data, (uint256, uint256, uint256, uint256, uint256));
                k++;
            }
        }
    }

    /// @dev A mock that keeps the rate source fresh across a long warp
    function _keepFresh() internal {
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
    }

    /// @dev USDC, 6 dp, that fiat is worth at price s
    function _val(uint256 fiat, uint256 s) internal pure returns (uint256) {
        return Math.mulDiv(fiat, 1e6, s);
    }

    function _usdcOf(address who) internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(who);
    }

    /// @dev One exact-in expansion, recording what the desk filled
    function _buyFills(uint256 usdIn) internal returns (uint256 fiat, Fill[] memory f) {
        vm.recordLogs();
        fiat = _buy(usdIn);
        f = _fills(vm.getRecordedLogs());
    }

    /// @dev One exact-in contraction, recording what the desk filled
    function _sellFills(uint256 fiatIn) internal returns (uint256 usdc, Fill[] memory f) {
        vm.recordLogs();
        usdc = _sell(fiatIn);
        f = _fills(vm.getRecordedLogs());
    }

    function _strengthen(uint256 bps) internal {
        // The oracle prints the rate below the protocol rate, so the mint price sits under the street price.
        vm.mockCall(
            rateSource,
            abi.encodeWithSelector(IRateSource.rate.selector),
            abi.encode(Math.mulDiv(_pR(meta, id), 10_000 - bps, 10_000))
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Cyfrin #7: the stale post                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Fifty thousand USDC of issuance lowers the street price, then the Allocator posts the genesis
    /// street price. Eighteen trips of buying from the desk and exiting through the core end at a loss at
    /// every trip. The old desk paid the trader about 902 USDC over the same trips.
    function test_cyfrin7_stalePostLoopEndsAtOrBelowZero() public {
        _buy(50_000e6);
        _nextBlock();
        assertLt(_street(id), s0, "not vacuous: issuance lowered the street price");
        _post(s0, 0);

        int256 total;
        uint256 landed;
        for (uint256 i = 0; i < 18; i++) {
            _nextBlock();
            uint256 usdIn = 2_000e6;
            uint256 fiat = _buy(usdIn);
            uint256 usdOut = 0;
            try router.contraction(id, fiat, address(router)) returns (uint256 out) {
                usdOut = out;
            } catch {
                // an exit the core refuses leaves the trader holding the fiat, which is not a profit
            }
            if (usdOut != 0) {
                landed++;
                assertLe(usdOut, usdIn, "a trip returns no more than it paid");
                total += int256(usdOut) - int256(usdIn);
            }
        }
        assertEq(landed, 18, "every exit landed, so the total is a measured loss and not an empty sum");
        assertLe(total, 0, "the loop never pays");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Cyfrin #6: the routed buyer              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A buyer routed to the desk gets at least what the mint path gives, less one band. The old desk
    /// paid about 3 percent less than the mint path at a posted premium of 20.
    function test_cyfrin6_routedBuyerGetsAtLeastTheMintPathLessTau() public {
        uint256 usdIn = 10_000e6;
        uint256 snap = vm.snapshotState();
        uint256 mintPath = _buy(usdIn);
        assertEq(_hU(id), HUB, "the desk is off, so the expansion minted");
        vm.revertToState(snap);

        _post(oR0 + 20e18, 0);
        (uint256 desk, Fill[] memory f) = _buyFills(usdIn);
        assertEq(f.length, 1, "the desk filled");
        assertGt(_hU(id), HUB, "the whole expansion went to the desk");
        assertGe(desk * 10_000, mintPath * (10_000 - TAU_BPS), "no worse than the mint path less one band");
        assertGe(desk, mintPath, "at parity the marginal price is above the average the mint path gets");
    }

    function test_cyfrin6_routedBuyerWhenTheMintPriceIsBelowTheStreet() public {
        _strengthen(800);
        uint256 usdIn = 10_000e6;
        assertLt(_mintPrice(id), _street(id), "not vacuous: the mint price is under the street price");
        uint256 snap = vm.snapshotState();
        uint256 mintPath = _buy(usdIn);
        vm.revertToState(snap);

        _post(_street(id) / 2, 0);
        uint256 mintBefore = _mintPrice(id); // the clipped fill's remainder mints and moves the mint price
        (uint256 desk, Fill[] memory f) = _buyFills(usdIn);
        assertEq(f.length, 1, "the desk filled");
        assertEq(f[0].fmr, mintBefore, "a forward fill clears at the mint price, not the street price");
        assertGe(desk * 10_000, mintPath * (10_000 - TAU_BPS), "no worse than the mint path less one band");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 Cyfrin #3 and #9: the print                */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A stronger print and a small posted reverse price. Minting and selling the fiat back to the desk in the
    /// same block, or while the door is shut, returns no more than was paid in. The old desk returned more. Once the
    /// reverse mark has decayed and the door has re-opened, the sale pays the pushed street price and can return more
    /// than was paid in.
    function test_cyfrin3_mintThenSellToTheDeskReturnsNoMoreThanPaid() public {
        _post(0, oR0 + 5e18);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(1_300e18));

        uint256 usdIn = 1_000e6;
        uint256 fiat = _buy(usdIn);
        assertEq(_hU(id), HUB, "the forward door is off, so the expansion minted");
        _nextBlock();
        uint256 hUBefore = _hU(id);
        uint256 usdOut = _sell(fiat);
        assertLe(usdOut, usdIn, "the mint and the sale return no more than was paid in");
        assertEq(hUBefore, _hU(id), "and the print left the desk shut: the core is crossed");
    }

    /// @dev A wrong print at the edge of the gate's band. The holder's sale gets the ordinary exit, not the
    /// desk's price. The old desk paid above the ordinary exit and above the vault's mark.
    function test_cyfrin9_wrongPrintDoesNotOpenTheReverseDoor() public {
        uint256 fiat = _buy(10_000e6);
        _nextBlock();
        _post(0, oR0 + 80e18);
        uint256 snap = vm.snapshotState();
        uint256 honest = _sell(fiat);
        assertEq(_hU(id), HUB, "at the accepted rate the desk fills nothing");
        vm.revertToState(snap);

        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(oR0 * 9 / 10));
        uint256 hUBefore = _hU(id);
        uint256 out = _sell(fiat);
        assertEq(_hU(id), hUBefore, "a wrong print does not open the reverse door");
        assertLe(out, honest, "the holder gets no more than at the accepted rate");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Door convention                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A door opens while the block's street price is at or above its posted price
    function test_forward_opensWhileTheStreetIsAtOrAboveThePrice() public {
        _post(s0, 0);
        _nextBlock();
        (, Fill[] memory f) = _buyFills(100e6);
        assertEq(f.length, 1, "at equality the forward door is open");

        _nextBlock();
        _post(_street(id) + 1, 0);
        (, f) = _buyFills(100e6);
        assertEq(f.length, 0, "one wei above the street the forward door is shut");
    }

    function test_reverse_opensWhileTheStreetIsAtOrAboveThePrice() public {
        uint256 fiat = _buy(1_000e6);
        _nextBlock();
        uint256 s = _street(id);
        _post(0, s);
        (, Fill[] memory f) = _sellFills(fiat / 10);
        assertEq(f.length, 1, "at equality the reverse door is open");

        _nextBlock();
        _post(0, _street(id) + 1);
        (, f) = _sellFills(fiat / 10);
        assertEq(f.length, 0, "one wei above the street the reverse door is shut");
    }

    function test_doors_offAtZero() public {
        uint256 fiat = _buy(1_000e6);
        _nextBlock();
        (, Fill[] memory f) = _buyFills(100e6);
        assertEq(f.length, 0, "no forward fill with both prices zero");
        _nextBlock();
        (, f) = _sellFills(fiat / 2);
        assertEq(f.length, 0, "no reverse fill with both prices zero");
    }

    /// @dev The two doors are independent: each posted price controls its own door
    function test_doors_eachPriceControlsItsOwnDoor() public {
        uint256 fiat = _buy(1_000e6);
        _nextBlock();
        _post(_street(id) + 1, _street(id) / 2);
        (, Fill[] memory f) = _buyFills(50e6);
        assertEq(f.length, 0, "forward shut");
        (, f) = _sellFills(fiat / 20);
        assertEq(f.length, 1, "reverse open");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The in-block band (F1)                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Someone moves the street price after the block's first touch. A door fills while the live price is
    /// within 10 bps of the block's, and shuts beyond it. 500 USDC moves it by 9.4 bps, 600 by 11.2, 1000 by 18.5
    function test_band_bothSidesOfTenBps() public {
        _nextBlock();
        uint256 snap = vm.snapshotState();

        uint256[3] memory pushes = [uint256(500e6), 600e6, 1_000e6];
        bool[3] memory open = [true, false, false];
        for (uint256 i = 0; i < pushes.length; i++) {
            // The first touch of the block records the price, then a mint outside the desk moves it.
            _buy(1e6);
            _buy(pushes[i]);
            _post(oR0, 0);
            (, Fill[] memory f) = _buyFills(50e6);
            assertEq(f.length == 1, open[i], "the band opens the door exactly within 10 bps");
            vm.revertToState(snap);
        }
    }

    /// @dev A fill that comes back within the band in the same block is open again, and clears on the vault's
    /// side: at the block's price, which is the lower one
    function test_forward_reopensInBlockWithinTau() public {
        uint256 fiat = _buy(8_000e6);
        _nextBlock();
        // block b: the first touch sells fiat through the core (reverse off), which lifts the street price
        uint256 sBlock = _street(id);
        _post(_street(id) / 2, 0);
        _sell(fiat / 3);
        uint256 sUp = _street(id);
        assertGt(Math.mulDiv(sUp - sBlock, 10_000, sBlock), TAU_BPS, "not vacuous: the price moved past the band");
        (, Fill[] memory f) = _buyFills(50e6);
        assertEq(f.length, 0, "shut while the live price is past the band");

        // a mint brings it back above the block's price by less than the band
        _buy(2_500e6);
        uint256 sNow = _street(id);
        uint256 off = Math.mulDiv(sNow > sBlock ? sNow - sBlock : sBlock - sNow, 10_000, sBlock);
        assertLe(off, TAU_BPS, "not vacuous: the price is back inside the band");
        (, f) = _buyFills(50e6);
        assertEq(f.length, 1, "the door is open again in the same block");
        assertGt(sNow, sBlock, "not vacuous: the live price is above the block's");
        assertEq(f[0].fmr, sBlock, "clears at the block price, which is the lower, on the vault's side");
        assertGe(f[0].fmr * 10_000, sNow * (10_000 - TAU_BPS), "within one band of the live price");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Clearing prices                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Forward clears at the lowest of the block price, the live price and the mint price. The core is
    /// not crossed, so the mint price is never above the live price
    function test_forward_clearsAtTheLowestOfThree() public {
        // block price above live: the first touch is a plain mint, which pulls the live price under it
        _post(0, 0);
        _nextBlock();
        uint256 sBlock = _street(id);
        _buy(1e6);
        _buy(400e6); // about 7 bps down, inside the band
        _post(_street(id) / 2, 0);
        uint256 sLive = _street(id);
        assertLt(sLive, sBlock, "not vacuous: live is under the block price");
        (, Fill[] memory f) = _buyFills(50e6);
        assertEq(f.length, 1, "the door is open");
        assertEq(f[0].fmr, _mintPrice(id), "clears at the live mint price, which is under the block price");
        assertLe(f[0].fmr, sLive, "and never above the live street price");

        // mint price below both
        _nextBlock();
        _strengthen(300);
        (, f) = _buyFills(50e6);
        assertEq(f.length, 1, "open in the strengthened state");
        assertEq(f[0].fmr, _mintPrice(id), "clears at the mint price when it is the lowest");
        assertLt(f[0].fmr, _street(id), "below the street price");
    }

    /// @dev Reverse clears at the highest of the block price and the live price
    function test_reverse_clearsAtTheHigherOfBlockAndLive() public {
        uint256 fiat = _buy(1_000e6);
        _nextBlock();
        // first touch with the desk off: a small sale lifts the live price above the block's
        uint256 sBlock = _street(id);
        _sell(fiat / 80);
        uint256 sLive = _street(id);
        assertGt(sLive, sBlock, "not vacuous: live is over the block price");
        assertLe(Math.mulDiv(sLive - sBlock, 10_000, sBlock), TAU_BPS, "and inside the band");
        _post(0, sBlock);
        (, Fill[] memory f) = _sellFills(fiat / 40);
        assertEq(f.length, 1, "the reverse door is open");
        assertEq(f[0].fmr, sLive, "clears at the live price when it is the highest");

        _nextBlock();
        _post(0, 0);
        uint256 sBlock2 = _street(id);
        _buy(1e6);
        _buy(400e6); // live under block
        _post(0, sBlock2 / 2);
        (, f) = _sellFills(fiat / 40);
        assertEq(f.length, 1, "open");
        assertEq(f[0].fmr, sBlock2, "clears at the block price when it is the highest");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The crossed-core gate                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Both doors shut while the mint price is above the street price
    function test_gate_bothDoorsShutWhileTheMintPriceIsAboveTheStreet() public {
        uint256 fiat = _buy(5_000e6);
        _nextBlock();
        _post(_street(id) / 2, _street(id) / 2);
        // a print above the protocol rate pushes the funding rate under one and the mint price over the street
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(oR0 * 11 / 10));
        // the street price counts the protocol rate, which an oracle print does not change
        assertGt(_mintPrice(id), _street(id), "not vacuous: crossed");
        (, Fill[] memory f) = _buyFills(50e6);
        assertEq(f.length, 0, "forward shut");
        _nextBlock();
        (, f) = _sellFills(fiat / 20);
        assertEq(f.length, 0, "reverse shut");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The setter                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_setter_recordsAndEmits() public {
        _withinCapacity();
        vm.expectEmit(address(meta));
        emit IOTCDesk.OtcPricesSet(id, s0, s0 * 2);
        meta.setOtcPrices(id, s0, s0 * 2);
        assertEq(meta.otc(id).pFwd, s0, "pFwd");
        assertEq(meta.otc(id).pRev, s0 * 2, "pRev");

        meta.setOtcPrices(id, 0, 0);
        assertEq(meta.otc(id).pFwd, 0, "zero turns the forward door off");
        assertEq(meta.otc(id).pRev, 0, "zero turns the reverse door off");
    }

    function test_setter_lowerEdgeOnly() public {
        _withinCapacity();
        uint256 s = _street(id);
        uint256 minPrice = s / 2;
        bytes memory low = abi.encodeWithSelector(PRICE_TOO_LOW, minPrice - 1, minPrice);
        vm.expectRevert(low);
        meta.setOtcPrices(id, minPrice - 1, 0);
        vm.expectRevert(low);
        meta.setOtcPrices(id, 0, minPrice - 1);
        vm.expectRevert(abi.encodeWithSelector(PRICE_TOO_LOW, s / 1e12, minPrice));
        meta.setOtcPrices(id, 0, s / 1e12); // a price in 6 dp
        vm.expectRevert(abi.encodeWithSelector(PRICE_TOO_LOW, 1, minPrice));
        meta.setOtcPrices(id, 1, 0);

        // The forward door's lower edge is half the street price; the reverse door's is its reference, higher still.
        meta.setOtcPrices(id, minPrice, 0);
        meta.setOtcPrices(id, s * 25 / 10, s * 3);
        meta.setOtcPrices(id, 1e30, 1e30);
        assertEq(meta.otc(id).pFwd, 1e30, "no upper edge");
    }

    function test_setter_refusesBelowTheFeeFloor() public {
        rateSource = _gateFor("NGZ");
        _fillFloat(GENESIS_FLOAT);
        bytes32 zid = _createCurrency("NGZ", PROVISION, 0, ALPHA_BPS);
        uint256 s = _street(zid);
        bytes memory fee = abi.encodeWithSelector(FEE_TOO_LOW, 0, GAMMA_20BPS);
        vm.expectRevert(fee);
        meta.setOtcPrices(zid, s, 0);
        vm.expectRevert(fee);
        meta.setOtcPrices(zid, 0, s);
        meta.setOtcPrices(zid, 0, 0);
    }

    function test_setter_neverWritesTheMark() public {
        _withinCapacity();
        meta.setOtcPrices(id, s0, s0);
        _nextBlock();
        _buy(10e6);
        DataTypes.OtcSnapshot memory before_ = meta.otcSnapshot(id);
        assertGt(before_.mark, 0, "not vacuous: the observer set a mark");
        meta.setOtcPrices(id, 0, 0);
        // The forward fill added to the hub, past the cap; the Allocator can post the reverse price again once the
        // excess is back in the float
        meta.pullFromHub(id, _hU(id) - _maxCapacity(id));
        meta.setOtcPrices(id, s0, s0 * 2);
        DataTypes.OtcSnapshot memory after_ = meta.otcSnapshot(id);
        assertEq(after_.mark, before_.mark, "the mark");
        assertEq(after_.markTime, before_.markTime, "the mark's time");
        assertEq(after_.sBlock, before_.sBlock, "the block price");
    }

    function test_setter_refusesAnUnknownCurrencyByName() public {
        vm.expectRevert(abi.encodeWithSelector(bytes4(keccak256("Core__UnknownCurrency(bytes32)")), bytes32("none")));
        meta.setOtcPrices(bytes32("none"), 0, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The reverse mark (V_B)                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The moment the decayed mark falls to what a block price accepts: `markTime + T (d - g) / (g (1 - g))`
    /// in exact integer form. Zero when the mark is already low enough
    function _reopenTime(uint256 sBlock, DataTypes.OtcSnapshot memory w) internal pure returns (uint256) {
        uint256 accepted = Math.mulDiv(sBlock, 1e18, 1e18 - GAMMA_20BPS);
        if (w.mark <= accepted) return 0;
        return
            w.markTime + Math.mulDiv(w.mark - accepted, 1e18 * DECAY, uint256(w.mark) * GAMMA_20BPS, Math.Rounding.Ceil);
    }

    function _warpToNextBlockAt(uint256 t) internal {
        vm.warp(t);
        vm.roll(block.number + 1);
    }

    /// @dev After a real fall of 52 bps the reverse door stays shut until the mark has decayed by the fall less
    /// one fee: shut one second before, open at and one second after, with no setter call
    function test_reverse_reopensExactlyAtTheDecayTime() public {
        _keepFresh();
        uint256 fiat = _buy(3_000e6);
        _nextBlock();
        uint256 s1 = _street(id);
        _post(0, s1 / 2);
        DataTypes.OtcSnapshot memory w = meta.otcSnapshot(id);
        assertEq(w.mark, s0, "the mark is the highest street price the observer has seen");
        uint256 tStar = _reopenTime(s1, w);

        // the first-order closed form of the design, T x (fall / fee - 1)
        uint256 fall = Math.mulDiv(w.mark - s1, 1e18, w.mark);
        assertGt(fall, 5 * GAMMA_20BPS / 2, "not vacuous: a fall of more than 2.5 fees");
        assertApproxEqRel(tStar - w.markTime, Math.mulDiv(DECAY, fall - GAMMA_20BPS, GAMMA_20BPS), 0.005e18);
        assertEq(new ViFiLens(meta).otcDesk(id).reverseReopensAt, tStar, "the lens names the same moment");

        uint256 snap = vm.snapshotState();
        _warpToNextBlockAt(tStar - 1);
        (, Fill[] memory f) = _sellFills(fiat / 50);
        assertEq(f.length, 0, "shut one second before");
        vm.revertToState(snap);
        _warpToNextBlockAt(tStar);
        (, f) = _sellFills(fiat / 50);
        assertEq(f.length, 1, "open at the moment");
        vm.revertToState(snap);
        _warpToNextBlockAt(tStar + 1);
        (, f) = _sellFills(fiat / 50);
        assertEq(f.length, 1, "open one second after");
    }

    /// @dev A holder's reverse door is shut by someone else's push, and re-opens by the formula with no setter call
    function test_reverse_griefReopensWithoutAllocator() public {
        _keepFresh();
        uint256 held = _buy(1_000e6);
        _nextBlock();
        _post(0, _street(id) / 2);
        _buy(3_000e6); // the griefer's push, held
        _nextBlock();
        uint256 s1 = _street(id);
        DataTypes.OtcSnapshot memory w = meta.otcSnapshot(id);
        uint256 tStar = _reopenTime(s1, w);
        uint256 posted = meta.otc(id).pRev;

        uint256 snap = vm.snapshotState();
        (, Fill[] memory f) = _sellFills(held / 4);
        assertEq(f.length, 0, "the holder is shut out while the mark stands");
        vm.revertToState(snap);

        _warpToNextBlockAt(tStar + 1);
        (, f) = _sellFills(held / 4);
        assertEq(f.length, 1, "the holder fills once the mark has decayed");
        assertEq(meta.otc(id).pRev, posted, "and nobody called the setter");
    }

    /// @dev The mark falls to zero and stays there, so a door that is shut for years opens whatever the price
    function test_reverse_markDecaysToZero() public {
        _keepFresh();
        uint256 fiat = _buy(3_000e6);
        _nextBlock();
        _post(0, _street(id) / 2);
        _warpToNextBlockAt(vm.getBlockTimestamp() + 4_000 days);
        ViFiLens lens = new ViFiLens(meta);
        assertEq(lens.otcDesk(id).revDoor == DataTypes.OtcDoor.Open, true, "open after the mark has decayed away");
        (, Fill[] memory f) = _sellFills(fiat / 50);
        assertEq(f.length, 1, "the reverse door fills");
    }

    /// @dev A price above the decayed mark is a new high: the mark and its time reset to it
    function test_reverse_aNewHighResetsTheMarkAndItsTime() public {
        _keepFresh();
        _buy(3_000e6);
        DataTypes.OtcSnapshot memory w = meta.otcSnapshot(id);
        assertEq(w.mark, s0, "the mark starts at the first street price");
        _warpToNextBlockAt(vm.getBlockTimestamp() + 40 days);
        uint256 s1 = _street(id);
        _buy(1e6); // any touch runs the observer
        w = meta.otcSnapshot(id);
        assertEq(w.mark, s1, "the decayed mark fell under the street price, which is the new high");
        assertEq(w.markTime, vm.getBlockTimestamp(), "and its time is now");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              A held push (the held-inventory bound)         */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    struct Held {
        int256 p1;
        uint256 hold;
        uint256 bound;
        uint256 deskUsd;
    }

    /// @dev An actor with 5,000 USDC of fiat pushes the street price down with a 3,000 USDC mint, holds the push
    /// for a time set against the moment the reverse door re-opens at the pushed price, and sells everything.
    /// p1 is the USDC it receives, less the push, less what the inventory is worth at the price before the push.
    function _heldPush(bool deskOn, bool toggle, int256 afterReopen) internal returns (Held memory r) {
        _keepFresh();
        uint256 inv = _buy(5_000e6);
        _nextBlock();
        // the mark decays until the door is open at this price, and a day more
        _warpToNextBlockAt(_reopenTime(_street(id), meta.otcSnapshot(id)) + 1 days);
        uint256 sOpen = _street(id);
        if (deskOn) _post(0, sOpen / 2);
        uint256 push = 3_000e6;
        uint256 pushFiat = _buy(push);
        uint256 tPush = vm.getBlockTimestamp();
        _nextBlock();
        uint256 tReopen = _reopenTime(_street(id), meta.otcSnapshot(id));
        uint256 target = afterReopen < 0 ? tReopen - uint256(-afterReopen) : tReopen + uint256(afterReopen);
        _warpToNextBlockAt(target);
        if (toggle) {
            // the Allocator switches the door off and on again
            _post(0, 0);
            _nextBlock();
            _post(0, _street(id) / 2);
            _nextBlock();
        }
        uint256 hUBefore = _hU(id);
        uint256 out = _sell(inv + pushFiat);
        r.deskUsd = hUBefore - _hU(id);
        r.hold = target - tPush;
        r.p1 = int256(out) - int256(push) - int256(_val(inv, sOpen));
        r.bound = Math.mulDiv(_val(inv, sOpen) + push, GAMMA_20BPS * r.hold, 1e18 * DECAY);
    }

    /// @dev While the push is younger than the decay allows, the desk fills nothing and a switch off and on
    /// changes nothing: the actor does exactly as with the desk off
    function test_reverse_heldPushNotAcceptedByRearm() public {
        uint256 snap = vm.snapshotState();
        Held memory off = _heldPush(false, false, -1 days);
        vm.revertToState(snap);
        Held memory on = _heldPush(true, false, -1 days);
        vm.revertToState(snap);
        Held memory rearmed = _heldPush(true, true, -1 days);
        vm.revertToState(snap);
        assertEq(on.deskUsd, 0, "the door is shut while the push is young");
        assertEq(rearmed.deskUsd, 0, "and a switch off and on does not open it");
        assertEq(on.p1, off.p1, "the same result as with the desk off");
        assertEq(rearmed.p1, off.p1, "also after the switch");
        assertLt(off.p1, 0, "not vacuous: the push loses with the desk off");
    }

    /// @dev Once the door has re-opened, the actor's gain over the no-profit line stays within the held-push bound
    function test_reverse_heldPushGainWithinTheBound() public {
        int256[3] memory after_ = [int256(1), int256(1 days), int256(5 days)];
        for (uint256 i = 0; i < after_.length; i++) {
            uint256 snap = vm.snapshotState();
            Held memory off = _heldPush(false, false, after_[i]);
            vm.revertToState(snap);
            Held memory on = _heldPush(true, false, after_[i]);
            vm.revertToState(snap);
            assertGt(on.deskUsd, 0, "not vacuous: the door re-opened and filled");
            int256 cap = (off.p1 > 0 ? off.p1 : int256(0)) + int256(on.bound);
            assertLe(on.p1, cap, "profit stays within the held-push bound");
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The forward pump (recorded residual)         */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev An actor with 20,000 USDC of fiat sells e of it through the core, which lifts the street price, and
    /// the next block buys the desk's whole forward capacity at the lifted price. Returns its result at the
    /// pre-pump price, with the fiat it holds valued there
    function _pump(bool deskOn, uint256 e, uint256 w)
        internal
        returns (int256 p1, uint256 sOpen, uint256 sPumped, uint256 deskFilled)
    {
        uint256 inv = _buy(20_000e6);
        _nextBlock();
        sOpen = _street(id);
        if (deskOn) _post(sOpen, 0);
        _nextBlock();
        uint256 eFiat = Math.mulDiv(e, sOpen, 1e6);
        assertLe(eFiat, inv, "the actor holds what it sells");
        uint256 got = _sell(eFiat);
        _nextBlock();
        sPumped = _street(id);
        (uint256 bought, Fill[] memory fills) = _buyFills(w);
        for (uint256 k = 0; k < fills.length; k++) {
            deskFilled += fills[k].filled;
        }
        p1 = int256(got) - int256(w) + int256(_val(bought, sOpen)) - int256(_val(eFiat, sOpen));
    }

    /// @dev At parity the forward door lets a pump pay: the result is bounded by the capacity times the pump's
    /// price move, which is the recorded residual. It is a mark-to-the-pre-pump-price figure: it becomes a loss to
    /// the vault only if the fiat has an outside buyer at that price
    function test_forward_pumpStaysWithinTheRecordedResidual() public {
        uint256 capacity = 35_000e6;
        uint256[3] memory es = [uint256(4_000e6), 8_000e6, 16_000e6];
        for (uint256 i = 0; i < es.length; i++) {
            uint256 snap = vm.snapshotState();
            (int256 on, uint256 sOpen, uint256 sPumped, uint256 filled) = _pump(true, es[i], capacity);
            vm.revertToState(snap);
            (int256 off,,,) = _pump(false, es[i], capacity);
            vm.revertToState(snap);
            // the desk's fill, not the request, is the capacity the pump can buy at the lifted price
            int256 residual = int256(Math.mulDiv(filled, sPumped - sOpen, sOpen));
            emit log_named_uint("desk forward fill, USDC 6dp", filled);
            assertGt(filled, 0, "not vacuous: the desk filled");
            assertLe(filled, MAX_CAPPED_FILL, "the cap on the desk's effect on nav() limits one forward fill");
            assertLe(on, residual, "within the fill times the price move");
            assertGt(on, off, "the desk pays the buyer more than the core would");
            emit log_named_int("pump result with the desk on, USDC 6dp", on);
        }
    }

    /// @dev When the mint price is more than the pump below the street price, the forward fill clears at it and
    /// the actor ends at or below the desk-off result and below zero
    function test_forward_pumpIsALossWhenTheMintPriceIsBelowTheStreet() public {
        uint256[3] memory es = [uint256(4_000e6), 8_000e6, 16_000e6];
        for (uint256 i = 0; i < es.length; i++) {
            uint256 snap = vm.snapshotState();
            _strengthen(800);
            (int256 on,,,) = _pump(true, es[i], 35_000e6);
            vm.revertToState(snap);
            _strengthen(800);
            (int256 off,,,) = _pump(false, es[i], 35_000e6);
            vm.revertToState(snap);
            vm.clearMockedCalls();
            assertLe(on, off > 0 ? off : int256(0), "at or below the desk-off result");
            assertLt(on, 0, "a loss");
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The observer's edges                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A currency admitted at a rate of about 1e11 fiat per USD has a street price past the snapshot word.
    /// Swaps still run through the core, the snapshot saturates, and both doors stay shut with no revert
    function test_observer_saturatesFailClosed() public {
        // The VARQ pool opens at the rate, and only the token order with the fiat token below USDC can open at a
        // rate this large. Throwaway currencies move the factory nonce until the next fiat token sorts below USDC.
        for (uint256 i = 0; i < 8; i++) {
            if (vm.computeCreateAddress(address(factory), vm.getNonce(address(factory))) < Addresses.USDC) break;
            string memory padName = string.concat("PAD", vm.toString(i));
            rateSource = _gateFor(padName);
            _fillFloat(GENESIS_FLOAT);
            _createCurrency(padName, PROVISION, GAMMA_20BPS, ALPHA_BPS);
        }
        rateSource = _gateFor("BIG");
        uint256 bigRate = 1e29; // 1e11 fiat per USD, WAD: above the uint96 maximum of the snapshot word
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(bigRate));
        _fillFloat(GENESIS_FLOAT);
        bytes32 bid = _createCurrency("BIG", PROVISION, GAMMA_20BPS, ALPHA_BPS, bigRate / 20);
        meta.pushToHub(bid, 10_000e6);
        assertGt(_street(bid), type(uint96).max, "not vacuous: the street price overflows the word");
        OtcRawPost.post(address(meta), bid, _street(bid) / 2, _street(bid) / 2);

        uint256 hUBefore = _hU(bid);
        uint256 fiat = _asRouter(bid, 1_000e6, address(router), true);
        assertGt(fiat, 0, "the expansion ran through the core");
        assertEq(_hU(bid), hUBefore, "the forward door stayed shut");
        assertEq(meta.otcSnapshot(bid).sBlock, type(uint96).max, "the snapshot saturated");

        _nextBlock();
        uint256 usd = router.contraction(bid, fiat / 2, address(router));
        assertGt(usd, 0, "the contraction ran through the core");
        assertEq(_hU(bid), hUBefore, "and the reverse door stayed shut");
        assertEq(meta.otcSnapshot(bid).sBlock, type(uint96).max, "the snapshot is still saturated");
        // the next block's observer still saturates, and the saturated block never fills
        assertEq(new ViFiLens(meta).otcDesk(bid).fwdDoor == DataTypes.OtcDoor.Saturated, true, "the lens agrees");
    }

    /// @dev The setter reads the street price off the currency's own vpAMM hook
    function test_setter_readsTheStreetPriceFromTheVpammHook() public {
        address pm = makeAddr("pm");
        PriceHookStub priceHook = new PriceHookStub();
        priceHook.setReserves(1e18, 1e18); // price 1, so rho is 1e18 either way round
        SupplyStub ft = new SupplyStub(2_000e18);
        SupplyStub rt = new SupplyStub(1e18);
        VifiGovernance g = _deployGovernance(address(this));
        MetaVifiOtcProbe probe = MetaVifiOtcProbe(
            CoreProxy.wrap(
                address(new MetaVifiOtcProbe(Addresses.USDC, pm, address(g), _terminationParams())), _rampParams()
            )
        );
        g.bindMetaVifi(address(probe));
        bytes32 pid = keccak256("PROBE");
        probe.seedCurrency(pid, address(ft), address(rt), false, GAMMA_20BPS, address(priceHook));
        // A genesis the setter's capacity and reference checks can read: no parked FT and no hub, a rate of 1 and a
        // premium of 0.1, so the reverse reference is far below the street price the stub pool gives
        probe.seedGenesis(pid, address(new FreshRateStub(1e18)), 1_000e6, 0.1e18, 1e18, 0.5e18);

        uint256 street = 2_000e18 + 1e18; // the protocol rate plus the pool price
        uint256 minPrice = street / 2;
        vm.expectRevert(abi.encodeWithSelector(PRICE_TOO_LOW, minPrice - 1, minPrice));
        probe.setOtcPrices(pid, minPrice - 1, 0);
        probe.setOtcPrices(pid, minPrice, minPrice);
        assertEq(probe.otc(pid).pFwd, minPrice, "accepted at the bound");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Two currencies                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Two currencies touched in one block each fill at their own street price and keep their own mark
    function test_otc_twoCurrenciesOneBlock() public {
        rateSource = _gateFor("GHS");
        _fillFloat(GENESIS_FLOAT);
        bytes32 id2 = _createCurrency("GHS", PROVISION, GAMMA_20BPS, ALPHA_BPS, 880e18);
        meta.pushToHub(id2, 20_000e6);
        uint256 sA = _street(id);
        uint256 sB = _street(id2);
        assertGt(sB, sA + 100e18, "not vacuous: the two street prices differ");
        _post(sA / 2, sA / 2);
        OtcRawPost.post(address(meta), id2, sB / 2, sB / 2);
        _nextBlock();

        vm.recordLogs();
        _asRouter(id, 100e6, address(router), true); // A is touched first
        _asRouter(id2, 100e6, address(router), true);
        Fill[] memory f = _fills(vm.getRecordedLogs());
        assertEq(f.length, 2, "both filled");
        assertEq(f[0].fmr, sA, "A fills at its own street price");
        assertEq(f[1].fmr, sB, "B fills at its own, not A's snapshot");
        assertEq(meta.otcSnapshot(id).mark, sA, "A keeps its own mark");
        assertEq(meta.otcSnapshot(id2).mark, sB, "B keeps its own mark");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The lens's read                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The lens names each door's state, and the state agrees with what a fill does
    function test_lens_doorStatesAgreeWithFills() public {
        ViFiLens lens = new ViFiLens(meta);
        uint256 fiat = _buy(1_000e6);
        _nextBlock();
        uint256 s = _street(id);

        DataTypes.OtcDeskView memory d = lens.otcDesk(id);
        assertEq(uint256(d.fwdDoor), uint256(DataTypes.OtcDoor.Off), "both off at first");
        assertEq(uint256(d.revDoor), uint256(DataTypes.OtcDoor.Off));
        assertEq(d.sLive, s, "the live street price");
        assertEq(d.sBlock, s, "the block price is the live one before the block's first touch");
        assertEq(d.mpLive, _mintPrice(id), "the live mint price");

        _post(s + 1, s);
        d = lens.otcDesk(id);
        assertEq(uint256(d.fwdDoor), uint256(DataTypes.OtcDoor.PriceAboveStreet), "forward price above the street");
        assertEq(uint256(d.revDoor), uint256(DataTypes.OtcDoor.Open), "reverse at the street is open");
        assertEq(d.reverseReopensAt, vm.getBlockTimestamp(), "and needs no wait");
        (, Fill[] memory f) = _buyFills(10e6);
        assertEq(f.length, 0, "forward does not fill");
        (, f) = _sellFills(fiat / 100);
        assertEq(f.length, 1, "reverse fills");

        _nextBlock();
        _post(s / 2, s / 2);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(oR0 * 11 / 10));
        d = lens.otcDesk(id);
        assertEq(uint256(d.fwdDoor), uint256(DataTypes.OtcDoor.Crossed), "a mint price over the street shuts forward");
        assertEq(uint256(d.revDoor), uint256(DataTypes.OtcDoor.Crossed), "and reverse");
        vm.clearMockedCalls();

        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(true));
        d = lens.otcDesk(id);
        assertEq(uint256(d.fwdDoor), uint256(DataTypes.OtcDoor.RateClosed), "a stale rate shuts both");
        assertEq(uint256(d.revDoor), uint256(DataTypes.OtcDoor.RateClosed));
        vm.clearMockedCalls();
    }

    function test_lens_belowMarkAndMovedStates() public {
        _keepFresh();
        ViFiLens lens = new ViFiLens(meta);
        uint256 fiat = _buy(3_000e6);
        _nextBlock();
        _post(_street(id) / 2, _street(id) / 2);
        DataTypes.OtcDeskView memory d = lens.otcDesk(id);
        assertEq(uint256(d.revDoor), uint256(DataTypes.OtcDoor.BelowMark), "a fall of more than one fee shuts reverse");
        assertEq(uint256(d.fwdDoor), uint256(DataTypes.OtcDoor.Open), "forward has no mark rule");
        assertGt(d.reverseReopensAt, vm.getBlockTimestamp(), "and the date is in the future");
        (, Fill[] memory f) = _sellFills(fiat / 50);
        assertEq(f.length, 0, "the fill agrees");

        // a move after the block's first touch shuts both for the call
        _nextBlock();
        _post(0, 0);
        _buy(1e6);
        _buy(1_000e6);
        _post(_street(id) / 2, _street(id) / 2);
        d = lens.otcDesk(id);
        assertEq(uint256(d.fwdDoor), uint256(DataTypes.OtcDoor.Moved), "past the band");
        assertEq(uint256(d.revDoor), uint256(DataTypes.OtcDoor.Moved));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              The earlier attacks, desk on and off          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    int256 internal ledUsd;
    int256 internal ledFiat;

    function _resetLedger() internal {
        ledUsd = 0;
        ledFiat = 0;
    }

    function _lBuy(uint256 usd) internal {
        uint256 f = _buy(usd);
        ledUsd -= int256(usd);
        ledFiat += int256(f);
    }

    function _lSell(uint256 fiatIn) internal {
        uint256 u = _sell(fiatIn);
        ledUsd += int256(u);
        ledFiat -= int256(fiatIn);
    }

    /// @dev The actor's result at a fixed mark: its USDC flow, plus the fiat it holds valued at the mark
    function _pnl(uint256 mark) internal view returns (int256) {
        return ledUsd + int256(_val(uint256(ledFiat), mark));
    }

    function _noProfitOver(int256 on, int256 off) internal pure returns (bool) {
        return on <= (off > 0 ? off : int256(0));
    }

    /// @dev Both doors posted around the street price. The actor buys the desk's whole forward capacity, pushes
    /// the street price down in the same block, and sells everything the next block
    function _bothDoors(bool deskOn, uint256 extra, uint256 gapBps, uint256 strengthBps) internal returns (int256) {
        _resetLedger();
        if (strengthBps != 0) _strengthen(strengthBps);
        uint256 sOpen = _street(id);
        if (deskOn) _post(sOpen, sOpen * (10_000 - gapBps) / 10_000);
        _nextBlock();
        _lBuy(35_000e6);
        _lBuy(extra);
        _nextBlock();
        _lSell(uint256(ledFiat));
        return _pnl(sOpen);
    }

    function test_attack_bothDoorsWithASmallPushEndAtOrBelowDeskOff() public {
        uint256[4] memory extras = [uint256(1_500e6), 2_500e6, 3_000e6, 4_500e6];
        uint256[3] memory gaps = [uint256(40), 80, 100];
        uint256[2] memory strengths = [uint256(0), 800];
        for (uint256 s = 0; s < strengths.length; s++) {
            for (uint256 e = 0; e < extras.length; e++) {
                for (uint256 g = 0; g < gaps.length; g++) {
                    uint256 snap = vm.snapshotState();
                    int256 on = _bothDoors(true, extras[e], gaps[g], strengths[s]);
                    vm.revertToState(snap);
                    int256 off = _bothDoors(false, extras[e], gaps[g], strengths[s]);
                    vm.revertToState(snap);
                    vm.clearMockedCalls();
                    assertTrue(_noProfitOver(on, off), "the desk adds no profit over the no-desk result");
                }
            }
        }
    }

    /// @dev The same episode repeated, with the Allocator re-posting around the new street price each time
    function test_attack_multiEpisodeRatchetEndsAtOrBelowDeskOff() public {
        uint256[4] memory extras = [uint256(2_000e6), 2_500e6, 3_000e6, 3_500e6];
        uint256 snap = vm.snapshotState();
        int256 on = _ratchet(true, extras);
        vm.revertToState(snap);
        int256 off = _ratchet(false, extras);
        vm.revertToState(snap);
        assertTrue(_noProfitOver(on, off), "no cumulative profit");
        assertLt(on, 0, "not vacuous: the episodes cost the actor");
    }

    function _ratchet(bool deskOn, uint256[4] memory extras) internal returns (int256) {
        _resetLedger();
        uint256 sStart = _street(id);
        for (uint256 i = 0; i < extras.length; i++) {
            uint256 sNow = _street(id);
            if (deskOn) _post(sNow, sNow * 9_920 / 10_000);
            _nextBlock();
            _lBuy(10_000e6);
            _lBuy(extras[i]);
            _nextBlock();
            _lSell(uint256(ledFiat));
        }
        return _pnl(sStart);
    }

    /// @dev Reverse only. The actor mints a push and sells the next block: the grid of prices and push sizes
    function test_attack_pushGridEndsAtOrBelowDeskOff() public {
        uint256[5] memory gaps = [uint256(0), 50, 100, 200, 500];
        uint256[6] memory pushes = [uint256(500e6), 1_000e6, 3_000e6, 5_000e6, 10_000e6, 50_000e6];
        for (uint256 g = 0; g < gaps.length; g++) {
            for (uint256 p = 0; p < pushes.length; p++) {
                uint256 snap = vm.snapshotState();
                int256 on = _pushOnly(true, gaps[g], pushes[p]);
                vm.revertToState(snap);
                int256 off = _pushOnly(false, gaps[g], pushes[p]);
                vm.revertToState(snap);
                assertTrue(_noProfitOver(on, off), "the desk adds no profit over the no-desk result");
            }
        }
    }

    function _pushOnly(bool deskOn, uint256 gapBps, uint256 m) internal returns (int256) {
        _resetLedger();
        uint256 sOpen = _street(id);
        if (deskOn) _post(0, sOpen * (10_000 - gapBps) / 10_000);
        _nextBlock();
        _lBuy(m);
        _nextBlock();
        _lSell(uint256(ledFiat));
        return _pnl(sOpen);
    }

    /// @dev Pump the street price with held fiat, buy the forward capacity at the pump, push it down with a mint,
    /// and sell everything to the reverse door. Closed to USDC, so there is no unrealised mark in the result
    function _pumpBuyPushSell(bool deskOn, uint256 pumpUsd, uint256 extra) internal returns (int256) {
        _lBuy(20_000e6);
        _nextBlock();
        uint256 sOpen = _street(id);
        uint256 inv = uint256(ledFiat);
        _resetLedger();
        ledFiat = int256(inv);
        if (deskOn) _post(sOpen, sOpen * 9_950 / 10_000);
        _nextBlock();
        _lSell(Math.mulDiv(pumpUsd, sOpen, 1e6));
        _nextBlock();
        _lBuy(35_000e6);
        if (extra != 0) _lBuy(extra);
        _nextBlock();
        _lSell(uint256(ledFiat));
        return _pnl(sOpen);
    }

    function test_attack_pumpBuyPushSellEndsAtOrBelowDeskOff() public {
        uint256[2] memory pumps = [uint256(8_000e6), 16_000e6];
        uint256[2] memory extras = [uint256(0), 3_000e6];
        for (uint256 i = 0; i < pumps.length; i++) {
            for (uint256 j = 0; j < extras.length; j++) {
                uint256 snap = vm.snapshotState();
                _resetLedger();
                int256 on = _pumpBuyPushSell(true, pumps[i], extras[j]);
                vm.revertToState(snap);
                _resetLedger();
                int256 off = _pumpBuyPushSell(false, pumps[i], extras[j]);
                vm.revertToState(snap);
                assertTrue(_noProfitOver(on, off), "no profit");
            }
        }
    }

    /// @dev A user routed to the desk after someone else moved the street price earlier in the block does no worse
    /// than with the desk off
    function test_attack_inBlockStalenessDoesNotHarmAnHonestUser() public {
        uint256 fiat = _buy(10_000e6);
        _nextBlock();
        uint256 sOpen = _street(id);
        uint256 snap = vm.snapshotState();

        // an exit after another actor minted in the same block
        _buy(5_000e6);
        uint256 offExit = _sell(fiat / 2);
        vm.revertToState(snap);
        _post(0, sOpen / 2);
        _buy(5_000e6);
        uint256 onExit = _sell(fiat / 2);
        vm.revertToState(snap);
        assertGe(onExit, offExit, "the exit is paid no less than the core pays");

        // a buy after another actor exited in the same block
        _post(0, 0);
        _sell(fiat / 3);
        uint256 offBuy = _buy(2_000e6);
        vm.revertToState(snap);
        _post(sOpen / 2, 0);
        _sell(fiat / 3);
        uint256 onBuy = _buy(2_000e6);
        vm.revertToState(snap);
        assertGe(onBuy, offBuy, "the buy gets no less fiat than the core gives");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Bounded fuzz                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Every fill clears on the vault's side and within a band of the live street price: forward at or below
    /// the live mint price and at least a band under the lower of the mint and street prices, reverse at or above
    /// the street price and at most a band over it
    /// @dev Unoptimized, 1,000 runs took 3.06 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_fillPricesAreOnTheVaultsSide(
        uint256 pushUsd,
        uint256 sizeUsd,
        uint256 strengthBps,
        bool pushDown
    ) public {
        pushUsd = bound(pushUsd, 0, 1_500e6);
        sizeUsd = bound(sizeUsd, 1e6, 3_000e6);
        strengthBps = bound(strengthBps, 0, 1_500);
        uint256 fiat = _buy(2_000e6);
        _nextBlock();
        // the first touch is a plain call, then a move, then the doors are posted
        if (pushDown) _buy(pushUsd + 1e6);
        else _sell(Math.min(fiat / 4, Math.mulDiv(pushUsd + 1e6, _street(id), 1e6)));
        if (strengthBps != 0) _strengthen(strengthBps);
        uint256 s = _street(id);
        _post(s / 2, s / 2);
        uint256 mp = _mintPrice(id);

        vm.recordLogs();
        _buy(sizeUsd);
        Fill[] memory fw = _fills(vm.getRecordedLogs());
        for (uint256 i = 0; i < fw.length; i++) {
            assertLe(fw[i].fmr, mp, "forward at or below the mint price");
            assertLe(fw[i].fmr, s, "and the street price");
            assertGe(fw[i].fmr * 10_000, (mp < s ? mp : s) * (10_000 - TAU_BPS), "within a band of the lower");
        }
        vm.recordLogs();
        _sell(Math.min(_ftOf(address(router)), Math.mulDiv(sizeUsd, s, 1e6)));
        Fill[] memory rv = _fills(vm.getRecordedLogs());
        for (uint256 i = 0; i < rv.length; i++) {
            assertGe(rv[i].fmr, s, "reverse at or above the street price");
            assertLe(rv[i].fmr * 10_000, s * (10_000 + TAU_BPS), "within a band of it");
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The other paths                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A depth call is the one other path that mints in a live currency. At parity it leaves both terms of the
    /// street price alone, so it cannot move the price an OTC entry in the same block reads. Off parity it moves
    /// the protocol rate by less than one band, which the depth call's own bound on the vault's value keeps
    function test_otherPaths_addDepthDoesNotMoveTheStreetPrice() public {
        _nextBlock();
        uint256 sBefore = _street(id);
        uint256 pRBefore = _pR(meta, id);
        keeper.addDepth(id, 500e6, 0, type(uint160).max);
        assertEq(_pR(meta, id), pRBefore, "the protocol rate at parity");
        assertEq(_street(id), sBefore, "the street price at parity");
    }

    /// @dev Off parity a depth call moves the street price by more than one band, so it records the block's price
    /// before it moves it: the desk stays shut for the rest of the block, and a first touch after it does not take
    /// the moved price as the block's
    function test_otherPaths_addDepthRunsTheObserver() public {
        _strengthen(800);
        _nextBlock();
        meta.setOtcFloors(id, 0.6e18, 0); // leaves room under the capacity cap for what addDepth parks
        _post(_street(id) / 2, 0);
        uint256 sBefore = _street(id);
        keeper.addDepth(id, 500e6, 0, type(uint160).max);

        DataTypes.OtcSnapshot memory w = meta.otcSnapshot(id);
        assertEq(w.sBlock, sBefore, "the block price is the one before the depth call");
        assertEq(w.blockLow, uint32(block.number), "recorded in this block");
        uint256 sAfter = _street(id);
        uint256 moved = sAfter > sBefore ? sAfter - sBefore : sBefore - sAfter;
        assertGt(moved * 10_000, sBefore * TAU_BPS, "not vacuous: the depth call moved the price past one band");
        (, Fill[] memory f) = _buyFills(50e6);
        assertEq(f.length, 0, "the desk is shut for the rest of the block");
    }

    /// @dev A depth removal exercises a pair at the supply ratio and leaves the pool price, so it does not move the
    /// street price either way
    function test_otherPaths_removeDepthDoesNotMoveTheStreetPrice() public {
        _keepFresh();
        keeper.addDepth(id, 500e6, 0, type(uint160).max);
        _warpToNextBlockAt(vm.getBlockTimestamp() + 8 days);
        uint256 sBefore = _street(id);
        keeper.removeDepth(id, 1e18);
        uint256 moved = _street(id) > sBefore ? _street(id) - sBefore : sBefore - _street(id);
        assertLe(moved * 1e6, sBefore, "no more than a millionth, which is rounding");
    }

    /// @dev A termination closes the currency's OTC entries before it moves anything, so the unwind cannot move the
    /// price an OTC entry reads: the entry refuses by name
    function test_otherPaths_terminationClosesTheOtcEntries() public {
        _post(_street(id) / 2, _street(id) / 2);
        meta.cosignTermination(id);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated, "not vacuous: the currency is terminated");

        fundUSDC(address(router), 100e6);
        uint256 hUBefore = _hU(id);
        (bool ok,) = address(router).call(abi.encodeCall(router.expansion, (id, 100e6, address(router))));
        assertFalse(ok, "the expansion entry is closed");
        (ok,) = address(router).call(abi.encodeCall(router.contraction, (id, 1e18, address(router))));
        assertFalse(ok, "and the contraction entry");
        assertEq(_hU(id), hUBefore, "no fill");
    }
}
