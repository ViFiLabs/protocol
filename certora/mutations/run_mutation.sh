#!/usr/bin/env bash
# Reproduce a mutation kill: apply certora/mutations/<Group>/<N>.sol (or the one
# certora/mutations/<Group>/<subfolder>/<N>.sol of a group split into subfolders)
# over its @target source, run its @conf on its @rules, then restore the original source.
# Reading the verdict: the rule reported VIOLATED on the mutated source = mutant
# Killed (for a satisfy rule the witness becomes UNSAT, also shown VIOLATED).
# The same rules on the unmutated source: run `certoraRun <@conf> --rule <@rules>`
# without this script; the mutations README beside the mutant lists that command too.
# Exit code: certoraRun's own status: nonzero when a rule of @rules was
# VIOLATED, and also when the run or this script failed; 0 only when every rule held.
# Exit 6 with a NOT DECIDED line, before any backup or edit of the source: the
# mutant's header carries `@requires-breakdown: true`, the mark of a mutant whose
# rule already fails on the original source, so no verdict of that rule says
# whether the mutant is caught; the runner prints why and the per-method command,
# and runs nothing. The prover's
# own status may be any number, so the NOT DECIDED line, not the code alone,
# marks this refusal.
# For a mutant naming several rules a nonzero says one fell, not which: a kill
# is credited per rule from the run's per-rule verdicts, never from this status.
# That reading holds for a local run: a cloud run returns
# as soon as the job is submitted, so read its verdict in the job's web report.
# Backup: the target is copied to <target>.mutbak and restored from it on exit;
# git is used only to check that the target is pristine before and after the run.
# A mutant that changes two files names the second one in its header (`@companion`)
# and keeps that file's text beside it, in <N>.companion.sol: both are applied and
# both are restored, and a mutant with only one of the two halves is refused.
# Sanity checks are off (--rule_sanity none), as in the runs that recorded the
# kills: a kill is read from the rule's own verdict, and with the checks on a
# satisfy rule's kill also prints a sanity failure beside it. Prover flags after
# `--` are appended to the command as given; a `--rule_sanity` among them replaces
# the runner's own (the prover refuses the flag twice). A `--rule` there adds to
# the header's rules, it never narrows them.
#
#   ./certora/mutations/run_mutation.sh <Group> <N> [-- <prover flag>...]
#   for example: ./certora/mutations/run_mutation.sh MetaVifi 1531 (a mutant in a subfolder is
#   still named <Group> <N>, never by its subfolder: the runner finds the one file)
set -u
cd "$(dirname "$0")/../.." || exit 1

CONTRACT="${1:-}"
N="${2:-}"
if [ -z "$CONTRACT" ] || [ -z "$N" ] || { [ "$#" -gt 2 ] && [ "$3" != "--" ]; }; then
    echo "usage: $0 <Group> <N> [-- <prover flag>...]   (a mutation group present in this repository)"
    exit 1
fi
shift 2
[ "$#" -gt 0 ] && shift
SANITY="--rule_sanity none"
for a in "$@"; do
    case "$a" in --rule_sanity|--rule_sanity=*) SANITY="" ;; esac
done
# The mutant's file: certora/mutations/<Group>/<N>.sol, else the one <Group>/<subfolder>/<N>.sol (a big group is
# split into subfolders by rule group, since GitHub lists at most 1,000 entries of a folder); two such files are
# refused. A subfolder opening on `_` is set aside and never read.
MUT="certora/mutations/$CONTRACT/$N.sol"   # mutant-path: flat first
if [ ! -f "$MUT" ]; then
    HITS=0
    for f in "certora/mutations/$CONTRACT"/*/"$N.sol"; do
        [ -f "$f" ] || continue
        case "${f#certora/mutations/$CONTRACT/}" in _*) continue ;; esac
        HITS=$((HITS + 1))
        [ "$HITS" -eq 1 ] && FOUND="$f" || FOUND="$FOUND $f"
    done
    if [ "$HITS" -gt 1 ]; then
        echo "error: $CONTRACT #$N is held by $HITS files ($FOUND); a mutant is one file"
        exit 1
    fi
    [ "$HITS" -eq 1 ] && MUT="$FOUND"
fi
[ -f "$MUT" ] || { echo "error: $MUT not found (nor in a subfolder of certora/mutations/$CONTRACT/)"; exit 1; }

hdr() { sed -n "s/^ \* @$1:[[:space:]]*//p" "$MUT" | head -1; }
CONF="$(hdr conf)"
TARGET="$(hdr target)"
RULES="$(hdr rules | tr ',' ' ')"
if [ -z "$CONF" ] || [ -z "$TARGET" ] || [ -z "$RULES" ]; then
    echo "error: incomplete @conf/@target/@rules header in $MUT"
    exit 1
fi
# Any value but false marks the mutant, so a misspelt value never lets it run.
RB="$(hdr requires-breakdown | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
if [ -n "$RB" ] && [ "$RB" != "false" ]; then
    echo "[run_mutation] NOT DECIDED: $MUT carries @requires-breakdown."
    echo "               Its rule already fails on the original source, so the rule's verdict"
    echo "               cannot say whether this mutant is caught. Nothing was applied; the source is untouched."
    echo "               Decide it per method: run"
    echo "                 certoraRun $CONF --rule $RULES"
    echo "               on the original source and again with this mutant applied, then compare the"
    echo "               per-method results: the mutant is caught when the mutated function moves from"
    echo "               passing to failing."
    exit 6
