// Saved copies of every persistent ghost this scene's CVL writes, put back between two runs from one saved state:
// a run at a saved storage restores no persistent ghost, and a mirror's load hook binds it to the slot it reads.

persistent ghost mapping(address => mathint) ghostTwoRunVifiGovernanceCanCallCalls;
persistent ghost mapping(address => mathint) ghostTwoRunVifiGovernanceIsCuratorCalls;
persistent ghost mapping(address => address) ghostTwoRunVifiGovernanceLastCaller;
persistent ghost mapping(address => bytes4) ghostTwoRunVifiGovernanceLastSelector;
persistent ghost mathint ghostTwoRunVifiKeeperMarkCalls;
persistent ghost address ghostTwoRunVifiKeeperLastMarkCaller;
persistent ghost address ghostTwoRunVifiKeeperLastMarkCallee;
persistent ghost mathint ghostTwoRunVifiKeeperNeutralMarks;
persistent ghost mathint ghostTwoRunMvCvlAU256;
persistent ghost mathint ghostTwoRunMvCvlAResU256;
persistent ghost mathint ghostTwoRunMvCvlTU256;
persistent ghost mathint ghostTwoRunMvCvlResidual256;
persistent ghost mathint ghostTwoRunMvCvlNavRest256;
persistent ghost mapping(address => mathint) ghostTwoRunMvCvlAycMarked256;
persistent ghost mapping(bytes32 => mathint) ghostTwoRunMvCvlRentIndex256;
persistent ghost mathint ghostTwoRunMvCvlSyncThetaCalls;
persistent ghost bytes32 ghostTwoRunMvCvlSyncThetaLastId;
persistent ghost mapping(mathint => mathint) ghostTwoRunMvCvlDoorCalls;
persistent ghost mathint ghostTwoRunMvCvlLastDoor;
persistent ghost bytes32 ghostTwoRunMvCvlLastId;
persistent ghost address ghostTwoRunMvCvlLastOwner;
persistent ghost mathint ghostTwoRunMvCvlLastAmountA;
persistent ghost mathint ghostTwoRunMvCvlLastAmountB;
persistent ghost mathint ghostTwoRunMvCvlLastAmountC;
persistent ghost mapping(mathint => mathint) ghostTwoRunMvCvlDoorAnswerA;
persistent ghost mapping(mathint => mathint) ghostTwoRunMvCvlDoorAnswerB;
persistent ghost DataTypes.ThetaOutcome ghostTwoRunMvCvlDoorAnswerOutcome;
persistent ghost mapping(address => mapping(address => mathint)) ghostTwoRunERC20Balances128;
persistent ghost mapping(address => mapping(address => mapping(address => mathint))) ghostTwoRunERC20Allowances256;
persistent ghost mapping(address => mathint) ghostTwoRunERC20TotalSupply256;
persistent ghost mapping(address => mapping(address => bool)) ghostTwoRunERC20AccountAccessed;
persistent ghost mathint ghostTwoRunVuShareBalanceTotal;
persistent ghost mapping(address => mapping(address => bool)) ghostTwoRunVuOperators;
persistent ghost mathint ghostTwoRunVuEpochIndex64;
persistent ghost mathint ghostTwoRunVuSettlementEpoch64;
persistent ghost mathint ghostTwoRunVuCooldown64;
persistent ghost mathint ghostTwoRunVuEpochLength64;
persistent ghost mathint ghostTwoRunVuOutstandingObligation256;
persistent ghost mapping(uint64 => mathint) ghostTwoRunVuEpochCutoffTime64;
persistent ghost mapping(uint64 => mathint) ghostTwoRunVuEpochEligibleTime64;
persistent ghost mapping(uint64 => bool) ghostTwoRunVuEpochFulfilled;
persistent ghost mapping(uint64 => mathint) ghostTwoRunVuEpochExitFeeBps16;
persistent ghost mapping(uint64 => mathint) ghostTwoRunVuEpochSharesRequested256;
persistent ghost mapping(uint64 => mathint) ghostTwoRunVuEpochPE256;
persistent ghost mapping(uint64 => mathint) ghostTwoRunVuEpochObligation256;
persistent ghost mapping(uint64 => mathint) ghostTwoRunVuEpochPaid256;
persistent ghost mapping(uint64 => mapping(address => mathint)) ghostTwoRunVuRequested256;
persistent ghost mapping(uint64 => mathint) ghostTwoRunVuRequestedTotal;
persistent ghost mapping(uint64 => mapping(address => mathint)) ghostTwoRunVuClaimed256;
persistent ghost mapping(uint64 => mathint) ghostTwoRunVuClaimedTotal;
persistent ghost mapping(uint64 => mapping(address => mathint)) ghostTwoRunVuUnclaimed;
persistent ghost mapping(address => mathint) ghostTwoRunVuControllerEpochsLength;
persistent ghost mapping(address => mapping(uint256 => mathint)) ghostTwoRunVuControllerEpochsElements;
persistent ghost mapping(address => mathint) ghostTwoRunVuClaimHead256;
persistent ghost mapping(uint64 => mapping(address => bool)) ghostTwoRunVuEpochQueued;
persistent ghost mathint ghostTwoRunVuEntryFeeBps16;
persistent ghost mathint ghostTwoRunVuExitFeeBps16;
persistent ghost mathint ghostTwoRunVuMgmtFeeBps16;
persistent ghost mathint ghostTwoRunVuPerfFeeBps16;
persistent ghost mathint ghostTwoRunVuHighWaterMark256;
persistent ghost mathint ghostTwoRunVuLastFeeAccrual64;
persistent ghost mapping(uint64 => mathint) ghostTwoRunVuEpochClaimedShares256;
persistent ghost mapping(uint64 => mathint) ghostTwoRunVuEpochDelivered256;
persistent ghost mathint ghostTwoRunVuUnpricedSharesSum;
persistent ghost mathint ghostTwoRunVuOpenObligationSum;
persistent ghost mathint ghostTwoRunVuOpenReservationSum;
persistent ghost mapping(uint64 => mathint) ghostTwoRunVuReservationTerm;
persistent ghost mathint ghostTwoRunVuPendingFees256;
persistent ghost mathint ghostTwoRunVuFeeDustWad256;
persistent ghost mathint ghostTwoRunMathHits;
persistent ghost mapping(address => mathint) ghostTwoRunReentrancyGuardTransientReads;
persistent ghost mapping(address => mathint) ghostTwoRunReentrancyGuardTransientWrites;

