# ArisanChain — rotating savings (arisan) in tUSD8 on Aevum

**Track:** Crowdfunding / Other business payment tools · QDay Aevum Builder Challenge

## Problem

*Arisan* is one of Indonesia's most common financial practices: a group of
people each contribute a fixed amount every round, and each round one member
takes the whole pot, rotating until everyone has received it once. It is
social saving and interest-free credit in one.

Its failure mode is famous: the organizer collects everyone's cash, and
sometimes the organizer disappears with the pot. Members have no proof of who
paid, no enforcement, and no recourse.

## Solution

ArisanChain moves the pot into a smart contract on Aevum. The organizer never
touches the money.

1. **Create a circle** — member list (payout order = list order), fixed tUSD8
   contribution per round, round length.
2. **Contribute** — each member approves exactly one contribution (that
   approval is a hard spend cap) and pays it into the contract.
3. **Pot releases automatically** — the moment the last member pays, the pot
   goes to that round's recipient. No organizer action, no admin key.
4. **Late members can't stall the group** — after the round deadline anyone
   can close the round: the pot paid out is exactly what was paid in, and
   late members are recorded on-chain as missed.
5. **Cancel safely** — before the first pot releases, the creator can cancel
   and every contribution is refunded.

Every step emits events, so the whole circle history is a public audit trail —
the opposite of a notebook and a cash box.

Safety rails: fixed contribution (approve exactly that amount), per-round
expiry, no admin key, no upgrade path, no pause, double-pay and reentrancy
guards, duplicate-member checks.

## Deployment (Aevum testnet, chain 44005)

| | |
|---|---|
| Contract | `0x98a47113439536648d4A56444e56B4ec27303A13` |
| Live demo | https://warungpay.43.228.213.52.sslip.io/arisan-chain |
| tUSD8 | [`0x456569838f1d43009A91ebA4263147Afd7233483`](https://explorer-test.qday.info/address/0x456569838f1d43009A91ebA4263147Afd7233483) (6 decimals) |
| RPC | `https://rpc-test.qday.info` |
| Explorer | https://explorer-test.qday.info |

Demo circle 0 — full 3-round rotation completed live (pot to member 1, 2, then 3; circle state: completed) (3 members, 1 tUSD8/round) transactions: 
  - deploy: https://explorer-test.qday.info/tx/0x37feae12f484a28012f155009aaacc62c5ce9ca97ce53f93ae7d62e9954f3e15
  - create-circle-0: https://explorer-test.qday.info/tx/0xf141ced110f528bffbdd24f9013932f449682f20015571d0d58c247203e24d6f
  - contribute-deployer: https://explorer-test.qday.info/tx/0x0962b09df181923aa4ed9055a0b0957313f832c0d5a0b1b120ef52d4ef43ff02
  - contribute-member2: https://explorer-test.qday.info/tx/0x7491bbafffc5a283e5df641b715bd2647ec5525642854f1c66f15946fa391d00
  - contribute-member3: https://explorer-test.qday.info/tx/0x398738db064a3499bd2908122494afc7316e7e743989ac2bb4ba3843bf78ecfb
  - contribute-r2-member3: https://explorer-test.qday.info/tx/0x7ced72279977a8cd73f5612ad17993bea39d51fadcb8c3a83c61bfaa0829f216
  - contribute-r3-member3: https://explorer-test.qday.info/tx/0x84348e25c055c8de1d246b2ec438f52d768058b6f3ab84ddfa03fa65359330a9

> Explorer contract verification was unavailable during the challenge, so
> this repo is the source of truth for the deployed bytecode
> (Solidity, `evm_version = shanghai`, optimizer 200 runs).

## Architecture

- `src/ArisanChain.sol` — one contract, many circles. Immutable token
  address. Circle state: members, contribution, round deadline, current
  round, per-round payment map, missed-round counters.
- `test/ArisanChain.t.sol` — 9 unit tests (full rotation, pot recipient,
  double-pay, non-member, expired round + missed marking, early release,
  cancel/refund, cancel-after-pot, duplicate member).
- `web/index.html` — one static page: connect wallet, create a circle, load
  status, approve + contribute, release an expired round. No backend, no
  login.
- `script/deploy_and_demo.py` — deploys with legacy (type-0) transactions
  and runs the 3-member demo flow end to end.

## Run it

```bash
# tests (Foundry, Shanghai EVM)
forge test

# UI: any static server
python3 -m http.server -d web 8000   # then open http://localhost:8000

# deploy + demo (deployer must hold tQDAY + tUSD8 from the Discord faucet)
forge build
python3 script/deploy_and_demo.py
```

## Credits

Built for the QDay Aevum Builder Challenge. Network parameters and tUSD8
details follow the official
[aevum-starter-kit](https://github.com/qday-io/aevum-starter-kit) (MIT) —
credited here; ArisanChain's contract, tests, UI and scripts are original
work in this repo.

## License

MIT

- Cancel+refund demo (circle 1, cancelled before first pot, both contributors refunded):
  - create: https://explorer-test.qday.info/tx/0x0bd0932a827142180f7431ebedb5bd4a9a53eb5cb54b7e31ec5f7e014ec8d002
  - cancel/refund: https://explorer-test.qday.info/tx/0xeabd945f552814253887f3c06f511165f69cc95049d24db677b004b95bb705dd
- Late-member / releaseExpired demo (circle 2, 60s round, recipient late, pot of 2 tUSD8 paid in released, missed round recorded on-chain):
  - create: https://explorer-test.qday.info/tx/0xd9d49a4dfb66d094e577376de8591abb8acb3c06e0ceffda143ba8c995349578
  - releaseExpired: https://explorer-test.qday.info/tx/0x66893b02ad2b8d8675aabfcb4025c2c477577c7fb455e19204491c4917de2783
