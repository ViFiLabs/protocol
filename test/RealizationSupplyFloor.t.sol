// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice A forced loss realization over a currency whose holders have all left keeps one whole unit of its
/// redemption supply, and the currency still closes.
abstract contract RealizationSupplyFloorFixture is ForkFixture {
    uint256 internal constant UNIT = 1e12; // one USDC unit of redemption supply, WAD
    uint256 internal constant ORACLE = 1_329e18;
    uint256 internal constant ORACLE_NEXT = 1_342.29e18; // one print 1% up
    uint256 internal constant AUM = 400_000e6; // the vault's deposit for each currency

    MetaVifi internal meta;
    ViFiLens internal lens;
    VifiUSDC internal vault;
    ERC4626Adapter internal adapter;
    TestSwapper internal router;
    bytes32 internal id; // the first currency
    bytes32[] internal ids;

    address internal trader = makeAddr("floor-trader");
    address internal claimant = makeAddr("floor-claimant");
    address internal anyone = makeAddr("floor-anyone");

    /// @dev Currencies with a live venue position, every holder out, most of the vault struck and unclaimed
    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        vault = newVault(address(meta), Addresses.USDC, address(governance), 7 days, 14 days);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        vault.setFees(25, 25, 0, 0);
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        lens = _deployLens(meta);
        _fixtureGate();

        string[] memory names = _names();
        uint256 deposit = AUM * names.length;
        fundUSDC(lp, deposit);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), deposit);
        vault.deposit(deposit, lp);
        vm.stopPrank();
        for (uint256 i; i < names.length; i++) {
            ids.push(_openCurrency(names[i]));
        }
        id = ids[0];
        _fillVenue();

        _print();
        for (uint256 i; i < ids.length; i++) {
            fundUSDC(address(router), 5_000e6);
            router.expansion(ids[i], 5_000e6, trader);
            _sellAll(ids[i], trader);
        }
        _everyoneLeaves();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Steps                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _assertRateKept(uint256 expectedSupply) internal {
        uint256 rateBefore = _pR(meta, id);
        _lossOf(_supply() / UNIT);
        vm.prank(anyone);
        (uint256 realized,) = keeper.realizeForLoss();
        assertGt(realized, 0, "raised");
        assertEq(_supply(), expectedSupply, "a whole unit besides the fraction");
        assertApproxEqRel(_pR(meta, id), rateBefore, 1e12, "the rate holds within 1e-6");
        _assertStillWorks();
    }

    /// @dev The mark books the rest, and after the grace window anyone closes the currency and the vault strikes
    function _assertStillWorks() internal {
        assertGt(_pR(meta, id), 0, "the rate reads");
        keeper.markYield();
        _advance(40 days);
        _print();
        keeper.markYield();
        for (uint256 i; i < ids.length; i++) {
            vm.prank(anyone);
            keeper.enforceTermination(ids[i]);
            assertTrue(meta.currency(ids[i]).terminated, "closed");
        }
        keeper.markYield();
        assertFalse(meta.terminationPending(), "the vault gate is open");
        vault.fulfillEpoch();
        uint256 shares = vault.maxRedeem(claimant);
        vm.prank(claimant);
        assertGt(vault.redeem(shares, claimant, claimant), 0, "a struck claim is paid");
    }

    /// @dev The Allocator removes depth until the supply is whole units plus `fraction` wei
    function _stripTo(uint256 fraction) internal {
        keeper.removeDepth(id, 1_000e18 + (_supply() + UNIT - fraction) % UNIT);
        assertEq(_supply() % UNIT, fraction, "fraction");
    }

    /// @dev Takes venue shares from the adapter until the loss past the vault claim is exactly `past` USDC. The
    /// venue rounds, so the last units come back as a transfer to the core
    function _lossOf(uint256 past) internal {
        uint256 claim = meta.aU() - meta.aResU();
        uint256 booked = meta.aU() + meta.tU();
        for (uint256 i; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            claim += c.hU + c.qU + (c.sU - c.rt.totalSupply() / UNIT);
            booked += c.sU + c.hU + c.qU + c.bU;
        }
        uint256 target = booked - claim - past - IERC20(Addresses.USDC).balanceOf(address(meta));

        IERC20 shares = IERC20(address(adapter.vault()));
        uint256 held = shares.balanceOf(address(adapter));
        uint256 value = adapter.valuationInUSDC();
        assertLt(target, value, "the venue covers the loss");
        vm.prank(address(adapter));
        shares.transfer(address(0xdead), held - Math.mulDiv(held, target, value));
        _give(target - adapter.valuationInUSDC());
    }

    function _give(uint256 amount) internal {
        fundUSDC(anyone, amount);
        vm.prank(anyone);
        IERC20(Addresses.USDC).transfer(address(meta), amount);
    }

    function _print() internal {
        for (uint256 i; i < ids.length; i++) {
            _mockOracleRate(address(oracleGate), ids[i], ORACLE_NEXT);
        }
    }

    function _names() internal pure virtual returns (string[] memory names);

    function _openCurrency(string memory name) internal returns (bytes32) {
        bytes32 rid = keccak256(bytes(name));
        oracleGate.registerCurrency(rid, ORACLE, DataTypes.OracleGuardParams(1_000, 2_500, 1 days, 1 days, 3 days));
        oracleGate.bindProofRequest(
            rid,
            DataTypes.RateProofRequestParams(
                address(this),
                DataTypes.SourceDateFormat.MonthNameDayYear,
                7 days,
                "https://test.example/",
                keccak256("fixture")
            )
        );
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: name,
                rwaFiat: Addresses.CNGN,
                rateSource: address(oracleGate),
                issuer: issuer,
                provision: 100_000e6,
                premium: 66.45e18,
                buffer: 0.5e18,
                gamma: 0.002e18,
                thetaMin: THETA_MIN,
                alphaBps: 10_000,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(1_000)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
    }

    /// @dev Lists the venue and steps its cap to 40% of the assets, one window at a time
    function _fillVenue() internal {
        uint256 aum = IERC20(Addresses.USDC).balanceOf(address(meta));
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(aum * 500 / 10_000, 2_000, 2_000, 30 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        for (uint256 i = 2; i <= 8; i++) {
            _advance(7 days);
            meta.stepAdapterCap(address(adapter), aum * 500 * i / 10_000, 0, 0);
        }
        meta.deployIdle(address(adapter), Math.min(aum * 4_000 / 10_000, meta.deployableFloat()));
    }

    /// @dev The Issuer queues first, so the vault strikes before theta falls, then leaves with all it holds
    function _everyoneLeaves() internal {
        for (uint256 i; i < ids.length; i++) {
            uint256 held = ssAMMHook(address(meta.currency(ids[i]).ssammKey.hooks)).shares(issuer);
            vm.prank(issuer);
            keeper.requestRemoveLiquidity(ids[i], held);
        }

        uint256 struck = vault.balanceOf(lp) * 75 / 100;
        vm.prank(lp);
        vault.transfer(claimant, struck);
        vm.prank(claimant);
        vault.requestRedeem(struck, claimant, claimant);
        _advance(22 days);
        for (uint256 i; i < 12 && vault.maxRedeem(claimant) == 0; i++) {
            vault.fulfillEpoch();
        }
        assertGt(vault.maxRedeem(claimant), 0, "struck");

        for (uint256 i; i < ids.length; i++) {
            vm.prank(issuer);
            keeper.removeLiquidity(ids[i], 0, 0);
            _sellAll(ids[i], issuer);
            vm.prank(anyone);
            keeper.sweepssAMM(ids[i]);
        }
    }

    function _sellAll(bytes32 ccy, address who) internal {
        IERC20 fiat = IERC20(address(meta.currency(ccy).ft));
        uint256 held = fiat.balanceOf(who);
        vm.prank(who);
        fiat.transfer(address(router), held);
        router.contraction(ccy, held, who);
    }

    function _advance(uint256 time) internal {
        vm.warp(vm.getBlockTimestamp() + time);
        vm.roll(vm.getBlockNumber() + 1);
    }

    function _supply() internal view returns (uint256) {
        return meta.currency(id).rt.totalSupply();
    }
}

