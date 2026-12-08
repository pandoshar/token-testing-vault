

# Token Vesting Vault

![tests](https://github.com/<your-github-username>/token-vesting-vault/actions/workflows/test.yml/badge.svg)

A single ERC-20 vault that releases tokens to many beneficiaries (team, investors, advisors) over time, with a cliff, linear unlock, optional revocation, and a small web UI.

## How vesting works

Each schedule has `start`, `cliff` and `duration`, all measured from `start`. Nothing unlocks before `start + cliff`. When the cliff ends, everything accrued since `start` unlocks at once, then the rest unlocks linearly until `start + duration`.

```
vested(t) = 0                                   if t <  start + cliff
          = total                               if t >= start + duration
          = total * (t - start) / duration      otherwise (rounded down)
```

Example: 1,000,000 tokens, 12-month cliff, 48 months in total.

| Month | Vested | % | Note |
|---:|---:|---:|---|
| 0–11 | 0 | 0 % | cliff |
| 12 | 250,000 | 25 % | cliff ends: 12/48 unlocks at once |
| 24 | 500,000 | 50 % | linear |
| 36 | 750,000 | 75 % | linear |
| 48+ | 1,000,000 | 100 % | fully vested |

```
tokens
 1.00M |                                          *------
 0.75M |                               *
 0.50M |                    *
 0.25M |         *   <- cliff ends: 25 % unlocks at once
 0.00M |*********
       +---------+----------+----------+----------+------
       0        12         24         36         48   months
```

## Contract API

| Function | Who | What it does |
|---|---|---|
| `createSchedule(beneficiary, amount, start, cliff, duration, revocable)` | owner | Creates a schedule backed by tokens already in the vault. `start` may be in the past. |
| `vestedAmount(id)` / `releasable(id)` | anyone (view) | Vested so far / available to claim now. |
| `release(id)` | anyone | Pays the releasable amount **to the beneficiary** (keeper bots can trigger it). |
| `revoke(id)` | owner | Returns the unvested part to the owner and freezes vesting. The vested part stays claimable. |
| `withdrawUnallocated(to)` | owner | Rescues tokens that nobody was promised (`balance − totalAllocated`). |
| `schedulesOf(beneficiary)` | anyone (view) | Schedule ids of an address. |
| `transferSchedule(id, newBeneficiary)` | beneficiary | Moves a schedule to a new wallet; released amount is kept. |

All public functions have NatSpec comments. Errors are custom error types (`InsufficientUnallocated`, `NothingToRelease`, …), which are cheaper than revert strings.

## Project layout

```
src/VestingVault.sol             the contract
test/VestingVault.t.sol          unit + fuzz tests
test/VestingVault.invariant.t.sol  invariant tests (random action sequences)
test/mocks/                      demo ERC-20, callback (ERC-777-like) token, reentrancy attacker
script/Deploy.s.sol              deploy script (demo token or an existing token)
scripts/schedule.ts              prints the unlock calendar of a schedule (ethers v6)
frontend/index.html              web UI (MetaMask + ethers v6, no build step)
.github/workflows/test.yml       CI: build + tests on every push
```

## Run the tests

Requires [Foundry](https://book.getfoundry.sh/getting-started/installation).

```bash
forge install foundry-rs/forge-std OpenZeppelin/openzeppelin-contracts@v5.1.0
forge build
forge test -vvv
forge coverage --report summary
forge snapshot            # gas report into .gas-snapshot
```

Test results and coverage:

```
<paste the output of `forge test` and `forge coverage --report summary` here>
```

What the tests cover:

- **Formula:** before start, inside the cliff, exactly at the cliff, middle, end, after end; rounding down (1000 over 3 s → 333 / 666 / 1000); retroactive start; cliff == duration.
- **Release:** several releases add up to exactly `total`; anyone can call, the beneficiary is paid; reverts when nothing is releasable or the id is unknown.
- **Reentrancy:** a token with a transfer callback (like ERC-777) lets a malicious beneficiary call `release` again during the payout. The second call fails and the attacker gets only the vested amount.
- **Revoke:** before the cliff, in the middle, after a partial release, after the end (returns 0); vesting stays frozen ten years later; guards (not revocable, already revoked, not owner).
- **Accounting:** the owner cannot promise more than the vault holds; revoke and release free the allocation; `withdrawUnallocated` never touches promised tokens.
- **Access control:** strangers cannot create, revoke, withdraw or move schedules; even the owner cannot move a beneficiary's schedule.
- **Fuzz:** `vestedAmount ≤ total` and never decreases over time; random releases never pay more than `total` and pay exactly `total` at the end; revoke at a random moment splits tokens exactly between owner and beneficiary.
- **Invariants** (random sequences of create / release / revoke / transfer / donate / withdraw / time jumps):
  `balance ≥ totalAllocated`, and `totalAllocated == Σ (cap − released)` where `cap` is `total`, or the frozen vested amount for revoked schedules.

## Run locally with the web UI

```bash
# terminal 1: local chain
anvil

# terminal 2: deploy demo token + vault (anvil's first account becomes the owner)
forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80

# terminal 3: serve the UI
npx serve frontend -l 5173      # or: python3 -m http.server 5173 -d frontend
```

Open http://localhost:5173, click **Add Anvil network to wallet**, import anvil's first private key into MetaMask (test key, never use it on a real network), connect, paste the vault address and click **Load**. Then:

1. **Send to vault** (funds the vault with demo tokens).
2. Pick a preset (e.g. *Demo: 1 min cliff, 5 min*), enter a beneficiary, **Create schedule**. The chart previews the unlock curve.
3. Use **+1 min / +1 day / +1 year** to move the local chain's time and watch the schedule unlock; press **Release**, **Revoke** or **Transfer…**.

Print a schedule's calendar from the terminal:

```bash
npm install
RPC_URL=http://127.0.0.1:8545 VAULT=0x... SCHEDULE_ID=1 npm run schedule
```

## Deploy to Sepolia

```bash
cp .env.example .env   # fill SEPOLIA_RPC_URL and ETHERSCAN_API_KEY
source .env
forge script script/Deploy.s.sol --rpc-url sepolia --broadcast --verify --private-key <your test wallet key>
```

Set `TOKEN=0x...` in `.env` to vest an existing token instead of deploying the demo one.

Verified contract: `<add the Etherscan link after deploying>`

## Security model

**Roles**

- **Owner** (project team): creates schedules, revokes revocable ones, withdraws tokens that were never promised.
- **Beneficiary**: receives tokens and may move its schedule to a new address.
- **Anyone**: may call `release`; tokens always go to the beneficiary, never to the caller.

**If the owner is malicious or its key is stolen**, the attacker can:

- revoke every *revocable* schedule and take the **unvested** part of it;
- withdraw tokens that are not promised to anyone;
- create new schedules from unpromised tokens.

The attacker **cannot**: take tokens that are already vested (they stay claimable after revoke), touch non-revocable schedules, withdraw promised tokens through `withdrawUnallocated`, redirect a `release`, or move a beneficiary's schedule. Beneficiaries who need protection from the owner should ask for `revocable = false`. In production the owner should be a multisig (e.g. Safe), ideally behind a timelock.

**Risks addressed**

- **Reentrancy:** `release`, `revoke` and `withdrawUnallocated` follow Checks-Effects-Interactions and are `nonReentrant`. Tested with a callback token.
- **Over-promising:** `createSchedule` reverts unless the vault holds enough unpromised tokens. Invariant-tested: `balance ≥ totalAllocated`.
- **Overflow / precision:** Solidity 0.8 checked math; `start + duration` is computed in `uint256`; `Math.mulDiv` multiplies before dividing with a 512-bit intermediate, so `total × elapsed` cannot overflow and rounding is always down.
- **Revocation:** vesting is frozen at `revokedAt`, so a revoked beneficiary cannot claim more later.
- **Unsafe ERC-20s:** `SafeERC20` handles tokens that return no boolean.

**Risks not addressed**

- **A compromised owner** can revoke unvested tokens of revocable schedules (see above).
- **Beneficiary key loss:** if a beneficiary loses its key, nobody can move the schedule; tokens stay claimable only to that address.
- **Timestamp manipulation:** validators can shift `block.timestamp` by a few seconds; negligible for vesting periods of months.
- **Unbounded `schedulesOf` list:** an owner creating thousands of schedules for one address makes `transferSchedule` for that address expensive (O(n) removal).

## Known limitations

- **Fee-on-transfer and rebasing tokens are not supported.** The vault assumes it receives exactly what is sent. With a negatively rebasing token the balance can fall below `totalAllocated`; `_unallocated()` then returns 0 instead of reverting, but late claimers may be short.
- The vault holds a single token, set at deployment.
- No partial release: `release` always pays the full releasable amount.
- Revoked unvested tokens go to the current `owner()`, not to a configurable treasury.
- `schedulesOf` order is not stable after `transferSchedule` (swap-and-pop).


╭----------+----------+-------+---------+----------╮
| Contract | Selector | Calls | Reverts | Discards |
+==================================================+
| Handler  | create   | 1163  | 0       | 0        |
|----------+----------+-------+---------+----------|
| Handler  | donate   | 1188  | 0       | 0        |
|----------+----------+-------+---------+----------|
| Handler  | release  | 1204  | 0       | 0        |
|----------+----------+-------+---------+----------|
| Handler  | revoke   | 1180  | 0       | 0        |
|----------+----------+-------+---------+----------|
| Handler  | transfer | 1133  | 0       | 0        |
|----------+----------+-------+---------+----------|
| Handler  | warp     | 1188  | 0       | 0        |
|----------+----------+-------+---------+----------|
| Handler  | withdraw | 1136  | 0       | 0        |
╰----------+----------+-------+---------+----------╯

Suite result: ok. 1 passed; 0 failed; 0 skipped; finished in 8.91s (8.91s CPU time)

Ran 1 test for test/invariant/VestingVault.invariant.t.sol:VestingVaultInvariantTest
[PASS]
VestingVaultInvariantTest invariants:
[PASS] invariant_AllocatedEqualsOutstanding
[PASS] invariant_BalanceCoversAllocation
[PASS] invariant_ReleasedLeVestedLeTotal
[PASS] invariant_ScheduleListsAreConsistent
 VestingVaultInvariantTest invariants (runs: 128, calls: 8192, reverts: 0)

╭----------+---------------------+-------+---------+----------╮
| Contract | Selector            | Calls | Reverts | Discards |
+=============================================================+
| Handler  | createSchedule      | 1182  | 0       | 0        |
|----------+---------------------+-------+---------+----------|
| Handler  | donate              | 1211  | 0       | 0        |
|----------+---------------------+-------+---------+----------|
| Handler  | release             | 1219  | 0       | 0        |
|----------+---------------------+-------+---------+----------|
| Handler  | revoke              | 1168  | 0       | 0        |
|----------+---------------------+-------+---------+----------|
| Handler  | transferSchedule    | 1126  | 0       | 0        |
|----------+---------------------+-------+---------+----------|
| Handler  | warp                | 1172  | 0       | 0        |
|----------+---------------------+-------+---------+----------|
| Handler  | withdrawUnallocated | 1114  | 0       | 0        |
╰----------+---------------------+-------+---------+----------╯

Suite result: ok. 1 passed; 0 failed; 0 skipped; finished in 18.59s (18.58s CPU time)

Ran 3 test suites in 18.59s (28.35s CPU time): 30 tests passed, 0 failed, 0 skipped (30 total tests)

╭----------------------+-----------------+-----------------+----------------+-----------------╮
| File                 | % Lines         | % Statements    | % Branches     | % Funcs         |
+=============================================================================================+
| src/VestingVault.sol | 100.00% (74/74) | 100.00% (94/94) | 95.65% (22/23) | 100.00% (13/13) |
|----------------------+-----------------+-----------------+----------------+-----------------|
| Total                | 100.00% (74/74) | 100.00% (94/94) | 95.65% (22/23) | 100.00% (13/13) |
╰----------------------+-----------------+-----------------+----------------+-----------------╯
