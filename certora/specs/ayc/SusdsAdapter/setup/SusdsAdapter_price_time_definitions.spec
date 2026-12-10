methods {
    function _SusdsAdapter.usdc() external returns (address) envfree;
    function _SusdsAdapter.metaVifi() external returns (address) envfree;

    // SAFE: a never reverting getter of Sky's rate relay time, read once; one rho answers it, the ghost below
    function _.getRho() external => ghostAyRho256 expect uint256 UNRESOLVED;
}

// The rho the rate provider relays: when Sky's rate was last relayed.
persistent ghost uint256 ghostAyRho256;
