// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DeployPermit2} from "v4-periphery/lib/permit2/test/utils/DeployPermit2.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {AYC_KEEP_EXPOSURE_CAP, AYC_KEEP_GAS_CAP} from "src/interfaces/core/IAYCRegistry.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {GasRelay} from "test/AYCGasRelayFrames.t.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";

/// @notice A smart-account stand-in that holds USDC and deposits into the vault
contract MarkPathDepositor {
    function go(VifiUSDC vault, uint256 assets) external returns (uint256) {
        IERC20(Addresses.USDC).approve(address(vault), assets);
        return vault.deposit(assets, address(this));
    }
}

/// @notice The paths users take to the mark, on the real core, keeper and vault, with a venue set the bound admits
/// and every venue spending its full caps in every read: valuation answering after almost its cap, price time
/// burning its cap and failing, principal spending almost its cap, which is three capped calls each time a venue is
/// read. The vault runs the launch fees (25 bps entry and exit) and the first epoch is one the float cannot fund in
/// one call, the heaviest path: the vault reads every venue twice before the mark and twice after it (the float
/// reservation and the fee booking), and the mark's floor check sits eight frames below the vault's entry. Each path
/// must complete at the transaction's gas cap, through the three relay frames a smart account may add. Needs no RPC
abstract contract AYCMarkPathBase is ForkFixture {
    uint256 internal constant TX_GAS = 16_777_216;
    // The 21,000 a transaction costs and the calldata of the largest call here, at most 16 gas a byte
    uint256 internal constant TX_EXTRA = 21_000 + 400 * 16;
    // The shortest freeze window a listing admits: the Curator longest delay plus the write-down lead.
    uint256 internal constant FREEZE_FLOOR = 4 days;
    uint256 internal constant FLOAT = 400_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant EACH = 15_000e6;
    uint256 internal constant ASSETS = 1_000e6;
    uint16 internal constant LAUNCH_FEE_BPS = 25;
    uint256 internal constant REQUEST = 399_000e18;
    // Two reads before the mark, the mark, two reads after it
    uint64 internal constant VALUATIONS_PER_PATH = 5;

    MetaVifi internal meta;
    VifiUSDC internal vault;
    GasScriptedVenue[] internal venues;
    bytes32 internal id;
    address internal buyer = makeAddr("markPathBuyer");

    /// @dev How many venues the set lists
    function _venueCount() internal pure virtual returns (uint256);

    /// @dev The read gas cap of the venue at index i
    function _readCap(uint256 i) internal pure virtual returns (uint256);

    /// @dev The withdrawal gas cap of the venue at index i
    function _writeCap(uint256 i) internal pure virtual returns (uint256);

    /// @dev The largest read cap the first venue can be raised to with the others at their caps
    function _largestRaise() internal pure virtual returns (uint256);

    /// @dev The index of the venue whose doubling is refused after the venues before it were doubled, one by one. The
    /// venue count when every venue can be doubled
    function _refusedDoubling() internal pure virtual returns (uint256) {
        return 1;
    }

    /// @dev When every venue can be doubled, the read cap above the first venue's doubled cap that is refused
    function _readCapPastAllDoubled() internal pure virtual returns (uint256) {
        return 0;
    }

    function setUp() public virtual override {
        vm.chainId(Addresses.BASE);
        vm.warp(1_760_000_000);
        string[] memory cat = new string[](2);
        cat[0] = "cat";
        cat[1] = "lib/v4-periphery/broadcast/01_PoolManager.s.sol/84532/run-latest.json";
        _runAt(Addresses.POOL_MANAGER, vm.parseJsonBytes(string(vm.ffi(cat)), ".transactions[0].transaction.input"));
        new DeployPermit2().run();
        _runAt(Addresses.USDC, type(MockUSDC).creationCode);
        _runAt(Addresses.CNGN, abi.encodePacked(type(MockFiat).creationCode, abi.encode("cNGN", "cNGN", uint8(6))));

        meta = _deployGovernedCore(RR_MAX);
        vault = newVault(address(meta), Addresses.USDC, meta.governance(), 1 days, 2 days);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), FLOAT);
        vault.deposit(FLOAT, lp);
        vm.stopPrank();

        ssAMMHook hook = _deployHookFor(1_000);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: _gateFor("NGN"),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: 0.5e18,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
        fundUSDC(buyer, 1_000_000e6);
        vm.prank(buyer);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        for (uint256 i = 0; i < _venueCount(); i++) {
            GasScriptedVenue v = new GasScriptedVenue(address(meta), Addresses.USDC);
            _listAboveTheRamp(
                meta,
                address(v),
                DataTypes.AdmissionParams(
                    EACH, 2_000, TEST_GAIN_RATE_BPS, 21 days, FREEZE_FLOOR, _readCap(i), _writeCap(i)
                )
            );
            meta.deployIdle(address(v), EACH);
            venues.push(v);
        }
        // The launch fees, and a request of almost the whole float: the 370,000 USDC left idle after the venues
        // took theirs cannot fund it, so the epoch is funded in two calls, and a fee is owed on it
        vault.setFees(LAUNCH_FEE_BPS, LAUNCH_FEE_BPS, 0, 0);
        vm.prank(lp);
        vault.requestRedeem(REQUEST, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
    }

    /// @dev Prices the first epoch while every venue answers cheaply. Its obligation is more than the float, so it
    /// stays partly unfunded and a fee stays queued: the state the vault's later calls run in
    function _fulfilUnfunded() internal {
        vault.fulfillEpoch();
        (,,,, uint256 obligation, uint256 paid) = vault.epochAt(1);
        assertLt(paid, obligation, "fixture: the float cannot fund the epoch");
        assertGt(vault.pendingManagerFees(), 0, "fixture: a fee is queued");
    }

    function _runAt(address where, bytes memory initcode) internal {
        vm.etch(where, initcode);
        (bool ok, bytes memory runtime) = where.call("");
        require(ok && runtime.length != 0, "constructor reverted");
        vm.etch(where, runtime);
    }

    /// @dev Every read of every venue costs its venue's whole read cap, three capped calls a read. A venue whose
    /// price time fails is silent, and a silent venue closes the vault's price doors until its freeze window has
    /// run from the first mark that saw it, so one mark stamps the silence and the window then passes
    function _fullCaps() internal {
        for (uint256 i = 0; i < venues.length; i++) {
            uint256 cap = meta.admissionParams(address(venues[i])).readGas;
            venues[i].script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Spend, cap - 20_000);
            venues[i].script(IBaseAYCAdapter.priceUpdatedAt.selector, GasScriptedVenue.Mode.Burn, 0);
            venues[i].script(IBaseAYCAdapter.principal.selector, GasScriptedVenue.Mode.Spend, cap - 20_000);
        }
        keeper.markYield();
        vm.warp(block.timestamp + FREEZE_FLOOR);
    }

    /// @dev The call through `frames` relay contracts in front of target, started with gas g
    function _viaRelays(address target, bytes memory data, uint256 frames, uint256 g) internal returns (bool ok) {
        uint256 snap = vm.snapshotState();
        for (uint256 i = 0; i < frames; i++) {
            GasRelay r = new GasRelay();
            data = abi.encodeCall(GasRelay.exec, (target, data));
            target = address(r);
        }
        (ok,) = target.call{gas: g}(data);
        vm.revertToState(snap);
    }

    function _depositVia(uint256 frames, uint256 g) internal returns (bool ok) {
        uint256 snap = vm.snapshotState();
        MarkPathDepositor account = new MarkPathDepositor();
        fundUSDC(address(account), ASSETS);
        bytes memory data = abi.encodeCall(MarkPathDepositor.go, (vault, ASSETS));
        address target = address(account);
        for (uint256 i = 0; i < frames; i++) {
            GasRelay r = new GasRelay();
            data = abi.encodeCall(GasRelay.exec, (target, data));
            target = address(r);
        }
        (ok,) = target.call{gas: g}(data);
        vm.revertToState(snap);
    }

    function _depositOk(uint256 g) internal returns (bool ok) {
        return _depositVia(0, g);
    }

    function _fulfillOk(uint256 g) internal returns (bool ok) {
        return _viaRelays(address(vault), abi.encodeCall(vault.fulfillEpoch, ()), 0, g);
    }

    function _markOk(uint256 g) internal returns (bool ok) {
        return _viaRelays(address(keeper), abi.encodeCall(keeper.markYield, ()), 0, g);
    }

    /// @dev The least gas at which the call succeeds, found in a bracket of 100,000 under the transaction cap
    function _least(function(uint256) internal returns (bool) f) internal returns (uint256) {
        uint256 lo = 1_000_000;
        uint256 hi = TX_GAS - TX_EXTRA;
        require(f(hi), "the path does not fit the transaction");
        while (hi - lo > 100_000) {
            uint256 mid = (lo + hi) / 2;
            if (f(mid)) hi = mid;
            else lo = mid;
        }
        return hi;
    }

    function test_deposit_fitsTheTransactionGasCapThroughThreeRelayFramesWithEveryVenueAtItsFullCaps() public {
        _fulfilUnfunded();
        _fullCaps();
        assertTrue(_depositVia(3, TX_GAS - TX_EXTRA), "deposit through three frames");
        assertTrue(_depositVia(0, TX_GAS - TX_EXTRA), "deposit from an account");
    }

    function test_fulfillEpoch_fitsTheTransactionGasCapThroughThreeRelayFramesWithEveryVenueAtItsFullCaps() public {
        _fullCaps();
        assertTrue(_viaRelays(address(vault), abi.encodeCall(vault.fulfillEpoch, ()), 3, TX_GAS - TX_EXTRA));
        assertTrue(_fulfillOk(TX_GAS - TX_EXTRA));
    }

    function test_markYield_fitsTheTransactionGasCapThroughThreeRelayFramesWithEveryVenueAtItsFullCaps() public {
        _fullCaps();
        assertTrue(_viaRelays(address(keeper), abi.encodeCall(keeper.markYield, ()), 3, TX_GAS - TX_EXTRA));
    }

    /// @dev Valuation calls to each venue in one transaction, with honest venues: the vault reads every venue twice
    /// before the mark, the mark reads it once, and the vault reads it twice after. The bound counts exactly these
    function test_fulfillEpoch_readsEachVenueFiveTimesAtTheLaunchFeesWithAnEpochTheFloatCannotFund() public {
        for (uint256 i = 0; i < venues.length; i++) {
            vm.expectCall(address(venues[i]), abi.encodeCall(IBaseAYCAdapter.valuationInUSDC, ()), VALUATIONS_PER_PATH);
        }
        _fulfilUnfunded();
    }

    /// @dev The deposit after that fulfilment: two reads before the mark, one inside it, two after (the float
    /// reservation for the epoch still owed, and the fee booking)
    function test_deposit_readsEachVenueFiveTimesWhileAnEpochIsOwed() public {
        _fulfilUnfunded();
        MarkPathDepositor account = new MarkPathDepositor();
        fundUSDC(address(account), ASSETS);
        for (uint256 i = 0; i < venues.length; i++) {
            vm.expectCall(address(venues[i]), abi.encodeCall(IBaseAYCAdapter.valuationInUSDC, ()), VALUATIONS_PER_PATH);
        }
        account.go(vault, ASSETS);
    }

    /// @dev The least gas of each vault path with every venue at its full caps, logged, and under the cap
    function test_leastGas_ofTheVaultPathsAtTheLargestAdmittedSet() public {
        _fullCaps();
        uint256 ful = _least(_fulfillOk);
        uint256 mark = _least(_markOk);
        _fulfilUnfunded();
        uint256 dep = _least(_depositOk);
        console.log("least gas, venues", venues.length);
        console.log("  deposit", dep);
        console.log("  fulfillEpoch", ful);
        console.log("  markYield", mark);
        assertLe(dep + TX_EXTRA, TX_GAS);
        assertLe(ful + TX_EXTRA, TX_GAS);
        assertLe(mark + TX_EXTRA, TX_GAS);
    }

    /// @dev One venue raised to the largest read cap the bound allows with the other at the suite caps: deposit and
    /// fulfillEpoch still fit through three relay frames with every venue at its full caps
    function test_raiseToTheLargestAdmittedCap_thenTheVaultPathsStillFit() public {
        meta.stepAdapterCap(address(venues[0]), AYC_KEEP_EXPOSURE_CAP, _largestRaise(), AYC_KEEP_GAS_CAP);
        _fullCaps();
        assertTrue(_viaRelays(address(vault), abi.encodeCall(vault.fulfillEpoch, ()), 3, TX_GAS - TX_EXTRA));
        _fulfilUnfunded();
        assertTrue(_depositVia(3, TX_GAS - TX_EXTRA), "deposit through three frames");
    }

    function test_raisePastTheLargestAdmittedCap_isRefused() public {
        vm.expectPartialRevert(Errors.AYC__GasBudgetTooLarge.selector);
        meta.stepAdapterCap(address(venues[0]), AYC_KEEP_EXPOSURE_CAP, _largestRaise() + 1, AYC_KEEP_GAS_CAP);
    }

    /// @dev The audit's first case, a read cap of 992,146 that the old bound accepted next to nine other venues, is
    /// refused here beside one
    function test_aReadCapOf992146_isRefused() public {
        vm.expectPartialRevert(Errors.AYC__GasBudgetTooLarge.selector);
        meta.stepAdapterCap(address(venues[0]), AYC_KEEP_EXPOSURE_CAP, 992_146, AYC_KEEP_GAS_CAP);
    }

    /// @dev The audit's second case: venues doubled one after another, which the old bound said fits and which did
    /// not fit through three frames. The doublings before the refused one are accepted, and the refused one reverts
    function test_venuesDoubled_theLastDoublingIsRefused() public {
        uint256 refused = _refusedDoubling();
        for (uint256 i = 0; i < refused; i++) {
            meta.stepAdapterCap(address(venues[i]), AYC_KEEP_EXPOSURE_CAP, 2 * _readCap(i), 2 * _writeCap(i));
        }
        if (refused == _venueCount()) {
            // Every venue doubled and fits: the set has no refused doubling, and the first venue's cap cannot go higher
            vm.expectPartialRevert(Errors.AYC__GasBudgetTooLarge.selector);
            meta.stepAdapterCap(
                address(venues[0]), AYC_KEEP_EXPOSURE_CAP, 2 * _readCap(0) + _readCapPastAllDoubled(), AYC_KEEP_GAS_CAP
            );
            return;
        }
        vm.expectPartialRevert(Errors.AYC__GasBudgetTooLarge.selector);
        meta.stepAdapterCap(
            address(venues[refused]), AYC_KEEP_EXPOSURE_CAP, 2 * _readCap(refused), 2 * _writeCap(refused)
        );
    }
}

