// How each split leg token call moves balances, supply and allowances, and when it's refused. Own file: it runs on the FT and RT harnesses.

import "setup/SplitLeg_base.spec";
import "setup/SplitLeg_definitions.spec";

// --- variable_transitions ---

// SL-VT-01: a token balance falls only by its holder's transfer, an allowed transferFrom or a protocol burn.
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

// SL-VT-02: a holder's token balance rises only by a transfer, a transferFrom or a mint by the protocol.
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

// SL-VT-05: an allowance on the token falls only by its owner's approve or by its spender's transferFrom.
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

// --- unit_tests ---

// SL-UT-01: the token reports 18 decimals.
rule utSlDecimalsAreEighteen(env e) {
    setupSplitLegValidState(e);

    assert(decimals(e) == 18, "a leg amount carries eighteen decimal places");
}

// SL-UT-02: a mint of the token credits the receiver with exactly the minted amount.
rule utSlMintCreditsTheReceiverByTheAmount(env e, address to, uint256 amount) {
    setupSplitLegValidState(e);

    mathint receiverBefore = balanceOf(e, to);

    mint(e, to, amount);

    mathint receiverAfter = balanceOf(e, to);

    assert(receiverAfter == receiverBefore + amount, "the receiver gains what the core mints, no more and no less");
}

// SL-UT-03: a mint of the token raises its total supply by exactly the minted amount.
rule utSlMintRaisesTheSupplyByTheAmount(env e, address to, uint256 amount) {
    setupSplitLegValidState(e);

    mathint supplyBefore = totalSupply(e);

    mint(e, to, amount);

    mathint supplyAfter = totalSupply(e);

    assert(supplyAfter == supplyBefore + amount, "the supply grows by what the core mints, no more and no less");
}

// SL-UT-04: a mint of the token moves no balance but the receiver's.
rule utSlMintMovesNoOtherBalance(env e, address to, uint256 amount, address other) {
    setupSplitLegValidState(e);

    mathint otherBefore = balanceOf(e, other);

    mint(e, to, amount);

    mathint otherAfter = balanceOf(e, other);

    assert(other != to => otherAfter == otherBefore, "every other holder keeps its balance through a mint");
}

// SL-UT-05: a burn of the token debits the holder by exactly the burnt amount.
rule utSlBurnDebitsTheHolderByTheAmount(env e, address from, uint256 amount) {
    setupSplitLegValidState(e);

    mathint holderBefore = balanceOf(e, from);

    burn(e, from, amount);

    mathint holderAfter = balanceOf(e, from);

    assert(holderAfter == holderBefore - amount, "the holder loses what the core burns, no more and no less");
}

// SL-UT-06: a burn of the token lowers its total supply by exactly the burnt amount.
rule utSlBurnLowersTheSupplyByTheAmount(env e, address from, uint256 amount) {
    setupSplitLegValidState(e);

    mathint supplyBefore = totalSupply(e);

    burn(e, from, amount);

    mathint supplyAfter = totalSupply(e);

    assert(supplyAfter == supplyBefore - amount, "the supply shrinks by what the core burns, no more and no less");
}

// SL-UT-07: a burn of the token moves no balance but the holder's.
rule utSlBurnMovesNoOtherBalance(env e, address from, uint256 amount, address other) {
    setupSplitLegValidState(e);

    mathint otherBefore = balanceOf(e, other);

    burn(e, from, amount);

    mathint otherAfter = balanceOf(e, other);

    assert(other != from => otherAfter == otherBefore, "every other holder keeps its balance through a burn");
}

// SL-UT-08: a burn of the token leaves every allowance as it was.
rule utSlBurnLeavesEveryAllowanceUnchanged(env e, address from, uint256 amount, address owner, address spender) {
    setupSplitLegValidState(e);

    mathint allowanceBefore = allowance(e, owner, spender);

    burn(e, from, amount);

    mathint allowanceAfter = allowance(e, owner, spender);

    assert(allowanceAfter == allowanceBefore, "a burn spends no allowance");
}

// SL-UT-09: a transfer of the token moves no balance but the sender's and the receiver's.
rule utSlTransferMovesNoThirdPartyBalance(env e, address to, uint256 amount, address third) {
    setupSplitLegValidState(e);

    mathint thirdBefore = balanceOf(e, third);

    transfer(e, to, amount);

    mathint thirdAfter = balanceOf(e, third);

    assert(third != e.msg.sender && third != to => thirdAfter == thirdBefore,
        "a transfer moves no third party's balance");
}

// SL-UT-10: a transferFrom of the token moves no balance but the holder's and the receiver's.
rule utSlTransferFromMovesNoThirdPartyBalance(env e, address from, address to, uint256 amount, address third) {
    setupSplitLegValidState(e);

    mathint thirdBefore = balanceOf(e, third);

    transferFrom(e, from, to, amount);

    mathint thirdAfter = balanceOf(e, third);

    assert(third != from && third != to => thirdAfter == thirdBefore,
        "a transferFrom moves no third party's balance");
}

// SL-UT-11: a transferFrom of the token never spends an unlimited allowance.
rule utSlTransferFromKeepsAnUnlimitedAllowance(env e, address from, address to, uint256 amount) {
    setupSplitLegValidState(e);

    mathint allowanceBefore = allowance(e, from, e.msg.sender);

    transferFrom(e, from, to, amount);

    mathint allowanceAfter = allowance(e, from, e.msg.sender);

    assert(allowanceBefore == max_uint256 => allowanceAfter == max_uint256,
        "an unlimited allowance survives a transferFrom");
}

// --- reverts ---

// SL-RV-01: only a non-protocol caller, a zero receiver, an overflowing supply or sent ether makes a mint fail.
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

// SL-RV-02: a burn fails only for a non-protocol caller, a zero holder, a short balance or ether.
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

// SL-AC-01: the token's total supply moves only when the protocol calls.
rule acSlSupplyMovesOnlyWhenTheCoreCalls(env e, env eFunc, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SL(f) } {
    SETUP_SL(e, eFunc);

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
