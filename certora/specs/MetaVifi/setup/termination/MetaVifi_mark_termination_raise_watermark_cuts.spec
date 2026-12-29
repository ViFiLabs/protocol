// The raise's lowering of the venue marks answered without its code, for the USDC cover beside a bounded mark.

methods {
    // UNSAFE: a raise lowers neither the hubs nor the venue marks here; that its cuts to both match is not proved
    function AycLib.lowerWatermarksForRaise(DataTypes.AycRegistry storage, mapping(address => uint256) storage,
        uint256) external => NONDET;
}
