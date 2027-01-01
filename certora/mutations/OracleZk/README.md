# Mutations for `OracleZk` (`certora/munged/oracle/OracleZk.sol`)

Each numbered file breaks the contract above with one focused edit of a single line; the listed rule(s) caught it. <!-- Generated from the mutant files; do not edit by hand. -->

Entries under this group also break files it consumes: `src/lib/ReclaimProofUtils.sol`.

| # | What we test |
|---|---|
| [66](#oraclezk-66) | publishRate refuses a parsed rate above 2^64 - 1, a bound on the rate's value that belongs to the gate, not to the proof's provenance.<br>Caught by: [`rvOzPublishRateRefusesOnlyForItsProvenanceTheSourceDateTheFloorOrTheEpoch`](../../specs/oracle/OracleZk/OracleZk_properties_fixed_publish_dated.spec#L64) |
| [99](#oraclezk-99) | publishRate orders a proof against the stored print again, not the gate's newest accepted one, so a rejected stored print blocks a newer proof.<br>Caught by: [`hlGzAProofOfTheCurrentEpochWithAnAdmittedDateAboveTheGatesFloorIsPublished`](../../specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_gate_floor_dated.spec#L53) |
| [107](#oraclezk-107) | the source age check refuses a source exactly maxSourceAge old, which the request admits.<br>Caught by: [`hlGzAProofOfTheCurrentEpochWithAnAdmittedDateAboveTheGatesFloorIsPublished`](../../specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_gate_floor_dated.spec#L53) |
| [110](#oraclezk-110) | publishRate refuses a source date equal to the signing time, a refusal the rule does not list.<br>Caught by: [`rvOzPublishRateRefusesOnlyForItsProvenanceTheSourceDateTheFloorOrTheEpoch`](../../specs/oracle/OracleZk/OracleZk_properties_fixed_publish_dated.spec#L64) |
| [111](#oraclezk-111) | the date reader returns one second past the day's midnight.<br>Caught by: [`hlRpParseDateReturnsAMidnightFrom1970To9999`](../../specs/oracle/ReclaimProofUtils/ReclaimProofUtils_properties_parse_date.spec#L14) |
| [115](#oraclezk-115) | a publication, open to anyone, widens the source age its currency's request allows to the limit.<br>Caught by: [`vtOzSourceDatePolicyMovesOnlyWhenTheGateRegistersARequest`](../../specs/oracle/OracleZk/OracleZk_properties_source_date_policy.spec#L10) |
| [116](#oraclezk-116) | a registration stores the longest source age allowed, whatever age it is given.<br>Caught by: [`hlOzRegisterProofRequestStoresTheDatePolicy`](../../specs/oracle/OracleZk/OracleZk_properties_fixed_publish_dated.spec#L45) |

## OracleZk #66

publishRate refuses a parsed rate above 2^64 - 1, a bound on the rate's value that belongs to the gate, not to the proof's provenance.

- **Mutant:** [`66.sol`](66.sol)
- **Caught by:** [`rvOzPublishRateRefusesOnlyForItsProvenanceTheSourceDateTheFloorOrTheEpoch`](../../specs/oracle/OracleZk/OracleZk_properties_fixed_publish_dated.spec#L64)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleZk 66`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleZk/properties_fixed_publish_dated.conf --rule rvOzPublishRateRefusesOnlyForItsProvenanceTheSourceDateTheFloorOrTheEpoch`

```diff
--- a/certora/munged/oracle/OracleZk.sol
+++ b/certora/munged/oracle/OracleZk.sol
@@ -87,7 +87,7 @@
             ReclaimProofUtils.extractNestedStringField(proof.claimInfo.context, "extractedParameters", "rate");
         require(bytes(rawRate).length != 0, Errors.OracleZk__RateNotInProof());
         // parseRate refuses zero and anything above uint128, so the cast below is exact.
-        uint256 rate = ReclaimProofUtils.parseRate(rawRate);
+        uint256 rate = ReclaimProofUtils.parseRate(rawRate); require(rate <= type(uint64).max, Errors.OracleZk__RateNotInProof()); // MUTATION: a bound on the rate's value
         uint64 publishedAt = proof.signedClaim.claim.timestampS;
         require(publishedAt != 0 && publishedAt <= block.timestamp, Errors.OracleZk__InvalidTimestamp());
         uint256 observedAt = _observedAt(proof.claimInfo.context, publishedAt, request);
```

## OracleZk #99

publishRate orders a proof against the stored print again, not the gate's newest accepted one, so a rejected stored print blocks a newer proof.

- **Mutant:** [`99.sol`](99.sol)
- **Caught by:** [`hlGzAProofOfTheCurrentEpochWithAnAdmittedDateAboveTheGatesFloorIsPublished`](../../specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_gate_floor_dated.spec#L53)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleZk 99`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleGate_LinkedOracleZk/properties_gate_floor_dated.conf --rule hlGzAProofOfTheCurrentEpochWithAnAdmittedDateAboveTheGatesFloorIsPublished`

```diff
--- a/certora/munged/oracle/OracleZk.sol
+++ b/certora/munged/oracle/OracleZk.sol
@@ -93,7 +93,7 @@
         uint256 observedAt = _observedAt(proof.claimInfo.context, publishedAt, request);
         // Proofs are ordered against the newest print the gate accepted, not against the stored print. A stored
         // print the gate rejected must not block an older proof it has not judged.
-        uint64 floor = IOracleGate(s_gate).lastAcceptedPublishedAt(currencyId);
+        uint64 floor = s_prints[currencyId].publishedAt; // MUTATION: proofs ordered against the stored print again
         require(publishedAt > floor, Errors.OracleZk__ProofNotNewer(publishedAt, floor));
         // The verifier takes its witnesses from whatever epoch the claim names, so a witness set it has
         // retired could still sign a fresh claim. Only its current epoch may authorize a print.
```

## OracleZk #107

the source age check refuses a source exactly maxSourceAge old, which the request admits.

- **Mutant:** [`107.sol`](107.sol)
- **Caught by:** [`hlGzAProofOfTheCurrentEpochWithAnAdmittedDateAboveTheGatesFloorIsPublished`](../../specs/oracle/OracleGate_LinkedOracleZk/OracleGate_LinkedOracleZk_properties_gate_floor_dated.spec#L53)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleZk 107`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleGate_LinkedOracleZk/properties_gate_floor_dated.conf --rule hlGzAProofOfTheCurrentEpochWithAnAdmittedDateAboveTheGatesFloorIsPublished`

```diff
--- a/certora/munged/oracle/OracleZk.sol
+++ b/certora/munged/oracle/OracleZk.sol
@@ -179,7 +179,7 @@
         require(observedAt <= publishedAt, Errors.OracleZk__ObservationAfterClaim(observedAt, publishedAt));
         // publishedAt is at most block.timestamp, so the subtraction cannot underflow.
         require(
-            block.timestamp - observedAt <= request.maxSourceAge,
+            block.timestamp - observedAt < request.maxSourceAge, // MUTATION: a source exactly maxSourceAge old refused
             Errors.OracleZk__SourceObservationTooOld(observedAt, block.timestamp - request.maxSourceAge)
         );
     }
```

## OracleZk #110

publishRate refuses a source date equal to the signing time, a refusal the rule does not list.

- **Mutant:** [`110.sol`](110.sol)
- **Caught by:** [`rvOzPublishRateRefusesOnlyForItsProvenanceTheSourceDateTheFloorOrTheEpoch`](../../specs/oracle/OracleZk/OracleZk_properties_fixed_publish_dated.spec#L64)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleZk 110`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleZk/properties_fixed_publish_dated.conf --rule rvOzPublishRateRefusesOnlyForItsProvenanceTheSourceDateTheFloorOrTheEpoch`

```diff
--- a/certora/munged/oracle/OracleZk.sol
+++ b/certora/munged/oracle/OracleZk.sol
@@ -176,7 +176,7 @@
         string memory rawDate = ReclaimProofUtils.extractNestedStringField(context, "extractedParameters", "date");
         require(bytes(rawDate).length != 0, Errors.OracleZk__ObservationDateNotInProof());
         observedAt = ReclaimProofUtils.parseDate(rawDate, request.dateFormat);
-        require(observedAt <= publishedAt, Errors.OracleZk__ObservationAfterClaim(observedAt, publishedAt));
+        require(observedAt < publishedAt, Errors.OracleZk__ObservationAfterClaim(observedAt, publishedAt)); // MUTATION: a source dated at the signing time refused
         // publishedAt is at most block.timestamp, so the subtraction cannot underflow.
         require(
             block.timestamp - observedAt <= request.maxSourceAge,
```

## OracleZk #111

the date reader returns one second past the day's midnight.

- **Mutant:** [`111.sol`](111.sol)
- **Caught by:** [`hlRpParseDateReturnsAMidnightFrom1970To9999`](../../specs/oracle/ReclaimProofUtils/ReclaimProofUtils_properties_parse_date.spec#L14)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleZk 111`
- **Run on clean src:** `certoraRun certora/confs/oracle/ReclaimProofUtils/properties_parse_date.conf --rule hlRpParseDateReturnsAMidnightFrom1970To9999`

```diff
--- a/src/lib/ReclaimProofUtils.sol
+++ b/src/lib/ReclaimProofUtils.sol
@@ -394,7 +394,7 @@
         for (uint256 m = 1; m < month; m++) {
             elapsed += _daysInMonth(m, leap);
         }
-        return elapsed * 1 days;
+        return elapsed * 1 days + 1; // MUTATION: one second past midnight
     }
 
     function _isLeapYear(uint256 year) private pure returns (bool) {
```

## OracleZk #115

a publication, open to anyone, widens the source age its currency's request allows to the limit.

- **Mutant:** [`115.sol`](115.sol)
- **Caught by:** [`vtOzSourceDatePolicyMovesOnlyWhenTheGateRegistersARequest`](../../specs/oracle/OracleZk/OracleZk_properties_source_date_policy.spec#L10)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleZk 115`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleZk/properties_source_date_policy.conf --rule vtOzSourceDatePolicyMovesOnlyWhenTheGateRegistersARequest`

```diff
--- a/certora/munged/oracle/OracleZk.sol
+++ b/certora/munged/oracle/OracleZk.sol
@@ -107,6 +107,7 @@
         // published again. A rejected one still above the floor can, and the gate judges it again, as a poke would.
         // forge-lint: disable-next-line(unsafe-typecast) , parseRate caps the rate at uint128 and the date parser caps the year at 9999, so both casts are exact
         s_prints[currencyId] = DataTypes.OraclePrint(uint128(rate), publishedAt, epoch, uint32(observedAt / 1 days));
+        s_proofRequests[currencyId].maxSourceAge = MAX_SOURCE_AGE_LIMIT; // MUTATION: the age limit widened
         _verify(request.verifier, proof);
         emit IOracleZk.RatePublished(currencyId, rate, publishedAt, observedAt, msg.sender);
         // A gate revert rolls back the publication. A policy rejection does not revert.
```

## OracleZk #116

a registration stores the longest source age allowed, whatever age it is given.

- **Mutant:** [`116.sol`](116.sol)
- **Caught by:** [`hlOzRegisterProofRequestStoresTheDatePolicy`](../../specs/oracle/OracleZk/OracleZk_properties_fixed_publish_dated.spec#L45)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh OracleZk 116`
- **Run on clean src:** `certoraRun certora/confs/oracle/OracleZk/properties_fixed_publish_dated.conf --rule hlOzRegisterProofRequestStoresTheDatePolicy`

```diff
--- a/certora/munged/oracle/OracleZk.sol
+++ b/certora/munged/oracle/OracleZk.sol
@@ -59,6 +59,7 @@
             Errors.OracleZk__SourceAgeOutOfRange(request.maxSourceAge)
         );
         s_proofRequests[currencyId] = request;
+        s_proofRequests[currencyId].maxSourceAge = MAX_SOURCE_AGE_LIMIT; // MUTATION: the longest age stored
         // The stored print was proven under the replaced request, so it must not be judged again.
         delete s_prints[currencyId];
         emit IOracleZk.ProofRequestBound(
```