// Takes the saved copy of every persistent ghost above, at the state the two runs start from.
function saveVuTwoRunGhostsCVL() {
    havoc ghostTwoRunVifiGovernanceCanCallCalls assuming forall address k0.
        ghostTwoRunVifiGovernanceCanCallCalls@new[k0] == ghostVifiGovernanceCanCallCalls[k0];
    havoc ghostTwoRunVifiGovernanceIsCuratorCalls assuming forall address k0.
        ghostTwoRunVifiGovernanceIsCuratorCalls@new[k0] == ghostVifiGovernanceIsCuratorCalls[k0];
    havoc ghostTwoRunVifiGovernanceLastCaller assuming forall address k0.
        ghostTwoRunVifiGovernanceLastCaller@new[k0] == ghostVifiGovernanceLastCaller[k0];
    havoc ghostTwoRunVifiGovernanceLastSelector assuming forall address k0.
        ghostTwoRunVifiGovernanceLastSelector@new[k0] == ghostVifiGovernanceLastSelector[k0];
    ghostTwoRunVifiKeeperMarkCalls = ghostVifiKeeperMarkCalls;
    ghostTwoRunVifiKeeperLastMarkCaller = ghostVifiKeeperLastMarkCaller;
    ghostTwoRunVifiKeeperLastMarkCallee = ghostVifiKeeperLastMarkCallee;
    ghostTwoRunVifiKeeperNeutralMarks = ghostVifiKeeperNeutralMarks;
    ghostTwoRunMvCvlAU256 = ghostMvCvlAU256;
    ghostTwoRunMvCvlAResU256 = ghostMvCvlAResU256;
    ghostTwoRunMvCvlTU256 = ghostMvCvlTU256;
    ghostTwoRunMvCvlResidual256 = ghostMvCvlResidual256;
    ghostTwoRunMvCvlNavRest256 = ghostMvCvlNavRest256;
    havoc ghostTwoRunMvCvlAycMarked256 assuming forall address k0.
        ghostTwoRunMvCvlAycMarked256@new[k0] == ghostMvCvlAycMarked256[k0];
    havoc ghostTwoRunMvCvlRentIndex256 assuming forall bytes32 k0.
        ghostTwoRunMvCvlRentIndex256@new[k0] == ghostMvCvlRentIndex256[k0];
    ghostTwoRunMvCvlSyncThetaCalls = ghostMvCvlSyncThetaCalls;
    ghostTwoRunMvCvlSyncThetaLastId = ghostMvCvlSyncThetaLastId;
    havoc ghostTwoRunMvCvlDoorCalls assuming forall mathint k0.
        ghostTwoRunMvCvlDoorCalls@new[k0] == ghostMvCvlDoorCalls[k0];
    ghostTwoRunMvCvlLastDoor = ghostMvCvlLastDoor;
    ghostTwoRunMvCvlLastId = ghostMvCvlLastId;
    ghostTwoRunMvCvlLastOwner = ghostMvCvlLastOwner;
    ghostTwoRunMvCvlLastAmountA = ghostMvCvlLastAmountA;
    ghostTwoRunMvCvlLastAmountB = ghostMvCvlLastAmountB;
    ghostTwoRunMvCvlLastAmountC = ghostMvCvlLastAmountC;
    havoc ghostTwoRunMvCvlDoorAnswerA assuming forall mathint k0.
        ghostTwoRunMvCvlDoorAnswerA@new[k0] == ghostMvCvlDoorAnswerA[k0];
    havoc ghostTwoRunMvCvlDoorAnswerB assuming forall mathint k0.
        ghostTwoRunMvCvlDoorAnswerB@new[k0] == ghostMvCvlDoorAnswerB[k0];
    ghostTwoRunMvCvlDoorAnswerOutcome = ghostMvCvlDoorAnswerOutcome;
    havoc ghostTwoRunERC20Balances128 assuming forall address k0. forall address k1.
        ghostTwoRunERC20Balances128@new[k0][k1] == ghostERC20Balances128[k0][k1];
    havoc ghostTwoRunERC20Allowances256 assuming forall address k0. forall address k1. forall address k2.
        ghostTwoRunERC20Allowances256@new[k0][k1][k2] == ghostERC20Allowances256[k0][k1][k2];
    havoc ghostTwoRunERC20TotalSupply256 assuming forall address k0.
        ghostTwoRunERC20TotalSupply256@new[k0] == ghostERC20TotalSupply256[k0];
    havoc ghostTwoRunERC20AccountAccessed assuming forall address k0. forall address k1.
        ghostTwoRunERC20AccountAccessed@new[k0][k1] == ghostERC20AccountAccessed[k0][k1];
    ghostTwoRunVuShareBalanceTotal = ghostVuShareBalanceTotal;
    havoc ghostTwoRunVuOperators assuming forall address k0. forall address k1.
        ghostTwoRunVuOperators@new[k0][k1] == ghostVuOperators[k0][k1];
    ghostTwoRunVuEpochIndex64 = ghostVuEpochIndex64;
    ghostTwoRunVuSettlementEpoch64 = ghostVuSettlementEpoch64;
    ghostTwoRunVuCooldown64 = ghostVuCooldown64;
    ghostTwoRunVuEpochLength64 = ghostVuEpochLength64;
    ghostTwoRunVuOutstandingObligation256 = ghostVuOutstandingObligation256;
    havoc ghostTwoRunVuEpochCutoffTime64 assuming forall uint64 k0.
        ghostTwoRunVuEpochCutoffTime64@new[k0] == ghostVuEpochCutoffTime64[k0];
    havoc ghostTwoRunVuEpochEligibleTime64 assuming forall uint64 k0.
        ghostTwoRunVuEpochEligibleTime64@new[k0] == ghostVuEpochEligibleTime64[k0];
    havoc ghostTwoRunVuEpochFulfilled assuming forall uint64 k0.
        ghostTwoRunVuEpochFulfilled@new[k0] == ghostVuEpochFulfilled[k0];
    havoc ghostTwoRunVuEpochExitFeeBps16 assuming forall uint64 k0.
        ghostTwoRunVuEpochExitFeeBps16@new[k0] == ghostVuEpochExitFeeBps16[k0];
    havoc ghostTwoRunVuEpochSharesRequested256 assuming forall uint64 k0.
        ghostTwoRunVuEpochSharesRequested256@new[k0] == ghostVuEpochSharesRequested256[k0];
    havoc ghostTwoRunVuEpochPE256 assuming forall uint64 k0. ghostTwoRunVuEpochPE256@new[k0] == ghostVuEpochPE256[k0];
    havoc ghostTwoRunVuEpochObligation256 assuming forall uint64 k0.
        ghostTwoRunVuEpochObligation256@new[k0] == ghostVuEpochObligation256[k0];
    havoc ghostTwoRunVuEpochPaid256 assuming forall uint64 k0.
        ghostTwoRunVuEpochPaid256@new[k0] == ghostVuEpochPaid256[k0];
    havoc ghostTwoRunVuRequested256 assuming forall uint64 k0. forall address k1.
        ghostTwoRunVuRequested256@new[k0][k1] == ghostVuRequested256[k0][k1];
    havoc ghostTwoRunVuRequestedTotal assuming forall uint64 k0.
        ghostTwoRunVuRequestedTotal@new[k0] == ghostVuRequestedTotal[k0];
    havoc ghostTwoRunVuClaimed256 assuming forall uint64 k0. forall address k1.
        ghostTwoRunVuClaimed256@new[k0][k1] == ghostVuClaimed256[k0][k1];
    havoc ghostTwoRunVuClaimedTotal assuming forall uint64 k0.
        ghostTwoRunVuClaimedTotal@new[k0] == ghostVuClaimedTotal[k0];
    havoc ghostTwoRunVuUnclaimed assuming forall uint64 k0. forall address k1.
        ghostTwoRunVuUnclaimed@new[k0][k1] == ghostVuUnclaimed[k0][k1];
    havoc ghostTwoRunVuControllerEpochsLength assuming forall address k0.
        ghostTwoRunVuControllerEpochsLength@new[k0] == ghostVuControllerEpochsLength[k0];
    havoc ghostTwoRunVuControllerEpochsElements assuming forall address k0. forall uint256 k1.
        ghostTwoRunVuControllerEpochsElements@new[k0][k1] == ghostVuControllerEpochsElements[k0][k1];
    havoc ghostTwoRunVuClaimHead256 assuming forall address k0.
        ghostTwoRunVuClaimHead256@new[k0] == ghostVuClaimHead256[k0];
    havoc ghostTwoRunVuEpochQueued assuming forall uint64 k0. forall address k1.
        ghostTwoRunVuEpochQueued@new[k0][k1] == ghostVuEpochQueued[k0][k1];
    ghostTwoRunVuEntryFeeBps16 = ghostVuEntryFeeBps16;
    ghostTwoRunVuExitFeeBps16 = ghostVuExitFeeBps16;
    ghostTwoRunVuMgmtFeeBps16 = ghostVuMgmtFeeBps16;
    ghostTwoRunVuPerfFeeBps16 = ghostVuPerfFeeBps16;
    ghostTwoRunVuHighWaterMark256 = ghostVuHighWaterMark256;
    ghostTwoRunVuLastFeeAccrual64 = ghostVuLastFeeAccrual64;
    havoc ghostTwoRunVuEpochClaimedShares256 assuming forall uint64 k0.
        ghostTwoRunVuEpochClaimedShares256@new[k0] == ghostVuEpochClaimedShares256[k0];
    havoc ghostTwoRunVuEpochDelivered256 assuming forall uint64 k0.
        ghostTwoRunVuEpochDelivered256@new[k0] == ghostVuEpochDelivered256[k0];
    ghostTwoRunVuUnpricedSharesSum = ghostVuUnpricedSharesSum;
    ghostTwoRunVuOpenObligationSum = ghostVuOpenObligationSum;
    ghostTwoRunVuOpenReservationSum = ghostVuOpenReservationSum;
    havoc ghostTwoRunVuReservationTerm assuming forall uint64 k0.
        ghostTwoRunVuReservationTerm@new[k0] == ghostVuReservationTerm[k0];
    ghostTwoRunVuPendingFees256 = ghostVuPendingFees256;
    ghostTwoRunVuFeeDustWad256 = ghostVuFeeDustWad256;
    ghostTwoRunMathHits = ghostMathHits;
    havoc ghostTwoRunReentrancyGuardTransientReads assuming forall address k0.
        ghostTwoRunReentrancyGuardTransientReads@new[k0] == ghostReentrancyGuardTransientReads[k0];
    havoc ghostTwoRunReentrancyGuardTransientWrites assuming forall address k0.
        ghostTwoRunReentrancyGuardTransientWrites@new[k0] == ghostReentrancyGuardTransientWrites[k0];
}

