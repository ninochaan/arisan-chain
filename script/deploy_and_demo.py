#!/usr/bin/env python3
"""Deploy ArisanChain to Aevum testnet (chain 44005, legacy txs) and run demo.
Reads wallets from ../../.wallets.json (chmod 600, never committed).
Requires deployer funded via Discord /faucet (1 tQDAY + 5 tUSD8).
"""
import json, os, sys, time
sys.path.insert(0, "/home/hatch/.local/lib/python3.12/site-packages")
from web3 import Web3

RPC = "https://rpc-test.qday.info"
TUSD8 = "0x456569838f1d43009A91ebA4263147Afd7233483"
BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LANE = os.path.dirname(os.path.dirname(BASE))

w3 = Web3(Web3.HTTPProvider(RPC, request_kwargs={"timeout": 60, "headers": {"User-Agent": "Mozilla/5.0", "Content-Type": "application/json"}}))
for _i in range(10):
    try:
        assert w3.eth.chain_id == 44005; break
    except Exception as e:
        print("rpc retry", e, flush=True); time.sleep(5)
wallets = json.load(open(os.path.join(LANE, ".wallets.json")))
artifact = json.load(open(os.path.join(BASE, "out/ArisanChain.sol/ArisanChain.json")))
abi, bytecode = artifact["abi"], artifact["bytecode"]["object"]
erc20_abi = json.loads('[{"name":"transfer","type":"function","inputs":[{"name":"to","type":"address"},{"name":"amount","type":"uint256"}],"outputs":[{"name":"","type":"bool"}]},{"name":"approve","type":"function","inputs":[{"name":"spender","type":"address"},{"name":"amount","type":"uint256"}],"outputs":[{"name":"","type":"bool"}]},{"name":"balanceOf","type":"function","inputs":[{"name":"a","type":"address"}],"outputs":[{"name":"","type":"uint256"}],"stateMutability":"view"}]')
token = w3.eth.contract(address=TUSD8, abi=erc20_abi)
record = {"chain_id": 44005, "txs": {}}

def _retry(fn, what):
    for i in range(12):
        try: return fn()
        except Exception as e:
            print(what, "retry", i, e, flush=True); time.sleep(6)
    raise RuntimeError(what)

def send(acct, tx, label):
    tx["nonce"] = _retry(lambda: w3.eth.get_transaction_count(acct.address), label+" nonce")
    tx["chainId"] = 44005
    tx["gasPrice"] = 1_000_000_000  # legacy type-0, fixed 1 gwei (eth_gasPrice flaky)
    tx.pop("maxFeePerGas", None); tx.pop("maxPriorityFeePerGas", None)
    if "gas" not in tx:
        tx["gas"] = int(_retry(lambda: w3.eth.estimate_gas(tx), label+" estimate") * 1.3)
    signed = w3.eth.account.sign_transaction(tx, acct.key)
    h = _retry(lambda: w3.eth.send_raw_transaction(signed.raw_transaction), label+" send")
    rc = _retry(lambda: w3.eth.wait_for_transaction_receipt(h, timeout=180), label+" receipt")
    assert rc.status == 1, (label, h.hex())
    record["txs"][label] = "0x" + h.hex().removeprefix("0x")
    print(label, record["txs"][label], "block", rc.blockNumber, flush=True)
    return rc

accts = {k: w3.eth.account.from_key(v["private_key"]) for k, v in wallets.items()}
dep = accts["deployer"]
print("deployer", dep.address)
print("tQDAY wei", w3.eth.get_balance(dep.address), "tUSD8", token.functions.balanceOf(dep.address).call())
if w3.eth.get_balance(dep.address) == 0:
    sys.exit("PENDING-FAUCET: deployer has 0 tQDAY")

# deploy
factory = w3.eth.contract(abi=abi, bytecode=bytecode)
rc = send(dep, factory.constructor(TUSD8).build_transaction({"from": dep.address}), "deploy")
addr = rc.contractAddress
record["contract"] = addr
print("CONTRACT", addr)
arisan = w3.eth.contract(address=addr, abi=abi)

# fund members: 0.05 tQDAY gas + 1 tUSD8 each (contribution = 1 tUSD8)
CONTRIB = 1_000_000  # 1 tUSD8 each; Discord faucet landed 5 tUSD8
for name in ("member2", "member3"):
    m = accts[name]
    send(dep, {"from": dep.address, "to": m.address, "value": Web3.to_wei(0.05, "ether"), "gas": 21000}, f"gas-{name}")
    send(dep, token.functions.transfer(m.address, CONTRIB).build_transaction({"from": dep.address}), f"tusd8-{name}")

members = [dep.address, accts["member2"].address, accts["member3"].address]
record["members"] = members
send(dep, arisan.functions.createCircle(members, CONTRIB, 86400).build_transaction({"from": dep.address}), "create-circle-0")
for name in ("deployer", "member2", "member3"):
    a = accts[name]
    send(a, token.functions.approve(addr, CONTRIB).build_transaction({"from": a.address}), f"approve-{name}")
    send(a, arisan.functions.contribute(0).build_transaction({"from": a.address}), f"contribute-{name}")


# rounds 2 and 3: full rotation (pot to member2, then member3)
for rnd in (2, 3):
    for name in ("member2", "member3"):
        m = accts[name]
        bal = token.functions.balanceOf(m.address).call()
        if bal < CONTRIB:
            send(dep, token.functions.transfer(m.address, CONTRIB - bal).build_transaction({"from": dep.address}), f"topup-r{rnd}-{name}")
    for name in ("deployer", "member2", "member3"):
        a = accts[name]
        send(a, token.functions.approve(addr, CONTRIB).build_transaction({"from": a.address}), f"approve-r{rnd}-{name}")
        send(a, arisan.functions.contribute(0).build_transaction({"from": a.address}), f"contribute-r{rnd}-{name}")
    print(f"after round {rnd}", arisan.functions.getCircle(0).call(), flush=True)

print("circle", arisan.functions.getCircle(0).call())
for name, a in accts.items():
    print(name, "tUSD8 balance", token.functions.balanceOf(a.address).call())
with open(os.path.join(LANE, "DEPLOYMENT.json"), "w") as f:
    json.dump(record, f, indent=2)
print(json.dumps(record, indent=2))
