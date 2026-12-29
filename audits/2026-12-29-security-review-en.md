# Security review of the TipBoxCoin contracts

Version 1.1 · 29 December 2026

> **This is not an independent audit.** The project reviewed its own contracts with the help of AI. No outside firm has checked them yet.

## In short

- We found no way for an outsider to take money out of these contracts, to be paid twice, or to get more than an equal share.
- We found nothing critical or high, 3 medium points and 6 low ones. Three are fixed, three are reduced and three remain open.
- The largest risk that remains is trust in the project. Whoever holds the owner’s key of the bridge could take all the money in it two days after announcing a change.
- Put only small amounts into the bridge until an independent firm has audited it.

## What was reviewed

| Contract | Task | State |
|---|---|---|
| TipxBridge.sol | Bridge between TipBoxCoin and BNB Smart Chain | live since 29 December 2026 |
| TipPools.sol | Equal tip pools in USDT on BNB Smart Chain | live since 29 December 2026 |
| BahsisHavuzu.sol | Equal tip pools in TIPX | live |
| TipBox.sol | Direct tips and gift links | live |
| TokenFabrikasi.sol | Issues tokens and decides who may install contracts | live |
| ReserveLock.sol | Keeps 20,000,000 TIPX locked for ten years | live |

We read the code of all live contracts from the networks. Byte for byte, it equals the code that the published sources compile to.

Live contracts cannot be changed. TipxBridge.sol and TipPools.sol were corrected because of this review before installation, and the corrected versions were reviewed again.

The report covers the contracts only. The programs around them, such as the two signers of the bridge, the website and the node software, are not part of it.

## How we checked

- **Two readings.** The AI system that also helped to write the contracts read them line by line. A second, separate run received only the code and the project’s public claims, formed its own opinion and later checked the corrections. Both runs used the same kind of AI model, so they can share blind spots.
- **Random attacks.** Programs carried out more than one million random steps on copies of the contracts: transfers, wrong and stolen signatures, staff changes, blocked receivers, jumps in time. After each step the money was compared with a separate ledger.
- **Proofs.** A solver checked 12 rules for every possible amount, time and address, for example the opening dates of the reserve lock. None could be broken.
- **Deliberate mistakes.** We built 140 faulty versions of the two new contracts. The tests noticed every one of them.
- **Automatic scan.** Slither reported 80 hints for the final code. We looked at each one, and none is a real fault.
- **Compiler and library.** Solidity 0.8.30 has 13 known bugs. None of them affects these contracts. The OpenZeppelin files are identical to the official release 5.6.1.
- **Real USDT.** We read the USDT contract on BNB Smart Chain. The exact amount arrives, and the contract has no block list, no pause and no way to replace its code. Its owner can create new USDT.

## Findings

| No. | Risk | Finding | Status |
|---|---|---|---|
| M-1 | medium | The owner’s key alone controls the bridge after two days | reduced |
| M-2 | medium | One person can use up the daily limit of the bridge | reduced |
| M-3 | medium | A manager decides who shares in future tips | open, cannot be solved in code |
| L-1 | low | A transfer that has started can get stuck | open |
| L-2 | low | Signers could use up transfer numbers with empty transfers | fixed |
| L-3 | low | Announced changes never expired | fixed |
| L-4 | low | One person could block the sharing of a token sent by mistake | fixed |
| L-5 | low | Assistants and the “verified” mark outlast a hand-over of a live tip pool | reduced |
| L-6 | low | Mining rewards sent to a live tip pool are lost | open |

### M-1. The owner’s key alone controls the bridge after two days

The owner of the bridge is a wallet of the project. The owner can replace the signers and raise the limits two days after announcing it, and can stop the bridge meanwhile. A thief with this key could therefore take all the money in the bridge.

What changed: handing over the ownership now also takes two days, so the rightful owner can still take back a change made by a thief. A stop by a signer now ends after three days unless it is renewed; before, a single stop would have locked the bridge for ever if the owner’s key was lost. The bridge page shows every announced change.

What remains: the risk itself. If a thief and the rightful owner both have the key, each can cancel the changes of the other, and the bridge cannot be moved to a new key. We recommend a hardware wallet that is used for nothing else, and small amounts in the bridge.

### M-2. One person can use up the daily limit of the bridge

At the start, 10,000 TIPX a day can cross in each direction. Someone who owns that much could send it back and forth every day, pay only the network fees and leave no room for others. No money is lost.

What changed: the limit now also counts at the start of a transfer. When the day is full, the bridge refuses the money before it leaves the wallet. Before this change it could have waited at the other end for days.

What remains: such a person can still fill the limit of a day, and others then have to wait for the next one. Someone who does this every day can keep others out for as long as they go on.

### M-3. A manager decides who shares in future tips

The contract divides every tip equally among the people on the staff list, and the manager keeps that list. A dishonest manager could add wallets of their own or take people off the list before a tip arrives. This applies to the pools in TIPX and in USDT, and to the assistants whom a manager appoints.

Tips that have already arrived are safe: neither the manager nor the project can take them or delay the payout.

What remains: a contract cannot know who really works at a business. The number of people in each pool is public, so a team can compare it with the real team.

### L-1. A transfer that has started can get stuck

This happens if the project lowers the daily limit at the other end below the amount of the transfer, or if the receiver is a contract that cannot receive TIPX. The money is not lost, but only the project can release it.

The bridge page already refuses the address of a contract as the receiver, and the contract now requires that the largest transfer fits into the daily limit of its side. The two sides cannot check each other, so the project has to keep the limits equal on both.

