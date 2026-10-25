"""The Safe hash tool must give the safeTxHash the Safe itself computes for a batch."""

import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import safe_tx_hash as sth

CAST = shutil.which("cast")
# The Curator Safe's first executed transaction on Base Sepolia (0x8af3d3eb...0fe0, block 47488937): an
# admission batch of three calls. Its ExecutionSuccess event and the Safe's getTransactionHash give the hash.
CHAIN = 84532
SAFE = "0xeaD4Bb08faD2b3891E955f7ea9CF60f1E25145F0"
SAFE_TX_HASH = "0x074f96ae60ace47b07d8901d8f83662606c99355f036eda6331fc2b8784f851c"
GATE = "0xd0354b1bb6914235bc7acf19bb5355d667146fbc"
KEEPER = "0x258a8875b33b78a5808b9e69728affd07ca2eaac"
CALLS = [
    (GATE, "0x3e06585cc86df68658952a08317197d7ef595a27d44b37f41622030c813206b26f675349"
           "0000000000000000000000000000000000000000000000480b947aa7fe240000"
           "00000000000000000000000000000000000000000000000000000000000003e8"
           "00000000000000000000000000000000000000000000000000000000000009c4"
           "0000000000000000000000000000000000000000000000000000000000015180"
           "0000000000000000000000000000000000000000000000000000000000015180"
           "000000000000000000000000000000000000000000000000000000000003f480"),
    (GATE, "0xcd50a65bc86df68658952a08317197d7ef595a27d44b37f41622030c813206b26f675349"
           "0000000000000000000000000000000000000000000000000000000000000040"
           "000000000000000000000000f90085f5fd1a3beb8678623409b3811ecec5f6a5"
           "0000000000000000000000000000000000000000000000000000000000000060"
           "a3b2d6461acbf148def5d33d01551c46d72b4b3f635c946251127b2efda326e2"
           "0000000000000000000000000000000000000000000000000000000000000017"
           "68747470733a2f2f7777772e63626e2e676f762e6e672f000000000000000000"),
    (KEEPER, "0xec7c4655"
             "0000000000000000000000000000000000000000000000000000000000000020"
             "0000000000000000000000000000000000000000000000000000000000000200"
             "00000000000000000000000040177725c6a68f33f483d1d702ac4aa6a9c0bfa2"
             "000000000000000000000000d0354b1bb6914235bc7acf19bb5355d667146fbc"
             "00000000000000000000000010e04778986dc7b7d1fbddc649952cea0494ba5a"
             "000000000000000000000000000000000000000000000000000000174876e800"
             "0000000000000000000000000000000000000000000000039a2dd2eeccb50000"
             "00000000000000000000000000000000000000000000000006f05b59d3b20000"
             "0000000000000000000000000000000000000000000000000000000000000000"
             "00000000000000000000000000000000000000000000000000b1a2bc2ec50000"
             "0000000000000000000000000000000000000000000000000000000000002710"
             "00000000000000000000000000000000000000000000000000000000000003e8"
             "0000000000000000000000000000000000000000000000000000000000000000"
             "00000000000000000000000090a7ca5458f9975959914f99e2f407b34ec9ea88"
             "0000000000000000000000009051f6d7806671a02e4f6a4aeda0d36b60c3e888"
             "0000000000000000000000000000000000000000000000000000000000000000"
             "000000000000000000000000000000000000000000000000000000000000003c"
             "0000000000000000000000000000000000000000000000000000000000000003"
             "4e474e0000000000000000000000000000000000000000000000000000000000"),
]


def batch(calls):
    return {"version": "1.0", "chainId": str(CHAIN), "createdAt": 0,
            "meta": {"name": "n", "description": "d", "txBuilderVersion": "1.18.0", "createdFromSafeAddress": SAFE},
            "transactions": [{"to": to, "value": "0", "data": data, "contractMethod": None,
                              "contractInputsValues": None} for to, data in calls]}


class SafeTxHashTest(unittest.TestCase):
    def read(self, calls):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "batch.json"
            path.write_text(json.dumps(batch(calls)), encoding="utf-8")
            return sth.read_batch(path)

    @unittest.skipUnless(CAST, "cast is not on PATH")
    def test_an_executed_batch_gives_the_hash_the_safe_signed(self):
        chain, safe, calls = self.read(CALLS)
        transaction = sth.safe_transaction(calls, sth.MULTISEND_CALL_ONLY["1.5.0"][0])
        self.assertEqual(sth.hashes(CAST, chain, safe, transaction, 0)[2], SAFE_TX_HASH)

    @unittest.skipUnless(CAST, "cast is not on PATH")
    def test_another_nonce_gives_another_hash(self):
        chain, safe, calls = self.read(CALLS)
        transaction = sth.safe_transaction(calls, sth.MULTISEND_CALL_ONLY["1.5.0"][0])
        self.assertNotEqual(sth.hashes(CAST, chain, safe, transaction, 1)[2], SAFE_TX_HASH)

    def test_a_batch_of_more_calls_is_one_delegatecall_to_multisend_call_only(self):
        _, _, calls = self.read(CALLS)
        to, value, data, operation = sth.safe_transaction(calls, sth.MULTISEND_CALL_ONLY["1.5.0"][0])
        self.assertEqual((to, value, operation), (sth.MULTISEND_CALL_ONLY["1.5.0"][0], 0, 1))
        self.assertTrue(data.startswith(sth.MULTISEND_SELECTOR))

    def test_a_batch_of_one_call_is_a_plain_call(self):
        _, _, calls = self.read(CALLS[:1])
        self.assertEqual(sth.safe_transaction(calls, None), (GATE, 0, CALLS[0][1][2:], 0))


if __name__ == "__main__":
    unittest.main()
