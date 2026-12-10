// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";

interface IAdapterCallback {
    function reenter() external;
}

/// @notice Test venue with failures that an external vault or callback can cause.
contract FaultyAYCAdapter is BaseAYCAdapter {
    uint256 public depositLoss;
    uint256 public withdrawalLoss;
    bool public synchronous = true;
    bool public unreadable;
    bool public cannotPay;
    bool public shortPay;
    bool public failAfterPull;
    bool public reenterDeposit;
    bool public reenterWithdraw;
    bool public liquidityUnreadable;
    bool public lossSparesFullPull;
    bool public priceUpdatedAtUnreadable;
    bool public sweepFails;
    uint256 public sweepShortBy;
    bytes internal sweepRevertData;
    bool public sweepRevertsRaw;
    uint256 public sweepBurn;
    uint256 public sweepGasAtEntry;
    uint256 public liquidityCap = type(uint256).max;
    uint256 internal priceUpdatedAtValue;
    bool internal priceUpdatedAtSet;
    uint256 internal liquidityReport;
    bool internal liquidityReportSet;

    constructor(address _metaVifi, address _usdc) BaseAYCAdapter(_metaVifi, _usdc) {}

    /// @dev Defaults to unbounded, so existing scenarios are unaffected; a test that wants a
    /// partly liquid venue sets this below its value.
    function setLiquidityCap(uint256 value) external {
        liquidityCap = value;
    }

    /// @dev What `withdrawableNow` reports, apart from what `_withdraw` can pay (`liquidityCap`): zero is
    /// the Morpho Vaults V2 report, a value above the cap is an overstated one.
    function setLiquidityReport(uint256 value) external {
        liquidityReport = value;
        liquidityReportSet = true;
    }

    function setPriceUpdatedAt(uint256 value) external {
        priceUpdatedAtValue = value;
        priceUpdatedAtSet = true;
    }

    function setPriceUpdatedAtUnreadable(bool value) external {
        priceUpdatedAtUnreadable = value;
    }

    /// @dev Independent of `unreadable`: a venue can answer `valuationInUSDC` while its own
    /// liquidity read fails, the case a test needs to exercise `withdrawableNow`'s own
    /// try/catch in `AycLib`.
    function setLiquidityUnreadable(bool value) external {
        liquidityUnreadable = value;
    }

    function lose(uint256 amount) external {
        i_usdc.transfer(address(0xdead), amount);
    }

    function setDepositLoss(uint256 value) external {
        depositLoss = value;
    }

    function setWithdrawalLoss(uint256 value) external {
        withdrawalLoss = value;
    }

    /// @dev A coarse venue loses to its burn granularity on a part pull and nothing on a pull that closes
    /// the position, so the configured loss then applies to part pulls only.
    function setLossSparesFullPull(bool value) external {
        lossSparesFullPull = value;
    }

    function setSynchronous(bool value) external {
        synchronous = value;
    }

    function setUnreadable(bool value) external {
        unreadable = value;
    }

    function setCannotPay(bool value) external {
        cannotPay = value;
    }

    function setShortPay(bool value) external {
        shortPay = value;
    }

    /// @dev Makes the whole-position redemption revert, as a venue that cannot pay would.
    function setSweepFails(bool value) external {
        sweepFails = value;
    }

    /// @dev Makes the whole-position redemption pay this many raw units less than the balance.
    function setSweepShortBy(uint256 value) external {
        sweepShortBy = value;
    }

    /// @dev Makes the whole-position redemption revert with exactly these bytes, none included
    function setSweepRevertData(bytes memory data) external {
        sweepRevertData = data;
        sweepRevertsRaw = true;
    }

    /// @dev Makes the whole-position redemption burn this much gas before it pays, as a vault that walks many
    /// markets does
    function setSweepBurn(uint256 gas) external {
        sweepBurn = gas;
    }

    function setFailAfterPull(bool value) external {
        failAfterPull = value;
    }

    function setReentry(bool onDeposit, bool onWithdraw) external {
        reenterDeposit = onDeposit;
        reenterWithdraw = onWithdraw;
    }

    function _deploy(uint256) internal override {
        if (depositLoss != 0) i_usdc.transfer(address(0xdead), depositLoss);
        if (reenterDeposit) IAdapterCallback(i_metaVifi).reenter();
    }

    function _withdraw(uint256 amount, address to) internal override {
        require(!cannotPay, "FaultyAYCAdapter: cannot pay");
        require(amount <= liquidityCap, "FaultyAYCAdapter: exceeds liquidity cap");
        if (reenterWithdraw) IAdapterCallback(i_metaVifi).reenter();
        i_usdc.transfer(to, shortPay && amount != 0 ? amount - 1 : amount);
        bool closesPosition = principal == 0;
        if (withdrawalLoss != 0 && !(lossSparesFullPull && closesPosition)) {
            i_usdc.transfer(address(0xdead), withdrawalLoss);
        }
        if (failAfterPull) unreadable = true;
    }

    function _withdrawAll(address to) internal override {
        sweepGasAtEntry = gasleft();
        uint256 start = gasleft();
        while (start - gasleft() < sweepBurn) {}
        if (sweepRevertsRaw) {
            bytes memory data = sweepRevertData;
            assembly ("memory-safe") {
                revert(add(data, 0x20), mload(data))
            }
        }
        require(!sweepFails, "FaultyAYCAdapter: cannot sweep");
        if (reenterWithdraw) IAdapterCallback(i_metaVifi).reenter();
        uint256 balance = i_usdc.balanceOf(address(this));
        i_usdc.transfer(to, balance > sweepShortBy ? balance - sweepShortBy : 0);
    }

    function isSynchronous() external view override returns (bool) {
        return synchronous;
    }

    function valuationRoundingBound() external pure override returns (uint256) {
        return 0;
    }

    function priceUpdatedAt() external view override returns (uint256) {
        require(!priceUpdatedAtUnreadable, "FaultyAYCAdapter: price timestamp unreadable");
        return priceUpdatedAtSet ? priceUpdatedAtValue : block.timestamp;
    }

    /// @dev Reports the configured cap directly, like a real venue's own liquidity bound --
    /// unlike `valuationInUSDC`, this is never gated by `unreadable`, so a test can force a
    /// read failure on `withdrawExact`'s post-withdrawal check without also hiding liquidity.
    function withdrawableNow() external view override returns (uint256) {
        require(!liquidityUnreadable, "FaultyAYCAdapter: liquidity unreadable");
        return liquidityReportSet ? liquidityReport : liquidityCap;
    }

    function _grossValueUSD() internal view override returns (uint256) {
        require(!unreadable, "FaultyAYCAdapter: unreadable");
        return i_usdc.balanceOf(address(this));
    }
}
