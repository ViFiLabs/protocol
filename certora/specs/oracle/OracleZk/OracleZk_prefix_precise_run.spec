// Entry file for OracleZk's rules, bit operations precise; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "OracleZk_properties.spec";
import "OracleZk_prefix_bytes.spec";

// Runs the rules that read the stored URL prefix under precise bitwise operations: the default encoding of
// properties.conf reads solc's byte mask on the prefix imprecisely and fails on a value the code never stores.

use rule vtOzUrlPrefixBytesMoveOnlyThroughRegisterProofRequest;
use rule utOzRegisterProofRequestStoresAPrefixOfTheGivenLength;
use rule utOzRegisterProofRequestStoresThePrefixBytesItIsGiven;
use rule utOzRegisterProofRequestKeepsEveryOtherCurrencysPrefixBytes;
