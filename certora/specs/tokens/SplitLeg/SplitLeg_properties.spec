// How each split leg token call moves balances, supply and allowances, and when it's refused. Own file: it runs on the FT and RT harnesses.

import "setup/SplitLeg_base.spec";
import "setup/SplitLeg_definitions.spec";

// --- variable_transitions ---

// SL-VT-01: ⭐ a balance falls only by its holder's transfer, an allowed transferFrom or a protocol burn.
rule vtSlBalanceFallsOnlyByItsHoldersMoveASpendOrACoreBurn(env e, env eFunc, method f, calldataarg args,
    address holder)
filtered { f -> !EXCLUDED_FUNCTION_SL(f) } {
    SETUP_SL(e, eFunc);
    require(ghostSlTotalSupply256 == SL_BALANCES_SUM(),
        "TRUSTED: OpenZeppelin ERC20 keeps a leg's total supply equal to the sum of its balances, outside the audit");

    mathint balanceBefore = ghostSlBalances256[holder];
    mathint allowanceBefore = ghostSlAllowances256[holder][eFunc.msg.sender];

    f(eFunc, args);

    mathint balanceAfter = ghostSlBalances256[holder];

    bool ownTransfer = f.selector == sig:transfer(address,uint256).selector && eFunc.msg.sender == holder;
    bool allowedSpend = f.selector == sig:transferFrom(address,address,uint256).selector
        && allowanceBefore >= balanceBefore - balanceAfter;
    bool coreBurn = f.selector == sig:burn(address,uint256).selector && eFunc.msg.sender == metaVifiExt();

    assert(balanceAfter < balanceBefore => ownTransfer || allowedSpend || coreBurn,
        "no one but the holder, a spender or the core lowers a balance");
}

// SL-VT-02: a balance rises only by a transfer, a transferFrom or a protocol mint.
rule vtSlBalanceRisesOnlyByATransferOrACoreMint(env e, env eFunc, method f, calldataarg args, address holder)
filtered { f -> !EXCLUDED_FUNCTION_SL(f) } {
    SETUP_SL(e, eFunc);

    mathint balanceBefore = ghostSlBalances256[holder];

    f(eFunc, args);

    mathint balanceAfter = ghostSlBalances256[holder];

    bool aTransfer = f.selector == sig:transfer(address,uint256).selector
        || f.selector == sig:transferFrom(address,address,uint256).selector;
    bool coreMint = f.selector == sig:mint(address,uint256).selector && eFunc.msg.sender == metaVifiExt();

    assert(balanceAfter > balanceBefore => aTransfer || coreMint,
        "a balance rises only by a transfer or a core mint");
}

// SL-VT-03: only a mint or a burn changes the token's total supply.
rule vtSlSupplyMovesOnlyByMintOrBurn(env e, env eFunc, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SL(f) } {
    SETUP_SL(e, eFunc);

    mathint supplyBefore = ghostSlTotalSupply256;

    f(eFunc, args);

    mathint supplyAfter = ghostSlTotalSupply256;

    assert(supplyAfter != supplyBefore
        => f.selector == sig:mint(address,uint256).selector || f.selector == sig:burn(address,uint256).selector,
        "the supply moves only by mint or burn");
}

// SL-VT-04: an allowance on the token rises only through approve.
rule vtSlAllowanceRisesOnlyThroughApprove(env e, env eFunc, method f, calldataarg args, address owner,
    address spender)
filtered { f -> !EXCLUDED_FUNCTION_SL(f) } {
    SETUP_SL(e, eFunc);

    mathint allowanceBefore = ghostSlAllowances256[owner][spender];

    f(eFunc, args);

    mathint allowanceAfter = ghostSlAllowances256[owner][spender];

    assert(allowanceAfter > allowanceBefore => f.selector == sig:approve(address,uint256).selector,
        "no door but approve raises what a spender may take");
}

// SL-VT-05: an allowance falls only by its owner's approve or its spender's transferFrom.
rule vtSlAllowanceFallsOnlyByItsOwnerOrItsSpender(env e, env eFunc, method f, calldataarg args, address owner,
    address spender)
