// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Vm} from "@forge-std/Vm.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {OtcRawPost} from "test/utils/OtcRawPost.sol";
import {HookDeltaProbe, TestSwapper} from "./TestSwapper.sol";
import {CallbackCaller} from "./VARQ.t.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {IVARQ} from "src/interfaces/core/IVARQ.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {VARQMath} from "src/math/VARQMath.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {IHookEvents} from "@uniswap-hooks/src/interfaces/IHookEvents.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The fixture and helpers both exact-out suites share: an NGN core with two currencies,
/// one at `gamma = 0` and one with a fee, so the gross-up (D121) is exercised both ways, and the
/// brute-force search for the least input the bounded-overcharge properties measure against.
abstract contract VARQExactIOBase is ForkFixture {
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 60_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant FEE = 3e15; // 0.3%, under the factory's MAX_GAMMA
    uint256 internal constant FLOOR_F25 = 0.25e18;
    /// @dev A floor this close to the genesis level leaves the desk about 0.1% of the parked book to sell, far under
    /// what the NAV cap allows, so the floor binds first.
    uint256 internal constant FLOOR_NEAR_GENESIS = 0.999e18;
    /// @dev A request the desk fills whole inside the NAV cap: USDC 6 dp, and the fiat it buys, WAD
    uint256 internal constant SMALL_USDC = 20e6;
    uint256 internal constant SMALL_FIAT = 20_000e18;
    /// @dev D120's bounds on an exact-out expansion's input over the least, in raw USDC units.
    uint256 internal constant MAX_OVERCHARGE_NO_FEE = 2;
    uint256 internal constant MAX_OVERCHARGE = 3;

    MetaVifi internal metaVifi;
    CallbackCaller internal caller;
    TestSwapper internal swapper;
    address internal rateSource;
    bytes32 internal id; // gamma = 0
    bytes32 internal idFee; // gamma = FEE
    address internal alice = makeAddr("alice");

    function setUp() public virtual override {
        super.setUp();
        rateSource = _gateFor("NGN");
        metaVifi = _deployGovernedCore(RR_MAX);
        metaVifi.setVault(lp);
        metaVifi.listAdapter(
            address(new ERC4626Adapter(address(metaVifi), Addresses.USDC, Addresses.MORPHO_PRIME_USDC)),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        ViFiFactory factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        id = _admit(_params("NGN", 0));
        idFee = _admit(_params("TKN", FEE));

        caller = new CallbackCaller(Addresses.POOL_MANAGER, address(metaVifi));
        swapper = new TestSwapper(Addresses.POOL_MANAGER, address(metaVifi));
        fundUSDC(address(caller), 2_000_000e6);
        fundUSDC(address(swapper), 2_000_000e6);
    }

    function _params(string memory code, uint256 gamma) internal returns (ViFiFactory.CurrencyParams memory) {
        return _params(code, gamma, rateSource, PROVISION, PREMIUM);
    }

    /// @dev Admits `code` to the fixture's gate, which every currency here reads through.
    function _params(string memory code, uint256 gamma, address source, uint256 provision, uint256 premium)
        internal
        returns (ViFiFactory.CurrencyParams memory)
    {
        _gateFor(code);
        return ViFiFactory.CurrencyParams({
            currencyName: code,
            rwaFiat: Addresses.CNGN,
            rateSource: source,
            issuer: issuer,
            provision: provision,
            premium: premium,
            buffer: BUFFER,
            gamma: gamma,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(_deployHookFor(SSAMM_A)),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _ft(bytes32 cid) internal view returns (IERC20) {
        return IERC20(address(metaVifi.currency(cid).ft));
    }

    function _usdc(address who) internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(who);
    }

    function _pick(bool fee) internal view returns (bytes32) {
        return fee ? idFee : id;
    }

    /// @dev The core holds exactly the FT its parked book claims: every rounding surplus is booked.
    function _assertBooks(bytes32 cid) internal view {
        assertEq(_ft(cid).balanceOf(address(metaVifi)), metaVifi.currency(cid).zF, "the core's FT is exactly Z_F");
    }

    /// @dev Exact-in expansion output for `usdcIn` from the current state, state restored.
    function _exactInFt(bytes32 cid, uint256 usdcIn) internal returns (uint256 ftOut) {
        uint256 snap = vm.snapshotState();
        ftOut = caller.expand(cid, -int256(usdcIn), alice);
        vm.revertToState(snap);
    }

    /// @dev Mocks `O_R` to `P_R * pct / 100`, so `FR = 100/pct` and `lambda = FR`.
    function _setFr(bytes32 cid, uint256 pct) internal {
        _setFrOn(cid, rateSource, pct);
    }

    /// @dev `_setFr` on the rate source `source`, which must be `cid`'s own.
    function _setFrOn(bytes32 cid, address source, uint256 pct) internal {
        uint256 rate = Math.mulDiv(_pR(metaVifi, cid), pct, 100);
        vm.mockCall(source, abi.encodeWithSelector(IRateSource.rate.selector, cid), abi.encode(rate));
    }

    /// @dev The least gross USDC whose exact-in expansion yields at least `want`, by brute force over
    /// exact-in from the current state: `charged` must clear, and the search widens below it until
    /// an input falls short, then bisects. Exact-in's output never falls as its input rises.
    function _leastUsdcIn(bytes32 cid, uint256 want, uint256 charged) internal returns (uint256) {
        uint256 hi = charged;
        uint256 step = 8;
        uint256 lo = charged > step ? charged - step : 0;
        while (lo > 0 && _exactInFt(cid, lo) >= want) {
            hi = lo;
            step *= 2;
            lo = charged > step ? charged - step : 0;
        }
        while (hi - lo > 1) {
            uint256 mid = (lo + hi) / 2;
            if (_exactInFt(cid, mid) >= want) hi = mid;
            else lo = mid;
        }
        return hi;
    }

    /// @dev Runs an exact-out expansion of `want` from the current state and restores it, then
    /// checks D120 against exact-in: the output is exact, the input clears the target, the books
    /// hold, and the input is within the bound of the least. Returns the overcharge in raw units.
    function _assertBoundedExactOut(bytes32 cid, uint256 want) internal returns (uint256 over) {
        uint256 snap = vm.snapshotState();
        (uint256 usdcIn, uint256 ftOut) = caller.expandIO(cid, int256(want), alice);
        _assertBooks(cid);
        vm.revertToState(snap);
        assertEq(ftOut, want, "exact output");
        assertGe(_exactInFt(cid, usdcIn), want, "the input clears the target exact-in");
        over = usdcIn - _leastUsdcIn(cid, want, usdcIn);
        uint256 cap = metaVifi.currency(cid).gamma == 0 ? MAX_OVERCHARGE_NO_FEE : MAX_OVERCHARGE;
        assertLe(over, cap, "the overcharge over the least input is bounded");
    }

    /// @dev Runs an exact-out contraction of `usdcWant` and checks D123 under D121's ceiling: the
    /// payout is exact, `S_U` falls by the ceiling gross, and the fee it books is the rest, which is
    /// exactly `ceil(gross*gamma)`, the fee exact-in books on the same gross.
    function _assertContractionFee(bytes32 cid, uint256 usdcWant) internal {
        DataTypes.Currency memory c = metaVifi.currency(cid);
        uint256 aliceBefore = _usdc(alice);
        (, uint256 usdcOut) = caller.contractIO(cid, int256(usdcWant), alice);
        DataTypes.Currency memory a = metaVifi.currency(cid);
        uint256 gross = c.sU - a.sU;
        uint256 booked = (a.qU + a.bU) - (c.qU + c.bU);
        uint256 ceilFee = Math.mulDiv(gross, c.gamma, 1e18, Math.Rounding.Ceil);
        assertEq(usdcOut, usdcWant, "reports the target");
        assertEq(_usdc(alice) - aliceBefore, usdcWant, "pays exactly the target");
        assertEq(gross, Math.mulDiv(usdcWant, 1e18, 1e18 - c.gamma, Math.Rounding.Ceil), "the ceiling gross");
        assertEq(booked, gross - usdcWant, "the fee is the rest of the gross");
        assertEq(booked, ceilFee, "exactly the fee's ceiling");
        _assertBooks(cid);
    }

    /// @dev `C_U = S_U - S_R`, 6 dp, as `CoreLib.headroom` reads it.
    function _cU(bytes32 cid) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(cid);
        return c.sU - c.rt.totalSupply() / USDC_TO_WAD;
    }

    /// @dev The caller buys FT for itself so it can exit it.
    function _stock(bytes32 cid, uint256 usdcIn) internal returns (uint256) {
        return caller.expand(cid, -int256(usdcIn), address(caller));
    }
}

/// @notice VARQ exact-in and exact-out in both directions (vificore-tech-spec section 13, D120-D126):
/// exact-out delivers exactly the output asked for at an input rounded up and within a few raw
/// units of the least, exact-in is unchanged, and every rounding lands on the protocol's books.
contract VARQExactIOTest is VARQExactIOBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Expansion, exact-out                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Exact-out delivers exactly the FT asked for, collects exactly the USDC it reports,
    /// and books the rounding surplus to `Z_F` (D120), with and without a fee.
    function test_expansion_exactOutDeliversExactly() public {
        for (uint256 i = 0; i < 2; i++) {
            bytes32 cid = _pick(i == 1);
            uint256 want = 1_000_000e18;
            uint256 aliceBefore = _ft(cid).balanceOf(alice);
            uint256 usdcBefore = _usdc(address(caller));
            uint256 zFBefore = metaVifi.currency(cid).zF;
            (uint256 usdcIn, uint256 ftOut) = caller.expandIO(cid, int256(want), alice);
            assertEq(ftOut, want, "reports the target");
            assertEq(_ft(cid).balanceOf(alice) - aliceBefore, want, "delivers exactly the target");
            assertEq(usdcBefore - _usdc(address(caller)), usdcIn, "collects exactly what it reports");
            assertGe(metaVifi.currency(cid).zF, zFBefore, "the surplus, if any, went to Z_F");
            _assertBooks(cid);
        }
    }

    /// @notice D120's bounded overcharge: the reported USDC in, spent exact-in, yields at least the
    /// target, and it is at most 2 raw units over the least input that does (4 with a fee), found
    /// by searching exact-in. Exact-in is the function exact-out inverts.
    /// forge-config: default.fuzz.runs = 256
    function test_fuzz_expansion_exactOutOverchargeIsBounded(uint256 want, bool fee) public {
        _assertBoundedExactOut(_pick(fee), bound(want, 1e12, 40_000_000e18));
    }

    /// @notice Both of I2's branches (D122). At `FR = 2` the funding rate subsidises R: a small
    /// target stays on branch A and leaves the purse; a target past `C_U/(lambda-1)` lands on branch
    /// B and spends `C_U` to exactly zero, canon's "exactly zero" (`:236`). Both are exact and least.
    function test_expansion_exactOutAcrossTheBudgetThreshold() public {
        _setFr(id, 50);
        uint256 cU = _cU(id);
        assertGt(cU, 0, "not vacuous: a purse to spend");

        uint256 snap = vm.snapshotState();
        caller.expandIO(id, int256(10_000e18), alice);
        assertGt(_cU(id), 0, "branch A: the purse is not exhausted");
        vm.revertToState(snap);
        _assertBoundedExactOut(id, 10_000e18);

        uint256 big = 30_000_000e18;
        (, uint256 ftOut) = caller.expandIO(id, int256(big), alice);
        assertEq(ftOut, big, "exact on branch B");
        assertEq(_cU(id), 0, "branch B: the purse spent to exactly zero");
        _assertBooks(id);
        vm.revertToState(snap);
        _assertBoundedExactOut(id, big);
    }

    function test_expansion_exactOutAcrossTheOracleCrossing() public {
        bytes32 idTwentyBps = _admit(_params("CROSS", 0.002e18));
        for (uint256 i = 0; i < 4; i++) {
            bytes32 cid = i % 2 == 0 ? id : idTwentyBps;
            DataTypes.Currency memory c = metaVifi.currency(cid);
            uint256 pct = i < 2 ? 80 : 150;
            _setFr(cid, pct);
            uint256 crossing = c.rt.totalSupply() / USDC_TO_WAD;
            uint256 beforeCrossing = VARQMath.grossUp(crossing / 2, c.gamma);
            uint256 afterCrossing = VARQMath.grossUp(2 * crossing, c.gamma);
            _assertBoundedExactOut(cid, _exactInFt(cid, beforeCrossing));
            _assertBoundedExactOut(cid, _exactInFt(cid, afterCrossing));
        }
    }

    /// @notice The bounded-overcharge property over funding rates on both sides of par, so both
    /// branches and `lambda < 1` are all reached.
    /// forge-config: default.fuzz.runs = 256
    function test_fuzz_expansion_exactOutAcrossFundingRates(uint256 want, uint256 pct, bool fee) public {
        bytes32 cid = _pick(fee);
        _setFr(cid, bound(pct, 40, 250));
        _assertBoundedExactOut(cid, bound(want, 1e15, 40_000_000e18));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Contraction, exact-out                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice D123 on the books: exactly `U*` paid; `S_U` falls by the gross-up of `U*`; R supply by
    /// that times 1e12; the fee buckets take the difference; the core's FT is still `Z_F`.
    function test_contraction_exactOutPaysExactlyAndBooksTheGross() public {
        for (uint256 i = 0; i < 2; i++) {
            bytes32 cid = _pick(i == 1);
            _stock(cid, 10_000e6);
            uint256 usdcWant = 1_000e6;
            DataTypes.Currency memory c = metaVifi.currency(cid);
            uint256 gross = VARQMath.grossUp(usdcWant, c.gamma);
            uint256 rtBefore = c.rt.totalSupply();
            uint256 ftBefore = _ft(cid).balanceOf(address(caller));
            uint256 aliceBefore = _usdc(alice);

            (uint256 ftIn, uint256 usdcOut) = caller.contractIO(cid, int256(usdcWant), alice);

            DataTypes.Currency memory a = metaVifi.currency(cid);
            assertEq(usdcOut, usdcWant, "reports the target");
            assertEq(_usdc(alice) - aliceBefore, usdcWant, "pays exactly the target");
            assertEq(ftBefore - _ft(cid).balanceOf(address(caller)), ftIn, "collects exactly what it reports");
            assertEq(c.sU - a.sU, gross, "S_U falls by Delta_U = U*/(1-gamma), rounded up");
            assertEq(rtBefore - a.rt.totalSupply(), gross * USDC_TO_WAD, "Delta^opt_R = Delta_U");
            assertEq((a.qU + a.bU) - (c.qU + c.bU), gross - usdcWant, "the fee takes the rest");
            _assertBooks(cid);
        }
    }

    /// @notice Exact-out pays exactly; exact-in of the same FT pays within one raw unit of it (the
    /// root floors).
    /// forge-config: default.fuzz.runs = 256
    function test_fuzz_contraction_exactOutAgreesWithExactIn(uint256 usdcWant, bool fee) public {
        bytes32 cid = _pick(fee);
        _stock(cid, 20_000e6);
        usdcWant = bound(usdcWant, 1, 15_000e6);
        uint256 snap = vm.snapshotState();
        (uint256 ftIn, uint256 usdcOut) = caller.contractIO(cid, int256(usdcWant), alice);
        _assertBooks(cid);
        vm.revertToState(snap);
        assertEq(usdcOut, usdcWant, "exact output");
        uint256 viaIn = caller.contract_(cid, -int256(ftIn), alice);
        assertApproxEqAbs(viaIn, usdcWant, 1, "exact-in of the same FT pays the same, to a unit");
        _assertBooks(cid);
    }

    /// @notice D123's fee under the ceiling gross-up (D121), with and without a fee: exact payout,
    /// and a fee of exactly `ceil(gross*gamma)`.
    /// forge-config: default.fuzz.runs = 256
    function test_fuzz_contraction_exactOutFeeIsBounded(uint256 usdcWant, bool fee) public {
        bytes32 cid = _pick(fee);
        _stock(cid, 20_000e6);
        _assertContractionFee(cid, bound(usdcWant, 1, 15_000e6));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Round trips                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Exact-out in, exact-in out: the caller never gets back more USDC than it paid.
    /// forge-config: default.fuzz.runs = 256
    function test_fuzz_roundTrip_exactOutExpansionThenExactInContraction(uint256 want, bool fee) public {
        bytes32 cid = _pick(fee);
        want = bound(want, 1e18, 20_000_000e18);
        (uint256 usdcIn,) = caller.expandIO(cid, int256(want), address(caller));
        uint256 back = caller.contract_(cid, -int256(want), alice);
        assertLe(back, usdcIn, "the protocol never loses on the round trip");
        _assertBooks(cid);
    }

    /// @notice Exact-in in, exact-out out for the same dollars: taking the whole input back costs
    /// at least the FT the input bought, so the protocol never loses here either.
    /// forge-config: default.fuzz.runs = 256
    function test_fuzz_roundTrip_exactInExpansionThenExactOutContraction(uint256 usdcIn, bool fee) public {
        bytes32 cid = _pick(fee);
        _stock(cid, 20_000e6); // FT in hand past what the round trip needs
        usdcIn = bound(usdcIn, 1, 10_000e6);
        uint256 bought = caller.expand(cid, -int256(usdcIn), address(caller));
        (uint256 ftIn,) = caller.contractIO(cid, int256(usdcIn), alice);
        assertGe(ftIn, bought, "getting the whole input back costs at least what it bought");
        _assertBooks(cid);
    }

    /// @notice Exact-out both ways: expand exactly `F*`, then take back exactly the dollars paid.
    function test_roundTrip_exactOutBothWays() public {
        _stock(idFee, 20_000e6);
        (uint256 usdcIn,) = caller.expandIO(idFee, int256(5_000_000e18), address(caller));
        (uint256 ftIn,) = caller.contractIO(idFee, int256(usdcIn), alice);
        assertGe(ftIn, 5_000_000e18, "the dollars back cost at least the FT they bought");
        _assertBooks(idFee);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    OTC composite (D124)                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _otcFill(Vm.Log[] memory logs) internal pure returns (uint256 filled, uint256 moved) {
        bytes32 topic = keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)");
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic) {
                (,, filled, moved,) = abi.decode(logs[i].data, (uint256, uint256, uint256, uint256, uint256));
            }
        }
    }

    /// @dev The street price, `P_R + rho`
    function _street(bytes32 cid) internal view returns (uint256) {
        return _pR(metaVifi, cid) + _rho(metaVifi, cid);
    }

    /// @dev Opens the forward door in the next block, so the caller's own earlier purchase is not a move inside
    /// the block the fill runs in. The desk refuses to open at a zero fee, so every OTC test runs on `idFee`
    function _openForward(bytes32 cid) internal {
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + 2);
        OtcRawPost.post(address(metaVifi), cid, _street(cid) / 2, 0);
    }

    /// @dev Opens the reverse door a block and a month later, with the rate kept fresh, so the reverse mark has
    /// decayed past the fall the caller's own purchase caused
    function _armReverse(bytes32 cid) internal {
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + 30 days);
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
        OtcRawPost.post(address(metaVifi), cid, 0, _street(cid) / 2);
    }

    /// @dev The fees both buckets have booked, USDC 6 dp
    function _fees(bytes32 cid) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(cid);
        return c.qU + c.bU;
    }

    /// @notice A target the parked book covers fills OTC alone: nothing is minted, the vpAMM is not
    /// touched, the recipient gets exactly the target and the fill's surplus returns to `Z_F`.
    function test_otcForward_exactOutFillsWholeWithoutMinting() public {
        metaVifi.setOtcFloors(idFee, FLOOR_F25, 0); // before the door is posted: the setter holds a posted door to the cap
        _openForward(idFee);
        uint256 supplyBefore = _ft(idFee).totalSupply();
        vm.recordLogs();
        (uint256 usdcIn, uint256 ftOut) = caller.expandIO(idFee, int256(100_000e18), alice);
        (uint256 filled,) = _otcFill(vm.getRecordedLogs());
        assertEq(ftOut, 100_000e18, "exact output");
        assertEq(filled, usdcIn, "OTC filled the whole input");
        assertEq(_ft(idFee).totalSupply(), supplyBefore, "nothing minted");
        assertEq(_ft(idFee).balanceOf(alice), 100_000e18);
        _assertBooks(idFee);
    }

    /// @notice A target past the OTC cap fills the cap and sends the rest of the OUTPUT through the
    /// VARQ leg; the output is still exact and the input is the cap plus the VARQ leg's least gross.
    function test_otcForward_exactOutPartialFillSendsTheRestThroughVARQ() public {
        metaVifi.setOtcFloors(idFee, FLOOR_F25, 0); // before the door is posted: the setter holds a posted door to the cap
        _openForward(idFee);
        uint256 want = 60_000_000e18;
        uint256 snap = vm.snapshotState();
        uint256 supplyBefore = _ft(idFee).totalSupply();
        vm.recordLogs();
        (uint256 usdcIn, uint256 ftOut) = caller.expandIO(idFee, int256(want), alice);
        (uint256 filled, uint256 otcFt) = _otcFill(vm.getRecordedLogs());
        assertEq(ftOut, want, "exact output");
        assertGt(filled, 0, "OTC filled some");
        assertLt(otcFt, want, "and only some");
        assertLt(filled, usdcIn, "the rest of the input minted");
        assertGt(_ft(idFee).totalSupply(), supplyBefore, "the VARQ leg minted");
        _assertBooks(idFee);
        vm.revertToState(snap);
        _assertBoundedExactOut(idFee, want);
    }

    /// @notice A USDC target the Hub covers fills OTC alone: no exercise, exactly `U*` paid, and the
    /// fill's surplus returned to `H_U`, so the core's idle falls by exactly `U*` and the Hub by the target
    /// plus the fee the fill booked.
    function test_otcReverse_exactOutFillsWholeFromTheHub() public {
        _stock(idFee, 5_000e6);
        metaVifi.pushToHub(idFee, 20_000e6);
        _armReverse(idFee);
        uint256 rtBefore = metaVifi.currency(idFee).rt.totalSupply();
        uint256 idleBefore = _usdc(address(metaVifi));
        uint256 hUBefore = metaVifi.currency(idFee).hU;
        uint256 feesBefore = _fees(idFee);
        (uint256 ftIn, uint256 usdcOut) = caller.contractIO(idFee, int256(1_000e6), alice);
        assertEq(usdcOut, 1_000e6, "exact output");
        assertEq(_usdc(alice), 1_000e6);
        assertEq(metaVifi.currency(idFee).rt.totalSupply(), rtBefore, "no exercise");
        assertEq(idleBefore - _usdc(address(metaVifi)), 1_000e6, "idle falls by exactly the payout");
        assertEq(
            hUBefore - metaVifi.currency(idFee).hU,
            1_000e6 + _fees(idFee) - feesBefore,
            "the Hub paid the payout and the fee"
        );
        assertGt(ftIn, 0);
        _assertBooks(idFee);
    }

    /// @notice A USDC target past the Hub's cap fills the cap OTC and exits the rest of the OUTPUT.
    function test_otcReverse_exactOutPartialFillExitsTheRest() public {
        _stock(idFee, 5_000e6);
        metaVifi.pushToHub(idFee, 10e6);
        _armReverse(idFee);
        uint256 rtBefore = metaVifi.currency(idFee).rt.totalSupply();
        vm.recordLogs();
        (, uint256 usdcOut) = caller.contractIO(idFee, int256(500e6), alice);
        (uint256 filled,) = _otcFill(vm.getRecordedLogs());
        assertEq(usdcOut, 500e6, "exact output");
        assertEq(_usdc(alice), 500e6);
        assertGt(filled, 0, "OTC filled some");
        assertLt(metaVifi.currency(idFee).rt.totalSupply(), rtBefore, "the rest was exercised");
        _assertBooks(idFee);
    }

    /// @notice `Z_F` under its floor: the forward fill drains `Z_F`, so it does not route and the
    /// swap runs the VARQ path, in both modes. The reverse fill only raises `Z_F`, so no floor
    /// blocks it: it fills OTC in both modes and moves `Z_F` back up, still under the floor.
    function test_otc_zFUnderItsFloorBlocksOnlyTheForward() public {
        _stock(idFee, 5_000e6);
        metaVifi.pushToHub(idFee, 20_000e6);
        _openForward(idFee);
        swapper.expand(idFee, -int256(1_000e6), address(swapper)); // an OTC sell-down out of `Z_F`
        metaVifi.setOtcFloors(idFee, 1e18, 0); // the whole genesis book, which the sell-down went under
        uint256 floorLevel = _floorZFLevel(idFee);
        assertLt(metaVifi.currency(idFee).zF, floorLevel, "not vacuous: Z_F is under its floor");

        assertGt(metaVifi.otc(idFee).pFwd, 0, "not vacuous: the forward door is open");
        _assertVARQExpansion(idFee, -int256(1_000e6));
        _assertVARQExpansion(idFee, int256(100_000e18));

        IERC20 ft = _ft(idFee);
        vm.prank(address(caller));
        ft.transfer(address(swapper), 2_000_000e18);
        _armReverse(idFee);
        assertGt(metaVifi.otc(idFee).pRev, 0, "not vacuous: the reverse door is open");
        int256[2] memory amounts = [-int256(1_000e18), int256(10e6)];
        for (uint256 j = 0; j < 2; j++) {
            uint256 zFBefore = metaVifi.currency(idFee).zF;
            assertLt(zFBefore, floorLevel, "not vacuous: still under the floor");
            vm.recordLogs();
            swapper.contract_(idFee, amounts[j], alice);
            (uint256 filled,) = _otcFill(vm.getRecordedLogs());
            assertGt(filled, 0, "the buy-back fills OTC under the floor");
            assertEq(metaVifi.currency(idFee).zF, zFBefore + filled, "and moves Z_F up by the fiat it took");
            _assertBooks(idFee);
        }
    }

    /// @notice A positive `Z_R` floor disables neither direction: its level is `floorZR x genesis
    /// Z_R`, canon's genesis `Z_R` is zero, and no fill moves `Z_R`. Both fills route OTC in both
    /// modes at the highest `floorZR` the setter admits.
    function test_otc_positiveZRFloorDisablesNeitherDirection() public {
        _stock(idFee, 5_000e6);
        metaVifi.pushToHub(idFee, 20_000e6);
        metaVifi.setOtcFloors(idFee, 0, 1e18);
        assertEq(metaVifi.otc(idFee).floorZR, 1e18, "not vacuous: the R dial is at its cap");

        _openForward(idFee);
        int256[2] memory fwd = [-int256(1_000e6), int256(100_000e18)];
        for (uint256 j = 0; j < 2; j++) {
            uint256 zRBefore = metaVifi.currency(idFee).zR;
            vm.recordLogs();
            swapper.expand(idFee, fwd[j], address(swapper));
            (uint256 filled,) = _otcFill(vm.getRecordedLogs());
            assertGt(filled, 0, "the forward fills OTC");
            assertEq(metaVifi.currency(idFee).zR, zRBefore, "and does not move Z_R");
            _assertBooks(idFee);
        }

        IERC20 ft = _ft(idFee);
        vm.prank(address(caller));
        ft.transfer(address(swapper), 2_000_000e18);
        _armReverse(idFee);
        int256[2] memory rev = [-int256(1_000e18), int256(10e6)];
        for (uint256 j = 0; j < 2; j++) {
            uint256 zRBefore = metaVifi.currency(idFee).zR;
            vm.recordLogs();
            swapper.contract_(idFee, rev[j], alice);
            (uint256 filled,) = _otcFill(vm.getRecordedLogs());
            assertGt(filled, 0, "the reverse fills OTC");
            assertEq(metaVifi.currency(idFee).zR, zRBefore, "and does not move Z_R");
            _assertBooks(idFee);
        }
    }

    /// @notice The `Z_F` floor clips the forward fill exactly at the cap `(Z_F - floor - slack)`
    /// priced back through `p` and the fee, in both modes. The fill leaves the book at or above its
    /// floor, within the held-back slack and one raw unit of rounding, and a request the book above
    /// the floor covers still fills whole.
    function test_otcForward_clipsExactlyAtTheZFFloor() public {
        bytes32 cid = idFee;
        _openForward(cid);
        metaVifi.setOtcFloors(cid, FLOOR_NEAR_GENESIS, 0);
        uint256 floorLevel = _floorZFLevel(cid);
        assertGt(floorLevel, 0, "not vacuous: the floor retains a real level");
        uint256 cap = _forwardCap(cid);
        uint256 slack = _fmr(cid) / 1e6;
        int256[2] memory amounts = [-int256(cap + 1_000e6), int256(60_000_000e18)];
        for (uint256 j = 0; j < 2; j++) {
            uint256 snap = vm.snapshotState();
            uint256 zFBefore = metaVifi.currency(cid).zF;
            vm.recordLogs();
            caller.expandIO(cid, amounts[j], alice);
            (uint256 filled, uint256 otcFt) = _otcFill(vm.getRecordedLogs());
            // The OTC leg's own sell-down, apart from the VARQ leg's rounding sweep into `Z_F`.
            uint256 zFAfterFill = zFBefore - otcFt;
            assertEq(filled, cap, "the Z_F floor sized the fill");
            assertGe(zFAfterFill, floorLevel, "the floor held");
            // the held-back unit, the cap's floor and the fee's ceiling each leave at most one raw unit
            assertLe(zFAfterFill - floorLevel, 3 * slack, "and the book was sold down to it");
            assertGe(metaVifi.currency(cid).zF, floorLevel, "and holds after the whole swap");
            _assertBooks(cid);
            vm.revertToState(snap);

            int256 small = j == 0 ? -int256(SMALL_USDC) : int256(SMALL_FIAT);
            vm.recordLogs();
            (uint256 usdcIn,) = caller.expandIO(cid, small, alice);
            (filled,) = _otcFill(vm.getRecordedLogs());
            assertEq(filled, usdcIn, "a healthy book fills the whole request");
            vm.revertToState(snap);
        }
    }

    /// @dev The `Z_F` floor level, `floorZF x genesis Z_F`.
    function _floorZFLevel(bytes32 cid) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(cid);
        uint256 genesisZF = GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer).zF;
        return Math.mulDiv(metaVifi.otc(cid).floorZF, genesisZF, 1e18);
    }

    /// @dev The forward cap, mirrored from the current book: `(zF - floor - slack)` in USD at `p`,
    /// grossed up by the fee.
    function _forwardCap(bytes32 cid) internal view returns (uint256) {
        uint256 p = _fmr(cid);
        uint256 held = _floorZFLevel(cid) + p / 1e6;
        uint256 zF = metaVifi.currency(cid).zF;
        uint256 backed = zF > held ? zF - held : 0;
        return Math.mulDiv(Math.mulDiv(backed, 1e18, p), 1e18, 1e18 - metaVifi.currency(cid).gamma) / USDC_TO_WAD;
    }

    /// @dev The price a forward fill clears at on the block's first touch: the lower of the street and mint prices
    function _fmr(bytes32 cid) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(cid);
        uint256 rate = c.rateSource.rate(cid);
        uint256 funding = Math.mulDiv(_pR(metaVifi, cid), 1e18, rate);
        uint256 mintPrice = rate + Math.mulDiv(funding, _rho(metaVifi, cid), 1e18);
        uint256 street = _street(cid);
        return mintPrice < street ? mintPrice : street;
    }

    /// @dev One expansion through the VARQ pool: no OTC fill, and the VARQ leg minted.
    function _assertVARQExpansion(bytes32 cid, int256 amountSpecified) internal {
        uint256 supplyBefore = _ft(cid).totalSupply();
        vm.recordLogs();
        uint256 out = swapper.expand(cid, amountSpecified, address(swapper));
        (uint256 filled,) = _otcFill(vm.getRecordedLogs());
        assertEq(filled, 0, "no OTC fill");
        assertGt(out, 0, "the swap was served");
        assertGt(_ft(cid).totalSupply(), supplyBefore, "by the VARQ leg");
        _assertBooks(cid);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Expansion / Contraction                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The core emits `Expansion` on a direct call that bypasses the VARQ pool and on a
    /// swap through it, in both modes, with the swap's real legs.
    function test_expansion_emitsOnEveryEntryAndMode() public {
        for (uint256 i = 0; i < 2; i++) {
            bytes32 cid = _pick(i == 1);
            int256[2] memory amounts = [-int256(1_000e6), int256(100_000e18)];
            for (uint256 j = 0; j < 2; j++) {
                uint256 snap = vm.snapshotState();
                (uint256 usdcIn, uint256 ftOut) = caller.expandIO(cid, amounts[j], alice);
                vm.revertToState(snap);

                vm.expectEmit(address(metaVifi));
                emit IVARQ.Expansion(cid, alice, usdcIn, ftOut);
                caller.expandIO(cid, amounts[j], alice);
                vm.revertToState(snap);

                vm.expectEmit(address(metaVifi));
                emit IVARQ.Expansion(cid, Addresses.POOL_MANAGER, usdcIn, ftOut);
                swapper.expand(cid, amounts[j], address(swapper));
                vm.revertToState(snap);
            }
        }
    }

    /// @notice The core emits `Contraction` on a direct call and through the pool, in both modes,
    /// naming the caller that paid the FT.
    function test_contraction_emitsOnEveryEntryAndMode() public {
        for (uint256 i = 0; i < 2; i++) {
            bytes32 cid = _pick(i == 1);
            address hook = address(metaVifi.currency(cid).varqKey.hooks);
            _stock(cid, 5_000e6);
            IERC20 ft = _ft(cid);
            vm.prank(address(caller));
            ft.transfer(address(swapper), 1_000_000e18);
            int256[2] memory amounts = [-int256(1_000e18), int256(10e6)];
            for (uint256 j = 0; j < 2; j++) {
                uint256 snap = vm.snapshotState();
                (uint256 ftIn, uint256 usdcOut) = caller.contractIO(cid, amounts[j], alice);
                vm.revertToState(snap);

                vm.expectEmit(address(metaVifi));
                emit IVARQ.Contraction(cid, address(caller), ftIn, usdcOut);
                caller.contractIO(cid, amounts[j], alice);
                vm.revertToState(snap);

                vm.expectEmit(address(metaVifi));
                emit IVARQ.Contraction(cid, hook, ftIn, usdcOut);
                swapper.contract_(cid, amounts[j], alice);
                vm.revertToState(snap);
            }
        }
    }

    /// @notice An OTC fill is not an expansion: a partial fill's `Expansion` carries only the VARQ
    /// leg, and `OtcFilled` carries the rest.
    function test_expansion_eventExcludesTheOtcShare() public {
        metaVifi.setOtcFloors(idFee, FLOOR_F25, 0); // before the door is posted: the setter holds a posted door to the cap
        _openForward(idFee);
        uint256 want = 60_000_000e18;
        uint256 snap = vm.snapshotState();
        vm.recordLogs();
        (uint256 usdcIn,) = caller.expandIO(idFee, int256(want), alice);
        (uint256 filled, uint256 otcFt) = _otcFill(vm.getRecordedLogs());
        vm.revertToState(snap);
        assertGt(filled, 0, "not vacuous: OTC filled part");

        vm.expectEmit(address(metaVifi));
        emit IVARQ.Expansion(idFee, alice, usdcIn - filled, want - otcFt);
        caller.expandIO(idFee, int256(want), alice);
    }

    /// @notice An OTC-only fill never touches the vpAMM, and still runs only inside a lock (D105,
    /// amended 2026-09-28). It emits `OtcFilled` and no `Expansion`, and a contraction the Hub
    /// fills whole emits no `Contraction`.
    function test_otcOnlyFill_emitsOtcFilledAlone() public {
        _openForward(idFee);
        bytes32 expansionTopic = IVARQ.Expansion.selector;
        vm.recordLogs();
        caller.expand(idFee, -int256(1_000e6), alice);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        (uint256 filled,) = _otcFill(logs);
        assertEq(filled, 1_000e6, "OTC filled the whole request");
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics.length == 0 || logs[i].topics[0] != expansionTopic, "no Expansion");
        }

        _stock(idFee, 5_000e6);
        metaVifi.pushToHub(idFee, 20_000e6);
        _armReverse(idFee);
        bytes32 contractionTopic = IVARQ.Contraction.selector;
        vm.recordLogs();
        caller.contractIO(idFee, int256(1_000e6), alice);
        logs = vm.getRecordedLogs();
        (filled,) = _otcFill(logs);
        assertGt(filled, 0, "OTC filled the target");
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics.length == 0 || logs[i].topics[0] != contractionTopic, "no Contraction");
        }
    }

    /// @notice Exact-out runs only inside a lock too (D105, amended 2026-09-28): both directions
    /// revert `Core__NotInLock` outside one, before the sizing or the OTC branch runs.
    function test_exactOut_outsideALockReverts() public {
        _stock(id, 10_000e6);
        uint256 zFBefore = metaVifi.currency(id).zF;
        vm.startPrank(address(caller));
        vm.expectRevert(Errors.Core__NotInLock.selector);
        metaVifi.expansion(id, int256(1_000_000e18), alice, "");
        vm.expectRevert(Errors.Core__NotInLock.selector);
        metaVifi.contraction(id, int256(1_000e6), alice, "");
        vm.stopPrank();
        assertEq(metaVifi.currency(id).zF, zFBefore, "nothing booked");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Through the pool                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Exact-out through the VARQ pool (D125) in both directions: the recipient gets exactly
    /// the target, the swapper pays exactly what a direct call charges from the same state, the hook
    /// keeps nothing, and `HookSwap` reports the real amounts by currency, the input positive and
    /// the output negative.
    function test_pool_exactOutBothDirectionsMatchTheCore() public {
        for (uint256 i = 0; i < 2; i++) {
            bytes32 cid = _pick(i == 1);
            DataTypes.Currency memory c = metaVifi.currency(cid);
            address hook = address(c.varqKey.hooks);

            uint256 snap = vm.snapshotState();
            (uint256 directIn,) = caller.expandIO(cid, int256(2_000_000e18), address(caller));
            vm.revertToState(snap);
            uint256 before = _usdc(address(swapper));
            _expectHookSwap(cid, int128(int256(directIn)), -int128(2_000_000e18));
            uint256 got = swapper.expand(cid, int256(2_000_000e18), address(swapper));
            assertEq(got, 2_000_000e18, "exact FT out through the pool");
            assertEq(before - _usdc(address(swapper)), directIn, "the pool charges the core's input");
            assertEq(_ft(cid).balanceOf(address(swapper)), 2_000_000e18);

            snap = vm.snapshotState();
            IERC20 ft = _ft(cid);
            vm.prank(address(swapper));
            ft.transfer(address(caller), 2_000_000e18);
            (uint256 directFt,) = caller.contractIO(cid, int256(500e6), alice);
            vm.revertToState(snap);
            uint256 ftBefore = _ft(cid).balanceOf(address(swapper));
            _expectHookSwap(cid, -int128(500e6), int128(int256(directFt)));
            uint256 usdcOut = swapper.contract_(cid, int256(500e6), alice);
            assertEq(usdcOut, 500e6, "exact USDC out through the pool");
            assertEq(ftBefore - _ft(cid).balanceOf(address(swapper)), directFt, "the pool charges the core's FT");
            assertEq(_usdc(hook), 0, "the hook holds no USDC");
            assertEq(_ft(cid).balanceOf(hook), 0, "the hook holds no FT");
            _assertBooks(cid);
        }
    }

    /// @notice Both token orders of both pools. Which token sorts first is a property of the
    /// factory's deployment nonce, so the fixture's two currencies reach one order only (USDC before
    /// FT in the VARQ pool, FT before RT in the vpAMM). This constructs small currencies until it
    /// has one with each order flipped, then runs exact-out both ways through the VARQ pool there:
    /// the hook's exact-out delta mapping (D125) and the sizing's R-side arithmetic (D122) each have
    /// a branch per order.
    function test_pool_exactOutInBothTokenOrders() public {
        bytes32 rtFirst;
        bytes32 ftBeforeUsdc;
        for (uint256 i = 0; i < 16 && (rtFirst == bytes32(0) || ftBeforeUsdc == bytes32(0)); i++) {
            ViFiFactory.CurrencyParams memory p = _params(string.concat("P", vm.toString(i)), FEE);
            p.provision = 1_000e6;
            bytes32 cid = _admit(p);
            DataTypes.Currency memory c = metaVifi.currency(cid);
            if (!c.ftIsCurrency0 && rtFirst == bytes32(0)) rtFirst = cid;
            if (V4Currency.unwrap(c.varqKey.currency0) == address(c.ft) && ftBeforeUsdc == bytes32(0)) {
                ftBeforeUsdc = cid;
            }
        }
        assertTrue(rtFirst != bytes32(0) && ftBeforeUsdc != bytes32(0), "both flipped orders reached");
        _exactOutThroughThePool(rtFirst);
        _exactOutThroughThePool(ftBeforeUsdc);
    }

    /// @notice The VARQ hook ends every swap with no balance and no open delta, in both directions, in
    /// exact-in and exact-out, and in both currency orders of the VARQ pool. The core pays its output
    /// straight into the PoolManager, so the hook's only part is the settle that claims it: afterwards its
    /// deltas are zero in both currencies, it holds neither token, and the PoolManager has no synced
    /// currency left over.
    function test_pool_hookEndsEverySwapWithNoBalanceAndNoOpenDelta() public {
        // The fixture's own pool has one order; currencies are admitted until the other one turns up.
        bool idFtFirst = _ftIsCurrency0(id);
        bytes32 other;
        for (uint256 i = 0; i < 16 && other == bytes32(0); i++) {
            ViFiFactory.CurrencyParams memory p = _params(string.concat("D", vm.toString(i)), FEE);
            p.provision = 1_000e6;
            bytes32 cid = _admit(p);
            if (_ftIsCurrency0(cid) != idFtFirst) other = cid;
        }
        assertTrue(other != bytes32(0), "a pool of the other order was reached");

        HookDeltaProbe probe = new HookDeltaProbe(Addresses.POOL_MANAGER, address(metaVifi));
        fundUSDC(address(probe), 1_000_000e6);
        _assertHookClean(probe, id);
        _assertHookClean(probe, other);
    }

    function _ftIsCurrency0(bytes32 cid) internal view returns (bool) {
        DataTypes.Currency memory c = metaVifi.currency(cid);
        return V4Currency.unwrap(c.varqKey.currency0) == address(c.ft);
    }

    /// @dev Four swaps through cid's pool, each read while the lock is open: USDC in then FT in, exact-in,
    /// and the same two exact-out.
    function _assertHookClean(HookDeltaProbe probe, bytes32 cid) internal {
        address hook = address(metaVifi.currency(cid).varqKey.hooks);
        uint256 ftHeld = _ft(cid).balanceOf(address(probe));
        _assertReading(probe.swap(cid, true, -int256(1_000e6)), "usdc in, exact-in");
        ftHeld = _ft(cid).balanceOf(address(probe)) - ftHeld;
        assertGt(ftHeld, 0, "the buy delivered FT");
        _assertReading(probe.swap(cid, false, -int256(ftHeld / 2)), "ft in, exact-in");
        _assertReading(probe.swap(cid, true, int256(10_000e18)), "usdc in, exact-out");
        _assertReading(probe.swap(cid, false, int256(1e6)), "ft in, exact-out");
        assertEq(_usdc(hook), 0, "the hook ends with no USDC");
        assertEq(_ft(cid).balanceOf(hook), 0, "the hook ends with no FT");
    }

    function _assertReading(HookDeltaProbe.Reading memory r, string memory label) internal pure {
        assertGt(r.out, 0, string.concat("not vacuous: ", label));
        assertEq(r.hookUsdcDelta, 0, string.concat("no open USDC delta: ", label));
        assertEq(r.hookFtDelta, 0, string.concat("no open FT delta: ", label));
        assertEq(r.hookUsdc, 0, string.concat("no USDC balance: ", label));
        assertEq(r.hookFt, 0, string.concat("no FT balance: ", label));
        assertEq(r.syncedCurrency, address(0), string.concat("nothing left synced: ", label));
    }

    function _exactOutThroughThePool(bytes32 cid) internal {
        uint256 want = 50_000e18;
        uint256 charged;
        {
            // Bounded input, against exact-in from the same state.
            uint256 snap = vm.snapshotState();
            uint256 before = _usdc(address(swapper));
            swapper.expand(cid, int256(want), address(swapper));
            charged = before - _usdc(address(swapper));
            vm.revertToState(snap);
            assertGe(_exactInFt(cid, charged), want, "the charge clears the target exact-in");
            assertLe(charged - _leastUsdcIn(cid, want, charged), MAX_OVERCHARGE, "within the bound of the least");
        }
        uint256 usdcBefore = _usdc(address(swapper));
        _expectHookSwap(cid, int128(int256(charged)), -int128(int256(want)));
        uint256 got = swapper.expand(cid, int256(want), address(swapper));
        uint256 usdcIn = usdcBefore - _usdc(address(swapper));
        assertEq(got, want, "exact FT out");
        assertEq(_ft(cid).balanceOf(address(swapper)), want, "delivered");
        _assertBooks(cid);

        uint256 usdcWanted = 10e6;
        uint256 ftCharged;
        {
            uint256 snap = vm.snapshotState();
            uint256 ftBefore = _ft(cid).balanceOf(address(swapper));
            swapper.contract_(cid, int256(usdcWanted), alice);
            ftCharged = ftBefore - _ft(cid).balanceOf(address(swapper));
            vm.revertToState(snap);
        }
        uint256 aliceBefore = _usdc(alice);
        _expectHookSwap(cid, -int128(int256(usdcWanted)), int128(int256(ftCharged)));
        uint256 usdcOut = swapper.contract_(cid, int256(usdcWanted), alice);
        assertEq(usdcOut, usdcWanted, "exact USDC out");
        assertEq(_usdc(alice) - aliceBefore, usdcWanted, "paid");
        _assertBooks(cid);
        assertGt(usdcIn, 0, "not vacuous");
        assertGt(ftCharged, 0, "not vacuous");
    }

    /// @dev Expects the next swap's `HookSwap` from cid's VARQ hook, with the USDC and FT amounts signed
    /// as `IHookEvents` defines them and placed by the pool's currency order.
    function _expectHookSwap(bytes32 cid, int128 usdcAmount, int128 ftAmount) internal {
        DataTypes.Currency memory c = metaVifi.currency(cid);
        bool usdcIs0 = V4Currency.unwrap(c.varqKey.currency0) == Addresses.USDC;
        vm.expectEmit(address(c.varqKey.hooks));
        emit IHookEvents.HookSwap(
            PoolId.unwrap(c.varqKey.toId()),
            address(swapper),
            usdcIs0 ? usdcAmount : ftAmount,
            usdcIs0 ? ftAmount : usdcAmount,
            0,
            0
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Differential (FFI)                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice D123 against canon's Definition 7 identity read with `x` fixed
    /// (`varq_math.py exit`): the FT an exact-out contraction charges is `Y_F x/(X_R - x) + x P_R` at
    /// the pre-trade reserves, to within the pool's Q96 rounding, and never under it by more than a
    /// wei per term.
    function test_differential_contractionExactOutAgainstTheIdentity() public {
        _stock(id, 20_000e6);
        uint256[3] memory targets = [uint256(1e6), 1_000e6, 12_000e6];
        for (uint256 i = 0; i < targets.length; i++) {
            (uint256 xR, uint256 yF) = _reserves(id);
            uint256 pR = _pR(metaVifi, id);
            uint256 x = targets[i] * USDC_TO_WAD; // gamma = 0: Delta^opt_R = U*
            uint256 want = _ffiExit(x, xR, yF, pR);
            (uint256 ftIn,) = caller.contractIO(id, int256(targets[i]), alice);
            assertApproxEqRel(ftIn, want, 1e6, "the charge is the split identity");
        }
    }

    function _reserves(bytes32 cid) internal view returns (uint256 xR, uint256 yF) {
        DataTypes.Currency memory c = metaVifi.currency(cid);
        int24 lower = TickMath.minUsableTick(c.vpammKey.tickSpacing);
        int24 upper = TickMath.maxUsableTick(c.vpammKey.tickSpacing);
        PoolId pid = c.vpammKey.toId();
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        (uint160 sqrtPriceX96,,,) = pm.getSlot0(pid);
        (uint128 liq,,) = pm.getPositionInfo(pid, address(metaVifi), lower, upper, bytes32(0));
        (uint256 amt0, uint256 amt1) = LiquidityAmounts.getAmountsForLiquidity(
            sqrtPriceX96, TickMath.getSqrtPriceAtTick(lower), TickMath.getSqrtPriceAtTick(upper), liq
        );
        (yF, xR) = c.ftIsCurrency0 ? (amt0, amt1) : (amt1, amt0);
    }

    function _ffiExit(uint256 x, uint256 xR, uint256 yF, uint256 pR) internal returns (uint256) {
        string[] memory inputs = new string[](7);
        inputs[0] = "python3";
        inputs[1] = "test/differential/varq_math.py";
        inputs[2] = "exit";
        inputs[3] = vm.toString(x);
        inputs[4] = vm.toString(xR);
        inputs[5] = vm.toString(yF);
        inputs[6] = vm.toString(pR);
        return abi.decode(vm.ffi(inputs), (uint256));
    }
}

/// @notice D122's padding lemma under stress: the closed form plus one raw unit clears the target
/// and stays within D120's bound of the least input across funding rates from 40% to 250%, at
/// targets packed tightly around I2's threshold `u_c = C_U/(lambda - 1)`, at a near-par `O_R`
/// where one raw unit buys the least FT, and at the steepest vpAMM price genesis admits, each
/// with and without a fee. A counterexample to the lemma reverts `Core__ExactOutShortfall`.
contract VARQExactOutStressTest is VARQExactIOBase {
    /// @dev A TTD-like `O_R`: one raw USDC unit mints only 6.8e12 wei FT, the thinnest padding.
    uint256 internal constant PAR_RATE = 6.8e18;
    /// @dev Under Proposition 7(iii)'s ceiling at `zeta = 0.5`: `I_R < O_R*(1 - zeta - iota)/(1 - zeta + iota)`.
    uint256 internal constant PAR_PREMIUM = 3e18;
    uint256 internal constant SMALL_PROVISION = 5_000e6;

    address internal parSource;
    address internal steepSource;
    bytes32 internal par;
    bytes32 internal parFee;
    bytes32 internal steep;
    bytes32 internal steepFee;

    function setUp() public override {
        super.setUp();
        // Admitted before the mock, which the gate's own first-use check would otherwise read.
        parSource = _gateFor("PAR");
        _gateFor("PARF");
        vm.mockCall(
            parSource, abi.encodeWithSelector(IRateSource.rate.selector, keccak256("PAR")), abi.encode(PAR_RATE)
        );
        vm.mockCall(
            parSource, abi.encodeWithSelector(IRateSource.rate.selector, keccak256("PARF")), abi.encode(PAR_RATE)
        );
        par = this.createMarket("PAR", 0, parSource, PAR_PREMIUM);
        parFee = this.createMarket("PARF", MAX_GAMMA, parSource, PAR_PREMIUM);

        // The steepest vpAMM genesis admits: `I_R` at 60% of `O_R`, under the 2/3 ceiling.
        steepSource = rateSource;
        uint256 steepPremium = IRateSource(steepSource).rate(id) * 6 / 10;
        steep = this.createMarket("STP", 0, steepSource, steepPremium);
        steepFee = this.createMarket("STPF", MAX_GAMMA, steepSource, steepPremium);
    }

    /// @dev One small currency, created in a call of its own: mining its two hooks allocates memory
    /// per salt tried, and four in `setUp`'s single frame run it out of memory.
    function createMarket(string memory code, uint256 gamma, address source, uint256 premium)
        external
        returns (bytes32)
    {
        return _admit(_params(code, gamma, source, SMALL_PROVISION, premium));
    }

    /// @dev One of the three stressed markets, with or without a fee: its id, its own rate source,
    /// and the largest FT target the fuzz asks of it.
    function _market(uint256 which, bool fee) internal view returns (bytes32 cid, address source, uint256 maxWant) {
        which = which % 3;
        if (which == 0) return (_pick(fee), rateSource, 40_000_000e18);
        if (which == 1) return (fee ? parFee : par, parSource, 500_000e18);
        return (fee ? steepFee : steep, steepSource, 20_000_000e18);
    }

    /// @notice The bound across the three markets and funding rates from 40% to 250%.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_expansion_exactOutStressed(uint256 want, uint256 pct, uint256 which, bool fee) public {
        (bytes32 cid, address source, uint256 maxWant) = _market(which, fee);
        _setFrOn(cid, source, bound(pct, 40, 250));
        _assertBoundedExactOut(cid, bound(want, 1e12, maxWant));
    }

    /// @notice Targets packed around I2's threshold: the exact-in output a few raw units either side
    /// of `u_c`, moved by up to two raw units' worth of FT, so the root lands on either branch and
    /// at every position inside a raw unit.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_expansion_exactOutAtTheBudgetThreshold(
        uint256 pct,
        uint256 k,
        uint256 offset,
        uint256 which,
        bool fee
    ) public {
        (bytes32 cid, address source,) = _market(which, fee);
        _setFrOn(cid, source, bound(pct, 40, 95)); // FR > 1, so lambda > 1 and I2 can bind
        DataTypes.Currency memory c = metaVifi.currency(cid);
        uint256 rate = IRateSource(source).rate(cid);
        uint256 lam = Math.mulDiv(Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply()), 1e18, rate);
        uint256 nC = Math.mulDiv(_cU(cid), 1e18, lam - 1e18); // u_c in raw units, floored
        uint256 n = nC + bound(k, 0, 6);
        n = n > 3 ? n - 3 : 1;
        uint256 unitFt = rate / 1e6; // one raw unit's direct-mint FT
        uint256 base = _exactInFt(cid, VARQMath.grossUp(n, c.gamma));
        uint256 want = base + bound(offset, 0, 4 * unitFt);
        want = want > 2 * unitFt ? want - 2 * unitFt : 1e12;
        _assertBoundedExactOut(cid, want);
    }

    /// @notice D123's fee bound on the stressed markets.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_contraction_exactOutFeeIsBoundedStressed(uint256 usdcWant, uint256 which, bool fee) public {
        (bytes32 cid,,) = _market(which, fee);
        _stock(cid, 3_000e6);
        _assertContractionFee(cid, bound(usdcWant, 1, 1_500e6));
    }
}
