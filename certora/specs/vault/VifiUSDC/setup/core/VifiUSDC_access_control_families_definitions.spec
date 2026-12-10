// The function lists of the VifiUSDC access control family rules, which import this file; an unlisted one must refuse.

// The functions a protocol pause leaves open: transfers, approvals, operators, dust, epoch rolls, governance settings.
definition VU_PAUSE_EXEMPT_DOOR(method f) returns bool =
    f.selector == sig:transfer(address, uint256).selector
    || f.selector == sig:transferFrom(address, address, uint256).selector
    || f.selector == sig:approve(address, uint256).selector
    || f.selector == sig:permit(address, address, uint256, uint256, uint8, bytes32, bytes32).selector
    || f.selector == sig:setOperator(address, bool).selector
    || f.selector == sig:clearDust(address).selector
    || f.selector == sig:rollOpenEpoch().selector
    || f.selector == sig:setFees(uint16, uint16, uint16, uint16).selector
    || f.selector == sig:setEpochTiming(uint64, uint64).selector;

// The functions the governance does not gate: every function of the vault but the fee change and the retiming.
definition VU_UNGATED_DOOR(method f) returns bool =
    f.selector == sig:deposit(uint256, address).selector
    || f.selector == sig:mint(uint256, address).selector
    || f.selector == sig:requestRedeem(uint256, address, address).selector
    || f.selector == sig:fulfillEpoch().selector
    || f.selector == sig:fund().selector
    || f.selector == sig:clearDust(address).selector
    || f.selector == sig:redeem(uint256, address, address).selector
    || f.selector == sig:withdraw(uint256, address, address).selector
    || f.selector == sig:rollOpenEpoch().selector
    || f.selector == sig:setOperator(address, bool).selector
    || f.selector == sig:transfer(address, uint256).selector
    || f.selector == sig:transferFrom(address, address, uint256).selector
    || f.selector == sig:approve(address, uint256).selector
    || f.selector == sig:permit(address, address, uint256, uint256, uint8, bytes32, bytes32).selector;
