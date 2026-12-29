import "../../../shared/env.spec";
import "../../../shared/models/ReclaimVerifier_cvl.spec";
import "OracleZk_parser.spec";
import "OracleZk_date_parser.spec";

using OracleZk as _OracleZk;

methods {
    function _OracleZk.gate() external returns (address) envfree;
    function _OracleZk.MIN_SOURCE_AGE() external returns (uint64) envfree;
    function _OracleZk.MAX_SOURCE_AGE_LIMIT() external returns (uint64) envfree;
}

definition EXCLUDED_FUNCTION_OZ(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    ;

// The status the ReentrancyGuard constructor writes.
definition NOT_ENTERED_CVL() returns mathint = 1;

// Boundaries / domain constants

// SAFE: retyped internal MAX_JSON_LENGTH = 16384 and MAX_DEPTH = 16 of ReclaimProofUtils.sol, which exposes no getter
definition MAX_JSON_LENGTH_OZ_CVL() returns mathint = 16384;
definition MAX_JSON_DEPTH_OZ_CVL() returns mathint = 16;
// SAFE: retyped literals of ReclaimProofUtils.parseRate, no getter: a rate text of at most 64 characters, 18 decimals
definition MAX_RATE_CHARS_OZ_CVL() returns mathint = 64;
definition MAX_RATE_DECIMALS_OZ_CVL() returns mathint = 18;
// SAFE: retyped literal of ReclaimProofUtils.validUrlPrefix, no getter: a trusted URL prefix holds at least 10 bytes
definition MIN_URL_PREFIX_LENGTH_OZ_CVL() returns mathint = 10;
// SAFE: retyped `1 days` of OracleZk.latestPrint, which turns a print's observedDay into seconds
definition SECONDS_PER_DAY_OZ_CVL() returns mathint = 86400;

function setupBoundariesOracleZk() {
}

function setupOracleZkCore(env e) {
    setupEnv(e);
    setupBoundariesOracleZk();
    require(e.msg.value == 0, "SCOPE: no function of this scene is payable");
    require(_OracleZk.gate() != 0 && _OracleZk.gate() != _OracleZk,
        "TRUSTED: the deploying OracleGate is the gate, a contract other than this one");
    require(ghostOzCurrencyId != to_bytes32(0),
        "TRUSTED: the gate binds a request only for a registered currency, and registration refuses the zero id");
}

function setupOracleZk(env e) {
    setupOracleZkCore(e);
    require(ghostOzProofRequestVerifier != 0,
        "TRUSTED: the pinned currency has a bound proof request when the scene starts, as the wired deployment has it");
    require(ghostOzReentrancyStatus256 == NOT_ENTERED_CVL(), "SCOPE: no transaction starts inside a nonReentrant body");
}

// OracleZkStorage: s_proofRequests and s_prints, followed at one currency id

persistent ghost bytes32 ghostOzCurrencyId;

// SCOPE: one symbolic currency id stands for any; mirrors follow its row only, other rows stay real: no sums over ids.
definition IS_PINNED_CURRENCY_OZ(bytes32 id) returns bool = id == ghostOzCurrencyId;

persistent ghost address ghostOzProofRequestVerifier {
    init_state axiom ghostOzProofRequestVerifier == 0;
}

persistent ghost bytes32 ghostOzProofRequestParametersHash {
    init_state axiom ghostOzProofRequestParametersHash == to_bytes32(0);
}

// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mathint ghostOzPrintRate128 {
    init_state axiom ghostOzPrintRate128 == 0;
    axiom ghostOzPrintRate128 >= 0 && ghostOzPrintRate128 <= max_uint128;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOzPrintPublishedAt64 {
    init_state axiom ghostOzPrintPublishedAt64 == 0;
    axiom ghostOzPrintPublishedAt64 >= 0 && ghostOzPrintPublishedAt64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint32 field this ghost mirrors.
persistent ghost mathint ghostOzPrintEpoch32 {
    init_state axiom ghostOzPrintEpoch32 == 0;
    axiom ghostOzPrintEpoch32 >= 0 && ghostOzPrintEpoch32 <= max_uint32;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOzProofRequestMaxSourceAge64 {
    init_state axiom ghostOzProofRequestMaxSourceAge64 == 0;
    axiom ghostOzProofRequestMaxSourceAge64 >= 0 && ghostOzProofRequestMaxSourceAge64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint32 field this ghost mirrors.
persistent ghost mathint ghostOzPrintObservedDay32 {
    init_state axiom ghostOzPrintObservedDay32 == 0;
    axiom ghostOzPrintObservedDay32 >= 0 && ghostOzPrintObservedDay32 <= max_uint32;
}

hook Sload address val _OracleZk.s_proofRequests[KEY bytes32 id].verifier {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        require(ghostOzProofRequestVerifier == val,
            "SAFE: binds the read to the verifier the currency's request names");
    }
}

hook Sstore _OracleZk.s_proofRequests[KEY bytes32 id].verifier address val {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        ghostOzProofRequestVerifier = val;
    }
}

hook Sload bytes32 val _OracleZk.s_proofRequests[KEY bytes32 id].parametersHash {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        require(ghostOzProofRequestParametersHash == val,
            "SAFE: binds the read to the request JSON hash the proof must sign");
    }
}

hook Sstore _OracleZk.s_proofRequests[KEY bytes32 id].parametersHash bytes32 val {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        ghostOzProofRequestParametersHash = val;
    }
}

