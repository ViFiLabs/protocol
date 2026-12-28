// What the desk's sale and way back in one block never run, cut, and its stored record by fields. Own file: these cuts.

import "MetaVifi_otc_slice_definitions_same_block_trip_point.spec";

methods {
    // SAFE: the desk fills both trades whole at the first try, so its search for a smaller fill never starts
    function OtcLib._closedForward(OtcLib.Standing memory, uint256, uint256, uint256) internal
        returns (uint256) => mvDeskTripNoSearchCVL();
    function OtcLib._closedReverse(OtcLib.Standing memory, uint256, uint256) internal
        returns (uint256) => mvDeskTripNoSearchCVL();
    function OtcLib._topReverse(OtcLib.Standing memory, uint256, uint256, int256) internal
        returns (uint256) => mvDeskTripNoSearchCVL();
    function OtcLib._cut(uint256, int256, int256) internal returns (uint256) => mvDeskTripNoSearchCVL();

    // SAFE: a stored record reads back as the four fields last written to it, as the packed word does
    function OtcLib._pack(DataTypes.OtcSnapshot memory w) internal returns (uint256) => mvDeskTripPackCVL(w);
    function OtcLib._unpack(uint256 word) internal returns (DataTypes.OtcSnapshot memory) => mvDeskTripUnpackCVL(word);
}

// The four fields each stored word stands for.
persistent ghost mapping(uint256 => uint96) ghostMvDeskTripWordStreet96;
persistent ghost mapping(uint256 => uint96) ghostMvDeskTripWordMark96;
persistent ghost mapping(uint256 => uint32) ghostMvDeskTripWordBlock32;
persistent ghost mapping(uint256 => uint32) ghostMvDeskTripWordMarkTime32;

// The search for a smaller fill: a run that needs it ends here, so it can drop a witness and never invent one.
function mvDeskTripNoSearchCVL() returns uint256 {
    require(false, "SAFE: a run that searches for a smaller fill is no witness of two whole fills");
    return 0;
}

function mvDeskTripPackCVL(DataTypes.OtcSnapshot w) returns uint256 {
    uint256 word;
    require(ghostMvDeskTripWordStreet96[word] == w.sBlock && ghostMvDeskTripWordMark96[word] == w.mark
        && ghostMvDeskTripWordBlock32[word] == w.blockLow && ghostMvDeskTripWordMarkTime32[word] == w.markTime,
        "SAFE: a word that stands for these four fields, which the packed one always is");
    return word;
}

function mvDeskTripUnpackCVL(uint256 word) returns DataTypes.OtcSnapshot {
    DataTypes.OtcSnapshot w;
    require(w.sBlock == ghostMvDeskTripWordStreet96[word] && w.mark == ghostMvDeskTripWordMark96[word]
        && w.blockLow == ghostMvDeskTripWordBlock32[word] && w.markTime == ghostMvDeskTripWordMarkTime32[word],
        "SAFE: the four fields the word stands for");
    return w;
}