filtered { f -> !EXCLUDED_FUNCTION_SL(f) } {
    SETUP_SL(e, eFunc);

    mathint allowanceBefore = ghostSlAllowances256[owner][spender];

    f(eFunc, args);

    mathint allowanceAfter = ghostSlAllowances256[owner][spender];

    bool ownerApproval = f.selector == sig:approve(address,uint256).selector && eFunc.msg.sender == owner;
    bool spenderSpend = f.selector == sig:transferFrom(address,address,uint256).selector
        && eFunc.msg.sender == spender;

    assert(allowanceAfter < allowanceBefore => ownerApproval || spenderSpend,
        "an allowance falls only by its owner or its spender");
}

// --- high_level ---

// SL-HL-01: the token reports 18 decimals.
rule hlSlDecimalsAreEighteen(env e) {
    setupSplitLegValidState(e);

    assert(decimals(e) == 18, "a leg amount carries eighteen decimal places");
}

// SL-HL-02: a mint of the token credits the receiver with exactly the minted amount.
rule hlSlMintCreditsTheReceiverByTheAmount(env e, address to, uint256 amount) {
    setupSplitLegValidState(e);

    mathint receiverBefore = balanceOf(e, to);

    mint(e, to, amount);

    mathint receiverAfter = balanceOf(e, to);

    assert(receiverAfter == receiverBefore + amount, "the receiver gains what the core mints, no more and no less");
}

// SL-HL-03: a mint of the token raises its total supply by exactly the minted amount.
rule hlSlMintRaisesTheSupplyByTheAmount(env e, address to, uint256 amount) {
    setupSplitLegValidState(e);

    mathint supplyBefore = totalSupply(e);

    mint(e, to, amount);

    mathint supplyAfter = totalSupply(e);

    assert(supplyAfter == supplyBefore + amount, "the supply grows by what the core mints, no more and no less");
}

// SL-HL-04: a mint of the token moves no balance but the receiver's.
rule hlSlMintMovesNoOtherBalance(env e, address to, uint256 amount, address other) {
    setupSplitLegValidState(e);

    mathint otherBefore = balanceOf(e, other);

    mint(e, to, amount);

    mathint otherAfter = balanceOf(e, other);

    assert(other != to => otherAfter == otherBefore, "every other holder keeps its balance through a mint");
}

// SL-HL-05: a burn of the token debits the holder by exactly the burnt amount.
rule hlSlBurnDebitsTheHolderByTheAmount(env e, address from, uint256 amount) {
    setupSplitLegValidState(e);

    mathint holderBefore = balanceOf(e, from);

    burn(e, from, amount);

    mathint holderAfter = balanceOf(e, from);

    assert(holderAfter == holderBefore - amount, "the holder loses what the core burns, no more and no less");
}

// SL-HL-06: a burn of the token lowers its total supply by exactly the burnt amount.
rule hlSlBurnLowersTheSupplyByTheAmount(env e, address from, uint256 amount) {
    setupSplitLegValidState(e);

    mathint supplyBefore = totalSupply(e);

    burn(e, from, amount);

    mathint supplyAfter = totalSupply(e);

    assert(supplyAfter == supplyBefore - amount, "the supply shrinks by what the core burns, no more and no less");
}

// SL-HL-07: a burn of the token moves no balance but the holder's.
rule hlSlBurnMovesNoOtherBalance(env e, address from, uint256 amount, address other) {
    setupSplitLegValidState(e);

    mathint otherBefore = balanceOf(e, other);

    burn(e, from, amount);

    mathint otherAfter = balanceOf(e, other);

    assert(other != from => otherAfter == otherBefore, "every other holder keeps its balance through a burn");
}

