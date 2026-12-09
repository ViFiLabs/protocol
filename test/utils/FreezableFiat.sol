// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Test-only six-decimal rwaFiat stand-in that refuses transfers the way a real wrapper can: a global
/// freeze and a per-holder blocklist, each refusing in one of four ways. It is the adversarial token for the
/// ssAMM payout boundary
/// @dev Minting is never refused, so a suite can fund holders while the token is frozen. A refused transfer is
/// any transfer from or to a blocked holder, or any transfer at all while frozen.
contract FreezableFiat is ERC20 {
    /// @dev How a refused transfer fails
    /// @dev Revert is a plain reason string. Bomb reverts with bombSize bytes of reason, the shape that
    /// copies are charged for. BurnGas never returns until its gas runs out. ReturnFalse returns false from
    /// transfer and reverts with the reason string from transferFrom.
    enum Refusal {
        Revert,
        Bomb,
        BurnGas,
        ReturnFalse
    }

    bool public frozen;
    Refusal public refusal;
    uint256 public bombSize = 100_000;
    mapping(address => bool) public blocked;
    address public reentryTarget;
    bytes public reentryData;
    bool public reentrySucceeded;
    uint256 public transferGas;

    constructor() ERC20("Freezable Fiat", "fFIAT") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function setFrozen(bool frozen_) external {
        frozen = frozen_;
    }

    function setBlocked(address holder, bool blocked_) external {
        blocked[holder] = blocked_;
    }

    function setRefusal(Refusal refusal_) external {
        refusal = refusal_;
    }

    function setBombSize(uint256 bombSize_) external {
        bombSize = bombSize_;
    }

    /// @dev Every transfer from a holder burns this much gas and then pays, so a caller that forwards less fails
    function setTransferGas(uint256 transferGas_) external {
        transferGas = transferGas_;
    }

    function transfer(address to, uint256 value) public override returns (bool) {
        if (_refused(msg.sender, to) && refusal == Refusal.ReturnFalse) return false;
        return super.transfer(to, value);
    }

    function _refused(address from, address to) internal view returns (bool) {
        return frozen || blocked[from] || blocked[to];
    }

    /// @dev The next transfer calls target with data once, before it moves anything, and records whether the
    /// call succeeded. It is how a suite proves that a re-entry from inside a payout reaches nothing.
    function armReentry(address target, bytes calldata data) external {
        reentryTarget = target;
        reentryData = data;
        reentrySucceeded = false;
    }

    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && reentryTarget != address(0)) {
            address target = reentryTarget;
            reentryTarget = address(0);
            (bool ok,) = target.call(reentryData);
            if (ok) reentrySucceeded = true;
        }
        if (from != address(0) && _refused(from, to)) _refuse();
        if (from != address(0) && transferGas != 0) {
            uint256 start = gasleft();
            while (start - gasleft() < transferGas) {}
        }
        super._update(from, to, value);
    }

    function _refuse() internal view {
        Refusal how = refusal;
        if (how == Refusal.Bomb) {
            uint256 size = bombSize;
            assembly ("memory-safe") {
                revert(0, size)
            }
        }
        if (how == Refusal.BurnGas) {
            while (true) {}
        }
        revert("FreezableFiat: refused");
    }
}