// Puts every persistent ghost above back to its saved copy, between the first run and the second.
function putBackVuTwoRunGhostsCVL() {
    havoc ghostVifiGovernanceCanCallCalls assuming forall address k0.
        ghostVifiGovernanceCanCallCalls@new[k0] == ghostTwoRunVifiGovernanceCanCallCalls[k0];
    havoc ghostVifiGovernanceIsCuratorCalls assuming forall address k0.
        ghostVifiGovernanceIsCuratorCalls@new[k0] == ghostTwoRunVifiGovernanceIsCuratorCalls[k0];
    havoc ghostVifiGovernanceLastCaller assuming forall address k0.
        ghostVifiGovernanceLastCaller@new[k0] == ghostTwoRunVifiGovernanceLastCaller[k0];
    havoc ghostVifiGovernanceLastSelector assuming forall address k0.
        ghostVifiGovernanceLastSelector@new[k0] == ghostTwoRunVifiGovernanceLastSelector[k0];
    ghostVifiKeeperMarkCalls = ghostTwoRunVifiKeeperMarkCalls;
    ghostVifiKeeperLastMarkCaller = ghostTwoRunVifiKeeperLastMarkCaller;
    ghostVifiKeeperLastMarkCallee = ghostTwoRunVifiKeeperLastMarkCallee;
    ghostVifiKeeperNeutralMarks = ghostTwoRunVifiKeeperNeutralMarks;
    ghostMvCvlAU256 = ghostTwoRunMvCvlAU256;
    ghostMvCvlAResU256 = ghostTwoRunMvCvlAResU256;
    ghostMvCvlTU256 = ghostTwoRunMvCvlTU256;
    ghostMvCvlResidual256 = ghostTwoRunMvCvlResidual256;
    ghostMvCvlNavRest256 = ghostTwoRunMvCvlNavRest256;
    havoc ghostMvCvlAycMarked256 assuming forall address k0.
        ghostMvCvlAycMarked256@new[k0] == ghostTwoRunMvCvlAycMarked256[k0];
    havoc ghostMvCvlRentIndex256 assuming forall bytes32 k0.
        ghostMvCvlRentIndex256@new[k0] == ghostTwoRunMvCvlRentIndex256[k0];
    ghostMvCvlSyncThetaCalls = ghostTwoRunMvCvlSyncThetaCalls;
    ghostMvCvlSyncThetaLastId = ghostTwoRunMvCvlSyncThetaLastId;
    havoc ghostMvCvlDoorCalls assuming forall mathint k0. ghostMvCvlDoorCalls@new[k0] == ghostTwoRunMvCvlDoorCalls[k0];
    ghostMvCvlLastDoor = ghostTwoRunMvCvlLastDoor;
    ghostMvCvlLastId = ghostTwoRunMvCvlLastId;
    ghostMvCvlLastOwner = ghostTwoRunMvCvlLastOwner;
    ghostMvCvlLastAmountA = ghostTwoRunMvCvlLastAmountA;
    ghostMvCvlLastAmountB = ghostTwoRunMvCvlLastAmountB;
    ghostMvCvlLastAmountC = ghostTwoRunMvCvlLastAmountC;
    havoc ghostMvCvlDoorAnswerA assuming forall mathint k0.
        ghostMvCvlDoorAnswerA@new[k0] == ghostTwoRunMvCvlDoorAnswerA[k0];
    havoc ghostMvCvlDoorAnswerB assuming forall mathint k0.
        ghostMvCvlDoorAnswerB@new[k0] == ghostTwoRunMvCvlDoorAnswerB[k0];
    ghostMvCvlDoorAnswerOutcome = ghostTwoRunMvCvlDoorAnswerOutcome;
    havoc ghostERC20Balances128 assuming forall address k0. forall address k1.
        ghostERC20Balances128@new[k0][k1] == ghostTwoRunERC20Balances128[k0][k1];
    havoc ghostERC20Allowances256 assuming forall address k0. forall address k1. forall address k2.
        ghostERC20Allowances256@new[k0][k1][k2] == ghostTwoRunERC20Allowances256[k0][k1][k2];
    havoc ghostERC20TotalSupply256 assuming forall address k0.
        ghostERC20TotalSupply256@new[k0] == ghostTwoRunERC20TotalSupply256[k0];
    havoc ghostERC20AccountAccessed assuming forall address k0. forall address k1.
        ghostERC20AccountAccessed@new[k0][k1] == ghostTwoRunERC20AccountAccessed[k0][k1];
    ghostVuShareBalanceTotal = ghostTwoRunVuShareBalanceTotal;
    havoc ghostVuOperators assuming forall address k0. forall address k1.
        ghostVuOperators@new[k0][k1] == ghostTwoRunVuOperators[k0][k1];
    ghostVuEpochIndex64 = ghostTwoRunVuEpochIndex64;
    ghostVuSettlementEpoch64 = ghostTwoRunVuSettlementEpoch64;
    ghostVuCooldown64 = ghostTwoRunVuCooldown64;
    ghostVuEpochLength64 = ghostTwoRunVuEpochLength64;
    ghostVuOutstandingObligation256 = ghostTwoRunVuOutstandingObligation256;
    havoc ghostVuEpochCutoffTime64 assuming forall uint64 k0.
        ghostVuEpochCutoffTime64@new[k0] == ghostTwoRunVuEpochCutoffTime64[k0];
    havoc ghostVuEpochEligibleTime64 assuming forall uint64 k0.
        ghostVuEpochEligibleTime64@new[k0] == ghostTwoRunVuEpochEligibleTime64[k0];
    havoc ghostVuEpochFulfilled assuming forall uint64 k0.
        ghostVuEpochFulfilled@new[k0] == ghostTwoRunVuEpochFulfilled[k0];
    havoc ghostVuEpochExitFeeBps16 assuming forall uint64 k0.
        ghostVuEpochExitFeeBps16@new[k0] == ghostTwoRunVuEpochExitFeeBps16[k0];
    havoc ghostVuEpochSharesRequested256 assuming forall uint64 k0.
        ghostVuEpochSharesRequested256@new[k0] == ghostTwoRunVuEpochSharesRequested256[k0];
    havoc ghostVuEpochPE256 assuming forall uint64 k0. ghostVuEpochPE256@new[k0] == ghostTwoRunVuEpochPE256[k0];
    havoc ghostVuEpochObligation256 assuming forall uint64 k0.
        ghostVuEpochObligation256@new[k0] == ghostTwoRunVuEpochObligation256[k0];
    havoc ghostVuEpochPaid256 assuming forall uint64 k0. ghostVuEpochPaid256@new[k0] == ghostTwoRunVuEpochPaid256[k0];
    havoc ghostVuRequested256 assuming forall uint64 k0. forall address k1.
        ghostVuRequested256@new[k0][k1] == ghostTwoRunVuRequested256[k0][k1];
    havoc ghostVuRequestedTotal assuming forall uint64 k0.
        ghostVuRequestedTotal@new[k0] == ghostTwoRunVuRequestedTotal[k0];
    havoc ghostVuClaimed256 assuming forall uint64 k0. forall address k1.
        ghostVuClaimed256@new[k0][k1] == ghostTwoRunVuClaimed256[k0][k1];
    havoc ghostVuClaimedTotal assuming forall uint64 k0. ghostVuClaimedTotal@new[k0] == ghostTwoRunVuClaimedTotal[k0];
    havoc ghostVuUnclaimed assuming forall uint64 k0. forall address k1.
        ghostVuUnclaimed@new[k0][k1] == ghostTwoRunVuUnclaimed[k0][k1];
    havoc ghostVuControllerEpochsLength assuming forall address k0.
        ghostVuControllerEpochsLength@new[k0] == ghostTwoRunVuControllerEpochsLength[k0];
    havoc ghostVuControllerEpochsElements assuming forall address k0. forall uint256 k1.
        ghostVuControllerEpochsElements@new[k0][k1] == ghostTwoRunVuControllerEpochsElements[k0][k1];
    havoc ghostVuClaimHead256 assuming forall address k0. ghostVuClaimHead256@new[k0] == ghostTwoRunVuClaimHead256[k0];
    havoc ghostVuEpochQueued assuming forall uint64 k0. forall address k1.
        ghostVuEpochQueued@new[k0][k1] == ghostTwoRunVuEpochQueued[k0][k1];
    ghostVuEntryFeeBps16 = ghostTwoRunVuEntryFeeBps16;
    ghostVuExitFeeBps16 = ghostTwoRunVuExitFeeBps16;
    ghostVuMgmtFeeBps16 = ghostTwoRunVuMgmtFeeBps16;
    ghostVuPerfFeeBps16 = ghostTwoRunVuPerfFeeBps16;
    ghostVuHighWaterMark256 = ghostTwoRunVuHighWaterMark256;
    ghostVuLastFeeAccrual64 = ghostTwoRunVuLastFeeAccrual64;
    havoc ghostVuEpochClaimedShares256 assuming forall uint64 k0.
        ghostVuEpochClaimedShares256@new[k0] == ghostTwoRunVuEpochClaimedShares256[k0];
    havoc ghostVuEpochDelivered256 assuming forall uint64 k0.
        ghostVuEpochDelivered256@new[k0] == ghostTwoRunVuEpochDelivered256[k0];
    ghostVuUnpricedSharesSum = ghostTwoRunVuUnpricedSharesSum;
    ghostVuOpenObligationSum = ghostTwoRunVuOpenObligationSum;
    ghostVuOpenReservationSum = ghostTwoRunVuOpenReservationSum;
    havoc ghostVuReservationTerm assuming forall uint64 k0.
        ghostVuReservationTerm@new[k0] == ghostTwoRunVuReservationTerm[k0];
    ghostVuPendingFees256 = ghostTwoRunVuPendingFees256;
    ghostVuFeeDustWad256 = ghostTwoRunVuFeeDustWad256;
    ghostMathHits = ghostTwoRunMathHits;
    havoc ghostReentrancyGuardTransientReads assuming forall address k0.
        ghostReentrancyGuardTransientReads@new[k0] == ghostTwoRunReentrancyGuardTransientReads[k0];
    havoc ghostReentrancyGuardTransientWrites assuming forall address k0.
        ghostReentrancyGuardTransientWrites@new[k0] == ghostTwoRunReentrancyGuardTransientWrites[k0];
}
