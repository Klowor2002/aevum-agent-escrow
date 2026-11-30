# Live demo — AgentEscrow on Aevum Testnet (chain 44005)

Executed 2026-11-30 against the deployed contract. Every step is a real
on-chain transaction on https://explorer-test.qday.info.

- **AgentEscrow:** `0x392eb49b70b8b871571fdcba2e79ace370b8f9cb`
  deploy tx `0x45d0e17f8bda6ac77fca91ea732712283f18151b0b1239738936ed2a750696c9`
- **tUSD8:** `0x456569838f1d43009A91ebA4263147Afd7233483`
- **Client (deployer):** `0x1daC881Aa3d38B7eE3a8866f595CbF89862715A7`
- **Worker:** `0xc03E5F300fb14AfAb51646e430b9aC04FaC8De45`

## Flow (job 0)

| Step | Call | Tx |
|---|---|---|
| 1 | Client approves 3 tUSD8 to the escrow | `0xb8d91bdef47c7346fec8fd729a0d21b7a224df6aee55fc096a8eca04e63f1b7e` |
| 2 | `createJob(worker, [2 tUSD8, 1 tUSD8], [deadlines])` → job 0 | `0x1e65cd3ee059e729322f5237c8c2a40734e54488f2872de41ae8f92443cf409f` |
| 3 | `fund(0)` — 3 tUSD8 locked in the escrow | `0xefde993bc763c41bdd5dfa571c8070aa8f2569c8baee1e22313a2af7312c5059` |
| 4 | Worker `submitDelivery(0, 0, proofHash)` — proof `0xdd01229519eb9a3d3a499ecddb8a9472041b05d65b075f251f7b4abfb841e362` | `0x0897fa11d8ac7ee6514841a5b307372b385fe269b518115507265299c885c3f9` |
| 5 | Client `approveMilestone(0, 0)` — releases milestone 1 | `0x50af5e34fb6edc9d79ea73da130761c443c549d31062c4682026094a099e0b92` |

## Verified end state (read back on-chain)

- Worker tUSD8 balance: **2.0 tUSD8** (milestone 1 paid out)
- Milestone 0: amount 2 tUSD8, status **Released**, proof hash recorded
- Job 0: total 3 tUSD8, funded 3 tUSD8, 2 milestones, not cancelled
- Milestone 2 (1 tUSD8) remains funded in the escrow, awaiting delivery —
  or reclaimable by the client after its deadline

The sequence was driven with `cast send` calls (approve → createJob → fund →
submitDelivery → approveMilestone) against the deployed contract; the same
calls work against any deployment of `src/AgentEscrow.sol`.