/// @notice The launch set: Morpho Prime and sUSDS at the caps of `config.toml` and two more venues at the sUSDS
/// caps, four venues, the registry's limit
contract AYCMarkPathLaunchSetTest is AYCMarkPathBase {
    function _venueCount() internal pure override returns (uint256) {
        return 4;
    }

    function _readCap(uint256 i) internal pure override returns (uint256) {
        return i == 0 ? 280_000 : 70_000;
    }

    function _writeCap(uint256 i) internal pure override returns (uint256) {
        return i == 0 ? 690_000 : 260_000;
    }

    function _largestRaise() internal pure override returns (uint256) {
        return 770_813;
    }

    /// @dev At the launch caps all four venues can be doubled, one after another, and the set then needs 16,763,580
    /// gas. A read cap of 814 gas more on the first venue does not fit
    function _refusedDoubling() internal pure override returns (uint256) {
        return 4;
    }

    function _readCapPastAllDoubled() internal pure override returns (uint256) {
        return 814;
    }
}

/// @notice Two venues at the caps most suites use (300,000 gas for reads, 750,000 for withdrawals), the heaviest
/// pair the bound admits at those caps
contract AYCMarkPathBoundTest is AYCMarkPathBase {
    function _venueCount() internal pure override returns (uint256) {
        return 2;
    }

    function _readCap(uint256) internal pure override returns (uint256) {
        return TEST_READ_GAS;
    }

    function _writeCap(uint256) internal pure override returns (uint256) {
        return TEST_WRITE_GAS;
    }

    function _largestRaise() internal pure override returns (uint256) {
        return 685_813;
    }
}
