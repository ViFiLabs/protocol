// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {TokenizedStrategy} from "@yearn/TokenizedStrategy.sol";

/// @notice Stands Yearn's TokenizedStrategy singleton up at the address `BaseStrategy`
/// delegatecalls. Inherited by the two suites that deploy a `MetaVifiFloatStrategy`, and by
/// no others.
/// @dev Deliberately NOT folded into `ForkFixture`. The etch target is the test contract's
/// own nonce-2 CREATE slot — Yearn picked the deterministic second-deployment address of a
/// Foundry test contract — so the arithmetic that makes the etch land on empty code is a
/// property of WHERE `_standUpTokenizedStrategy()` is called, not of where it is declared.
/// Putting it on `ForkFixture` would run it in five suites that have no strategy, shifting
/// every one of their deployment addresses (and with them FT/RT currency ordering, which
/// the genesis suite branches on) to share a helper they never call. An inherited internal
/// function costs the non-inheritors nothing.
/// @dev Call it FIRST in `setUp()`, before any other `new`. It is the nonce-2 slot: a
/// second deployment in the same setUp lands on it, and then the etch has something under
/// it. The assertion below is what catches that rather than silently overwriting.
abstract contract TokenizedStrategyBootstrap is ForkFixture {
    /// @dev Yearn's BaseStrategy delegatecalls this hardcoded singleton, and on Base the
    /// address holds no code. A delegatecall to a codeless address SUCCEEDS with empty
    /// returndata, so an unpatched BaseStrategy would construct without initialising and
    /// then answer nothing — no revert anywhere to say so.
    address internal constant TOKENIZED_STRATEGY = 0x2e234DAe75C793f67A35089C9d99245E1C58470b;

    /// @dev `FACTORY` is immutable, so the real v3.0.4 factory is baked into the runtime
    /// code and survives the etch; the constructor's `asset = address(1)` write is a
    /// direct-initialisation guard on the deployed copy's own storage, which delegatecall
    /// never reads.
    function _standUpTokenizedStrategy() internal {
        // Fires on either of two causes: the fork does have code there after all (Yearn
        // deployed a real singleton on Base), or an earlier `new` in this setUp has landed
        // on the slot — see the nonce note below. Etching over either would be silent.
        assertEq(TOKENIZED_STRATEGY.code.length, 0, "nothing else may occupy the etch target before the etch");
        address singleton = address(new TokenizedStrategy(Addresses.YEARN_FACTORY));
        vm.etch(TOKENIZED_STRATEGY, singleton.code);
        // The constant is a CREATE address of this very contract — Yearn picked the
        // deterministic nonce-2 slot of a Foundry test contract — so without this step a
        // later `new` here would try to deploy on top of the singleton and fail.
        uint64 nonce = vm.getNonce(address(this));
        if (vm.computeCreateAddress(address(this), nonce) == TOKENIZED_STRATEGY) {
            vm.setNonce(address(this), nonce + 1);
        }
    }
}
