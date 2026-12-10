// Protocol-wide units for the library slices, which attach no target setup to hold them.

// SAFE: retyped WAD (1e18) of GenesisMath.sol, the fixed point unit of the library slices
definition WAD() returns mathint = 10^18;

// SAFE: retyped internal BPS of MetaVifi.sol, which exposes no getter: the basis point denominator of the protocol.
definition BPS() returns mathint = 10000;
