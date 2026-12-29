// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {OtcRawPost} from "test/utils/OtcRawPost.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {IOTCDesk} from "src/interfaces/core/IOTCDesk.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice The setters bound the OTC desk's reach: the reverse door's price against the served rate plus the
/// currency's opening premium, the fee a posted price needs, a fresh rate, and a quarter of the provision as the most
/// the forward door can sell and the reverse door can pay
/// @dev Fork tests on fee-bearing NGN currencies. Each refusal is tested at its exact edge, on a currency whose
/// FT is currency0 of its pools and on one whose FT is currency1, for both doors. The currency `id` is the
/// fixture's, `idB` is one registered with the opposite token order
contract OtcDoorBoundsTest is OtcDeskFixture {
    bytes4 internal constant PRICE_TOO_LOW = bytes4(keccak256("Core__OtcPriceTooLow(uint256,uint256)"));
    bytes4 internal constant FEE_TOO_LOW = bytes4(keccak256("Core__OtcFeeTooLow(uint256,uint256)"));
    bytes4 internal constant RATE_NOT_USABLE = bytes4(keccak256("Core__OtcRateNotUsable()"));
    bytes4 internal constant REVERSE_BELOW_REFERENCE =
        bytes4(keccak256("Core__OtcReverseBelowReference(uint256,uint256)"));
    bytes4 internal constant FORWARD_CAPACITY_TOO_HIGH =
        bytes4(keccak256("Core__OtcForwardCapacityTooHigh(uint256,uint256)"));
    bytes4 internal constant HUB_TOO_HIGH = bytes4(keccak256("Core__OtcHubTooHigh(uint256,uint256)"));

    /// @dev The registered fee of the fixture's currencies, 20 bps, and four of them, WAD
    uint256 internal constant FOUR_FEES = 4 * GAMMA_20BPS;

    /// @dev A quarter of the fixture's 100,000 USDC provision, USDC 6 dp
    uint256 internal constant CAP = 25_000e6;

    /// @dev The fixture's genesis rate and premium, WAD
    uint256 internal rate0;
    uint256 internal premium0;

    /// @dev A currency registered with the opposite token order to `id`
    bytes32 internal idB;

    function setUp() public virtual override {
        super.setUp();
        rate0 = _oR(meta, id);
        premium0 = meta.currency(id).premium;
        idB = _currencyWithTheOtherOrder();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Registers currencies until one has the opposite token order to `id`; the FT address depends on the
    /// factory's nonce, so the order alternates unpredictably
    function _currencyWithTheOtherOrder() internal returns (bytes32 other) {
        bool want = !meta.currency(id).ftIsCurrency0;
        for (uint256 i = 0; i < 12; i++) {
            string memory name = string.concat("ORD", vm.toString(i));
            rateSource = _gateFor(name);
            _fillFloat(GENESIS_FLOAT);
            other = _createCurrency(name, PROVISION, GAMMA_20BPS, ALPHA_BPS);
            meta.pushToHub(other, HUB);
            if (meta.currency(other).ftIsCurrency0 == want) return other;
        }
        revert("no currency with the other token order");
    }

    function _ids() internal view returns (bytes32[2] memory ids) {
        ids[0] = id;
        ids[1] = idB;
    }

    /// @dev Takes the hub down to the cap, so a reverse post is judged on its price alone
    function _hubToCap(bytes32 ccy) internal {
        uint256 hub = _hU(ccy);
        if (hub > CAP) meta.pullFromHub(ccy, hub - CAP);
    }

    function _mockRate(uint256 rate) internal {
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(rate));
    }

    /// @dev A new currency registered at a fee, hub empty
    function _currencyAtFee(string memory name, uint256 gamma) internal returns (bytes32 ccy) {
        rateSource = _gateFor(name);
        _fillFloat(GENESIS_FLOAT);
        ccy = _createCurrency(name, PROVISION, gamma, ALPHA_BPS);
    }

    /// @dev The reverse floor by the ruled formula, from literals: (rate + premium) x (1 - four fees), rounded up
    function _floorFor(uint256 rate, uint256 gamma) internal view returns (uint256) {
        return Math.ceilDiv((rate + premium0) * (1e18 - 4 * gamma), 1e18);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The reverse price floor                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev At the served rate the floor is 99.2% of the rate plus the premium: a post one unit under reverts with
    /// the floor in the error, a post at it is recorded
    function test_reverse_theFloorEdgeInBothTokenOrders() public {
        bytes32[2] memory ids = _ids();
        for (uint256 i = 0; i < 2; i++) {
            bytes32 ccy = ids[i];
            _withinCapacity(ccy); // so the forward price beside the reverse one is judged on its capacity alone
            uint256 floor = _floorFor(rate0, GAMMA_20BPS);
            assertEq(floor, Math.ceilDiv((rate0 + premium0) * 992, 1_000), "99.2% of the reference");
            assertEq(_minPRev(ccy), floor, "the helper and the formula agree");

            vm.expectRevert(abi.encodeWithSelector(REVERSE_BELOW_REFERENCE, floor - 1, floor));
            meta.setOtcPrices(ccy, 0, floor - 1);
            vm.expectRevert(abi.encodeWithSelector(REVERSE_BELOW_REFERENCE, floor - 1, floor));
            meta.setOtcPrices(ccy, _street(ccy), floor - 1); // a forward price beside it changes nothing

            meta.setOtcPrices(ccy, 0, floor);
            assertEq(meta.otc(ccy).pRev, floor, "recorded at the edge");
            assertEq(meta.otc(ccy).pFwd, 0, "the forward door stays off");
        }
    }

    /// @dev The floor rounds up: at a rate where the product is not a whole number of WAD the floor is the
    /// truncated value plus one, and the truncated value is refused
    function test_reverse_theFloorRoundsUp() public {
        _hubToCap(id);
        uint256 rate = rate0 + 1; // (rate + premium) x 0.992 then has a remainder
        _mockRate(rate);
        uint256 x = (rate + premium0) * (1e18 - FOUR_FEES);
        assertGt(mulmod(rate + premium0, 1e18 - FOUR_FEES, 1e18), 0, "not vacuous: the product has a remainder");
        uint256 truncated = x / 1e18;

        vm.expectRevert(abi.encodeWithSelector(REVERSE_BELOW_REFERENCE, truncated, truncated + 1));
        meta.setOtcPrices(id, 0, truncated);
        meta.setOtcPrices(id, 0, truncated + 1);
        assertEq(meta.otc(id).pRev, truncated + 1, "recorded at the rounded-up floor");
    }

    /// @dev The floor follows the served rate in both directions, with the premium added once
    function test_reverse_theFloorFollowsTheServedRate() public {
        _hubToCap(id);
        uint256[3] memory rates = [rate0 * 9 / 10, rate0 * 12 / 10, rate0 * 15 / 10];
        for (uint256 i = 0; i < rates.length; i++) {
            _mockRate(rates[i]);
            uint256 floor = _floorFor(rates[i], GAMMA_20BPS);
            vm.expectRevert(abi.encodeWithSelector(REVERSE_BELOW_REFERENCE, floor - 1, floor));
            meta.setOtcPrices(id, 0, floor - 1);
            meta.setOtcPrices(id, 0, floor);
            assertEq(meta.otc(id).pRev, floor, "recorded at the edge of the moved rate");
        }
    }

    /// @dev A purchase that pushes the street price down does not lower the floor: a reverse price at the pushed
    /// street price is refused, with the floor unchanged
    function test_reverse_aStreetPricePushDoesNotLowerTheFloor() public {
        bytes32[2] memory ids = _ids();
        for (uint256 i = 0; i < 2; i++) {
            bytes32 ccy = ids[i];
            _hubToCap(ccy);
            uint256 floorBefore = _minPRev(ccy);
            fundUSDC(address(router), 30_000e6);
            router.expansion(ccy, 30_000e6, address(router));
            _nextBlock();
            uint256 pushed = _street(ccy);
            assertLt(pushed, floorBefore * 99 / 100, "not vacuous: the street price is well under the floor");
            assertEq(_minPRev(ccy), floorBefore, "the floor did not move with the pool");

            vm.expectRevert(abi.encodeWithSelector(REVERSE_BELOW_REFERENCE, pushed, floorBefore));
            meta.setOtcPrices(ccy, 0, pushed);
        }
    }

    /// @dev The floor is four times the currency's fee below the reference, whatever the fee: at 30 bps and at the
    /// factory's ceiling of 5%
    function test_reverse_theFloorScalesWithTheFee() public {
        uint256[2] memory gammas = [uint256(0.003e18), 0.05e18];
        string[2] memory names = ["G30", "G500"];
        for (uint256 i = 0; i < 2; i++) {
            bytes32 ccy = _currencyAtFee(names[i], gammas[i]);
            uint256 floor = _floorFor(rate0, gammas[i]);
            assertEq(floor, Math.ceilDiv((rate0 + premium0) * (1e18 - 4 * gammas[i]), 1e18), "the formula");
            assertEq(_minPRev(ccy), floor, "the helper");
            vm.expectRevert(abi.encodeWithSelector(REVERSE_BELOW_REFERENCE, floor - 1, floor));
            meta.setOtcPrices(ccy, 0, floor - 1);
            meta.setOtcPrices(ccy, 0, floor);
            assertEq(meta.otc(ccy).pRev, floor, "recorded at the edge");
        }
        // 4 x 5% is 20% of the reference: the 5% currency's floor is 80%, the 30 bps one's 98.8%
        assertEq(_floorFor(rate0, 0.05e18), Math.ceilDiv((rate0 + premium0) * 8, 10), "80% at the ceiling fee");
    }

    /// @dev A post inside the half-street bound but under the reference is judged on the reference; one under the
    /// half-street bound is judged on that, which comes first
    function test_reverse_theHalfStreetBoundIsCheckedFirst() public {
        _hubToCap(id);
        uint256 half = _street(id) / 2;
        uint256 floor = _minPRev(id);
        assertLt(half, floor, "not vacuous: the reference is above half the street price");
        vm.expectRevert(abi.encodeWithSelector(PRICE_TOO_LOW, half - 1, half));
        meta.setOtcPrices(id, 0, half - 1);
        vm.expectRevert(abi.encodeWithSelector(REVERSE_BELOW_REFERENCE, half, floor));
        meta.setOtcPrices(id, 0, half);
    }

    /// @dev The forward door has no reference: any price from half the street price up is accepted, below the
    /// reverse floor too, while its capacity is inside the cap
    function test_forward_hasNoReferenceFloor() public {
        _withinCapacity();
        uint256 half = _street(id) / 2;
        assertLt(half, _minPRev(id), "not vacuous: below the reverse floor");
        meta.setOtcPrices(id, half, 0);
        assertEq(meta.otc(id).pFwd, half, "recorded");
    }

    /// @dev Any reverse price against any served rate: recorded exactly when it is at or above the floor
    function test_fuzz_reverse_postAgainstTheReference(uint256 rateBps, uint256 priceSeed, bool useOther) public {
        bytes32 ccy = useOther ? idB : id;
        _hubToCap(ccy);
        uint256 rate = rate0 * bound(rateBps, 9_000, 15_000) / 10_000;
        _mockRate(rate);
        uint256 floor = _floorFor(rate, GAMMA_20BPS);
        uint256 price = bound(priceSeed, _street(ccy) / 2, floor * 2);
        // a price near the edge is as likely as one far from it
        if (priceSeed % 3 == 0) price = floor - 2 + (priceSeed / 3) % 5;

        if (price < floor) vm.expectRevert(abi.encodeWithSelector(REVERSE_BELOW_REFERENCE, price, floor));
        meta.setOtcPrices(ccy, 0, price);
        if (price >= floor) assertEq(meta.otc(ccy).pRev, price, "recorded");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The fee floor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A fee one unit under 20 bps refuses a post of either door, with the fee and the floor in the error; 20
    /// bps passes. A zero post is allowed at any fee
    function test_fee_theFloorEdge() public {
        bytes32 low = _currencyAtFee("GLOW", GAMMA_20BPS - 1);
        uint256 s = _street(low);
        bytes memory refuse = abi.encodeWithSelector(FEE_TOO_LOW, GAMMA_20BPS - 1, GAMMA_20BPS);
        vm.expectRevert(refuse);
        meta.setOtcPrices(low, s, 0);
        vm.expectRevert(refuse);
        meta.setOtcPrices(low, 0, s * 2);
        vm.expectRevert(refuse);
        meta.setOtcPrices(low, s, s * 2);
        meta.setOtcPrices(low, 0, 0);

        bytes32 tenBps = _currencyAtFee("G10", 0.001e18);
        vm.expectRevert(abi.encodeWithSelector(FEE_TOO_LOW, 0.001e18, GAMMA_20BPS));
        meta.setOtcPrices(tenBps, _street(tenBps), 0);

        _withinCapacity();
        meta.setOtcPrices(id, _street(id), _minPRev(id));
        assertEq(meta.currency(id).gamma, GAMMA_20BPS, "the fixture's currency sits at the floor");
        assertEq(meta.otc(id).pRev, _minPRev(id), "20 bps is accepted");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      A fresh, settled rate                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Past the gate's staleness bound every non-zero post reverts, whichever door it names; a zero post is
    /// still allowed
    function test_rate_aStaleRateRefusesANonZeroPost() public {
        _withinCapacity();
        uint256 s = _street(id);
        uint256 floor = _minPRev(id);
        assertFalse(IRateSource(rateSource).isStale(id), "not vacuous: fresh now");
        meta.setOtcPrices(id, s, floor);

        vm.warp(vm.getBlockTimestamp() + 4 days);
        assertTrue(IRateSource(rateSource).isStale(id), "the rate is now stale");
        bytes memory refuse = abi.encodeWithSelector(RATE_NOT_USABLE);
        vm.expectRevert(refuse);
        meta.setOtcPrices(id, s, 0);
        vm.expectRevert(refuse);
        meta.setOtcPrices(id, 0, floor);
        vm.expectRevert(refuse);
        meta.setOtcPrices(id, s, floor);
        meta.setOtcPrices(id, 0, 0);
        assertEq(meta.otc(id).pRev, 0, "a zero post turns the door off while stale");
    }

    /// @dev An accepted print that is still pending refuses a non-zero post, until the poke commits it; a zero post
    /// is allowed meanwhile
    function test_rate_aPendingPrintRefusesANonZeroPost() public {
        _withinCapacity();
        uint256 s = _street(id);
        uint256 floor = _minPRev(id);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isPending.selector, id), abi.encode(true));
        bytes memory refuse = abi.encodeWithSelector(RATE_NOT_USABLE);
        vm.expectRevert(refuse);
        meta.setOtcPrices(id, s, 0);
        vm.expectRevert(refuse);
        meta.setOtcPrices(id, 0, floor);
        meta.setOtcPrices(id, 0, 0);

        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isPending.selector, id), abi.encode(false));
        meta.setOtcPrices(id, s, floor);
        assertEq(meta.otc(id).pRev, floor, "accepted once the print is committed");
    }

    /// @dev A price recorded before a print stays recorded after it: the setter does not clamp it. Posting it again
    /// is refused while it sits under the new floor
    function test_rate_aLaterPrintLeavesTheRecordedPriceAndRaisesTheFloor() public {
        _hubToCap(id);
        uint256 floor = _minPRev(id);
        meta.setOtcPrices(id, 0, floor);
        _mockRate(rate0 * 12 / 10);
        uint256 raised = _floorFor(rate0 * 12 / 10, GAMMA_20BPS);
        assertGt(raised, floor, "not vacuous: the floor rose");
        assertEq(meta.otc(id).pRev, floor, "the recorded price is untouched");
        vm.expectRevert(abi.encodeWithSelector(REVERSE_BELOW_REFERENCE, floor, raised));
        meta.setOtcPrices(id, 0, floor);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The forward door's capacity                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev At the genesis floor of zero the parked FT is worth about 35% of the provision, past the cap: the
    /// forward price is refused. At the lowest floor that brings it to the cap it is recorded, and one unit of floor
    /// lower is refused again, with the capacity and the cap in the error
    function test_forward_theCapacityEdgeInBothTokenOrders() public {
        bytes32[2] memory ids = _ids();
        for (uint256 i = 0; i < 2; i++) {
            bytes32 ccy = ids[i];
            uint256 s = _street(ccy);
            uint256 atZero = _forwardCapacity(ccy, 0);
            assertGt(atZero, CAP, "not vacuous: the default floor leaves more than the cap");
            vm.expectRevert(abi.encodeWithSelector(FORWARD_CAPACITY_TOO_HIGH, atZero, CAP));
            meta.setOtcPrices(ccy, s, 0);

            uint256 edge = _floorAtCap(ccy);
            assertGt(edge, 0, "a floor is needed");
            assertLe(_forwardCapacity(ccy, edge), CAP, "the edge floor is inside the cap");
            uint256 over = _forwardCapacity(ccy, edge - 1);
            assertGt(over, CAP, "one unit lower is past it");

            meta.setOtcFloors(ccy, edge - 1, 0); // the door is off, so the floor itself is not refused
            vm.expectRevert(abi.encodeWithSelector(FORWARD_CAPACITY_TOO_HIGH, over, CAP));
            meta.setOtcPrices(ccy, s, 0);
            vm.expectRevert(abi.encodeWithSelector(FORWARD_CAPACITY_TOO_HIGH, over, CAP));
            meta.setOtcPrices(ccy, s, _minPRev(ccy)); // naming the reverse door too changes nothing

            meta.setOtcFloors(ccy, edge, 0);
            meta.setOtcPrices(ccy, s, 0);
            assertEq(meta.otc(ccy).pFwd, s, "recorded at the edge");
        }
    }

    /// @dev The capacity is the parked FT's USDC value at the street price the currency opened at: the edge sits
    /// where the floor leaves 25,000 USDC of it, to within the rounding
    function test_forward_theEdgeIsAQuarterOfTheProvision() public {
        uint256 edge = _floorAtCap(id);
        DataTypes.Currency memory c = meta.currency(id);
        uint256 backedFiat = c.zF - Math.mulDiv(edge, _genesisZF(id), 1e18);
        uint256 usdc = Math.mulDiv(backedFiat, 1e6, c.genesisOr + c.premium);
        assertApproxEqAbs(usdc, CAP, 2, "25,000 USDC of parked FT above the floor");
        assertEq(CAP, c.provision / 4, "a quarter of the provision");
    }

    /// @dev While the forward price is posted the Curator's floor is held to the same cap: lowering it past the edge
    /// is refused, raising it is not. With the door off, or only the reverse door posted, any floor stands
    function test_floors_areHeldToTheCapWhileTheForwardDoorIsPosted() public {
        bytes32[2] memory ids = _ids();
        for (uint256 i = 0; i < 2; i++) {
            bytes32 ccy = ids[i];
            _hubToCap(ccy);
            uint256 edge = _floorAtCap(ccy);
            meta.setOtcFloors(ccy, edge, 0);
            meta.setOtcPrices(ccy, _street(ccy), _minPRev(ccy));

            uint256 over = _forwardCapacity(ccy, edge - 1);
            vm.expectRevert(abi.encodeWithSelector(FORWARD_CAPACITY_TOO_HIGH, over, CAP));
            meta.setOtcFloors(ccy, edge - 1, 0);
            vm.expectRevert(abi.encodeWithSelector(FORWARD_CAPACITY_TOO_HIGH, _forwardCapacity(ccy, 0), CAP));
            meta.setOtcFloors(ccy, 0, 0);
            meta.setOtcFloors(ccy, edge + 1, 0);
            meta.setOtcFloors(ccy, 1e18, 1e18);
            assertEq(meta.otc(ccy).floorZF, 1e18, "raising the floor is allowed");

            // only the reverse door posted: the forward capacity does not matter
            meta.setOtcPrices(ccy, 0, _minPRev(ccy));
            meta.setOtcFloors(ccy, 0, 0);
            assertEq(meta.otc(ccy).floorZF, 0, "a floor of zero stands while the forward door is off");
        }
    }

    /// @dev Any floor: a forward post is recorded exactly when the parked FT above it is within the cap
    function test_fuzz_forward_postAgainstTheCap(uint256 floorSeed, bool useOther) public {
        bytes32 ccy = useOther ? idB : id;
        uint256 floor = bound(floorSeed, 0, 1e18);
        if (floorSeed % 4 == 0) floor = _floorAtCap(ccy) - 1 + (floorSeed / 4) % 3;
        meta.setOtcFloors(ccy, floor, 0);
        uint256 capacity = _forwardCapacity(ccy, floor);
        uint256 s = _street(ccy);

        if (capacity > CAP) vm.expectRevert(abi.encodeWithSelector(FORWARD_CAPACITY_TOO_HIGH, capacity, CAP));
        meta.setOtcPrices(ccy, s, 0);
        if (capacity <= CAP) assertEq(meta.otc(ccy).pFwd, s, "recorded");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The reverse door's hub                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The fixture's hub of 40,000 USDC is past the cap: a reverse post is refused with the hub and the cap in
    /// the error. At the cap it is recorded, one unit over it is refused again
    function test_hub_theEdgeInBothTokenOrders() public {
        bytes32[2] memory ids = _ids();
        for (uint256 i = 0; i < 2; i++) {
            bytes32 ccy = ids[i];
            uint256 floor = _minPRev(ccy);
            assertEq(_hU(ccy), HUB, "not vacuous: the hub starts past the cap");
            vm.expectRevert(abi.encodeWithSelector(HUB_TOO_HIGH, HUB, CAP));
            meta.setOtcPrices(ccy, 0, floor);

            meta.pullFromHub(ccy, HUB - CAP);
            meta.setOtcPrices(ccy, 0, floor);
            assertEq(meta.otc(ccy).pRev, floor, "recorded with the hub at the cap");

            meta.setOtcPrices(ccy, 0, 0);
            meta.pushToHub(ccy, 1); // the door is off, so the push is not refused
            vm.expectRevert(abi.encodeWithSelector(HUB_TOO_HIGH, CAP + 1, CAP));
            meta.setOtcPrices(ccy, 0, floor);
        }
    }

    /// @dev While the reverse price is posted a push is refused past the cap, to the unit, and a pull never is. With
    /// the reverse door off a push is not refused, and a forward-only post does not look at the hub
    function test_hub_aPushIsHeldToTheCapWhileTheReverseDoorIsPosted() public {
        bytes32[2] memory ids = _ids();
        for (uint256 i = 0; i < 2; i++) {
            bytes32 ccy = ids[i];
            meta.pullFromHub(ccy, HUB - (CAP - 100));
            meta.setOtcPrices(ccy, 0, _minPRev(ccy));

            meta.pushToHub(ccy, 100);
            assertEq(_hU(ccy), CAP, "a push to exactly the cap");
            vm.expectRevert(abi.encodeWithSelector(HUB_TOO_HIGH, CAP + 1, CAP));
            meta.pushToHub(ccy, 1);
            assertEq(_hU(ccy), CAP, "the refused push moved nothing");
            meta.pullFromHub(ccy, 1);
            meta.pushToHub(ccy, 1);

            meta.setOtcPrices(ccy, 0, 0);
            meta.pushToHub(ccy, HUB); // the hub goes well past the cap with the reverse door off
            assertEq(_hU(ccy), CAP + HUB, "no limit with the door off");

            // a forward-only post does not read the hub
            meta.setOtcFloors(ccy, _floorAtCap(ccy), 0);
            meta.setOtcPrices(ccy, _street(ccy), 0);
            meta.pushToHub(ccy, 1);
            meta.pullFromHub(ccy, _hU(ccy));
        }
    }

    /// @dev Any hub: a reverse post is recorded exactly when the hub is at or under the cap
    function test_fuzz_hub_postAgainstTheCap(uint256 hubSeed, bool useOther) public {
        bytes32 ccy = useOther ? idB : id;
        uint256 hub = bound(hubSeed, 0, HUB);
        if (hubSeed % 4 == 0) hub = CAP - 1 + (hubSeed / 4) % 3;
        meta.pullFromHub(ccy, HUB - hub);
        uint256 floor = _minPRev(ccy);

        if (hub > CAP) vm.expectRevert(abi.encodeWithSelector(HUB_TOO_HIGH, hub, CAP));
        meta.setOtcPrices(ccy, 0, floor);
        if (hub <= CAP) assertEq(meta.otc(ccy).pRev, floor, "recorded");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      A zero post is free                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev In a state that breaks every bound at once (a stale rate, a hub and a forward capacity over the cap, a
    /// reverse price under the reference) a zero post is recorded and emits, so the Allocator can always turn the
    /// desk off. The state is one a valid post reaches: forward fills grow the hub, reverse fills grow the parked
    /// FT, a later print raises the reference, and the rate then goes stale
    function test_zeroPost_isAlwaysAllowed() public {
        vm.warp(vm.getBlockTimestamp() + 4 days);
        assertTrue(IRateSource(rateSource).isStale(id), "not vacuous: stale");
        assertGt(_forwardCapacity(id, 0), CAP, "not vacuous: capacity over the cap");
        assertGt(_hU(id), CAP, "not vacuous: hub over the cap");
        OtcRawPost.post(address(meta), id, 1e21, _minPRev(id) / 2);

        vm.expectEmit(address(meta));
        emit IOTCDesk.OtcPricesSet(id, 0, 0);
        meta.setOtcPrices(id, 0, 0);
        assertEq(meta.otc(id).pFwd, 0, "forward off");
        assertEq(meta.otc(id).pRev, 0, "reverse off");
    }

    /// @dev A currency under the fee floor cannot have a price posted, so a zero post there records nothing new but
    /// is not refused
    function test_zeroPost_isAllowedUnderTheFeeFloor() public {
        bytes32 low = _currencyAtFee("GZERO", GAMMA_20BPS - 1);
        vm.expectEmit(address(meta));
        emit IOTCDesk.OtcPricesSet(low, 0, 0);
        meta.setOtcPrices(low, 0, 0);
    }

    /// @dev Turning one door off and keeping the other counts as a non-zero post: the bounds apply to it
    function test_zeroPost_onlyBothZeroIsExempt() public {
        _withinCapacity();
        vm.warp(vm.getBlockTimestamp() + 4 days);
        vm.expectRevert(abi.encodeWithSelector(RATE_NOT_USABLE));
        meta.setOtcPrices(id, _street(id), 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Depth moves the desk too                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Both doors posted at the cap through the real setter
    function _postAtTheCap(bytes32 ccy) internal {
        _withinCapacity(ccy);
        meta.setOtcPrices(ccy, _street(ccy), _minPRev(ccy));
    }

    /// @dev addDepth mints a pair against the hub and pools only the pool's ratio of the fiat, so the rest stays
    /// parked: with the forward price posted at the cap it would take the forward capacity past it, and it reverts
    /// with the capacity it would have left. With the forward door off it is not refused
    function test_depth_addDepthIsHeldToTheForwardCap() public {
        bytes32[2] memory ids = _ids();
        for (uint256 i = 0; i < 2; i++) {
            bytes32 ccy = ids[i];
            _postAtTheCap(ccy);
            uint256 atTheCap = _forwardCapacity(ccy, meta.otc(ccy).floorZF);
            assertLe(atTheCap, CAP, "not vacuous: at the cap");

            uint256 snap = vm.snapshotState();
            meta.setOtcPrices(ccy, 0, _minPRev(ccy)); // forward door off
            keeper.addDepth(ccy, 500e6, 0, type(uint160).max);
            uint256 over = _forwardCapacity(ccy, meta.otc(ccy).floorZF);
            assertGt(over, CAP, "not vacuous: the call takes the capacity past the cap");
            if (i == 0) assertEq(over, 25_452_380_953, "the capacity the call leaves, USDC 6 dp");
            vm.revertToState(snap);

            vm.expectRevert(abi.encodeWithSelector(FORWARD_CAPACITY_TOO_HIGH, over, CAP));
            keeper.addDepth(ccy, 500e6, 0, type(uint160).max);
        }
    }

    /// @dev removeDepth books its dollars to the hub: with the reverse price posted at the cap it reverts with the
    /// hub it would have left. With the reverse door off it is not refused
    function test_depth_removeDepthIsHeldToTheHubCap() public {
        bytes32[2] memory ids = _ids();
        for (uint256 i = 0; i < 2; i++) {
            bytes32 ccy = ids[i];
            _postAtTheCap(ccy);
            assertEq(_hU(ccy), CAP, "not vacuous: the hub is at the cap");

            uint256 snap = vm.snapshotState();
            meta.setOtcPrices(ccy, _street(ccy), 0); // reverse door off
            (, uint256 usdcToHub) = keeper.removeDepth(ccy, 100e18);
            assertGt(usdcToHub, 0, "not vacuous: the call adds to the hub");
            uint256 over = _hU(ccy);
            assertEq(over, CAP + usdcToHub, "the hub after the call");
            if (i == 0) assertEq(over, 25_100_000_000, "the hub the call leaves, USDC 6 dp");
            vm.revertToState(snap);

            vm.expectRevert(abi.encodeWithSelector(HUB_TOO_HIGH, over, CAP));
            keeper.removeDepth(ccy, 100e18);
        }
    }

    /// @dev The Allocator who must remove depth while the reverse price is posted posts the forward price alone
    /// first, removes the depth, and then fits the hub before posting the reverse price again
    function test_depth_removeDepthAfterTurningTheReverseDoorOff() public {
        _postAtTheCap(id);
        meta.setOtcPrices(id, _street(id), 0);
        keeper.removeDepth(id, 100e18);
        assertGt(_hU(id), CAP, "the hub is past the cap with the reverse door off");
        vm.expectRevert(abi.encodeWithSelector(HUB_TOO_HIGH, _hU(id), CAP));
        meta.setOtcPrices(id, 0, _minPRev(id));
        meta.pullFromHub(id, _hU(id) - CAP);
        meta.setOtcPrices(id, 0, _minPRev(id));
    }

    /// @dev A depth call that does not raise the balance the posted door reads is not refused: addDepth with only
    /// the reverse price posted, and removeDepth with only the forward price posted, past the cap
    function test_depth_aCallIsNotRefusedForADoorItDoesNotTouch() public {
        _postAtTheCap(id);
        uint256 snap = vm.snapshotState();
        meta.setOtcPrices(id, 0, _minPRev(id)); // reverse only: the hub is at the cap and addDepth lowers it
        keeper.addDepth(id, 500e6, 0, type(uint160).max);
        assertLt(_hU(id), CAP, "addDepth spent hub dollars");
        vm.revertToState(snap);

        meta.setOtcPrices(id, _street(id), 0); // forward only: removeDepth does not raise the parked FT past the cap
        (uint256 rExercised,) = keeper.removeDepth(id, 100e18);
        assertGt(rExercised, 0, "removeDepth ran");
    }

    /// @dev A reverse fill adds to the parked fiat, so the forward capacity can drift over the cap with the forward
    /// price posted. A 0.5 USDC push to the hub does not touch the parked fiat and is not refused for that drift
    function test_depth_aPushIsNotRefusedForForwardDriftItDidNotCause() public {
        _postAtTheCap(id);
        _nextBlock();
        deal(address(meta.currency(id).ft), address(router), 1_000e18);
        router.contraction(id, 1_000e18, address(router)); // a reverse fill: the parked fiat grows, the hub pays
        uint256 floor = meta.otc(id).floorZF;
        assertGt(_forwardCapacity(id, floor), CAP, "not vacuous: the forward capacity drifted over the cap");
        assertLt(_hU(id), CAP, "not vacuous: the hub is under the cap");

        meta.pushToHub(id, 5e5);
    }

    /// @dev A forward fill adds to the hub, so the hub can drift over the cap with the reverse price posted. An
    /// addDepth spends hub dollars and adds none, and is not refused for that drift
    function test_depth_addDepthIsNotRefusedForHubDriftItDidNotCause() public {
        _postAtTheCap(id);
        meta.setOtcFloors(id, 0.9e18, 0); // room under the forward cap for what addDepth parks
        _nextBlock();
        fundUSDC(address(router), 2_000e6);
        router.expansion(id, 2_000e6, address(router)); // a forward fill: the hub grows
        assertGt(_hU(id), CAP, "not vacuous: the hub drifted over the cap");
        assertGt(meta.otc(id).pRev, 0, "not vacuous: the reverse price is posted");

        keeper.addDepth(id, 500e6, 0, type(uint160).max);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        The test helper                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The helper the fill suites post prices with lays the struct out as the setter does, so a price it writes
    /// reads back through `otc()` and the setter's own write is the same words
    function test_rawPost_laysTheStructOutAsTheSetterDoes() public {
        _withinCapacity();
        uint256 s = _street(id);
        uint256 floor = _minPRev(id);
        meta.setOtcPrices(id, s, floor);
        bytes32 base = keccak256(abi.encode(id, OtcRawPost.OTC_OF_SLOT));
        bytes32 word0 = vm.load(address(meta), base);
        bytes32 word1 = vm.load(address(meta), bytes32(uint256(base) + 1));

        OtcRawPost.post(address(meta), id, 0, 0);
        OtcRawPost.post(address(meta), id, s, floor);
        assertEq(vm.load(address(meta), base), word0, "the first word");
        assertEq(vm.load(address(meta), bytes32(uint256(base) + 1)), word1, "the second word");
        DataTypes.OtcState memory o = meta.otc(id);
        assertEq(o.pFwd, s, "pFwd");
        assertEq(o.pRev, floor, "pRev");
        assertEq(o.floorZF, _floorAtCap(id), "the floor is kept");

        OtcRawPost.floors(address(meta), id, 0.5e18);
        assertEq(meta.otc(id).floorZF, 0.5e18, "floors");
        assertEq(meta.otc(id).pFwd, s, "floors keeps the prices");
        assertEq(meta.otc(id).pRev, floor, "floors keeps the prices");
    }
}
