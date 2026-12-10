// The alias and methods entries of the MetaVifi mint legs slice spec, which imports this file.

// Own scene over the real MintLib.mintLegs; the rate answers from the oracle model, the two legs from the ERC20 one.
using MintLibLegsHarness as _MintLegs;

methods {
    function _MintLegs.ftOf(bytes32) external returns (address) envfree;
    function _MintLegs.rtOf(bytes32) external returns (address) envfree;
    function _MintLegs.rateSourceOf(bytes32) external returns (address) envfree;
}
