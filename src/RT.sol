// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SplitLeg} from "src/base/SplitLeg.sol";

/// @notice The two custody addresses the core pairs the reserve leg with, read off the core
/// itself so the token cannot be deployed against a set nobody uses.
interface IReserveCustody {
    function poolManager() external view returns (address);
    function positionManager() external view returns (address);
}

/// @notice The reserve leg of a split, minted only by the core and held only by the protocol.
/// @dev Everything but the type, the error and the custody rule is `SplitLeg`'s, and the type is
/// what this file exists for -- see that contract for why the two legs are not one, and why the
/// error is declared here rather than beside the gate that throws it.
/// @dev THE CUSTODY RULE IS THE R-LOCATION INVARIANT, ENFORCED AT THE TOKEN. Canon puts R in two
/// places and no others -- the vpAMM reserve `X_R` and the parked book `Z_R` (`core-maths.md:150`)
/// -- and adds that R "must never reach a user" (`ViFiRouter.sol:19`). `CoreLib.assertRLocation`
/// only CHECKS that, by reading `rt.balanceOf(poolManager)`, and a check is not an enforcement:
/// the vpAMM carries no hook, so before this rule any wallet could swap the fiat leg for the
/// reserve leg through the raw `PoolManager`, take the proceeds as ERC20, and leave
/// `S_R != X_R + Z_R` standing forever. Every R-moving entry point asserts that invariant at its
/// end -- `expansion`, `contraction`, `addDepth`, `removeDepth` and `terminate` -- so all five
/// revert, including the terminal edge the protocol would wind down through, and nothing can mint
/// the missing R back into the pool. One dust swap was therefore a permanent, permissionless DoS
/// of an entire currency. Restricting who may HOLD the leg is what makes the balance read sound.
/// @dev THE SET IS THE THREE ADDRESSES THAT CUSTODY R, and each earns its place: the core holds
/// `Z_R` and every leg in flight, the `PoolManager` holds `X_R`, and the `PositionManager` holds
/// both legs mid-mint -- `AirlockLib.mintVpamm` and `pushVpamm` transfer to it before
/// `modifyLiquidities` settles (`AirlockLib.sol:115`, `:196`). `ViFiRouter` is deliberately absent:
/// it settles vpAMM legs `transferFrom(core -> PoolManager)` and takes to the core
/// (`ViFiRouter.sol:180`, `:219`), so it never holds the leg it moves.
/// @dev THE RECIPIENT IS WHAT IS CHECKED, NOT THE SENDER. A sender can only hold what it was
/// allowed to receive, so guarding `to` guards both ends by induction from a zero supply, at one
/// comparison per transfer instead of two. Minting is a transfer from `address(0)` and is caught
/// by the same rule -- the core cannot mint R into a wallet either -- while burning to
/// `address(0)` is the one exit the rule allows.
/// @dev IT DOES NOT CLOSE THE PRICE READ. An outsider can still swap the vpAMM and take the
/// proceeds as an ERC-6909 claim, which moves `slot0` without moving this balance: the invariant
/// and the DoS are closed here, the manipulable `rho`/`navL` marks are not.
contract RT is SplitLeg {
    error NotMetaVifi();
    error NotProtocolCustody(address to);

    address internal immutable poolManager;

    address internal immutable positionManager;

    constructor(string memory name_, string memory symbol_, address metaVifi_) SplitLeg(name_, symbol_, metaVifi_) {
        poolManager = IReserveCustody(metaVifi_).poolManager();
        positionManager = IReserveCustody(metaVifi_).positionManager();
    }

    function _onlyMetaVifi() internal view override {
        if (msg.sender != metaVifi) revert NotMetaVifi();
    }

    /// @dev The custody rule, on the one path every mint, burn and transfer passes through.
    function _update(address from, address to, uint256 value) internal override {
        if (to != address(0) && to != metaVifi && to != poolManager && to != positionManager) {
            revert NotProtocolCustody(to);
        }
        super._update(from, to, value);
    }
}
