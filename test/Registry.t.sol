// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Guards for the once-only Admin-gated `factory` pointer, plus the registry's own
/// not-found behavior. No currency is ever registered here, so there is no onlyFactory-gated
/// mutator to exercise a wrong-caller test against; that guard belongs with
/// `registerCurrency`'s own tests.
contract RegistryTest is ForkFixture {
    MetaVifi internal metaVifi;

    function setUp() public override {
        super.setUp();
        metaVifi = _deployCore();
    }

    /// @dev Fresh, unbound MetaVifi — mirrors Float.t.sol's `_deployCore`.
    function _deployCore() internal returns (MetaVifi) {
        return _deployGovernedCore(RR_MAX);
    }

    /// @dev Only the address that deployed the core (this test contract, via `_deployCore`'s
    /// `new MetaVifi(...)`) may bind the factory — not an arbitrary caller.
    function test_setFactory_revertsForAnUnappointedCaller() public {
        vm.prank(lp);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, lp, MetaVifi.setFactory.selector));
        metaVifi.setFactory(lp);
    }

    /// @dev Binding to the zero address would leave `factory` indistinguishable from
    /// "never bound", permanently disabling registerCurrency — worth a guard because, unlike
    /// an address(this) default, this address is operator-supplied.
    function test_setFactory_revertsOnZeroAddress() public {
        vm.expectRevert(Errors.Core__ZeroFactory.selector);
        metaVifi.setFactory(address(0));
    }

    /// @dev A second bind, even to a different address and even from the deployer itself,
    /// must be refused — registerCurrency will move real USDC out of the float once bound.
    function test_setFactory_revertsIfAlreadyBound() public {
        metaVifi.setFactory(makeAddr("factory"));
        vm.expectRevert(Errors.Core__FactoryAlreadySet.selector);
        metaVifi.setFactory(makeAddr("otherFactory"));
    }

    /// @dev The happy path the three guards above protect: the deployer binds once, and the
    /// pointer reads back.
    function test_setFactory_bindsOnce() public {
        address factory = makeAddr("factory");
        metaVifi.setFactory(factory);
        assertEq(metaVifi.factory(), factory, "factory pointer bound");
    }

    /// @dev No currency has ever been registered at this id, so `currency()` must revert
    /// rather than hand back a struct of zero addresses that would silently pass through as
    /// a real, empty currency.
    function test_currency_revertsForUnregisteredId() public {
        bytes32 id = keccak256("NOPE");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        metaVifi.currency(id);
    }

    /// @dev Same guard, exercised through each id-taking view rather than only the raw
    /// getter — a version that checks existence in `currency()` but reads `currencies[id]`
    /// directly elsewhere would pass the test above and still let these four read zeroed-out
    /// storage instead of failing cleanly. What they would do then differs per view, which is
    /// why all four are asserted: `pR`, `dMark` and `oR` call into a zero-address FT/RT or
    /// rate source and revert on the empty-account check with no return data, while `rho`
    /// reads the hook's ledger through an external call, which does not revert for an unregistered pool and
    /// would hand back a silent zero. Only the explicit guard makes all four fail alike.
    function test_idViews_revertForUnregisteredId() public {
        bytes32 id = keccak256("NOPE");

        // The ratios live on the lens now, so the refusals are the lens's to make: it reads the
        // entry, and an unregistered id reverts out of `_currency` before any arithmetic.
        ViFiLens lens = new ViFiLens(metaVifi);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        lens.pR(id);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        lens.rho(id);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        lens.dMark(id);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        lens.rr(id);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        metaVifi.currency(id);
    }

    /// @dev A fresh core's registry is empty, not just "empty at some id" — currencyIds
    /// starts at length zero, which is what navL() enumerates.
    function test_currencyIds_startsEmpty() public {
        // A public array getter refuses an index past the end with empty revert data
        vm.expectRevert();
        metaVifi.currencyIds(0);
    }
}
