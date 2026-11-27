// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN} from "src/interfaces/IBaseAYCAdapter.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {DeployPermit2} from "v4-periphery/lib/permit2/test/utils/DeployPermit2.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {AYC_PATH_OVERHEAD_GAS} from "src/lib/AycLib.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {AYC_KEEP_GAS_CAP} from "src/interfaces/core/IAYCRegistry.sol";

/// @notice Cyfrin's venue that holds plain USDC and behaves until `burning` is set. From then on its valuation
/// read never returns: it spends all the gas it is given
contract GasBurningAdapter is BaseAYCAdapter {
    using SafeERC20 for IERC20;

    bool public burning;

    constructor(address core_, address usdc_) BaseAYCAdapter(core_, usdc_) {}

    function setBurning(bool on) external {
        burning = on;
    }

    function _deploy(uint256) internal override {}

    function _withdraw(uint256 usdcAmount, address to) internal override {
        i_usdc.safeTransfer(to, usdcAmount);
    }

    function _withdrawAll(address to) internal override {
        i_usdc.safeTransfer(to, i_usdc.balanceOf(address(this)));
    }

    function _grossValueUSD() internal view override returns (uint256) {
        while (burning) {}
        return i_usdc.balanceOf(address(this));
    }

    function valuationRoundingBound() external pure override returns (uint256) {
        return 0;
    }

    function priceUpdatedAt() external view override returns (uint256) {
        return block.timestamp;
    }

    function isSynchronous() external pure override returns (bool) {
        return true;
    }

    function withdrawableNow() external view override returns (uint256) {
        return i_usdc.balanceOf(address(this));
    }
}

/// @notice The real core, keeper, factory, governance, gate and hooks on a local chain with three venues, and a
/// currency that is due for termination. Needs no RPC. ForkFixture supplies the deployment helpers and its fork
/// is replaced in setUp. The PoolManager is Uniswap's creation code from the deployment record vendored under
/// lib/v4-periphery/broadcast
abstract contract GasVenueFixture is ForkFixture {
    uint256 internal constant TX_GAS = 16_777_216; // 2^24, the per-transaction gas cap
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PAD = PROVISION / 50;
    uint256 internal constant PREMIUM = 66650670505745287797;

    MetaVifi internal meta;
    ViFiFactory internal factory;
    TestSwapper internal router;
    address[3] internal venues;
    bytes32 internal id;

    /// @dev A venue that behaves, listed at the position `index`
    function _newVenue() internal virtual returns (address);

    /// @dev Makes the first `count` venues spend all the gas of the call the core makes in `selector`
    function _burn(bytes4 selector, uint256 count) internal virtual;

    function setUp() public virtual override {
        _startLocalChain();
        address rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));

        fundUSDC(lp, PROVISION + PAD);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), PROVISION + PAD);
        meta.putFloat(PROVISION + PAD);
        vm.stopPrank();
        ssAMMHook hook = _deployHookFor(1_000);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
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
        address holder = makeAddr("holder");
        fundUSDC(address(router), 10_000e6);
        router.expansion(id, 10_000e6, holder);

        // Three venues, listed and funded while they behave.
        for (uint256 i = 0; i < 3; i++) {
            venues[i] = _newVenue();
            uint256 cap = i == 0 ? type(uint256).max : 4_000e6;
            meta.listAdapter(
                venues[i], DataTypes.AdmissionParams(cap, 2_000, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
            );
            meta.deployIdle(venues[i], 4_000e6);
        }

        // The currency becomes due for termination through user flows: a trader buys rwaFiat until the
        // ssAMM is thin, and the grace window passes.
        address trader = makeAddr("trader");
        fundUSDC(trader, 9_500e6);
        vm.startPrank(trader);
        IERC20(Addresses.USDC).approve(address(router), 9_500e6);
        router.usdcToFiat(id, 9_500e6, 0, trader);
        vm.stopPrank();
        assertLt(meta.theta(id), THETA_MIN, "theta is under its floor");
        vm.warp(vm.getBlockTimestamp() + GRACE_WINDOW);
    }

    /// @dev Stands up what ForkFixture would have read from the Base fork, at the same addresses
    function _startLocalChain() internal {
        vm.chainId(Addresses.BASE);
        vm.warp(1_760_000_000);

        string[] memory cat = new string[](2);
        cat[0] = "cat";
        cat[1] = "lib/v4-periphery/broadcast/01_PoolManager.s.sol/84532/run-latest.json";
        bytes memory poolManagerInitcode = vm.parseJsonBytes(string(vm.ffi(cat)), ".transactions[0].transaction.input");

        _runAt(Addresses.POOL_MANAGER, poolManagerInitcode);
        new DeployPermit2().run();
        _runAt(Addresses.USDC, type(MockUSDC).creationCode);
        _runAt(Addresses.CNGN, abi.encodePacked(type(MockFiat).creationCode, abi.encode("cNGN", "cNGN", uint8(6))));
    }

    /// @dev Runs a constructor at a chosen address
    function _runAt(address where, bytes memory initcode) internal {
        vm.etch(where, initcode);
        (bool ok, bytes memory runtime) = where.call("");
        require(ok && runtime.length != 0, "constructor reverted");
        vm.etch(where, runtime);
    }

    /// @dev The permissionless termination door, started with gasLimit. Returns whether the currency closed
    function _enforce(uint256 gasLimit) internal returns (bool closed) {
        uint256 snapshot = vm.snapshotState();
        (bool ok,) = address(keeper).call{gas: gasLimit}(abi.encodeCall(keeper.enforceTermination, (id)));
        closed = ok && meta.currency(id).terminated;
        vm.revertToState(snapshot);
    }
}