// SL-HL-08: a burn of the token leaves every allowance as it was.
rule hlSlBurnLeavesEveryAllowanceUnchanged(env e, address from, uint256 amount, address owner, address spender) {
    setupSplitLegValidState(e);

    mathint allowanceBefore = allowance(e, owner, spender);

    burn(e, from, amount);

    mathint allowanceAfter = allowance(e, owner, spender);

    assert(allowanceAfter == allowanceBefore, "a burn spends no allowance");
}

// SL-HL-09: a transfer of the token moves no balance but the sender's and the receiver's.
rule hlSlTransferMovesNoThirdPartyBalance(env e, address to, uint256 amount, address third) {
    setupSplitLegValidState(e);

    mathint thirdBefore = balanceOf(e, third);

    transfer(e, to, amount);

    mathint thirdAfter = balanceOf(e, third);

    assert(third != e.msg.sender && third != to => thirdAfter == thirdBefore,
        "a transfer moves no third party's balance");
}

// SL-HL-10: a transferFrom of the token moves no balance but the holder's and the receiver's.
rule hlSlTransferFromMovesNoThirdPartyBalance(env e, address from, address to, uint256 amount, address third) {
    setupSplitLegValidState(e);

    mathint thirdBefore = balanceOf(e, third);

    transferFrom(e, from, to, amount);

    mathint thirdAfter = balanceOf(e, third);

    assert(third != from && third != to => thirdAfter == thirdBefore,
        "a transferFrom moves no third party's balance");
}

// SL-HL-11: a transferFrom of the token never spends an unlimited allowance.
rule hlSlTransferFromKeepsAnUnlimitedAllowance(env e, address from, address to, uint256 amount) {
    setupSplitLegValidState(e);

    mathint allowanceBefore = allowance(e, from, e.msg.sender);

    transferFrom(e, from, to, amount);

    mathint allowanceAfter = allowance(e, from, e.msg.sender);

    assert(allowanceBefore == max_uint256 => allowanceAfter == max_uint256,
        "an unlimited allowance survives a transferFrom");
}

// --- reverts ---

// SL-RV-01: a mint fails only for a non-protocol caller, zero receiver, supply overflow or ether.
rule rvSlMintFailsOnlyForAStrangerAZeroReceiverAnOverflowOrEther(env e, env eCall, address to, uint256 amount) {
    setupSplitLegValidState(e);

    mathint supplyBefore = totalSupply(e);

    bool stranger = eCall.msg.sender != metaVifiExt();
    bool zeroReceiver = to == 0;
    bool overflow = supplyBefore + amount > max_uint256;
    bool withEther = eCall.msg.value != 0;

    mint@withrevert(eCall, to, amount);
    bool reverted = lastReverted;

    assert(reverted => stranger || zeroReceiver || overflow || withEther,
        "mint fails only for a stranger, zero receiver, overflow or ether");
}

// SL-RV-01a: a mint of the token to the zero address is refused.
rule rvSlMintRefusesAZeroReceiver(env e, env eCall, address to, uint256 amount) {
    setupSplitLegValidState(e);

    bool zeroReceiver = to == 0;

    mint@withrevert(eCall, to, amount);
    bool reverted = lastReverted;

    assert(zeroReceiver => reverted, "a mint to the zero address is turned away");
}

// SL-RV-01b: a mint of the token that sends ether is refused.
rule rvSlMintRefusesEther(env e, env eCall, address to, uint256 amount) {
    setupSplitLegValidState(e);

    bool withEther = eCall.msg.value != 0;

    mint@withrevert(eCall, to, amount);
    bool reverted = lastReverted;

    assert(withEther => reverted, "a mint that sends ether is turned away");
}

// SL-RV-02: a burn fails only for a non-protocol caller, zero holder, short balance or ether.
rule rvSlBurnFailsOnlyForAStrangerAZeroHolderAShortBalanceOrEther(env e, env eCall, address from, uint256 amount) {
    setupSplitLegValidState(e);

    mathint holderBefore = balanceOf(e, from);

    bool stranger = eCall.msg.sender != metaVifiExt();
    bool zeroHolder = from == 0;
    bool shortBalance = holderBefore < to_mathint(amount);
    bool withEther = eCall.msg.value != 0;

    burn@withrevert(eCall, from, amount);
    bool reverted = lastReverted;

    assert(reverted => stranger || zeroHolder || shortBalance || withEther,
        "a core burn of a funded nonzero holder without ether goes through");
}

