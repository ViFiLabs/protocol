// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AirlockLibCapacityTest} from "test/lib/AirlockLib.t.sol";

/// @notice `AirlockLib.capacityOf` where the position's own fiat per redemption token ties with the protocol
/// rate, at a rate above one fiat per redemption token.
/// @dev The position's redemption leg is read rounded down, which is worth up to one redemption-token wei, so
/// the pull can fall up to `ceil(rate / 1e18)` fiat wei short of the fiat its own exercise needs. Each state is
/// a literal that a removal of exactly the capacity (and in one case a few wei under it) must execute. Each
/// also pins the capacity itself, so a margin that is too wide or too narrow shows as a different figure.
contract AirlockLibTieTest is AirlockLibCapacityTest {
    function _state(bool c0, uint160 sqrtP, uint128 liq, uint256 rate, uint256 zR, uint256 zF, uint256 sRes)
        internal
        pure
        returns (Pool memory p, Books memory b)
    {
        p.ftIsC0 = c0;
        p.sqrtP = sqrtP;
        p.liq = liq;
        b.rate = rate;
        b.zR = zR;
        b.zF = zF;
        b.sRes = sRes;
    }

    function _assertExecutes(Pool memory p, Books memory b, uint256 below) internal view {
        uint256 cap = _capacity(p, b);
        assertTrue(_removalExecutes(p, b, cap * USDC_TO_WAD - below), "a removal of the capacity executes");
    }

    function test_tie_budgetBranch_ftIsCurrency0() public view {
        (Pool memory p, Books memory b) = _state(
            true,
            18_100_885_940_986_022_845_097_043_023,
            1_897_678_876_001_826_656_319_700_992,
            19_158_411_799_713_996_800,
            1_175_954_707_561_782_215_954_956_496,
            22_529_424_545_280_870_825_763_852_894,
            433_549_438_739_721_784_045_043_504
        );
        _assertExecutes(p, b, 0);
        assertEq(_capacity(p, b), 1_235_075_676_781_436, "the capacity");
    }

    function test_tie_budgetBranch_second_ftIsCurrency0() public view {
        (Pool memory p, Books memory b) = _state(
            true,
            19_489_055_193_703_411_113_364_345_450,
            586_302_468_670_701_269_155_840,
            16_526_374_744_395_685_888,
            354_862_991_978_424_912_751_598,
            5_864_598_788_352_930_349_097_736,
            144_078_246_026_575_087_248_402
        );
        _assertExecutes(p, b, 0);
        assertEq(_capacity(p, b), 370_887_710_700, "the capacity");
    }

    function test_tie_surplusBranch_ftIsCurrency0() public view {
        (Pool memory p, Books memory b) = _state(
            true,
            16_361_901_003_368_119_549_828_241_898,
            204_887_385_554_058_406_264_832,
            23_447_235_539_063_754_752,
            5_550_875_788_182_678_699_352,
            130_152_692_053_605_434_932_923,
            42_270_256_760_817_321_300_648
        );
        _assertExecutes(p, b, 0);
        assertEq(_capacity(p, b), 5_550_875_788, "the capacity");
    }

    function test_tie_surplusBranch_ftIsCurrency1() public view {
        (Pool memory p, Books memory b) = _state(
            false,
            521_303_379_972_768_106_488_492_074_763,
            52_713_631_008_169_958_343_442_432,
            43_293_421_936_914_251_776,
            3_407_868_514_353_718_252_125_828,
            147_538_289_497_440_646_481_370_270,
            8_003_454_188_857_281_747_874_172
        );
        _assertExecutes(p, b, 0);
        assertEq(_capacity(p, b), 3_407_868_514_353, "the capacity");
    }

    /// @dev The old form's capacity executes here and a request 2 wei under it does not.
    function test_tie_requestBelowTheCapacity_ftIsCurrency0() public view {
        (Pool memory p, Books memory b) = _state(
            true,
            25_054_144_837_504_793_120_579_233_063,
            2_702_258_069_293_419_934_515_200,
            10_000_000_000_000_000_000,
            1_594_159_449_229_245_075_956_768,
            15_941_594_492_292_450_759_567_682,
            853_674_503_421_754_924_043_232
        );
        _assertExecutes(p, b, 0);
        _assertExecutes(p, b, 2);
        assertEq(_capacity(p, b), 1_594_159_449_229, "the capacity");
    }
}
