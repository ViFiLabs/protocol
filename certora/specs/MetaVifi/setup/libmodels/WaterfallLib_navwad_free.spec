// WaterfallLib's NAV answered free per call, for the depth functions' NAV check; nothing else of WaterfallLib is cut.

methods {
    // SAFE: a free NAV per call; the depth functions read it only to gate their NAV check, so it only adds paths
    function WaterfallLib.navWad(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256,
        address, bool) external returns (uint256) => NONDET;
}
