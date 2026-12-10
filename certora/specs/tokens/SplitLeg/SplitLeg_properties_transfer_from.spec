// When a split leg's transferFrom is refused. Own file: it runs on the FT and RT harnesses, one conf each.

import "setup/SplitLeg_base.spec";
import "setup/SplitLeg_definitions.spec";

// SL-RV-06: a transferFrom fails only for a short balance or allowance, a zero holder or receiver, or ether.
rule rvSlTransferFromFailsOnlyForAShortBalanceAShortAllowanceAZeroAccountOrEther(env e, env eCall, address from,
    address to, uint256 amount)
{
    setupSplitLegValidState(e);
    require(eCall.msg.sender != 0, "SAFE: no call comes from the zero address");

    mathint holderBefore = balanceOf(e, from);
    mathint allowanceBefore = allowance(e, from, eCall.msg.sender);

    bool shortBalance = holderBefore < to_mathint(amount);
    bool shortAllowance = allowanceBefore < to_mathint(amount);
    bool zeroAccount = from == 0 || to == 0;
    bool withEther = eCall.msg.value != 0;

    transferFrom@withrevert(eCall, from, to, amount);
    bool reverted = lastReverted;

    assert(reverted => shortBalance || shortAllowance || zeroAccount || withEther,
        "a funded, allowed transferFrom without ether goes through");
}
