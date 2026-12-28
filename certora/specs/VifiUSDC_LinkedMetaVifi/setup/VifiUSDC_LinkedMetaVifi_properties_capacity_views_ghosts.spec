// The venues' value the core's residual reads take, one answer for the whole rule.

persistent ghost uint128 ghostUmCapacityVenueValue128;

// The vpAMM position, parked books and exit value the core's NAV reads take, one answer per currency for the rule.
persistent ghost mapping(bytes32 => uint128) ghostUmCapacityNavPosition128;
persistent ghost mapping(bytes32 => uint128) ghostUmCapacityNavParked128;
persistent ghost mapping(bytes32 => uint256) ghostUmCapacityNavExitOwed256;
