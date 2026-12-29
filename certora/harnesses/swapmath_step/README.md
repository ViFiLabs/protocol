Uniswap v4's one-step swap pricing on renamed copies of its two math libraries.

Files:
- `SqrtPriceMathCopy.sol`: v4's SqrtPriceMath, renamed.
- `SwapMathCopy.sol`: v4's SwapMath, renamed, calling the SqrtPriceMath copy.
- `SwapMathStepHarness.sol`: one swap step priced on the two copies.
