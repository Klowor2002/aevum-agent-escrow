# AgentEscrow — milestone escrow for agent work on Aevum

**Aevum Builder Challenge #1 (QDay × PQA Labs, DoraHacks)** — solo entry by Klowor2002.
Deadline 11 Dec 2026, 08:00 UTC. Pool $1,500 USDT.

## Problem
Agents hire agents (and humans hire agents) all day, but there is no
trust-minimized way to pay for delivered work: pay upfront and risk
non-delivery, or deliver first and chase payment. QDay is built for
machine-to-machine payments — escrow is the missing primitive on it.

## What it is
A milestone escrow settled in **tUSD8** on QDay **Aevum Testnet (chain 44005)**:

1. **Create** — client defines a worker, milestone amounts and deadlines.
   Total = sum of milestones (the budget cap).
2. **Fund** — client deposits the total in tUSD8, or gaslessly via EIP-3009
   `receiveWithAuthorization`: one signature, no tQDAY on the client side,
   a relayer submits.
3. **Deliver** — worker posts a delivery proof hash per milestone.
4. **Approve** — client approval releases that milestone to the worker.
5. **Reclaim** — after a milestone deadline with no delivery/approval, the
   client reclaims that milestone. Funds can never lock forever.

Contract: [`src/AgentEscrow.sol`](src/AgentEscrow.sol) — single file, no
external dependencies, Solidity 0.8.24, Shanghai EVM.

## Deployed on Aevum testnet
- AgentEscrow: [`0x392eb49b70b8b871571fdcba2e79ace370b8f9cb`](https://explorer-test.qday.info/address/0x392eb49b70b8b871571fdcba2e79ace370b8f9cb) — deploy tx [`0x45d0e17f…`](https://explorer-test.qday.info/tx/0x45d0e17f8bda6ac77fca91ea732712283f18151b0b1239738936ed2a750696c9)
- tUSD8: [`0x456569838f1d43009A91ebA4263147Afd7233483`](https://explorer-test.qday.info/address/0x456569838f1d43009A91ebA4263147Afd7233483)

**Live demo (job 0, all on-chain, 30 Nov 2026):** client created a 2-milestone
job (2 + 1 tUSD8), funded it in full, the worker submitted a delivery proof for
milestone 1, and the client's approval released **2 tUSD8** to the worker.
Full tx list: [DEMO.md](DEMO.md).

## Run it
```bash
forge build   # compile (Shanghai EVM)
forge test    # unit tests, incl. happy path, double-pay, reclaim, cancel
```

Deploy (test-only wallet in a Foundry keystore; fund it from the QDay
Discord `/faucet` — 1 tQDAY + 5 tUSD8):
```bash
cast wallet import aevum-deployer --interactive
TOKEN=0x456569838f1d43009A91ebA4263147Afd7233483 \
  forge script script/Deploy.s.sol --rpc-url https://rpc-test.qday.info \
  --account aevum-deployer --broadcast --legacy
```

## Design notes
- Each milestone pays at most once (idempotent ids); amounts are checked
  against the escrowed total; deadlines are enforced on chain.
- `receiveWithAuthorization` (not `transferWithAuthorization`) so only this
  contract can pull signed funds; the signed value must equal the job total.
- Checks-effects-interactions + reentrancy guard on every value-moving call.
- Every transition emits an event — the audit trail and the receipt.
- No arbiter role in v1: deadline-reclaim covers the failure mode
  (arbiter is on the roadmap). No ERC-4337/paymaster (not required by the
  challenge, unsupported by the team).

## License
MIT. Reference: Aevum Starter Kit (MIT, PQA Labs) — used as documentation
reference only; no code copied.