// SL-RV-02a: a burn of the token from the zero address is refused.
rule rvSlBurnRefusesAZeroHolder(env e, env eCall, address from, uint256 amount) {
    setupSplitLegValidState(e);

    bool zeroHolder = from == 0;

    burn@withrevert(eCall, from, amount);
    bool reverted = lastReverted;

    assert(zeroHolder => reverted, "a burn from the zero address is turned away");
}

// SL-RV-02b: a burn of the token above the holder's balance is refused.
rule rvSlBurnRefusesAShortBalance(env e, env eCall, address from, uint256 amount) {
    setupSplitLegValidState(e);

    mathint holderBefore = balanceOf(e, from);

    bool shortBalance = holderBefore < to_mathint(amount);

    burn@withrevert(eCall, from, amount);
    bool reverted = lastReverted;

    assert(shortBalance => reverted, "a burn above the holder's balance is turned away");
}

// SL-RV-02c: a burn of the token that sends ether is refused.
rule rvSlBurnRefusesEther(env e, env eCall, address from, uint256 amount) {
    setupSplitLegValidState(e);

    bool withEther = eCall.msg.value != 0;

    burn@withrevert(eCall, from, amount);
    bool reverted = lastReverted;

    assert(withEther => reverted, "a burn that sends ether is turned away");
}

// SL-RV-03: a mint of the token refuses every caller but the protocol.
rule rvSlMintRefusesAStranger(env e, address to, uint256 amount) {
    setupSplitLegValidState(e);

    bool stranger = e.msg.sender != metaVifiExt();

    mint@withrevert(e, to, amount);
    bool reverted = lastReverted;

    assert(stranger => reverted, "a stranger's mint is turned away");
}

// SL-RV-04: a burn of the token refuses every caller but the protocol.
rule rvSlBurnRefusesAStranger(env e, address from, uint256 amount) {
    setupSplitLegValidState(e);

    bool stranger = e.msg.sender != metaVifiExt();

    burn@withrevert(e, from, amount);
    bool reverted = lastReverted;

    assert(stranger => reverted, "a stranger's burn is turned away");
}

// --- access_control ---

// SL-AC-01: ⭐ the token's total supply moves only when the protocol calls.
rule acSlSupplyMovesOnlyWhenTheCoreCalls(env e, env eFunc, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SL(f) } {
    SETUP_FULL_SL(e, eFunc);

    mathint supplyBefore = ghostSlTotalSupply256;

    f(eFunc, args);

    mathint supplyAfter = ghostSlTotalSupply256;

    assert(supplyAfter != supplyBefore => eFunc.msg.sender == metaVifiExt(),
        "no caller but the core changes the supply");
}

// SL-AC-02: an allowance on the token rises only when its owner calls.
rule acSlAllowanceRisesOnlyWhenItsOwnerCalls(env e, env eFunc, method f, calldataarg args, address owner,
    address spender)
filtered { f -> !EXCLUDED_FUNCTION_SL(f) } {
    SETUP_SL(e, eFunc);

    mathint allowanceBefore = ghostSlAllowances256[owner][spender];

    f(eFunc, args);

    mathint allowanceAfter = ghostSlAllowances256[owner][spender];

    assert(allowanceAfter > allowanceBefore => eFunc.msg.sender == owner,
        "no one but the owner raises what a spender may take");
}

// --- reverts, continued ---

