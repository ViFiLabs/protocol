// What a payout's venue funding leaves behind, stated once: the venue slice proves it, the custody runs take it.

// The core then holds the payout, and its USDC and watermarks fall together by at most what the funding charges.
definition MV_FUND_KEEPS_USDC_AND_WATERMARKS(mathint amount, mathint heldBefore, mathint marksBefore,
    mathint heldAfter, mathint marksAfter, mathint charged) returns bool =
    heldAfter >= amount && heldAfter + marksAfter + charged >= heldBefore + marksBefore;
