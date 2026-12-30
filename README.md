<p align="center"><img src="logo/tipx-256.png" width="160" alt="TipBoxCoin logo"></p>

<h1 align="center">TipBoxCoin (TIPX)</h1>
<p align="center"><b>One tip. The whole team.</b><br><a href="https://tipboxcoin.net">tipboxcoin.net</a> · <a href="https://tipboxcoin.net/whitepaper/">Whitepaper</a> · <a href="https://tipboxcoin.net/tokenomics/">Tokenomics</a> · <a href="https://tipboxcoin.net/explorer/">Explorer</a> · <a href="https://tipboxcoin.net/faq/">FAQ</a> · <a href="https://t.me/tipbox_coin">Telegram</a></p>

TipBoxCoin is a public proof-of-work blockchain built for tips. A guest scans a QR code and leaves a tip in TIPX or USDT. A contract credits it in equal parts to everyone working at the business at that moment, from the waiter to the gardener, and pays it to their own wallets every 15 days. A manager decides who is on the staff list, but cannot change the shares or withdraw the money.

## Tip tokens for businesses (trial)

A hotel, café or restaurant can have tip tokens with its own name and logo. Guests get tokens at check-in or buy them at the reception, and give them to one person or to the whole team. The business pays its staff once a week from one list, and the staff confirm on their phones.

Everything runs in the browser, in 11 languages: no wallet, no app and no software to install.

[How it works](https://tipboxcoin.net/business/) · [Try it](https://tipboxcoin.net/try/)

The trial runs the real contract, [`TipTokens.sol`](contracts/TipTokens.sol), in a separate copy in memory. It does not use the live network, real TIPX or real money.

## Mine TIPX

Mining runs on an ordinary processor. No graphics card is needed.

1. Download the file for your system and language from [Releases](../../releases/latest) or from [tipboxcoin.net/mining](https://tipboxcoin.net/mining/).
2. Extract the whole zip file and open `TipBoxCoin.exe` (Windows) or `./tipboxcoin` (Linux).
3. Enter your wallet address and choose a password. The program finds the network by itself and starts mining.

You need a 64-bit computer, 8 GB of memory (3 GB free) and 30 GB of free disk space. Mining uses electricity. Rewards go straight to your wallet.

Windows and antivirus programs may warn about mining software, and the program has no publisher signature yet. Compare the SHA-256 code of your download with `SHA256.txt` in the release.

## Add the network to a wallet

| | |
|---|---|
| Network name | TipBoxCoin |
| RPC URL | `https://tipboxcoin.net/rpc` |
| Chain ID | `8479` |
| Currency symbol | `TIPX` |
| Explorer | `https://tipboxcoin.net` |

Step-by-step guides for MetaMask and Trust Wallet: [tipboxcoin.net/#ag](https://tipboxcoin.net/#ag)

## Network

| | |
|---|---|
| Consensus | Proof of work, RandomX with its own salt |
| Block time | 5 seconds (target), difficulty adjusts at every block |
| Maximum supply | 100,000,000 TIPX |
| Distribution | 80% mining, 20% project reserve |
| Reserve lock | One tenth opens each year, the first on 28 December 2027 (UTC). [Dates and contract](https://tipboxcoin.net/lock/), `0xb3245B2b589bEDd56F0cF527F70DF2a3EE34b3C6` |
| Block reward | 1.5855 TIPX, halves every 25,228,800 blocks (about 4 years) |
| Fees | EIP-1559, base fee is burned |
| Contracts | EVM. Deployment needs permission from the network administration |

The [whitepaper](docs/TipBoxCoin-Whitepaper-en.pdf) also describes the limits: a young proof-of-work network has little computing power, and the code has not been audited by an independent firm yet.

## Roadmap

Done:

- Network and mining, open since 28 December 2026
- Project reserve locked in a contract that opens one tenth each year
- Tips in TIPX and USDT with one QR code
- Bridge to BNB Smart Chain with small daily limits

Now: the first businesses use their pools with real teams, and more computers join the network.

Next, in this order:

1. Independent audit by an outside firm. The limits of the bridge stay small until then.
2. TIPX / USDT market on a decentralised exchange. Rules and access may differ by country.
3. Second layer for many small tips, if use grows.

## Source code and building

The node is based on [core-geth](https://github.com/etclabscore/core-geth) v1.12.23. All changes are in [`tipbox.patch`](tipbox.patch). The complete source, including dependencies, is `TipBoxCoin-Kaynak.zip` in each release.

```bash
git clone https://github.com/etclabscore/core-geth && cd core-geth
git checkout 96b2afc25c7023bb500d14e8ed69455339b1ca90
git apply --binary ../tipbox.patch
bash consensus/ethash/rx/derle.sh      # builds RandomX (needs g++ and cmake)
CGO_ENABLED=1 go build -tags netgo,osusergo -o tipboxcoin ./cmd/geth
```

The contracts are in [`contracts/`](contracts). None of them has an upgrade function.

| File | Network | What it does |
|---|---|---|
| `BahsisHavuzu.sol` | TipBoxCoin, first block | Tip pools |
| `TipBox.sol` | TipBoxCoin, first block | Direct tips and gift links |
| `TokenFabrikasi.sol` | TipBoxCoin, first block | Tokens issued after an application |
| `ReserveLock.sol` | TipBoxCoin | Holds the project reserve |
| `TipPools.sol` | BNB Smart Chain | Tip pools in USDT, installed on 29 December 2026: [`0xDdB15bcDD55B63259EB6630bEb3bd4dcc2D51d09`](https://bscscan.com/address/0xDdB15bcDD55B63259EB6630bEb3bd4dcc2D51d09). Page: [tipboxcoin.net/usdt](https://tipboxcoin.net/usdt/) |
| `TipxBridge.sol` | Both | The TIPX bridge, installed on 29 December 2026. Vault on TipBoxCoin: `0x69D323BfDd481F8bEF8b09a1f8014A9181643BE1`. TIPX token on BNB Smart Chain: [`0xf8eCc15156DFEf6119ddd5cf7409518537A24347`](https://bscscan.com/token/0xf8eCc15156DFEf6119ddd5cf7409518537A24347). Page: [tipboxcoin.net/bridge](https://tipboxcoin.net/bridge/) |
| `TipTokens.sol` | Trial only, not on the live network yet | Tip tokens of a business: check-in gifts, sales at the reception, equal shares, weekly payment, locked TIPX for every token |

All contracts were compiled with Solidity 0.8.30 (optimizer 200, Cancun; `TipTokens.sol` also with via-IR) and OpenZeppelin Contracts 5.6.1. The compiler inputs for checking the contracts on an explorer are in [`contracts/verify/`](contracts/verify). The bridge depends on two signers run by the project and starts with small daily limits.

**No independent firm has audited these contracts yet.** The project’s own review of 29 December 2026 lists what we found, what is fixed and what remains open: [English](audits/2026-12-29-security-review-en.md), [Türkçe](audits/2026-12-29-security-review-tr.md).

## Licence

core-geth parts: LGPL-3.0 and GPL-3.0. RandomX: BSD-3-Clause. Contact: info@tipboxcoin.net

TIPX is a crypto asset, and its value can go up or down. Exchange trading has not started yet; a TIPX/USDT market is on the roadmap. Nothing here is investment advice.
