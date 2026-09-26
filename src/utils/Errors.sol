// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

library Errors {
    error Factory__OracleGateRequired();

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Oracle errors                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    error Oracle__NotAuthorized(address caller, bytes4 selector);
    error Oracle__InvalidDependency(address dependency);
    error Oracle__ZeroCurrency();

    error OracleZk__OnlyGate(address caller);
    error OracleZk__CurrencyAlreadyRegistered(bytes32 currencyId);
    error OracleZk__CurrencyNotRegistered(bytes32 currencyId);
    error OracleZk__InvalidSource();
    error OracleZk__WrongSource();
    error OracleZk__RateNotInProof();
    error OracleZk__InvalidTimestamp();
    error OracleZk__ProofNotNewer(uint64 offered, uint64 stored);
    error OracleZk__ProofRejected();

    error OracleGate__CurrencyAlreadyRegistered(bytes32 currencyId);
    error OracleGate__CurrencyNotRegistered(bytes32 currencyId);
    error OracleGate__BadGenesisRate();
    error OracleGate__BandOutOfRange();
    error OracleGate__MoveBudgetOutOfRange();
    error OracleGate__TauOOutOfRange();
    error OracleGate__TauMOutOfRange();
    error OracleGate__TauStaleOutOfRange();
    error OracleGate__IncoherentTiming();

    error ReclaimProofUtils__MalformedJson();
    error ReclaimProofUtils__MalformedRate();
}
