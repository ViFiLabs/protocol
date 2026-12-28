import "../../../shared/env.spec";

using vpAMMHookHarness as _vpAMMHook;

methods {
}

definition EXCLUDED_FUNCTION_VP(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    ;

// Boundaries / domain constants
function setupBoundariesvpAMMHook() {
}

// The neighbour models' setup: none here; a spec that imports a neighbour layer overrides this with that layer's.
function setupvpAMMHookModels() {
}

function setupvpAMMHook(env e) {
    setupEnv(e);
    setupBoundariesvpAMMHook();
    require(e.msg.value == 0, "SCOPE: no function of this scene is payable");
    setupvpAMMHookModels();
}
