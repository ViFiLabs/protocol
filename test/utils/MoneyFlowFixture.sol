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

/// @dev The number of currencies the fixture admits
uint256 constant CURRENCY_COUNT = 2;

/// @notice The real core, keeper, factory, vault and Morpho venue on the pinned Base fork, with two fee-bearing
/// currencies and a funded float, for the suites that run the core's money flows in random order
/// @dev Nothing is stubbed but the oracle: each currency's rate and staleness read are mocked at the gate, so a
/// handler can move the rate and let time pass. The vault takes the minimum entry and exit fee the depth rule asks
/// for, and charges a management and a performance fee. The fixture's fee rate and alpha split are nonzero, unlike
/// `ForkFixture`'s defaults, so the fee books fill
abstract contract MoneyFlowFixture is ForkFixture {
    uint256 internal constant GENESIS_FLOAT = 400_000e6; // the first vault deposit, USDC 6 dp
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant HUB = 25_000e6; // each currency's hub after genesis
    uint256 internal constant VENUE_SEED = 40_000e6; // idle USDC deployed to the venue at setUp
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant GAMMA_20BPS = 0.002e18;
    uint256 internal constant ALPHA_60PCT = 6_000;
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
    }

    /// @dev Admits one currency through the keeper, as every suite does, then pushes `HUB` of float into its hub
    function _openCurrency(string memory currencyName) internal returns (bytes32 id) {
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: _gateFor(currencyName),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: 0.5e18,
                gamma: GAMMA_20BPS,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_60PCT,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
        meta.pushToHub(id, HUB);
    }
}