### L-2. Signers could use up transfer numbers with empty transfers

Both signers together could have completed transfers of 0 TIPX and so blocked the numbers of later transfers. Every transfer now has to be at least 1 TIPX and counts towards the daily limit.

### L-3. Announced changes never expired

A change that was announced once could have been carried out years later without a new notice. It now has to be carried out within seven days, or be announced again.

### L-4. One person could block the sharing of a token sent by mistake

If someone sends a different token to a USDT pool, it is shared among the team. One person who cannot receive that token used to stop the sharing for everyone. The contract now skips that person, and the next call shares their part among everyone again.

### L-5. Assistants and the “verified” mark outlast a hand-over of a live tip pool

When a TIPX pool gets a new manager, the contract keeps the assistants of the old manager and the “verified” mark. The live contract cannot be changed.

What changed: the website removes the mark after a hand-over until the project has checked the new manager. It shows the new manager all assistants, who can be removed there. USDT pools clear both by themselves.

### L-6. Mining rewards sent to a live tip pool are lost

A pool can only divide TIPX that arrive with a transaction. Coins that the network credits without one, such as mining rewards, would stay at the pool’s address for ever. Never enter the address of a pool as the wallet for mining.

## Smaller notes

- A signer can stop the bridge again and again until the owner has replaced that signer, which takes two days. A stop that nobody renews ends after three days, even if the problem is not solved. If one of the two signers is missing, no transfer is completed.
- The daily limit counts calendar days in UTC. Around midnight, two daily limits can pass within a short time.
- The limit of 2,500 TIPX per transfer is checked where a transfer starts. Signers who break the rules could release a whole daily limit at once.
- If the TipBoxCoin network were rewritten after a transfer was completed, tokens without backing could remain. The signers therefore wait for 120 blocks and refuse a chain that changes older blocks.
- TIPX sent straight to the bridge from a wallet arrive at the same address on BNB Smart Chain. That is wrong for withdrawals from an exchange, because the address belongs to the exchange.
- Other tokens sent to the bridge token by mistake are lost.
- Anyone can open a tip pool in any name. The website shows verified pools first.
- Tip pools do not support tokens that charge a fee on top of a payment. USDT on BNB Smart Chain does not do this.
- Sharing a token sent by mistake works for teams of up to about 300 people, and not with every unusual token. The normal payout has no such limit.
- The address of a new TIPX pool is final only when its block can no longer change. The website asks the manager to wait 15 minutes before printing the QR code.
- Whoever has a gift link can take the gift.
- The steps of the reserve lock are 365 days long, so the dates move by a day after each leap year. If the key of the receiving wallet is lost, the coins that are still locked are lost too.

## Who can do what at worst

| Role | Worst case |
|---|---|
| Owner of the bridge (the project) | Can stop it at once and take everything two days after announcing it |
| One signer of the bridge | Can stop it for three days at a time or refuse to sign, but cannot move money |
| Both signers together | Can release 10,000 TIPX a day on each side for transfers that never started, until the owner stops them |
| Manager or assistant of a tip pool | Decides who shares in future tips, but cannot touch tips that have arrived or delay a payout |
| Verifier of businesses (the project) | Can give and remove the “verified” mark, but has no access to money |
| Owner of the token factory (the project) | Decides who may install contracts on TipBoxCoin, but has no access to other people’s coins |
| Receiver of the reserve (the project) | Receives one tenth a year and cannot open anything earlier |

## What has not been checked

- No independent firm has audited the contracts.
- Only a small trial has passed through the bridge so far, and no real money through the USDT pools.
- The TipBoxCoin network is young and has little computing power. Someone with more could rewrite recent blocks.
- Tests and proofs can show mistakes, but they cannot show that there are none.

An independent audit is still to come. Until then the limits of the bridge stay small.

## Report a problem

Please write to [info@tipboxcoin.net](mailto:info@tipboxcoin.net) if you find a mistake, and give us time to fix it before you publish it. We cannot promise a reward at the moment.

## Files

All sources are at [github.com/boyut2000-blip/tipboxcoin](../contracts). Compiler: Solidity 0.8.30, optimizer with 200 runs, EVM version Cancun. Addresses of the bridge: the vault on TipBoxCoin is [0x69D323…643BE1](https://tipboxcoin.net/explorer/#/adres/0x69d323bfdd481f8bef8b09a1f8014a9181643be1), the token on BNB Smart Chain is [0xf8eCc1…A24347](https://repo.sourcify.dev/56/0xf8eCc15156DFEf6119ddd5cf7409518537A24347). SHA-256 of the reviewed files:

| File | SHA-256 |
|---|---|
| TipxBridge.sol | `0d1c24a26656a97344ee12aae66a41f01248292708a69715486536f2c44b28c7` |
| TipPools.sol | `72a5d3cccc5a5e8bf24f4916b1c20c3ad1e2209c9018f0064f30d763b1cc6017` |
| BahsisHavuzu.sol | `083ef30ac18fd7ca50da4499142934a2e16b73f31ef63a7ad81cf83f3ef4e4fb` |
| TipBox.sol | `6eea489829117b468740e9d200035a66ae6003e45792735d52933e1bcf3ff67c` |
| TokenFabrikasi.sol | `179d1d83404a1dbe34c8f16d548d68a07d895ccc24e452c226dcf2316390c9c6` |
| ReserveLock.sol | `17438fb76d2d7b3fe8a4ec91dc6e8d93d2301ee48ee5213950b6b22e55e9b820` |
