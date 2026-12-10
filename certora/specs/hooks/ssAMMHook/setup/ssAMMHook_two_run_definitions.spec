// Saved copies of every persistent ghost this scene's CVL writes, put back between two runs from one saved state:
// a run at a saved storage restores no persistent ghost, and a mirror's load hook binds it to the slot it reads.

persistent ghost mapping(address => mapping(address => mapping(address => mathint)))
    ghostTwoRunPoolManagerCurrencyDelta;
persistent ghost mapping(address => address) ghostTwoRunPoolManagerSyncedCurrency;
persistent ghost mapping(address => mathint) ghostTwoRunPoolManagerSyncedReserves256;
persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostTwoRunPoolManagerSqrtPriceX96;
persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostTwoRunPoolManagerTick;
persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostTwoRunPoolManagerLiquidity128;
persistent ghost mapping(address => mapping(bytes32 => mapping(bytes32 => mathint)))
    ghostTwoRunPoolManagerPositionLiquidity128;
persistent ghost mathint ghostTwoRunPoolManagerPoolIdHits;
persistent ghost mathint ghostTwoRunPoolManagerPositionKeyHits;
persistent ghost mathint ghostTwoRunPoolManagerPoolReadHits;
persistent ghost mathint ghostTwoRunPoolManagerPositionReadHits;
persistent ghost mathint ghostTwoRunPoolManagerExtsloadHits;
persistent ghost mapping(address => mapping(address => mapping(uint256 => mathint))) ghostTwoRunERC6909Balances128;
persistent ghost mapping(address => mapping(address => mapping(address => mapping(uint256 => mathint))))
    ghostTwoRunERC6909Allowances256;
persistent ghost mapping(address => mapping(address => mapping(address => bool))) ghostTwoRunERC6909Operators;
persistent ghost mapping(address => mapping(uint256 => mathint)) ghostTwoRunERC6909TotalSupply256;
persistent ghost mapping(address => mapping(address => mathint)) ghostTwoRunERC20Balances128;
persistent ghost mapping(address => mapping(address => mapping(address => mathint))) ghostTwoRunERC20Allowances256;
persistent ghost mapping(address => mathint) ghostTwoRunERC20TotalSupply256;
persistent ghost mapping(address => mapping(address => bool)) ghostTwoRunERC20AccountAccessed;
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
persistent ghost address ghostTwoRunSsPoolKeyCurrencyZero;
persistent ghost address ghostTwoRunSsPoolKeyCurrencyOne;
persistent ghost mathint ghostTwoRunSsPoolKeyFee24;
persistent ghost mathint ghostTwoRunSsPoolKeyTickSpacing24;
persistent ghost address ghostTwoRunSsPoolKeyHooks;
persistent ghost mathint ghostTwoRunSsWadScaleZero64;
persistent ghost mathint ghostTwoRunSsWadScaleOne64;
persistent ghost mathint ghostTwoRunSsReserveZero128;
persistent ghost mathint ghostTwoRunSsReserveOne128;
persistent ghost mathint ghostTwoRunSsTotalShares256;
persistent ghost mapping(address => mathint) ghostTwoRunSsShares256;
persistent ghost address ghostTwoRunSsCore;
persistent ghost bytes32 ghostTwoRunSsCurrencyId;
persistent ghost address ghostTwoRunSsInitializer;
persistent ghost mapping(address => mathint) ghostTwoRunSsRentDebtOf256;
persistent ghost mapping(address => mathint) ghostTwoRunSsRentPendingOf256;
persistent ghost mapping(address => mathint) ghostTwoRunSsPendingShares256;
persistent ghost mapping(address => mathint) ghostTwoRunSsUnlockAt256;
persistent ghost mathint ghostTwoRunSsTotalPending256;
persistent ghost mathint ghostTwoRunSsAMMMathHits;
persistent ghost mathint ghostTwoRunMathHits;
persistent ghost mathint ghostTwoRunBitopsPackHits;
persistent ghost mathint ghostTwoRunBitopsUnpackHits;

