// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";

/// @notice Any ERC-4626 vault whose `asset()` is already USDC, reached as an AYC venue. The
/// default venue is Morpho's Steakhouse Prime USDC (`Addresses.MORPHO_PRIME_USDC`), but nothing
/// here names it — the vault is a constructor argument, so Moonwell, Euler or a second Morpho
/// vault need no new contract.
/// @dev THIS IS THE SHAPE `SusdsAdapter` PREDICTED. Its own header says a venue whose `asset()`
/// is already the escrow asset is "a plain ERC-4626 adapter — one contract type covering every
/// such vault, parameterized by the vault address", and that the PSM3 conversion "is the entire
/// difference". This file is that contract, so `SusdsAdapter` stays bespoke for the one reason
/// it always was: sUSDS's asset is USDS, not USDC.
/// @dev WHY THE VAULT IS A CONSTRUCTOR ARGUMENT WHILE `SusdsAdapter` HARDCODES ITS VENUE. That
/// contract is named for a venue fixed at compile time, so a configurable one would be a
/// misconfiguration surface with no use. This contract is named for an *interface*, and the
/// whole point is that one deployment shape serves many vaults — so the address is an argument,
/// and the constructor checks it rather than trusting it.
contract ERC4626Adapter is BaseAYCAdapter {
    /// @dev The vault settles in a different asset than the core does, so every valuation would
    /// silently carry an exchange rate nobody applied. Checked at construction; immutable after.
    error AssetMismatch(address expected, address actual);

    IERC4626 public immutable vault;

    constructor(address _metaVifi, address _usdc, address _vault) BaseAYCAdapter(_metaVifi, _usdc) {
        address a = IERC4626(_vault).asset();
        if (a != _usdc) revert AssetMismatch(_usdc, a);
        vault = IERC4626(_vault);
        i_usdc.approve(_vault, type(uint256).max);
    }

    /// @dev A 4626 `withdraw` settles in the transaction that asks for it — no queue, no epoch,
    /// no cooldown, which is what an AYC venue must guarantee. It is NOT a promise the vault can always pay:
    /// a lending vault's withdrawable amount is bounded by liquidity its markets have not lent
    /// out, so "synchronous" here means the settlement mechanism, not unlimited depth.
    function isSynchronous() external pure override returns (bool) {
        return true;
    }

    /// @inheritdoc IBaseAYCAdapter
    /// @dev Its price is the vault share price and has no outside source to become stale.
    function priceUpdatedAt() external view override returns (uint256) {
        return block.timestamp;
    }

    /// @notice What the venue reports it would pay this adapter right now, USDC 6 dp.
    /// @dev READ THE CAVEAT BEFORE TRUSTING THIS. On a conformant ERC-4626 it is the position
    /// clamped to currently-returnable liquidity. On the **default venue it returns 0**, and
    /// that zero is a lie: Morpho Vaults V2 leaves `maxWithdraw`/`maxRedeem` at 0 while
    /// `withdraw` succeeds — measured at `FORK_BLOCK`, a 1.8M deposit reported `maxWithdraw`
    /// of 0 and then withdrew 500,000 without reverting. So **zero here does not mean
    /// illiquid**, and a caller must not gate on it.
    /// @dev THE GAP THIS LEAVES, STATED RATHER THAN HIDDEN. `_grossValueUSD` prices the whole
    /// position at the share rate — the same optimism `SusdsAdapter` carries, since PSM3's
    /// `previewSwapExactIn` computes a rate and never checks the module's inventory — so a
    /// position larger than the venue's free liquidity marks at full value while being only
    /// partly realizable. On a V2 vault the bound is not merely unenforced but *unobservable*.
    /// Clamping the mark was deliberately not done: it would make ordinary borrowing-demand
    /// spikes read as impairment and trip `markYield`'s fail-closed branch. The bound belongs
    /// in the per-adapter exposure caps fixed at Curator admission; liquidity haircuts remain deferred.
    function withdrawableNow() external view override returns (uint256) {
        return vault.maxWithdraw(address(this));
    }

    function _deploy(uint256 usdcAmount) internal override {
        vault.deposit(usdcAmount, address(this));
    }

    /// @dev `withdraw`, not `redeem`: the core asks for an exact number of dollars and the
    /// vault's rounding lands on the shares burned rather than on the payment, which is the
    /// same favour-the-protocol direction `SusdsAdapter`'s `swapExactOut` takes.
    function _withdraw(uint256 usdcAmount, address to) internal override {
        vault.withdraw(usdcAmount, to, address(this));
    }

    /// @dev `previewRedeem` over the whole share balance — what the shares are worth at the
    /// live rate, floored by the vault. See `withdrawableNow()` for why this is the rate and
    /// not the liquidity.
    function _grossValueUSD() internal view override returns (uint256) {
        uint256 shares = vault.balanceOf(address(this));
        if (shares == 0) return 0;
        return vault.previewRedeem(shares);
    }
}