contract RealizationSupplyFloorTest is RealizationSupplyFloorFixture {
    function _names() internal pure override returns (string[] memory names) {
        names = new string[](1);
        names[0] = "NGN";
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Tests                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The supply is whole and the loss is exactly the vault claim plus the whole supply: one unit stays
    function test_realizeForLoss_aLossOfTheWholeSupplyLeavesOneUnit() public {
        _stripTo(0);
        _lossOf(_supply() / UNIT);
        uint256 capacity = lens.liquidCapacity(id);
        assertEq(capacity, _supply() / UNIT - 1, "the lens keeps one unit back");

        vm.prank(anyone);
        (uint256 realized, uint256 unmet) = keeper.realizeForLoss();

        assertEq(realized, capacity, "the core takes what the lens quotes");
        assertEq(unmet, 1, "one unit stays pending");
        assertEq(_supply(), UNIT, "one unit of supply");
        _assertStillWorks();
    }

    /// @dev The supply is whole units and 1 wei: a whole unit stays besides the wei
    function test_realizeForLoss_aFractionOfOneWeiKeepsTheRate() public {
        _stripTo(1);
        _assertRateKept(UNIT + 1);
    }

    /// @dev The same with the largest fraction
    function test_realizeForLoss_theLargestFractionKeepsTheRate() public {
        _stripTo(UNIT - 1);
        _assertRateKept(2 * UNIT - 1);
    }

    /// @dev A second realization over the last unit finds no capacity: it takes nothing and does not revert
    function test_realizeForLoss_aSecondCallTakesNothingFromTheLastUnit() public {
        _stripTo(0);
        _lossOf(_supply() / UNIT);
        keeper.realizeForLoss();
        assertEq(lens.liquidCapacity(id), 0, "no capacity left");

        vm.prank(anyone);
        (uint256 realized, uint256 unmet) = keeper.realizeForLoss();
        assertEq(realized, 0, "nothing taken");
        assertEq(unmet, 1, "the unit stays pending");
        assertEq(_supply(), UNIT, "the supply holds");
    }

    /// @dev A loss past the equity empties the capacity and closes the currency in one call
    function test_realizeForLoss_aLossPastTheEquityClosesTheEmptyCurrency() public {
        _stripTo(0);
        _lossOf(_supply() / UNIT + 1_000e6);

        vm.prank(anyone);
        keeper.realizeForLoss();
        assertTrue(meta.currency(id).terminated, "closed");
        assertFalse(meta.terminationPending(), "the vault gate is open");
    }
}

/// @notice The same loss over two currencies at once: each keeps its unit, and the struck claims wait for the
/// excess to be covered or for the closes
contract RealizationSupplyFloorTwoTest is RealizationSupplyFloorFixture {
    function _names() internal pure override returns (string[] memory names) {
        names = new string[](2);
        names[0] = "NGN";
        names[1] = "GHS";
    }

    function _realizeWholeSupplies() internal {
        uint256 whole;
        for (uint256 i; i < 2; i++) {
            whole += meta.currency(ids[i]).rt.totalSupply() / UNIT;
        }
        _lossOf(whole);
        vm.prank(anyone);
        (uint256 realized, uint256 unmet) = keeper.realizeForLoss();
        assertEq(unmet, 2, "one unit pending for each currency");
        assertEq(realized, whole - 2, "all the rest raised");
        for (uint256 i; i < 2; i++) {
            uint256 supply = meta.currency(ids[i]).rt.totalSupply();
            assertGe(supply, UNIT, "a whole unit stays");
            assertLt(supply, 2 * UNIT, "and no more than its fraction besides");
        }
        keeper.markYield();
        assertEq(vault.maxRedeem(claimant), 0, "two units pending: the struck claims wait");
    }

    function test_realizeForLoss_twoEmptyCurrencies_oneUnitSentPaysTheClaims() public {
        _realizeWholeSupplies();
        _give(1);
        uint256 shares = vault.maxRedeem(claimant);
        vm.prank(claimant);
        assertGt(vault.redeem(shares, claimant, claimant), 0, "paid");
    }

    function test_realizeForLoss_twoEmptyCurrencies_closingThemPaysTheClaims() public {
        _realizeWholeSupplies();
        _assertStillWorks();
    }
}
