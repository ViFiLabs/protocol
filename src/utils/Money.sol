// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Errors} from "src/utils/Errors.sol";

/// @notice Internal USD, 18d. Distinct from Fiat at the type level so a
/// wrong-denomination crossing (e.g. fiat dust routed to a USD bucket) is a
/// compile error, per the G-29 residue routing rule.
type Dollars is uint256;

/// @notice Internal fiat, 18d. vFiat is natively 18d, so no conversion exists
/// on that leg; this type meets native rwaFiat only through MoneyLibrary.
type Fiat is uint256;

using {addDollars as +, subDollars as -, eqDollars as ==, neqDollars as !=} for Dollars global;
using {ltDollars as <, lteDollars as <=, gtDollars as >, gteDollars as >=} for Dollars global;
using {addFiat as +, subFiat as -, eqFiat as ==, neqFiat as !=} for Fiat global;
using {ltFiat as <, lteFiat as <=, gtFiat as >, gteFiat as >=} for Fiat global;
using MoneyLibrary for Dollars global;
using MoneyLibrary for Fiat global;

function addDollars(Dollars a, Dollars b) pure returns (Dollars) {
    return Dollars.wrap(Dollars.unwrap(a) + Dollars.unwrap(b));
}

function subDollars(Dollars a, Dollars b) pure returns (Dollars) {
    return Dollars.wrap(Dollars.unwrap(a) - Dollars.unwrap(b));
}

function eqDollars(Dollars a, Dollars b) pure returns (bool) {
    return Dollars.unwrap(a) == Dollars.unwrap(b);
}

function neqDollars(Dollars a, Dollars b) pure returns (bool) {
    return Dollars.unwrap(a) != Dollars.unwrap(b);
}

function ltDollars(Dollars a, Dollars b) pure returns (bool) {
    return Dollars.unwrap(a) < Dollars.unwrap(b);
}

function lteDollars(Dollars a, Dollars b) pure returns (bool) {
    return Dollars.unwrap(a) <= Dollars.unwrap(b);
}

function gtDollars(Dollars a, Dollars b) pure returns (bool) {
    return Dollars.unwrap(a) > Dollars.unwrap(b);
}

function gteDollars(Dollars a, Dollars b) pure returns (bool) {
    return Dollars.unwrap(a) >= Dollars.unwrap(b);
}

function addFiat(Fiat a, Fiat b) pure returns (Fiat) {
    return Fiat.wrap(Fiat.unwrap(a) + Fiat.unwrap(b));
}

function subFiat(Fiat a, Fiat b) pure returns (Fiat) {
    return Fiat.wrap(Fiat.unwrap(a) - Fiat.unwrap(b));
}

function eqFiat(Fiat a, Fiat b) pure returns (bool) {
    return Fiat.unwrap(a) == Fiat.unwrap(b);
}

function neqFiat(Fiat a, Fiat b) pure returns (bool) {
    return Fiat.unwrap(a) != Fiat.unwrap(b);
}

function ltFiat(Fiat a, Fiat b) pure returns (bool) {
    return Fiat.unwrap(a) < Fiat.unwrap(b);
}

function lteFiat(Fiat a, Fiat b) pure returns (bool) {
    return Fiat.unwrap(a) <= Fiat.unwrap(b);
}

function gtFiat(Fiat a, Fiat b) pure returns (bool) {
    return Fiat.unwrap(a) > Fiat.unwrap(b);
}

function gteFiat(Fiat a, Fiat b) pure returns (bool) {
    return Fiat.unwrap(a) >= Fiat.unwrap(b);
}

/// @notice Conversions between native external-token amounts and the 18d
/// internal ledger domains, asset-blind and factor-parameterized.
library MoneyLibrary {
    /// @notice The up-scale factor for a token reporting `decimals`: 10^(18 - d).
    /// @dev Fixed once per asset at admission (singleton construction for the
    /// settlement asset, registerCurrency for each wrapper) and passed to every
    /// conversion; reverts for d > 18 (spec 7.1.1 inadmissibility).
    function scaleFactor(uint8 decimals) internal pure returns (uint256) {
        require(decimals <= 18, Errors.Money__DecimalsTooLarge());
        return 10 ** (18 - uint256(decimals));
    }

    /// @notice Exact up-scale of a native USD-side amount into the 18d ledger.
    /// @dev Checked math: reverts on overflow rather than truncating.
    function toDollars(uint256 native, uint256 factor) internal pure returns (Dollars) {
        return Dollars.wrap(native * factor);
    }

    /// @notice Exact up-scale of a native rwaFiat amount into the 18d ledger.
    /// @dev Checked math: reverts on overflow rather than truncating.
    function toFiat(uint256 native, uint256 factor) internal pure returns (Fiat) {
        return Fiat.wrap(native * factor);
    }

    /// @notice Floor down-scale to native, surfacing the sub-factor residue.
    /// @dev `native * factor + residue == a` and `residue < factor`, always.
    /// The caller MUST route the residue protocol-side per G-29: USD dust to
    /// hU inside a VFE, else aU. Dropping it is a conservation bug.
    function toNative(Dollars a, uint256 factor) internal pure returns (uint256 native, Dollars residue) {
        native = Dollars.unwrap(a) / factor;
        residue = Dollars.wrap(Dollars.unwrap(a) % factor);
    }

    /// @notice Floor down-scale to native, surfacing the sub-factor residue.
    /// @dev Same contract as the Dollars overload; fiat dust routes to zF
    /// per G-29. External wrappers need distinct names: both overloads erase
    /// to (uint256,uint256) in the ABI.
    function toNative(Fiat a, uint256 factor) internal pure returns (uint256 native, Fiat residue) {
        native = Fiat.unwrap(a) / factor;
        residue = Fiat.wrap(Fiat.unwrap(a) % factor);
    }
}