hook Sload uint64 val _OracleZk.s_proofRequests[KEY bytes32 id].maxSourceAge {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        require(require_uint64(ghostOzProofRequestMaxSourceAge64) == val,
            "SAFE: binds the read to the oldest source observation the currency's request admits");
    }
}

hook Sstore _OracleZk.s_proofRequests[KEY bytes32 id].maxSourceAge uint64 val {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        ghostOzProofRequestMaxSourceAge64 = val;
    }
}

hook Sload uint128 val _OracleZk.s_prints[KEY bytes32 id].rate {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        require(require_uint128(ghostOzPrintRate128) == val,
            "SAFE: binds the read to the currency's latest proven rate");
    }
}

hook Sstore _OracleZk.s_prints[KEY bytes32 id].rate uint128 val {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        ghostOzPrintRate128 = val;
    }
}

hook Sload uint64 val _OracleZk.s_prints[KEY bytes32 id].publishedAt {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        require(require_uint64(ghostOzPrintPublishedAt64) == val,
            "SAFE: binds the read to the signed time of the currency's latest print");
    }
}

hook Sstore _OracleZk.s_prints[KEY bytes32 id].publishedAt uint64 val {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        ghostOzPrintPublishedAt64 = val;
    }
}

hook Sload uint32 val _OracleZk.s_prints[KEY bytes32 id].epoch {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        require(require_uint32(ghostOzPrintEpoch32) == val, "SAFE: binds the read to the latest print's epoch");
    }
}

hook Sstore _OracleZk.s_prints[KEY bytes32 id].epoch uint32 val {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        ghostOzPrintEpoch32 = val;
    }
}

hook Sload uint32 val _OracleZk.s_prints[KEY bytes32 id].observedDay {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        require(require_uint32(ghostOzPrintObservedDay32) == val,
            "SAFE: binds the read to the day the latest print's source observed its rate");
    }
}

hook Sstore _OracleZk.s_prints[KEY bytes32 id].observedDay uint32 val {
    if (IS_PINNED_CURRENCY_OZ(id)) {
        ghostOzPrintObservedDay32 = val;
    }
}

// ReentrancyGuard: the status word at its ERC-7201 slot (openzeppelin.storage.ReentrancyGuard)

// SAFE: the axioms restate the width of the uint256 word this ghost mirrors.
persistent ghost mathint ghostOzReentrancyStatus256 {
    init_state axiom ghostOzReentrancyStatus256 == 0;
    axiom ghostOzReentrancyStatus256 >= 0 && ghostOzReentrancyStatus256 <= max_uint256;
}

hook Sload uint256 val _OracleZk.(slot 0x9b779b17422d0df92223018b32b4d1fa46e071723d6817e2486d003becc55f00) {
    require(require_uint256(ghostOzReentrancyStatus256) == val, "SAFE: binds the read to the reentrancy status word");
}

hook Sstore _OracleZk.(slot 0x9b779b17422d0df92223018b32b4d1fa46e071723d6817e2486d003becc55f00) uint256 val {
    ghostOzReentrancyStatus256 = val;
}
