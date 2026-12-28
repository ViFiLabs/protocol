// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {OtcRawPost} from "test/utils/OtcRawPost.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice One core with one fee-bearing NGN currency and a funded hub, driven through a real router, for the
/// suites that exercise the OTC desk
/// @dev The desk refuses to open at a zero fee, so the currency registers at the launch fee, 20 bps. Every
/// helper reads the core's own public state, never the lens
abstract contract OtcDeskFixture is ForkFixture {
    MetaVifi internal meta;
    ViFiFactory internal factory;
    TestSwapper internal router;
    ssAMMHook internal hook;
    address internal rateSource;

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant HUB = 40_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    /// @dev The launch fee, 20 bps, in WAD
    uint256 internal constant GAMMA_20BPS = 0.002e18;

    /// @dev The mark's decay time and the in-block band the desk is built with
    uint256 internal constant DECAY = 7 days;
    uint256 internal constant TAU_BPS = 10;

    bytes32 internal id;
    address internal user = makeAddr("otcUser");

    function setUp() public virtual override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        _fillFloat(GENESIS_FLOAT);
        id = _createCurrency("NGN", PROVISION, GAMMA_20BPS, ALPHA_BPS);
        meta.pushToHub(id, HUB);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Fixture                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _createCurrency(string memory currencyName, uint256 provision, uint256 gamma, uint256 alphaBps)
        internal
        returns (bytes32)
    {
        return _createCurrency(currencyName, provision, gamma, alphaBps, PREMIUM);
    }

    function _createCurrency(
        string memory currencyName,
        uint256 provision,
        uint256 gamma,
        uint256 alphaBps,
        uint256 premium
    ) internal returns (bytes32) {
        hook = _deployHookFor(SSAMM_A);
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: provision,
                premium: premium,
                buffer: BUFFER,
                gamma: gamma,
                alphaBps: alphaBps,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING,
                thetaMin: THETA_MIN
            })
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Reads                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The street price, `P_R + rho`, fiat per USD, WAD
    function _street(bytes32 ccy) internal view returns (uint256) {
        return _pR(meta, ccy) + _rho(meta, ccy);
    }

    /// @dev The mint price, `O_R + lambda x rho`, as the core computes it
    function _mintPrice(bytes32 ccy) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(ccy);
        uint256 rate = c.rateSource.rate(ccy);
        uint256 fr = Math.mulDiv(Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply()), 1e18, rate);
        return rate + Math.mulDiv(fr, _rho(meta, ccy), 1e18);
    }

    function _hU(bytes32 ccy) internal view returns (uint256) {
        return meta.currency(ccy).hU;
    }

    function _zF(bytes32 ccy) internal view returns (uint256) {
        return meta.currency(ccy).zF;
    }

    function _ftOf(address who) internal view returns (uint256) {
        return meta.currency(id).ft.balanceOf(who);
    }

    /// @dev The `Z_F` floor level: `floorZF x genesis Z_F`, the level a forward fill may not cross
    function _floorZF(bytes32 ccy) internal view returns (uint256) {
        return Math.mulDiv(meta.otc(ccy).floorZF, _genesisZF(ccy), 1e18);
    }

    /// @dev Genesis `Z_F`, recomputed from the registration parameters
    function _genesisZF(bytes32 ccy) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(ccy);
        return GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer).zF;
    }

    /// @dev The most the desk may sell or pay: a quarter of the currency's provision, USDC 6 dp
    function _maxCapacity(bytes32 ccy) internal view returns (uint256) {
        return meta.currency(ccy).provision * 2_500 / 10_000;
    }

    /// @dev The lowest reverse price the setter accepts at the served rate, WAD: the rate plus the opening premium,
    /// less four fees, rounded up
    function _minPRev(bytes32 ccy) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(ccy);
        return Math.ceilDiv((c.rateSource.rate(ccy) + c.premium) * (1e18 - 4 * c.gamma), 1e18);
    }

    /// @dev The USDC the forward door could sell above floorZF, with the parked FT valued at the opening street
    /// price, rounded up
    function _forwardCapacity(bytes32 ccy, uint256 floorZF) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(ccy);
        uint256 backed = c.zF - Math.mulDiv(floorZF, _genesisZF(ccy), 1e18);
        return Math.ceilDiv(backed * 1e18, (c.genesisOr + c.premium) * USDC_TO_WAD);
    }

    /// @dev The lowest floorZF at which the forward capacity is at most the cap
    function _floorAtCap(bytes32 ccy) internal view returns (uint256 hi) {
        uint256 cap = _maxCapacity(ccy);
        if (_forwardCapacity(ccy, 0) <= cap) return 0;
        uint256 lo; // the capacity at lo is above the cap, and at hi it is at or under it
        hi = 1e18;
        while (hi - lo > 1) {
            uint256 mid = (lo + hi) / 2;
            if (_forwardCapacity(ccy, mid) > cap) lo = mid;
            else hi = mid;
        }
    }

    /// @dev Takes the hub down to the cap and raises the forward floor to the cap's edge, the state the setter
    /// accepts a post of either door in
    function _withinCapacity() internal {
        _withinCapacity(id);
    }

    function _withinCapacity(bytes32 ccy) internal {
        uint256 hub = _hU(ccy);
        uint256 cap = _maxCapacity(ccy);
        if (hub > cap) meta.pullFromHub(ccy, hub - cap);
        meta.setOtcFloors(ccy, _floorAtCap(ccy), 0);
    }

    /// @dev The price a forward fill clears at when the block's first touch is the fill itself: the lower of the
    /// street and mint prices
    function _forwardClearing(bytes32 ccy) internal view returns (uint256) {
        uint256 s = _street(ccy);
        uint256 mp = _mintPrice(ccy);
        return mp < s ? mp : s;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Actions                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The next block, two seconds on
    function _nextBlock() internal {
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + 2);
    }

    /// @dev Sets both door prices without the setter's bounds, for the tests of how the desk fills at a given
    /// price. The suites that test the setter call it directly
    function _post(uint256 pFwd, uint256 pRev) internal {
        OtcRawPost.post(address(meta), id, pFwd, pRev);
    }

    /// @dev Buys fiat with usdIn through the core's expansion, to the router's own balance
    function _buy(uint256 usdIn) internal returns (uint256 fiat) {
        fundUSDC(address(router), usdIn);
        fiat = router.expansion(id, usdIn, address(router));
    }

    /// @dev Sells fiat through the core's contraction, to the router's own balance
    function _sell(uint256 fiatIn) internal returns (uint256 usdc) {
        usdc = router.contraction(id, fiatIn, address(router));
    }

    /// @dev Funds the router and has it run an entry in its own lock, to `to`
    function _asRouter(bytes32 ccy, uint256 amountIn, address to, bool forwardEntry) internal returns (uint256 out) {
        if (forwardEntry) {
            fundUSDC(address(router), amountIn);
            out = router.expansion(ccy, amountIn, to);
        } else {
            deal(address(meta.currency(ccy).ft), address(router), amountIn);
            out = router.contraction(ccy, amountIn, to);
        }
    }
}
