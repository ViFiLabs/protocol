// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// The caps most suites list their test venues with: generous, so that the venue under test is never the limit and
// the figures the suites pin do not move with a launch venue's cost. They are not the caps of the launch venues,
// which come from config.toml, and they are not the compiled minimum.
uint256 constant TEST_READ_GAS = 300_000;
uint256 constant TEST_WRITE_GAS = 750_000;
// The gain rate the suites list their test venues with, bps of the venue's base a year: the launch value.
uint256 constant TEST_GAIN_RATE_BPS = 2_000;
