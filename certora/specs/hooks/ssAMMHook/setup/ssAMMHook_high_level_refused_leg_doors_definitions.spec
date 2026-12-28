// The hook's entries that try to pay a leg and keep it in escrow when the token refuses, for the refused leg rules.

// The three entries whose payout runs through _tryPay of ssAMMHook.sol, the one place that catches a refused take.
definition SS_PAYS_THROUGH_A_CATCH(method f) returns bool =
    f.selector == sig:removeLiquidity(BaseCustomAccounting.RemoveLiquidityParams).selector
    || f.selector == sig:claimBook(address).selector
    || f.selector == sig:claimEscrow(address).selector;

// The owner an example pays: a Guarantor's own account, apart from the caller, the core, both tokens and the helper,
// and past the precompiles' addresses.
function ssAnAccountOutsideTheScene(env e, address owner) returns bool {
    return ssAGuarantorsOwnAccount(owner) && owner != e.msg.sender && owner != ghostSsCore && owner != _HelperCVL
        && owner != ghostSsPoolKeyCurrencyZero && owner != ghostSsPoolKeyCurrencyOne && to_mathint(owner) > 65535;
}
