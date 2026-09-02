// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";

/// @notice Guards for the once-only deployer-gated `factory` pointer (DESIGN-createCurrency.md
/// D14/D16), plus the registry's own not-found behavior. No currency is ever registered here —
/// registerCurrency is Task 4, so there is no onlyFactory-gated mutator yet to exercise a
/// wrong-caller test against; that guard belongs with registerCurrency's own tests.
contract RegistryTest is ForkFixture {
    MetaVifi internal core;

    function setUp() public override {
        super.setUp();
        core = _deployCore();
    }

    /// @dev Fresh, unbound MetaVifi — mirrors Float.t.sol's `_deployCore`.
    function _deployCore() internal returns (MetaVifi) {
        return new MetaVifi(
            Addresses.USDC,
            Addresses.CNGN,
            address(new ChainlinkRateSource(Addresses.NGN_USD_FEED)),
            Addresses.CURVE_NG_FACTORY,
            Addresses.POOL_MANAGER
        );
    }

    /// @dev Only the address that deployed the core (this test contract, via `_deployCore`'s
    /// `new MetaVifi(...)`) may bind the factory — not an arbitrary caller.
    function test_setFactory_revertsIfNotDeployer() public {
        vm.prank(lp);
        vm.expectRevert(MetaVifi.NotDeployer.selector);
        core.setFactory(lp);
    }

    /// @dev Binding to the zero address would leave `factory` indistinguishable from
    /// "never bound", permanently disabling registerCurrency — worth a guard because, unlike
    /// an address(this) default, this address is operator-supplied.
    function test_setFactory_revertsOnZeroAddress() public {
        vm.expectRevert(MetaVifi.ZeroFactory.selector);
        core.setFactory(address(0));
    }

    /// @dev A second bind, even to a different address and even from the deployer itself,
    /// must be refused — registerCurrency will move real USDC out of the float once bound.
    function test_setFactory_revertsIfAlreadyBound() public {
        core.setFactory(makeAddr("factory"));
        vm.expectRevert(MetaVifi.FactoryAlreadySet.selector);
        core.setFactory(makeAddr("otherFactory"));
    }

    /// @dev The happy path the three guards above protect: the deployer binds once, and the
    /// pointer reads back.
    function test_setFactory_bindsOnce() public {
        address factory = makeAddr("factory");
        core.setFactory(factory);
        assertEq(core.factory(), factory, "factory pointer bound");
    }

    /// @dev No currency has ever been registered at this id, so `currency()` must revert
    /// rather than hand back a struct of zero addresses that would silently pass through as
    /// a real, empty currency.
    function test_currency_revertsForUnregisteredId() public {
        bytes32 id = keccak256("NGN");
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnknownCurrency.selector, id));
        core.currency(id);
    }

    /// @dev Same guard, exercised through each id-taking view rather than only the raw
    /// getter — a version that checks existence in `currency()` but reads `currencies[id]`
    /// directly elsewhere would pass the test above and still let these four read zeroed-out
    /// storage instead of failing cleanly. What they would do then differs per view, which is
    /// why all four are asserted: `pR`, `dMark` and `oR` call into a zero-address FT/RT or
    /// rate source and revert on the empty-account check with no return data, while `rho`
    /// reads slot0 through `extsload`, which does not revert for an uninitialised pool and
    /// would hand back a silent zero. Only the explicit guard makes all four fail alike.
    function test_idViews_revertForUnregisteredId() public {
        bytes32 id = keccak256("NGN");

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnknownCurrency.selector, id));
        core.pR(id);

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnknownCurrency.selector, id));
        core.rho(id);

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnknownCurrency.selector, id));
        core.dMark(id);

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnknownCurrency.selector, id));
        core.oR(id);
    }

    /// @dev A fresh core's registry is empty, not just "empty at some id" — currencyIds
    /// starts at length zero, which is what nav() (Task 6) will enumerate.
    function test_currencyIds_startsEmpty() public {
        vm.expectRevert();
        core.currencyIds(0);
    }
}
