// The withdraw refusal run's one cut, as a methods entry; the scene's withdraw refusal runner imports this file.

methods {
    // SAFE: _deliver is withdraw's last statement and void, so a stub that never reverts only removes reverts
    function VifiUSDC._deliver(uint64, address, address, uint256, uint256) internal => NONDET;
}
