// The alias, methods entry and constants of the MetaVifi rent accrual slice spec, which imports this file.

using CoreLibRentHarness as _RentAccrual;

methods {
    function _RentAccrual.rentPerShare(bytes32) external returns (uint256) envfree;
}

// USDC carries 6 decimals and the rent index 18, so the accrual scales the Guarantors' share by 10^12.
definition USDC_TO_WAD_RENT() returns mathint = 10^12;

// The fixed point unit of the rent index, WAD
definition WAD_RENT() returns mathint = 10^18;
