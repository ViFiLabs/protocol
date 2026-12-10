// listAdapter's constants and its gas-fit sum over n venues, which the admitted setup files of the venue slice,
// the AYC cap slice and the core's delisting import. Each is the code's own, restated as a definition.

import "../waterfall/MetaVifi_waterfall_slice_order_watermarks_point_admitted_definitions.spec";

// The gas caps _requireGasCaps admits, AycLib's AYC_READ_GAS_MIN, AYC_READ_GAS_MAX, AYC_WRITE_GAS_MIN and
// AYC_WRITE_GAS_MAX.
definition AYC_READ_GAS_MIN_CVL() returns mathint = 50000;
definition AYC_READ_GAS_MAX_CVL() returns mathint = 1200000;
definition AYC_WRITE_GAS_MIN_CVL() returns mathint = 150000;
definition AYC_WRITE_GAS_MAX_CVL() returns mathint = 3000000;

// AycLib._neededGas over n venues whose read caps sum to reads, none doubled (_gasTotals, _addVenue): overhead
// 150,000 + 40,000 a venue; two passes of three reads before the mark and two after; the mark's four reads.
definition AYC_OVERHEAD_N_CVL(mathint n) returns mathint = 150000 + 40000 * n;
definition AYC_AT_THE_FLOOR_N_CVL(mathint n, mathint reads) returns mathint =
    6 * reads + AYC_OVERHEAD_N_CVL(n)
        + AYC_WITH_MARK_FRAMES_CVL(AYC_WITH_RESERVE_CVL(4 * reads) + AYC_OVERHEAD_N_CVL(n));
definition AYC_IN_ALL_N_CVL(mathint n, mathint reads) returns mathint = 16 * reads + AYC_OVERHEAD_N_CVL(n);
definition AYC_NEEDED_GAS_N_CVL(mathint n, mathint reads) returns mathint =
    AYC_WITH_RELAY_FRAMES_CVL(AYC_AT_THE_FLOOR_N_CVL(n, reads) > AYC_IN_ALL_N_CVL(n, reads)
        ? AYC_AT_THE_FLOOR_N_CVL(n, reads) : AYC_IN_ALL_N_CVL(n, reads));
