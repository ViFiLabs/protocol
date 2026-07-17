// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Enums and structs shared by more than one contract.
/// @dev Holds no logic and no state — type declarations only. May import
/// interface types for typed fields.
///
/// What belongs here: per-entity state records, parameter bundles, and swap
/// params — anything two or more contracts must agree on.
///
/// What does NOT belong here: a scratch struct that exists purely to dodge
/// stack-depth limits in one function. Those stay next to their consumer,
/// suffixed `...Locals` / `...Context` / `...Totals` / `...Params` / `...Quote`
/// / `...Snapshot` / `...State`.
///
/// Enum ordinals are load-bearing once stored calldata or an integrator depends
/// on them, so a superseded value is deprecated in place, never deleted:
/// `/// @notice DEPRECATED: <reason> — use <replacement> instead.`
library DataTypes {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Enums Definitions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Structs Definitions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    }