fi
[ -f "$CONF" ] || { echo "error: conf not found: $CONF"; exit 1; }
[ -f "$TARGET" ] || { echo "error: target not found: $TARGET"; exit 1; }
[ -f "$TARGET.mutbak" ] && { echo "error: stale $TARGET.mutbak found; resolve it before running"; exit 1; }

# The pristine check has to run in the work tree that actually tracks the target.
# Targets under lib/ belong to their own repository (a submodule of this one), so a
# git command issued here would report them clean whatever their contents. Ask git
# from the target's own directory instead, and refuse to run when it does not know
# the file: that means the containing repository is not checked out here, and the
# before/after comparison would be vacuous.
TARGET_DIR="$(dirname "$TARGET")"
TARGET_BASE="$(basename "$TARGET")"
git -C "$TARGET_DIR" ls-files --error-unmatch "$TARGET_BASE" >/dev/null 2>&1 || {
    echo "error: $TARGET is not tracked in a git work tree of its own"
    echo "       (an uninitialized submodule looks like this: check it out first)"
    exit 1
}
git -C "$TARGET_DIR" diff --quiet -- "$TARGET_BASE" || { echo "error: $TARGET has local modifications; restore it before running"; exit 1; }

# The second changed file, when the header names one: the same checks, before anything is applied.
COMPANION="$(hdr companion)"
COMPANION_SOL="${MUT%.sol}.companion.sol"
if [ -n "$COMPANION" ]; then
    [ -f "$COMPANION_SOL" ] || { echo "error: $MUT changes $COMPANION too, and $COMPANION_SOL is missing; nothing was applied"; exit 1; }
    [ "$COMPANION" != "$TARGET" ] || { echo "error: $MUT names $TARGET as both of its files; nothing was applied"; exit 1; }
    [ -f "$COMPANION" ] || { echo "error: second target not found: $COMPANION; nothing was applied"; exit 1; }
    [ -f "$COMPANION.mutbak" ] && { echo "error: stale $COMPANION.mutbak found; resolve it before running"; exit 1; }
    COMPANION_DIR="$(dirname "$COMPANION")"
    COMPANION_BASE="$(basename "$COMPANION")"
    git -C "$COMPANION_DIR" ls-files --error-unmatch "$COMPANION_BASE" >/dev/null 2>&1 \
        || { echo "error: $COMPANION is not tracked in a git work tree of its own; nothing was applied"; exit 1; }
    git -C "$COMPANION_DIR" diff --quiet -- "$COMPANION_BASE" \
        || { echo "error: $COMPANION has local modifications; restore it before running"; exit 1; }
elif [ -f "$COMPANION_SOL" ]; then
    echo "error: $COMPANION_SOL stands beside $MUT, whose header names no second file (@companion); nothing was applied"
    exit 1
fi

restore() {
    if [ -n "$COMPANION" ] && [ -f "$COMPANION.mutbak" ]; then
        cp "$COMPANION.mutbak" "$COMPANION" && rm -f "$COMPANION.mutbak"
        echo "[run_mutation] restored $COMPANION"
    fi
    if [ -f "$TARGET.mutbak" ]; then
        cp "$TARGET.mutbak" "$TARGET" && rm -f "$TARGET.mutbak"
        echo "[run_mutation] restored $TARGET"
    fi
}
trap restore EXIT
trap 'restore; trap - EXIT; exit 130' INT TERM

cp "$TARGET" "$TARGET.mutbak"
if [ -n "$COMPANION" ]; then
    cp "$COMPANION" "$COMPANION.mutbak"
    cp "$COMPANION_SOL" "$COMPANION" || { echo "error: $COMPANION_SOL could not be applied; nothing was run"; exit 1; }
fi
cp "$MUT" "$TARGET"
echo "[run_mutation] applied $MUT over $TARGET"
[ -z "$COMPANION" ] || echo "[run_mutation] applied $COMPANION_SOL over $COMPANION"
echo "[run_mutation] certoraRun $CONF --rule $RULES $SANITY $*"
OUT="$(mktemp)" || exit 1
PYTHONUNBUFFERED=1 certoraRun "$CONF" --rule $RULES $SANITY "$@" | tee "$OUT"
status=${PIPESTATUS[0]}
# certoraRun also exits nonzero on a compile or tool error, so a kill needs a reported violation.
VIOLATION=""
grep -qE 'Violations were found|(^|[^A-Za-z_])(Violated|VIOLATED)([^A-Za-z_]|$)' "$OUT" && VIOLATION=1
rm -f "$OUT"

restore
trap - EXIT INT TERM
git -C "$TARGET_DIR" diff --quiet -- "$TARGET_BASE" || { echo "error: $TARGET did not restore cleanly"; exit 1; }
[ -z "$COMPANION" ] || git -C "$COMPANION_DIR" diff --quiet -- "$COMPANION_BASE" \
    || { echo "error: $COMPANION did not restore cleanly"; exit 1; }
if [ "$status" -ne 0 ] && [ -z "$VIOLATION" ]; then
    echo "[run_mutation] error: certoraRun failed and reported no violation (a compile or tool error): the mutant is not decided, this is not a kill"
    exit $status
fi
echo "[run_mutation] done: rule VIOLATED on the mutated source = mutant Killed"
exit $status
