// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice An ERC-4626 with the classic share maths, no virtual shares or assets, and no zero-share check on
/// deposit, as in many older vaults: the first depositor's share owns the whole vault.
contract ClassicERC4626 is ERC4626 {
    constructor(IERC20 asset_) ERC20("classic", "classic") ERC4626(asset_) {}

    function _convertToShares(uint256 assets, Math.Rounding rounding) internal view override returns (uint256) {
        uint256 supply = totalSupply();
        return supply == 0 ? assets : Math.mulDiv(assets, supply, totalAssets(), rounding);
    }

    function _convertToAssets(uint256 shares, Math.Rounding rounding) internal view override returns (uint256) {
        uint256 supply = totalSupply();
        return supply == 0 ? shares : Math.mulDiv(shares, totalAssets(), supply, rounding);
    }
}

/// @notice An ERC-4626 that sends a fee on every deposit to a sink, so the shares minted are worth the deposit
/// less the fee.
contract FeeOnDepositERC4626 is ERC4626 {
    uint256 internal constant BPS = 10_000;

    uint256 public immutable feeBps;
    address public immutable feeSink;

    constructor(IERC20 asset_, uint256 _feeBps, address _feeSink) ERC20("fee", "fee") ERC4626(asset_) {
        feeBps = _feeBps;
        feeSink = _feeSink;
    }

    function previewDeposit(uint256 assets) public view override returns (uint256) {
        return super.previewDeposit(assets - (assets * feeBps) / BPS);
    }

    function _deposit(address caller, address receiver, uint256 assets, uint256 shares) internal override {
        super._deposit(caller, receiver, assets, shares);
        IERC20(asset()).transfer(feeSink, (assets * feeBps) / BPS);
    }
}

/// @notice A USDC ERC-4626 that refuses a redemption paying zero assets, as solmate's ERC4626 does. Its share unit
/// is worth less than one raw USDC, which is what the deploy script admits.
contract ZeroAssetsRefusingVault is ERC4626 {
    constructor(IERC20 asset_) ERC20("Venue", "VEN") ERC4626(asset_) {}

    function _decimalsOffset() internal pure override returns (uint8) {
        return 6;
    }

    function redeem(uint256 shares, address receiver, address owner) public override returns (uint256) {
        require(previewRedeem(shares) != 0, "ZERO_ASSETS");
        return super.redeem(shares, receiver, owner);
    }
}

/// @notice A USDC ERC-4626 whose redemptions can be switched off, standing in for a venue that has paused them or
/// cannot pay them. Its previews keep answering, and one share is worth one raw USDC unit.
contract PausableRedeemVault is ERC4626 {
    bool public paused;

    constructor(IERC20 asset_) ERC20("Venue", "VEN") ERC4626(asset_) {}

    function setPaused(bool paused_) external {
        paused = paused_;
    }

    function redeem(uint256 shares, address receiver, address owner) public override returns (uint256) {
        require(!paused, "PAUSED");
        return super.redeem(shares, receiver, owner);
    }
}

/// @notice An ERC-4626 over USDC with 18-decimal shares, the granularity of the launch venue.
contract WideShareVault is ERC4626 {
    constructor(IERC20 asset_) ERC20("wide", "wide") ERC4626(asset_) {}

    function _decimalsOffset() internal pure override returns (uint8) {
        return 12;
    }
}

/// @notice A USDC ERC-4626 whose redeem first burns `burn` gas and then pays, like a lending vault that walks many
/// markets before it pays. A venue that can pay, at a chosen cost.
contract HeavyRedeemVault is ERC4626 {
    uint256 public immutable burn;

    constructor(IERC20 asset_, uint256 burn_) ERC20("Venue", "VEN") ERC4626(asset_) {
        burn = burn_;
    }

    function redeem(uint256 shares, address receiver, address owner) public override returns (uint256) {
        uint256 start = gasleft();
        while (start - gasleft() < burn) {}
        return super.redeem(shares, receiver, owner);
    }
}

/// @notice A USDC ERC-4626 whose redeem consumes all the gas it is given and fails with no revert data, as an
/// invalid opcode does
contract GasBurningRedeemVault is ERC4626 {
    constructor(IERC20 asset_) ERC20("Venue", "VEN") ERC4626(asset_) {}

    function redeem(uint256, address, address) public pure override returns (uint256) {
        assembly {
            invalid()
        }
    }
}

/// @notice A venue that can pay whose heavy step runs in a call of its own, and that reverts with a reason when that
/// call fails. A caller that gives it too little gas cuts the step short, and the vault answers with revert data
/// instead of the empty data of an out-of-gas call
contract ReasonedHeavyRedeemVault is ERC4626 {
    uint256 public immutable burn;

    constructor(IERC20 asset_, uint256 burn_) ERC20("Venue", "VEN") ERC4626(asset_) {
        burn = burn_;
    }

    function redeem(uint256 shares, address receiver, address owner) public override returns (uint256) {
        (bool ok,) = address(this).call(abi.encodeCall(this.heavyStep, ()));
        require(ok, "REDEEM_STEP_FAILED");
        return super.redeem(shares, receiver, owner);
    }

    function heavyStep() external view {
        uint256 start = gasleft();
        while (start - gasleft() < burn) {}
    }
}

/// @notice A USDC ERC-4626 whose redeem reverts with no revert data
contract EmptyRevertRedeemVault is ERC4626 {
    constructor(IERC20 asset_) ERC20("Venue", "VEN") ERC4626(asset_) {}

    function redeem(uint256, address, address) public pure override returns (uint256) {
        assembly {
            revert(0, 0)
        }
    }
}
