// The holders' book as the call's first reservation sees it: whether one ran, the core's NAV, the vault's senior claims
// (the unpaid obligations and the queued fees, in WAD) and the share supply at that moment.

ghost bool ghostVuSkReserved;

ghost mathint ghostVuSkNavAtReserve;

ghost mathint ghostVuSkSeniorAtReserve;

ghost mathint ghostVuSkSupplyAtReserve;
