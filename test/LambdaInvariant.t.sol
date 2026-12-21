// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {ControlledRateSource} from "test/Factory.t.sol";
import {LambdaFixture} from "test/Lambda.t.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

contract LambdaHandler is Test {
    MetaVifi internal immutable i_meta;
    ViFiLens internal immutable i_lens;
    TestSwapper internal immutable i_router;
    ControlledRateSource internal immutable i_source;
    bytes32 internal immutable i_currency;

    /// @dev One draw in this many is below one USDC, down to a single raw unit
    uint256 internal constant DUST_ONE_IN = 4;
    uint256 internal constant DUST_USDC = 1e6 - 1;
    uint256 internal constant DUST_SHIFT = 128;

    bool public crossedOracle;
    bool public exceededSubsidy;
    uint256 public expansions;

    constructor(MetaVifi _meta, ViFiLens _lens, TestSwapper _router, ControlledRateSource _source, bytes32 _currency) {
        i_meta = _meta;
        i_lens = _lens;
        i_router = _router;
        i_source = _source;
        i_currency = _currency;
    }

    function expand(uint256 rateSeed, uint256 amountSeed) external {
        DataTypes.Currency memory c = i_meta.currency(i_currency);
        uint256 protocolRate = i_lens.pR(i_currency);
        uint256 oracleRate = Math.mulDiv(protocolRate, bound(rateSeed, 60, 180), 100);
        i_source.setRate(oracleRate);

        uint256 lam = i_lens.lambda(i_currency);
        uint256 supply = c.rt.totalSupply();
        uint256 headroom = i_lens.cU(i_currency) * USDC_TO_WAD;
        uint256 usdcIn = (amountSeed >> DUST_SHIFT) % DUST_ONE_IN == 1
            ? bound(amountSeed, 1, DUST_USDC)
            : bound(amountSeed, 1e6, 125_000e6);
        i_router.expansion(i_currency, usdcIn, address(this));
        expansions++;

        uint256 nextRate = i_lens.pR(i_currency);
        // Two supply-ratio truncations can leave dust on the other side of the oracle.
        uint256 tolerance = oracleRate / 1e18 + 2;
        if (protocolRate < oracleRate && nextRate > oracleRate + tolerance) crossedOracle = true;
        if (protocolRate >= oracleRate && nextRate + tolerance < oracleRate) crossedOracle = true;

        uint256 minted = c.rt.totalSupply() - supply;
        uint256 par = usdcIn * USDC_TO_WAD;
        if (minted > par) {
            uint256 crossingCap = lam > 1e18 ? Math.mulDiv(supply, lam - 1e18, 1e18) : 0;
            if (minted - par > Math.min(headroom, crossingCap)) exceededSubsidy = true;
        }
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract LambdaInvariantTest is LambdaFixture {
    LambdaHandler internal handler;

    function setUp() public override {
        super.setUp();
        handler = new LambdaHandler(meta, lens, router, src, _genesis());
        fundUSDC(address(router), 125_000_000e6);

        bytes4[] memory selectors = new bytes4[](1);
        selectors[0] = LambdaHandler.expand.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetSender(makeAddr("invariantSender"));
    }

    function invariant_expansionRespectsTheCrossingAndSubsidyCaps() public view {
        assertFalse(handler.crossedOracle(), "issuance crossed the oracle");
        assertFalse(handler.exceededSubsidy(), "issuance exceeded its subsidy cap");
    }

    /// @dev A per-run count would fail on runs that never draw an expansion, so one is driven here
    function test_handler_expansionLands() public {
        handler.expand(100, 10_000e6);
        assertEq(handler.expansions(), 1, "the handler's expansion lands");
        handler.expand(100, (1 << 128) | 777);
        assertEq(handler.expansions(), 2, "a dust expansion lands");
    }
}
