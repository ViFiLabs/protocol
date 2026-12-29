// The claim between the two losses is paid from idle USDC, so the venue funding behind it leaves the scene.

import "./MetaVifi_raise_slice_closing_order_point_definitions.spec";

// PROVER: the core holds 172,000 USDC idle and the claim takes 131,472, so neither call is reached on these paths
methods {
    function AycLib.fund(DataTypes.AycRegistry storage, mapping(address => uint256) storage, address, uint256)
        external returns (uint256) => NONDET;
    function WaterfallLib.absorbFriction(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256)
        external returns (uint256) => NONDET;
}
