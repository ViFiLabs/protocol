// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

contract AycMarkOrderHarness {
    bytes32 internal constant ID = keccak256("NGN");

    DataTypes.AycRegistry internal registry;
    mapping(address => uint256) internal marked;
    mapping(bytes32 => DataTypes.Currency) internal currencies;
    bytes32[] internal currencyIds;
    IERC20 internal immutable i_usdc;
    uint256 public aU;

    constructor(IERC20 _usdc) {
        i_usdc = _usdc;
        registry.ramp = DataTypes.RampParams(10_000, 10_000, 10_000, 0);
        currencyIds.push(ID);
        currencies[ID].sU = 90e6;
        aU = 10e6;
    }

    function usdc() external view returns (IERC20) {
        return i_usdc;
    }

    function admissionParams(address venue) external view returns (DataTypes.AdmissionParams memory) {
        return registry.params[venue];
    }

    function list(address venue, uint256 cap) external {
        AycLib.listAdapter(registry, marked, venue, DataTypes.AdmissionParams(cap, 2_000, 21 days, 7 days), 7 days);
    }

    function deploy(address venue, uint256 amount) external {
        AycLib.deployIdle(registry, marked, i_usdc, venue, amount);
    }

    function pay(uint256 amount) external {
        uint256 friction = AycLib.fund(registry, marked, i_usdc, amount);
        aU -= friction;
        currencies[ID].sU -= amount;
        i_usdc.transfer(msg.sender, amount);
    }

    function mark() external returns (uint256 y) {
        uint256 shortfall;
        (y, aU, shortfall) = WaterfallLib.markYield(currencies, currencyIds, marked, aU, 0, i_usdc, registry);
        require(shortfall == 0, "AycMarkOrderHarness: shortfall");
    }

    function escrow() external view returns (uint256) {
        return currencies[ID].sU;
    }

    function pendingGain() external view returns (uint256) {
        return registry.pendingGain;
    }

    function closeCurrency() external {
        currencies[ID].terminated = true;
    }

    function residual() external view returns (uint256 unmarked) {
        uint256 booked = aU + currencies[ID].sU;
        uint256 backing = i_usdc.balanceOf(address(this)) + AycLib.value(registry, marked);
        return booked > backing ? booked - backing : 0;
    }
}

contract AYCMarkOrderTest is Test {
    AdapterAssetMock internal asset;
    AycMarkOrderHarness internal core;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;

    function setUp() public virtual {
        asset = new AdapterAssetMock();
        core = new AycMarkOrderHarness(IERC20(address(asset)));
        first = new FaultyAYCAdapter(address(core), address(asset));
        second = new FaultyAYCAdapter(address(core), address(asset));
        asset.mint(address(core), 100e6);
        core.list(address(first), 78e6);
        core.list(address(second), 22e6);
        core.deploy(address(first), 78e6);
        core.deploy(address(second), 22e6);
        first.setCannotPay(true);
    }

    function test_fuzz_payThenMarkEqualsMarkThenPay(uint64 gainSeed, uint64 pullSeed, bool silentFirst) public {
        uint256 gain = bound(gainSeed, 1, 4_000_000);
        uint256 pull = bound(pullSeed, 22e6 + 1, 22e6 + gain);
        asset.mint(address(second), gain);
        if (silentFirst) first.setUnreadable(true);

        uint256 snapshot = vm.snapshotState();
        core.mark();
        core.pay(pull);
        if (silentFirst) {
            first.setUnreadable(false);
            core.mark();
        }
        uint256 markFirst = core.escrow();
        uint256 floatFirst = core.aU();

        vm.revertToState(snapshot);
        core.pay(pull);
        core.mark();
        if (silentFirst) {
            first.setUnreadable(false);
            core.mark();
        }
        assertApproxEqAbs(core.escrow(), markFirst, 4, "payment and mark order agree");
        assertEq(core.aU(), floatFirst, "payment and mark order charge equal friction");
        assertLe(core.pendingGain(), 4, "only distribution rounding remains");
        assertEq(core.mark(), 0, "the gain is booked once");
    }

    function test_pendingGainSurvivesASeparateLossUntilBackingRecovers() public {
        asset.mint(address(second), 1e6);
        core.pay(22_500_000);
        first.lose(1e6);

        assertEq(core.mark(), 0, "the later loss uses the unbooked backing slack");
        assertEq(core.pendingGain(), 500_000, "the paid gain remains pending");

        asset.mint(address(first), 1e6);
        assertEq(core.mark(), 1e6, "recovery lets the mark book the whole original gain");
        assertEq(core.pendingGain(), 0);
        assertEq(core.mark(), 0, "the same gain cannot be booked twice");
    }

    function test_pendingGainWaitsWhenNoLiveCurrencyCanReceiveIt() public {
        asset.mint(address(second), 1e6);
        core.pay(22_500_000);
        assertEq(core.pendingGain(), 500_000);

        core.closeCurrency();
        assertEq(core.mark(), 0);
        assertEq(core.pendingGain(), 500_000);
    }
}

contract AYCSettlementHandler is Test {
    AycMarkOrderHarness internal immutable i_core;
    AdapterAssetMock internal immutable i_asset;
    FaultyAYCAdapter internal immutable i_second;

    constructor(AycMarkOrderHarness _core, AdapterAssetMock _asset, FaultyAYCAdapter _second) {
        i_core = _core;
        i_asset = _asset;
        i_second = _second;
    }

    function gain(uint64 seed) external {
        if (i_second.principal() == 0) return;
        i_asset.mint(address(i_second), bound(seed, 1, 1e6));
    }

    function lose(uint64 seed) external {
        uint256 float = i_core.aU();
        uint256 residual = i_core.residual();
        uint256 live = i_second.valuationInUSDC();
        if (float <= residual + 1 || live <= 1) return;
        uint256 limit = (float - residual) / 2;
        if (limit >= live) limit = live - 1;
        if (limit == 0) return;
        i_second.lose(bound(seed, 1, limit));
    }

    function pay(uint64 seed) external {
        uint256 float = i_core.aU();
        uint256 residual = i_core.residual();
        uint256 live = i_second.valuationInUSDC();
        uint256 escrow = i_core.escrow();
        if (float <= residual + 2 || live == 0 || escrow == 0) return;
        uint256 limit = live < escrow ? live : escrow;
        i_core.pay(bound(seed, 1, limit));
    }

    function mark() external {
        i_core.mark();
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract AYCSettlementInvariantTest is AYCMarkOrderTest {
    function setUp() public override {
        super.setUp();
        targetContract(address(new AYCSettlementHandler(core, asset, second)));
    }

    function invariant_oneMarkSettlesEveryAffordableVenueLoss() public {
        core.mark();
        assertLe(core.residual(), 1, "an affordable venue loss stays unmarked");
    }
}
