// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {Position} from "v4-core/src/libraries/Position.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";

/// @dev The number of currencies the fixture admits
uint256 constant CURRENCY_COUNT = 2;

/// @dev The most currencies the money-flow campaign creates at run time, on top of the fixture's
uint256 constant GENESIS_CAP = 2;

/// @dev The name of the k-th currency the campaign creates. The fixture registers each with the oracle gate
function genesisName(uint256 k) pure returns (string memory) {
    return string.concat("MFG", Strings.toString(k));
}

/// @dev What the campaign needs to create a currency at run time: every parameter but the name, the provision and
/// the hooks, the Issuer's signing key for its seed permit, and one pre-mined ssAMM and VARQ hook pair per genesis
struct GenesisKit {
    ViFiFactory.CurrencyParams template;
    uint256 issuerKey;
    address[GENESIS_CAP] ssammHooks;
    address[GENESIS_CAP] varqHooks;
}

/// @notice The real core, keeper, factory, vault and Morpho venue on the pinned Base fork, with two fee-bearing
/// currencies and a funded float, for the suites that run the core's money flows in random order
/// @dev Nothing is stubbed but the oracle: each currency's rate and staleness read are mocked at the gate, so a
/// handler can move the rate and let time pass. The vault takes the minimum entry and exit fee the depth rule asks
/// for, and charges a management and a performance fee. The fixture's fee rate and alpha split are nonzero, unlike
/// `ForkFixture`'s defaults, so the fee books fill
/// @dev The hook pairs of the currencies a campaign creates at run time are mined here, against the real core, so
/// no hook search runs inside a handler call
abstract contract MoneyFlowFixture is ForkFixture {
    using PoolIdLibrary for PoolKey;

    uint256 internal constant GENESIS_FLOAT = 400_000e6; // the first vault deposit, USDC 6 dp
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant HUB = 25_000e6; // each currency's hub after genesis
    uint256 internal constant VENUE_SEED = 40_000e6; // idle USDC deployed to the venue at setUp
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant GENESIS_BUFFER = 0.5e18; // the share of a provision held as the buffer, WAD
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant GAMMA_20BPS = 0.002e18;
    uint256 internal constant ALPHA_60PCT = 6_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;
    uint16 internal constant LEG_FEE_BPS = 25; // the vault's entry and exit fee: the depth rule's floor per leg
    uint16 internal constant MGMT_FEE_BPS = 100; // the vault's management fee, per year
    uint16 internal constant PERF_FEE_BPS = 1_000; // and its performance fee on gain over the high-water mark

    MetaVifi internal meta;
    VifiUSDC internal vault;
    ERC4626Adapter internal adapter;
    TestSwapper internal router;
    ViFiLens internal lens;
    address internal gate;
    bytes32[CURRENCY_COUNT] internal ids;
    /// @dev The hook pairs the run-time geneses bind, in the order they are used
    address[GENESIS_CAP] internal genesisssAMMHooks;
    address[GENESIS_CAP] internal genesisVARQHooks;

    function setUp() public virtual override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        vault = new VifiUSDC(address(meta), Addresses.USDC, address(governance), 1 days, 2 days);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        lens = new ViFiLens(meta);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), GENESIS_FLOAT);
        vault.deposit(GENESIS_FLOAT, lp);
        vm.stopPrank();
        vault.setFees(LEG_FEE_BPS, LEG_FEE_BPS, MGMT_FEE_BPS, PERF_FEE_BPS);

        ids[0] = _openCurrency("NGN");
        ids[1] = _openCurrency("NGN2");
        gate = address(_fixtureGate());
        vm.mockCall(gate, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
        meta.deployIdle(address(adapter), VENUE_SEED);
        for (uint256 k = 0; k < GENESIS_CAP; k++) {
            _gateFor(genesisName(k));
            genesisssAMMHooks[k] = address(_deployHookFor(SSAMM_A));
            genesisVARQHooks[k] = address(_deployVARQHookFor());
        }
    }

    /// @dev Admits one currency through the keeper, as every suite does, then pushes `HUB` of float into its hub
    function _openCurrency(string memory currencyName) internal returns (bytes32 id) {
        ViFiFactory.CurrencyParams memory p = _currencyTemplate();
        p.currencyName = currencyName;
        p.rateSource = _gateFor(currencyName);
        p.provision = PROVISION;
        p.ssammHook = address(_deployHookFor(SSAMM_A));
        p.varqHook = address(_deployVARQHookFor());
        id = _admit(p);
        meta.pushToHub(id, HUB);
    }

    /// @dev The parameters every currency of the fixture shares: all but the name, the provision and the hooks
    function _currencyTemplate() internal view returns (ViFiFactory.CurrencyParams memory p) {
        p.rwaFiat = Addresses.CNGN;
        p.rateSource = address(oracleGate);
        p.issuer = issuer;
        p.premium = PREMIUM;
        p.buffer = GENESIS_BUFFER;
        p.gamma = GAMMA_20BPS;
        p.thetaMin = THETA_MIN;
        p.alphaBps = ALPHA_60PCT;
        p.ssammA = SSAMM_A;
        p.vpammTickSpacing = VPAMM_TICK_SPACING;
    }

    /// @dev What the money-flow handler needs to run a genesis: the shared parameters, the Issuer's key and the
    /// hook pairs mined at setUp
    function _genesisKit() internal view returns (GenesisKit memory kit) {
        kit.template = _currencyTemplate();
        kit.issuerKey = keyOf[issuer];
        kit.ssammHooks = genesisssAMMHooks;
        kit.varqHooks = genesisVARQHooks;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The fiat partition                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The fiat a currency's books count as circulating, WAD: the fiat supply less the core's vpAMM position and
    /// its parked book. The exit value the vault's nav() subtracts is priced on this figure
    function _circulatingFt(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return c.ft.totalSupply() - _positionFt(c.vpammKey, c.ftIsCurrency0) - c.zF;
    }

    /// @dev The fiat in the core's full-range vpAMM position at the live price, WAD, rounded down as the core reads it
    function _positionFt(PoolKey memory key, bool ftIsCurrency0) internal view returns (uint256) {
        (int24 lower, int24 upper) = (TickMath.minUsableTick(key.tickSpacing), TickMath.maxUsableTick(key.tickSpacing));
        (uint160 sqrtPriceX96, uint128 liquidity) = _positionState(key.toId(), lower, upper);
        (uint256 amount0, uint256 amount1) = LiquidityAmounts.getAmountsForLiquidity(
            sqrtPriceX96, TickMath.getSqrtPriceAtTick(lower), TickMath.getSqrtPriceAtTick(upper), liquidity
        );
        return ftIsCurrency0 ? amount0 : amount1;
    }

    /// @dev The vpAMM's live price and the liquidity of the position the core holds at salt zero
    function _positionState(PoolId pid, int24 lower, int24 upper)
        internal
        view
        returns (uint160 sqrtPriceX96, uint128 liquidity)
    {
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        (sqrtPriceX96,,,) = StateLibrary.getSlot0(pm, pid);
        liquidity = StateLibrary.getPositionLiquidity(
            pm, pid, Position.calculatePositionKey(address(meta), lower, upper, bytes32(0))
        );
    }
}