/// @notice Cyfrin #35's proof of concept, with every assertion inverted: venues that burn all their gas no longer
/// stop the mark or the termination doors. The last test keeps what #318 owns: such a venue still cannot be
/// delisted.
contract AYCCyfrinGasBurningVenuesTest is GasVenueFixture {
    function _newVenue() internal override returns (address) {
        return address(new GasBurningAdapter(address(meta), Addresses.USDC));
    }

    function _burn(bytes4, uint256 count) internal override {
        for (uint256 i = 0; i < count; i++) {
            GasBurningAdapter(venues[i]).setBurning(true);
        }
    }

    /// @dev Control, then one venue that spends all its gas. The due currency closes either way
    function test_PoC_oneGasBurningVenueIsSurvived() public {
        assertTrue(_enforce(TX_GAS), "no venue burning: the door closes the due currency");
        _burn(IBaseAYCAdapter.valuationInUSDC.selector, 1);
        assertTrue(_enforce(TX_GAS), "one venue burning: still closes");
    }

    /// @dev Two such venues. Each failed read now costs the cap and no more, so the door closes the currency at
    /// ordinary gas
    function test_PoC_twoGasBurningVenuesNoLongerBlockTermination() public {
        _burn(IBaseAYCAdapter.valuationInUSDC.selector, 2);
        assertTrue(_enforce(TX_GAS), "closes at 16.7M gas");
        assertTrue(_enforce(60_000_000), "closes at 60M gas");
        assertTrue(_enforce(300_000_000), "closes at 300M gas");
    }

    /// @dev Three such venues. The door closes the currency at every gas limit tried
    function test_PoC_threeGasBurningVenuesNoLongerBlockTermination() public {
        _burn(IBaseAYCAdapter.valuationInUSDC.selector, 3);
        uint256[3] memory limits = [TX_GAS, 60_000_000, 300_000_000];
        for (uint256 i = 0; i < limits.length; i++) {
            assertTrue(_enforce(limits[i]), "the due currency closes");
        }
    }

    /// @dev The same three venues no longer stop the permissionless mark or the Curator's own termination door
    function test_PoC_theMarkAndTheCuratorDoorSucceedToo() public {
        _burn(IBaseAYCAdapter.valuationInUSDC.selector, 3);

        (bool marked,) = address(keeper).call{gas: TX_GAS}(abi.encodeCall(keeper.markYield, ()));
        assertTrue(marked, "markYield completes");

        meta.cosignTermination(id);
        (bool declared,) = address(keeper).call{gas: TX_GAS}(abi.encodeCall(keeper.declareTermination, (id)));
        assertTrue(declared, "declareTermination completes");
        assertTrue(meta.currency(id).terminated, "and the currency is closed");
    }

    /// @dev Unchanged, and out of scope here: delisting needs the venue to answer, and a burner does not
    function test_PoC_aGasBurningVenueStillCannotBeDelisted() public {
        _burn(IBaseAYCAdapter.valuationInUSDC.selector, 1);

        (bool delisted,) = address(meta).call{gas: TX_GAS}(abi.encodeCall(meta.delistAdapter, (venues[0])));
        assertFalse(delisted, "delistAdapter reverts on a venue that does not answer");

        meta.stepAdapterCap(venues[0], 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        assertEq(meta.adapters(0), venues[0], "a closed venue is still read by every mark");
    }
}

/// @notice The same state with scripted venues, one burner kind at a time, through every door that reads or
/// pays from a venue
contract AYCScriptedGasBurningVenuesTest is GasVenueFixture {
    bytes4 internal constant VALUATION = IBaseAYCAdapter.valuationInUSDC.selector;
    bytes4 internal constant PRICE = IBaseAYCAdapter.priceUpdatedAt.selector;
    bytes4 internal constant LIQUIDITY = IBaseAYCAdapter.withdrawableNow.selector;
    bytes4 internal constant PRINCIPAL = IBaseAYCAdapter.principal.selector;
    bytes4 internal constant WITHDRAW = IBaseAYCAdapter.withdrawExact.selector;

    function _newVenue() internal override returns (address) {
        return address(new GasScriptedVenue(address(meta), Addresses.USDC));
    }

    function _burn(bytes4 selector, uint256 count) internal override {
        for (uint256 i = 0; i < count; i++) {
            GasScriptedVenue(venues[i]).script(selector, GasScriptedVenue.Mode.Burn, 0);
        }
    }

    function _selectors() internal pure returns (bytes4[5] memory) {
        return [VALUATION, PRICE, LIQUIDITY, PRINCIPAL, WITHDRAW];
    }

    /// @dev One, two and three burners in each call the core makes: the termination door closes the due currency
    /// under the transaction gas cap
    function test_enforceTermination_closesWithBurnersInEveryCall() public {
        bytes4[5] memory selectors = _selectors();
        for (uint256 s = 0; s < selectors.length; s++) {
            for (uint256 count = 1; count <= 3; count++) {
                uint256 snapshot = vm.snapshotState();
                _burn(selectors[s], count);
                assertTrue(_enforce(TX_GAS), string.concat("closes: ", vm.toString(selectors[s])));
                vm.revertToState(snapshot);
            }
        }
    }

    function test_markYield_completesWithBurnersInEveryCall() public {
        bytes4[5] memory selectors = _selectors();
        for (uint256 s = 0; s < selectors.length; s++) {
            for (uint256 count = 1; count <= 3; count++) {
                uint256 snapshot = vm.snapshotState();
                _burn(selectors[s], count);
                (bool ok,) = address(keeper).call{gas: TX_GAS}(abi.encodeCall(keeper.markYield, ()));
                assertTrue(ok, string.concat("markYield completes: ", vm.toString(selectors[s])));
                vm.revertToState(snapshot);
            }
        }
    }

    /// @dev The status read finishes with its own gas and lists exactly the venues that went silent
    function test_aycStatus_listsTheSilentBurnersUnderTheTransactionGasCap() public {
        bytes4[5] memory selectors = _selectors();
        for (uint256 s = 0; s < selectors.length; s++) {
            uint256 snapshot = vm.snapshotState();
            _burn(selectors[s], 3);
            (bool ok, bytes memory ret) = address(meta).call{gas: TX_GAS}(abi.encodeCall(meta.aycStatus, ()));
            assertTrue(ok, string.concat("aycStatus completes: ", vm.toString(selectors[s])));
            (, address[] memory unreadable,) = abi.decode(ret, (uint256, address[], uint256));
            assertEq(unreadable.length, selectors[s] == VALUATION || selectors[s] == PRICE ? 3 : 0);
            vm.revertToState(snapshot);
        }
    }

    function test_declareTermination_completesWithThreeBurners() public {
        _burn(VALUATION, 3);
        meta.cosignTermination(id);
        (bool declared,) = address(keeper).call{gas: TX_GAS}(abi.encodeCall(keeper.declareTermination, (id)));
        assertTrue(declared);
        assertTrue(meta.currency(id).terminated);
    }

    /// @dev The mark below its floor reverts as a whole through the keeper. Above it, the same mark completes
    function test_markYield_belowTheFloorRevertsAsAWhole() public {
        // 3 venues: 3 x 4 x 300,000 = 3,600,000 gas of capped calls, times 64/63
        (bool ok, bytes memory ret) = address(keeper).call{gas: 3_000_000}(abi.encodeCall(keeper.markYield, ()));
        assertFalse(ok);
        assertEq(bytes4(ret), Errors.AYC__GasBelowFloor.selector);
        (ok,) = address(keeper).call{gas: 4_500_000}(abi.encodeCall(keeper.markYield, ()));
        assertTrue(ok);
    }

    /// @dev The venue bound's overhead stands for the gas a transaction uses outside its venue calls. A termination
    /// with three honest venues, the heaviest path, uses under half of it
    function test_overhead_aTerminationUsesUnderHalfOfIt() public {
        uint256 before_ = gasleft();
        (bool ok,) = address(keeper).call{gas: TX_GAS}(abi.encodeCall(keeper.enforceTermination, (id)));
        uint256 used = before_ - gasleft();
        assertTrue(ok);
        assertLt(used, AYC_PATH_OVERHEAD_GAS / 2, "the overhead is more than twice a termination");
    }
}

/// @notice A payout on the real core: the vault draws more than idle USDC holds, so three scripted venues pay
contract AYCScriptedGasBurningFundTest is ForkFixture {
    uint256 internal constant TX_GAS = 16_777_216;
    uint256 internal constant FLOAT = 100_000e6;
    uint256 internal constant EACH = 30_000e6;
    uint256 internal constant DRAW = 95_000e6;

    bytes4 internal constant VALUATION = IBaseAYCAdapter.valuationInUSDC.selector;
    bytes4 internal constant LIQUIDITY = IBaseAYCAdapter.withdrawableNow.selector;
    bytes4 internal constant WITHDRAW = IBaseAYCAdapter.withdrawExact.selector;

    MetaVifi internal meta;
    GasScriptedVenue[3] internal venues;

    function setUp() public override {
        vm.chainId(Addresses.BASE);
        vm.warp(1_760_000_000);
        string[] memory cat = new string[](2);
        cat[0] = "cat";
        cat[1] = "lib/v4-periphery/broadcast/01_PoolManager.s.sol/84532/run-latest.json";
        _runAt(Addresses.POOL_MANAGER, vm.parseJsonBytes(string(vm.ffi(cat)), ".transactions[0].transaction.input"));
        new DeployPermit2().run();
        _runAt(Addresses.USDC, type(MockUSDC).creationCode);
        meta = _deployGovernedCore(RR_MAX);
        meta.setVault(lp);
        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), FLOAT);
        meta.putFloat(FLOAT);
        vm.stopPrank();
        for (uint256 i = 0; i < 3; i++) {
            venues[i] = new GasScriptedVenue(address(meta), Addresses.USDC);
            _listAboveTheRamp(
                meta,
                address(venues[i]),
                DataTypes.AdmissionParams(EACH, 2_000, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
            );
            meta.deployIdle(address(venues[i]), EACH);
        }
    }

    function _runAt(address where, bytes memory initcode) internal {
        vm.etch(where, initcode);
        (bool ok, bytes memory runtime) = where.call("");
        require(ok && runtime.length != 0, "constructor reverted");
        vm.etch(where, runtime);
    }

    function _draw(uint256 gasLimit) internal returns (bool ok, bytes memory ret) {
        vm.prank(lp);
        (ok, ret) = address(meta).call{gas: gasLimit}(abi.encodeCall(meta.drawFloat, (DRAW)));
    }

    function test_drawFloat_paidByHonestVenues() public {
        (bool ok,) = _draw(TX_GAS);
        assertTrue(ok);
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), DRAW);
    }

    /// @dev A burner in each read or in the withdrawal, one to three of them: the draw is paid by the venues that
    /// answer, or refused by name when none can, and never runs out of gas
    function test_drawFloat_isPaidOrRefusedByNameWithBurners() public {
        bytes4[3] memory selectors = [VALUATION, LIQUIDITY, WITHDRAW];
        for (uint256 s = 0; s < selectors.length; s++) {
            for (uint256 count = 1; count <= 3; count++) {
                uint256 snapshot = vm.snapshotState();
                for (uint256 i = 0; i < count; i++) {
                    venues[i].script(selectors[s], GasScriptedVenue.Mode.Burn, 0);
                }
                (bool ok, bytes memory ret) = _draw(TX_GAS);
                string memory label = string.concat(vm.toString(selectors[s]), " x", vm.toString(count));
                if (ok) {
                    assertEq(IERC20(Addresses.USDC).balanceOf(lp), DRAW, label);
                } else {
                    assertEq(bytes4(ret), MetaVifi.VenueCannotPay.selector, label);
                }
                vm.revertToState(snapshot);
            }
        }
    }

    /// @dev Three venues that cannot pay at all: refused by name with an empty reason, not out of gas
    function test_drawFloat_threeBurningWithdrawalsAreRefusedByName() public {
        for (uint256 i = 0; i < 3; i++) {
            venues[i].script(WITHDRAW, GasScriptedVenue.Mode.Burn, 0);
        }
        (bool ok, bytes memory ret) = _draw(TX_GAS);
        assertFalse(ok);
        assertEq(bytes4(ret), MetaVifi.VenueCannotPay.selector);
    }

    /// @dev Below its floor the draw reverts as a whole, before any venue call, and the vault is paid nothing.
    /// Three venues: 3 x (2 x 300,000 + 2 x 750,000) + (2 x 300,000 + 750,000) = 7,650,000 gas of caps
    function test_drawFloat_belowTheFloorRevertsAsAWhole() public {
        (bool ok, bytes memory ret) = _draw(6_000_000);
        assertFalse(ok);
        assertEq(bytes4(ret), Errors.AYC__GasBelowFloor.selector);
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 0);
        (ok,) = _draw(9_000_000);
        assertTrue(ok, "above the floor it is paid");
    }
}
