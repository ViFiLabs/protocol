// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {MockOracleGate} from "src/mocks/MockOracleGate.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {LifecycleHarness} from "test/utils/LifecycleHarness.sol";
import {MockToken} from "test/utils/TokenMocks.sol";

contract LifecycleTest is Test {
    uint256 internal constant PROVISION = 100e18;

    LifecycleHarness internal lifecycle;
    MockToken internal wrapper;
    MockToken internal proxy;
    MockOracleGate internal gate;

    function setUp() public {
        lifecycle = new LifecycleHarness();
        wrapper = new MockToken("Wrapped Fiat", "wFIAT", 6);
        proxy = new MockToken("Proxy", "PROXY", 18);
        gate = new MockOracleGate();
        lifecycle.seedFloat(PROVISION);
    }

    function test_validateRegistration_returnsWrapperScale() public view {
        assertEq(lifecycle.validateRegistration(_params()), 1e12);
    }

    function test_validateRegistration_revertsForAddressShapedCurrencyId() public {
        DataTypes.RegistrationParams memory params = _params();
        params.ccy = bytes32(uint256(uint160(address(0xCAFE))));

        vm.expectRevert(abi.encodeWithSelector(Errors.LIFECYCLE__CurrencyIdAddressShaped.selector, params.ccy));
        lifecycle.validateRegistration(params);
    }

    function test_validateRegistration_revertsForNonAddressShapedWrapper() public {
        DataTypes.RegistrationParams memory params = _params();
        params.wrapper = bytes32((uint256(1) << 160) | uint256(uint160(address(wrapper))));

        vm.expectRevert(abi.encodeWithSelector(Errors.LIFECYCLE__WrapperKeyNotAddressShaped.selector, params.wrapper));
        lifecycle.validateRegistration(params);
    }

    function test_register_writesConfigurationAndCreatesBothBooks() public {
        DataTypes.RegistrationParams memory params = _params();

        vm.expectEmit(address(lifecycle));
        emit IViFiCore.PoolCreated(params.ccy, bytes32(0), false);
        vm.expectEmit(address(lifecycle));
        emit IViFiCore.PoolCreated(params.ccy, params.wrapper, true);
        lifecycle.register(params, 1e12);

        DataTypes.RegistrationConfig memory config = lifecycle.registrationConfig(params.ccy);
        assertEq(config.issuer, params.issuer);
        assertEq(config.iR, params.iR);
        assertEq(config.oracleGate, params.oracleGate);
        assertEq(config.fiatProxy, params.fiatProxy);
        assertEq(config.gamma, params.gamma);
        assertEq(config.alphaShare, params.alphaShare);
        assertEq(config.gateConfig.tauStale, params.gateConfig.tauStale);

        DataTypes.CurrencyParams memory currencyParams = lifecycle.currencyParams(params.ccy);
        assertEq(currencyParams.rrMax, params.params.rrMax);
        assertEq(currencyParams.fundingN, params.params.fundingN);
        assertEq(currencyParams.deployEpochCap, params.params.deployEpochCap);

        DataTypes.BookConfig memory book = lifecycle.bookConfig(params.ccy, params.wrapper);
        assertEq(book.aSS, params.aSS);
        assertEq(book.fSS, params.fSS);
        assertEq(book.tau, params.tau);
        assertEq(book.rwaScale, 1e12);
        assertEq(lifecycle.currencyIdsLength(), 1);
        assertEq(lifecycle.currencyIdAt(0), params.ccy);
        assertEq(uint256(lifecycle.status(params.ccy)), uint256(DataTypes.Status.Active));
    }

    function _params() internal view returns (DataTypes.RegistrationParams memory params) {
        params.ccy = bytes32((uint256(1) << 160) | 1);
        params.wrapper = bytes32(uint256(uint160(address(wrapper))));
        params.issuer = address(0x155E2);
        params.fiatProxy = address(proxy);
        params.oracleGate = address(gate);
        params.gateConfig.tauStale = 1 days;
        params.iR = 10e18;
        params.uVifi = PROVISION;
        params.gamma = 30;
        params.alphaShare = 6_000;
        params.aSS = 1_000;
        params.fSS = 5;
        params.tau = 7 days;
        params.params = DataTypes.CurrencyParams({rrMax: 2e18, fundingN: 1, deployEpochCap: 25e18});
    }
}
