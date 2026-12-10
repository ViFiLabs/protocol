definition MIN_BLOCK_TIMESTAMP() returns mathint = max_uint16;
definition MAX_BLOCK_TIMESTAMP() returns mathint = max_uint32;

function setupEnv(env e) {
    require(e.msg.sender != 0 && e.msg.sender != currentContract, "SAFE: a real sender, never zero or the contract");
    require(e.block.timestamp >= MIN_BLOCK_TIMESTAMP() && e.block.timestamp < MAX_BLOCK_TIMESTAMP(),
        "UNSAFE: block times under 2^32, narrower than stored times");
    require(e.block.number != 0, "SAFE: a block past genesis");
}

function requireSameEnv(env e1, env e2) {
    require(e1.block.number == e2.block.number, "SCOPE: same block number");
    require(e1.block.timestamp == e2.block.timestamp, "SCOPE: same timestamp");
    require(e1.msg.sender == e2.msg.sender, "SCOPE: same sender");
    require(e1.msg.value == e2.msg.value, "SCOPE: same msg.value");
}