// Takes the saved copy of every persistent ghost above, at the state the two runs start from.
function saveSsTwoRunGhostsCVL() {
    havoc ghostTwoRunPoolManagerCurrencyDelta assuming forall address k0. forall address k1. forall address k2.
        ghostTwoRunPoolManagerCurrencyDelta@new[k0][k1][k2] == ghostPoolManagerCurrencyDelta[k0][k1][k2];
    havoc ghostTwoRunPoolManagerSyncedCurrency assuming forall address k0.
        ghostTwoRunPoolManagerSyncedCurrency@new[k0] == ghostPoolManagerSyncedCurrency[k0];
    havoc ghostTwoRunPoolManagerSyncedReserves256 assuming forall address k0.
        ghostTwoRunPoolManagerSyncedReserves256@new[k0] == ghostPoolManagerSyncedReserves256[k0];
    havoc ghostTwoRunPoolManagerSqrtPriceX96 assuming forall address k0. forall bytes32 k1.
        ghostTwoRunPoolManagerSqrtPriceX96@new[k0][k1] == ghostPoolManagerSqrtPriceX96[k0][k1];
    havoc ghostTwoRunPoolManagerTick assuming forall address k0. forall bytes32 k1.
        ghostTwoRunPoolManagerTick@new[k0][k1] == ghostPoolManagerTick[k0][k1];
    havoc ghostTwoRunPoolManagerLiquidity128 assuming forall address k0. forall bytes32 k1.
        ghostTwoRunPoolManagerLiquidity128@new[k0][k1] == ghostPoolManagerLiquidity128[k0][k1];
    havoc ghostTwoRunPoolManagerPositionLiquidity128 assuming forall address k0. forall bytes32 k1. forall bytes32 k2.
        ghostTwoRunPoolManagerPositionLiquidity128@new[k0][k1][k2] == ghostPoolManagerPositionLiquidity128[k0][k1][k2];
    ghostTwoRunPoolManagerPoolIdHits = ghostPoolManagerPoolIdHits;
    ghostTwoRunPoolManagerPositionKeyHits = ghostPoolManagerPositionKeyHits;
    ghostTwoRunPoolManagerPoolReadHits = ghostPoolManagerPoolReadHits;
    ghostTwoRunPoolManagerPositionReadHits = ghostPoolManagerPositionReadHits;
    ghostTwoRunPoolManagerExtsloadHits = ghostPoolManagerExtsloadHits;
    havoc ghostTwoRunERC6909Balances128 assuming forall address k0. forall address k1. forall uint256 k2.
        ghostTwoRunERC6909Balances128@new[k0][k1][k2] == ghostERC6909Balances128[k0][k1][k2];
    havoc ghostTwoRunERC6909Allowances256 assuming
        forall address k0. forall address k1. forall address k2. forall uint256 k3.
        ghostTwoRunERC6909Allowances256@new[k0][k1][k2][k3] == ghostERC6909Allowances256[k0][k1][k2][k3];
    havoc ghostTwoRunERC6909Operators assuming forall address k0. forall address k1. forall address k2.
        ghostTwoRunERC6909Operators@new[k0][k1][k2] == ghostERC6909Operators[k0][k1][k2];
    havoc ghostTwoRunERC6909TotalSupply256 assuming forall address k0. forall uint256 k1.
        ghostTwoRunERC6909TotalSupply256@new[k0][k1] == ghostERC6909TotalSupply256[k0][k1];
    havoc ghostTwoRunERC20Balances128 assuming forall address k0. forall address k1.
        ghostTwoRunERC20Balances128@new[k0][k1] == ghostERC20Balances128[k0][k1];
    havoc ghostTwoRunERC20Allowances256 assuming forall address k0. forall address k1. forall address k2.
        ghostTwoRunERC20Allowances256@new[k0][k1][k2] == ghostERC20Allowances256[k0][k1][k2];
    havoc ghostTwoRunERC20TotalSupply256 assuming forall address k0.
        ghostTwoRunERC20TotalSupply256@new[k0] == ghostERC20TotalSupply256[k0];
    havoc ghostTwoRunERC20AccountAccessed assuming forall address k0. forall address k1.
        ghostTwoRunERC20AccountAccessed@new[k0][k1] == ghostERC20AccountAccessed[k0][k1];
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
    ghostTwoRunSsPoolKeyCurrencyZero = ghostSsPoolKeyCurrencyZero;
    ghostTwoRunSsPoolKeyCurrencyOne = ghostSsPoolKeyCurrencyOne;
    ghostTwoRunSsPoolKeyFee24 = ghostSsPoolKeyFee24;
    ghostTwoRunSsPoolKeyTickSpacing24 = ghostSsPoolKeyTickSpacing24;
    ghostTwoRunSsPoolKeyHooks = ghostSsPoolKeyHooks;
    ghostTwoRunSsWadScaleZero64 = ghostSsWadScaleZero64;
    ghostTwoRunSsWadScaleOne64 = ghostSsWadScaleOne64;
    ghostTwoRunSsReserveZero128 = ghostSsReserveZero128;
    ghostTwoRunSsReserveOne128 = ghostSsReserveOne128;
    ghostTwoRunSsTotalShares256 = ghostSsTotalShares256;
    havoc ghostTwoRunSsShares256 assuming forall address k0. ghostTwoRunSsShares256@new[k0] == ghostSsShares256[k0];
    ghostTwoRunSsCore = ghostSsCore;
    ghostTwoRunSsCurrencyId = ghostSsCurrencyId;
    ghostTwoRunSsInitializer = ghostSsInitializer;
    havoc ghostTwoRunSsRentDebtOf256 assuming forall address k0.
        ghostTwoRunSsRentDebtOf256@new[k0] == ghostSsRentDebtOf256[k0];
    havoc ghostTwoRunSsRentPendingOf256 assuming forall address k0.
        ghostTwoRunSsRentPendingOf256@new[k0] == ghostSsRentPendingOf256[k0];
    havoc ghostTwoRunSsPendingShares256 assuming forall address k0.
        ghostTwoRunSsPendingShares256@new[k0] == ghostSsPendingShares256[k0];
    havoc ghostTwoRunSsUnlockAt256 assuming forall address k0.
        ghostTwoRunSsUnlockAt256@new[k0] == ghostSsUnlockAt256[k0];
    ghostTwoRunSsTotalPending256 = ghostSsTotalPending256;
    ghostTwoRunSsAMMMathHits = ghostSsAMMMathHits;
    ghostTwoRunMathHits = ghostMathHits;
    ghostTwoRunBitopsPackHits = ghostBitopsPackHits;
    ghostTwoRunBitopsUnpackHits = ghostBitopsUnpackHits;
}

