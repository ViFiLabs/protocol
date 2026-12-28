// AycLib answered at its call sites: free views; mutators write nothing and return free values; reads no mirror.

methods {
    // AycLib, views.
    // UNSAFE: the venues' values are free per call, tied to no venue, watermark or price age
    function AycLib.value(DataTypes.AycRegistry storage, mapping(address => uint256) storage) external
        returns (uint256) => libAycValueCVL();
    function AycLib.status(DataTypes.AycRegistry storage, mapping(address => uint256) storage) external
        returns (uint256, address[], uint256) => libAycStatusCVL();
    function AycLib.snapshot(DataTypes.AycRegistry storage, mapping(address => uint256) storage) external
        returns (uint256, uint256[], bool[], uint256[]) => libAycSnapshotCVL();

    // AycLib, mutating.
    // UNSAFE: drops the venue registry, the watermarks, every venue USDC move and every refusal
    function AycLib.listAdapter(DataTypes.AycRegistry storage, mapping(address => uint256) storage, address,
        DataTypes.AdmissionParams, uint256) external => NONDET;
    function AycLib.stepAdapterCap(DataTypes.AycRegistry storage, mapping(address => uint256) storage, address,
        uint256, uint256, uint256) external => NONDET;
    function AycLib.delistAdapter(DataTypes.AycRegistry storage, mapping(address => uint256) storage, address)
        external => NONDET;
    function AycLib.deployIdle(DataTypes.AycRegistry storage, mapping(address => uint256) storage, address, address,
        uint256, uint256) external returns (uint256) => NONDET;
    function AycLib.fund(DataTypes.AycRegistry storage, mapping(address => uint256) storage, address, uint256)
        external returns (uint256) => NONDET;
    function AycLib.lowerWatermarksForRaise(DataTypes.AycRegistry storage, mapping(address => uint256) storage,
        uint256) external => NONDET;
}

function libAycValueCVL() returns uint256 {
    uint256 total;
    require(total <= max_uint128, "UNSAFE: the venues' free value fits uint128, so the backing sum cannot overflow");
    return total;
}

// The unreadable venue list comes back free, as is the frozen sum.
function libAycStatusCVL() returns (uint256, address[], uint256) {
    uint256 total;
    address[] unreadable;
    uint256 frozenHeld;
    return (total, unreadable, frozenHeld);
}

function libAycSnapshotCVL() returns (uint256, uint256[], bool[], uint256[]) {
    uint256 total;
    uint256[] values;
    bool[] readable;
    uint256[] updatedAt;
    return (total, values, readable, updatedAt);
}