// SL-RV-05: a transfer fails only for a short balance, a zero receiver or ether.
rule rvSlTransferFailsOnlyForAShortBalanceAZeroReceiverOrEther(env e, env eCall, address to, uint256 amount) {
    setupSplitLegValidState(e);
    require(eCall.msg.sender != 0, "SAFE: no call comes from the zero address");

    mathint senderBefore = balanceOf(e, eCall.msg.sender);

    bool shortBalance = senderBefore < to_mathint(amount);
    bool zeroReceiver = to == 0;
    bool withEther = eCall.msg.value != 0;

    transfer@withrevert(eCall, to, amount);
    bool reverted = lastReverted;

    assert(reverted => shortBalance || zeroReceiver || withEther,
        "a funded holder's transfer to a nonzero receiver without ether goes through");
}

// SL-RV-05a: a transfer of the token above the sender's balance is refused.
rule rvSlTransferRefusesAShortBalance(env e, env eCall, address to, uint256 amount) {
    setupSplitLegValidState(e);
    require(eCall.msg.sender != 0, "SAFE: no call comes from the zero address");

    mathint senderBefore = balanceOf(e, eCall.msg.sender);

    bool shortBalance = senderBefore < to_mathint(amount);

    transfer@withrevert(eCall, to, amount);
    bool reverted = lastReverted;

    assert(shortBalance => reverted, "a transfer above the sender's balance is turned away");
}

// SL-RV-05b: a transfer of the token to the zero address is refused.
rule rvSlTransferRefusesAZeroReceiver(env e, env eCall, address to, uint256 amount) {
    setupSplitLegValidState(e);
    require(eCall.msg.sender != 0, "SAFE: no call comes from the zero address");

    bool zeroReceiver = to == 0;

    transfer@withrevert(eCall, to, amount);
    bool reverted = lastReverted;

    assert(zeroReceiver => reverted, "a transfer to the zero address is turned away");
}

// SL-RV-06: transferFrom fails only for a short balance or allowance, zero holder or receiver, or ether.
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

// SL-RV-06a: a transferFrom of the token above the holder's balance is refused.
rule rvSlTransferFromRefusesAShortBalance(env e, env eCall, address from, address to, uint256 amount) {
    setupSplitLegValidState(e);
    require(eCall.msg.sender != 0, "SAFE: no call comes from the zero address");

    mathint holderBefore = balanceOf(e, from);

    bool shortBalance = holderBefore < to_mathint(amount);

    transferFrom@withrevert(eCall, from, to, amount);
    bool reverted = lastReverted;

    assert(shortBalance => reverted, "a transferFrom above the holder's balance is turned away");
}

// SL-RV-06b: a transferFrom of the token above the caller's allowance is refused.
rule rvSlTransferFromRefusesAShortAllowance(env e, env eCall, address from, address to, uint256 amount) {
    setupSplitLegValidState(e);
    require(eCall.msg.sender != 0, "SAFE: no call comes from the zero address");

    mathint allowanceBefore = allowance(e, from, eCall.msg.sender);

    bool shortAllowance = allowanceBefore < to_mathint(amount);

    transferFrom@withrevert(eCall, from, to, amount);
    bool reverted = lastReverted;

    assert(shortAllowance => reverted, "a transferFrom above the caller's allowance is turned away");
}

// SL-RV-06c: a transferFrom of the token from the zero address is refused.
rule rvSlTransferFromRefusesAZeroHolder(env e, env eCall, address from, address to, uint256 amount) {
    setupSplitLegValidState(e);
    require(eCall.msg.sender != 0, "SAFE: no call comes from the zero address");

    bool zeroHolder = from == 0;

    transferFrom@withrevert(eCall, from, to, amount);
    bool reverted = lastReverted;

    assert(zeroHolder => reverted, "a transferFrom from the zero address is turned away");
}

// SL-RV-06d: a transferFrom of the token to the zero address is refused.
rule rvSlTransferFromRefusesAZeroReceiver(env e, env eCall, address from, address to, uint256 amount) {
    setupSplitLegValidState(e);
    require(eCall.msg.sender != 0, "SAFE: no call comes from the zero address");

    bool zeroReceiver = to == 0;

    transferFrom@withrevert(eCall, from, to, amount);
    bool reverted = lastReverted;

    assert(zeroReceiver => reverted, "a transferFrom to the zero address is turned away");
}