// Puts every persistent ghost above back to its saved copy, between the first run and the second.
function putBackSsTwoRunGhostsCVL() {
    havoc ghostPoolManagerCurrencyDelta assuming forall address k0. forall address k1. forall address k2.
        ghostPoolManagerCurrencyDelta@new[k0][k1][k2] == ghostTwoRunPoolManagerCurrencyDelta[k0][k1][k2];
    havoc ghostPoolManagerSyncedCurrency assuming forall address k0.
        ghostPoolManagerSyncedCurrency@new[k0] == ghostTwoRunPoolManagerSyncedCurrency[k0];
    havoc ghostPoolManagerSyncedReserves256 assuming forall address k0.
        ghostPoolManagerSyncedReserves256@new[k0] == ghostTwoRunPoolManagerSyncedReserves256[k0];
    havoc ghostPoolManagerSqrtPriceX96 assuming forall address k0. forall bytes32 k1.
        ghostPoolManagerSqrtPriceX96@new[k0][k1] == ghostTwoRunPoolManagerSqrtPriceX96[k0][k1];
    havoc ghostPoolManagerTick assuming forall address k0. forall bytes32 k1.
        ghostPoolManagerTick@new[k0][k1] == ghostTwoRunPoolManagerTick[k0][k1];
    havoc ghostPoolManagerLiquidity128 assuming forall address k0. forall bytes32 k1.
        ghostPoolManagerLiquidity128@new[k0][k1] == ghostTwoRunPoolManagerLiquidity128[k0][k1];
    havoc ghostPoolManagerPositionLiquidity128 assuming forall address k0. forall bytes32 k1. forall bytes32 k2.
        ghostPoolManagerPositionLiquidity128@new[k0][k1][k2] == ghostTwoRunPoolManagerPositionLiquidity128[k0][k1][k2];
    ghostPoolManagerPoolIdHits = ghostTwoRunPoolManagerPoolIdHits;
    ghostPoolManagerPositionKeyHits = ghostTwoRunPoolManagerPositionKeyHits;
    ghostPoolManagerPoolReadHits = ghostTwoRunPoolManagerPoolReadHits;
    ghostPoolManagerPositionReadHits = ghostTwoRunPoolManagerPositionReadHits;
    ghostPoolManagerExtsloadHits = ghostTwoRunPoolManagerExtsloadHits;
    havoc ghostERC6909Balances128 assuming forall address k0. forall address k1. forall uint256 k2.
        ghostERC6909Balances128@new[k0][k1][k2] == ghostTwoRunERC6909Balances128[k0][k1][k2];
    havoc ghostERC6909Allowances256 assuming forall address k0. forall address k1. forall address k2. forall uint256 k3.
        ghostERC6909Allowances256@new[k0][k1][k2][k3] == ghostTwoRunERC6909Allowances256[k0][k1][k2][k3];
    havoc ghostERC6909Operators assuming forall address k0. forall address k1. forall address k2.
        ghostERC6909Operators@new[k0][k1][k2] == ghostTwoRunERC6909Operators[k0][k1][k2];
    havoc ghostERC6909TotalSupply256 assuming forall address k0. forall uint256 k1.
        ghostERC6909TotalSupply256@new[k0][k1] == ghostTwoRunERC6909TotalSupply256[k0][k1];
    havoc ghostERC20Balances128 assuming forall address k0. forall address k1.
        ghostERC20Balances128@new[k0][k1] == ghostTwoRunERC20Balances128[k0][k1];
    havoc ghostERC20Allowances256 assuming forall address k0. forall address k1. forall address k2.
        ghostERC20Allowances256@new[k0][k1][k2] == ghostTwoRunERC20Allowances256[k0][k1][k2];
    havoc ghostERC20TotalSupply256 assuming forall address k0.
        ghostERC20TotalSupply256@new[k0] == ghostTwoRunERC20TotalSupply256[k0];
    havoc ghostERC20AccountAccessed assuming forall address k0. forall address k1.
        ghostERC20AccountAccessed@new[k0][k1] == ghostTwoRunERC20AccountAccessed[k0][k1];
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
    ghostSsPoolKeyCurrencyZero = ghostTwoRunSsPoolKeyCurrencyZero;
    ghostSsPoolKeyCurrencyOne = ghostTwoRunSsPoolKeyCurrencyOne;
    ghostSsPoolKeyFee24 = ghostTwoRunSsPoolKeyFee24;
    ghostSsPoolKeyTickSpacing24 = ghostTwoRunSsPoolKeyTickSpacing24;
    ghostSsPoolKeyHooks = ghostTwoRunSsPoolKeyHooks;
    ghostSsWadScaleZero64 = ghostTwoRunSsWadScaleZero64;
    ghostSsWadScaleOne64 = ghostTwoRunSsWadScaleOne64;
    ghostSsReserveZero128 = ghostTwoRunSsReserveZero128;
    ghostSsReserveOne128 = ghostTwoRunSsReserveOne128;
    ghostSsTotalShares256 = ghostTwoRunSsTotalShares256;
    havoc ghostSsShares256 assuming forall address k0. ghostSsShares256@new[k0] == ghostTwoRunSsShares256[k0];
    ghostSsCore = ghostTwoRunSsCore;
    ghostSsCurrencyId = ghostTwoRunSsCurrencyId;
    ghostSsInitializer = ghostTwoRunSsInitializer;
    havoc ghostSsRentDebtOf256 assuming forall address k0.
        ghostSsRentDebtOf256@new[k0] == ghostTwoRunSsRentDebtOf256[k0];
    havoc ghostSsRentPendingOf256 assuming forall address k0.
        ghostSsRentPendingOf256@new[k0] == ghostTwoRunSsRentPendingOf256[k0];
    havoc ghostSsPendingShares256 assuming forall address k0.
        ghostSsPendingShares256@new[k0] == ghostTwoRunSsPendingShares256[k0];
    havoc ghostSsUnlockAt256 assuming forall address k0. ghostSsUnlockAt256@new[k0] == ghostTwoRunSsUnlockAt256[k0];
    ghostSsTotalPending256 = ghostTwoRunSsTotalPending256;
    ghostSsAMMMathHits = ghostTwoRunSsAMMMathHits;
    ghostMathHits = ghostTwoRunMathHits;
    ghostBitopsPackHits = ghostTwoRunBitopsPackHits;
    ghostBitopsUnpackHits = ghostTwoRunBitopsUnpackHits;
}
