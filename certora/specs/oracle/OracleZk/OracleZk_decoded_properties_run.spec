// Entry file for the decoder's publication rules; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "OracleZk_decoded_properties.spec";

// Runs the rules of publishRate that read the proof through the decoder; properties.conf runs the rest of the
// OracleZk properties, on a scene without the decoder.

use rule utOzPublishRateStoresTheProofsSignedTime;
use rule rvOzPublishRateRefusesAProviderOtherThanHttp;
use rule rvOzPublishRateRefusesParametersOtherThanTheBoundOnes;
use rule rvOzPublishRateRefusesAStampNotNewerThanThePrint;
