// Pricing an epoch and then a close, no venue listed: the vault's checks before a price and the close's steps answered.

import "../../MetaVifi/setup/termination/MetaVifi_close_no_venue_stand_ins.spec";

methods {
    // UNSAFE: pricing skips its checks for a frozen venue, an unmarked loss and a pending close; the start passes them
    function VifiUSDC._requireNotFrozen() internal => NONDET;
    function VifiUSDC._markBeforePricing() internal => NONDET;
    function VifiUSDC._requireNoPendingTermination() internal => NONDET;

    // UNSAFE: no loss stands while the epoch is funded and its fee asked for, as in the start's books
    function WaterfallLib.impairmentResidual(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        uint256 aU, uint256, address, DataTypes.AycRegistry storage, mapping(address => uint256) storage)
        external returns (uint256, uint256) => mvNoLossCVL(aU);
}
