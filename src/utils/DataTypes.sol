// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

library DataTypes {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         AYC types                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    struct AdmissionParams {
        uint256 exposureCap; // Remaining principal, USDC 6 decimals.
        uint256 maxGainBps; // Maximum admitted gain over principal, bps.
    }

    struct AycRegistry {
        address[] venues;
        mapping(address venue => bool listed) listed;
        mapping(address venue => AdmissionParams params) params;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Oracle types                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The one approved Reclaim proof request for a currency: the verifier, the URL prefix,
    ///         and the hash of the exact request JSON. The Curator binds it and may replace it.
    /// @dev A trust anchor, not policy: it decides what the gate measures, not how tightly.
    struct RateProofRequestParams {
        address verifier; // Reclaim verifier the proof must pass.
        string trustedUrlPrefix; // HTTPS prefix the proof's request URL must start with.
        bytes32 parametersHash; // keccak256 of the exact request JSON the proof must sign.
    }

    /// @notice The latest proven print for one currency, as OracleZk published it.
    /// @dev Proven origin only. The gate may still reject it; never price off it directly.
    struct OraclePrint {
        uint128 rate; // Fiat per USD, 18 decimals.
        uint64 publishedAt; // Signed observation time, Unix seconds.
    }

    /// @notice The Curator-tunable guard for one currency (core-maths Definition 9).
    /// @dev Each value moves only inside the gate's compiled bounds, and tauStale must exceed tauO.
    struct OracleGuardParams {
        uint64 bandBps; // Maximum move of one print against the accepted rate, bps.
        uint64 moveBudgetBps; // Maximum sum of absolute moves per window, bps.
        uint64 tauO; // Maximum age of a print's observation, seconds.
        uint64 tauM; // Length of the fixed move window, seconds.
        uint64 tauStale; // Maximum age of the last acceptance before lambda = 1, seconds.
    }

    /// @notice Everything the gate keeps for one currency: its guard, its anchor, and its window.
    /// @dev A zero acceptedRate means the currency is not registered.
    struct OracleGateState {
        OracleGuardParams guard;
        uint128 acceptedRate; // Fiat per USD, 18 decimals.
        uint64 acceptedAt; // Last acceptance, Unix seconds; registration starts this clock.
        uint64 acceptedPublishedAt; // Signed time behind acceptedRate; zero at genesis.
        uint64 windowEnd; // End of the current move window, Unix seconds.
        uint64 moveAccumBps; // Absolute moves spent in the current window, bps, rounded up.
    }

    /// @notice Why the gate kept its last accepted rate instead of the latest print.
    enum RejectReason {
        NONE,
        NO_PRINT,
        ALREADY_ACCEPTED,
        STALE_PUBLICATION,
        DEVIATION,
        MOVE_BUDGET
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        OTC desk types                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice One currency's OTC desk state: the Allocator's premium limit and the Curator's floors
    struct OtcState {
        uint128 premiumLimit; // fiat per USD, WAD, above O_R; zero means no facility
        uint128 floorZF; // fraction of genesis Z_F the forward may not sell below, WAD
        uint128 floorZR; // fraction of genesis Z_R, WAD; genesis Z_R = 0 and no fill moves Z_R, so it cannot bind
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Termination types                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice What a call to enforceTermination did
    enum ThetaOutcome {
        Sound, // theta is at or above the floor; any breach on record was cleared
        Checkpointed, // a new breach was recorded and the grace window started
        Curing, // a recorded breach is still inside its grace window
        Closed // the grace window passed and the currency was terminated
    }
}
