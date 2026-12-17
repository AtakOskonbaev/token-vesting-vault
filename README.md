# Token Vesting Vault

A single ERC-20 vault that releases tokens to many beneficiaries (team, investors, advisors) on a **cliff + linear** schedule, with optional revocation by the project owner.

Built with Solidity 0.8, OpenZeppelin v5 (`Ownable`, `SafeERC20`, `ReentrancyGuard`) and Foundry.

## How vesting works

```
t <  start + cliff       ->  vested = 0
t >= start + duration    ->  vested = total
otherwise                ->  vested = total * (t - start) / duration      (rounds down)
```

`t` is `block.timestamp`, or the revocation time if the schedule was revoked. The cliff does **not** shift the linear curve: when the cliff ends, everything accrued since `start` unlocks at once.

Example: 1,000,000 tokens, 12-month cliff, 48-month total duration.

| Month | Vested | Unlocked this period |
|---|---|---|
| 0–11 | 0 | 0 |
| 12 (cliff ends) | 250,000 | 250,000 (one jump) |
| 24 | 500,000 | linear |
| 36 | 750,000 | linear |
| 48+ | 1,000,000 | linear, then capped |

```
vested
1.00M |                                    ________
0.75M |                            _______/
0.50M |                    _______/
0.25M |            |______/
    0 |____________|
      0           12          24          36          48  months
                cliff
```

## API

| Function | Who | What |
|---|---|---|
| `createSchedule(beneficiary, amount, start, cliff, duration, revocable)` | owner | creates a schedule backed by unallocated tokens in the vault |
| `vestedAmount(id)` / `releasable(id)` | anyone | view the formula |
| `release(id)` | anyone | pays `releasable` to the **beneficiary** (bots can trigger it) |
| `revoke(id)` | owner | returns the unvested part to the owner and freezes vesting |
| `withdrawUnallocated(to)` | owner | rescues tokens not promised to anyone |
| `schedulesOf(addr)` | anyone | schedule ids owned by an address |
| `transferSchedule(id, newBeneficiary)` | beneficiary | moves a schedule to a new wallet |

## Running the tests

```bash
./setup.sh          # git init + forge install forge-std & OpenZeppelin, build, test
forge test -vvv     # afterwards
forge coverage      # coverage report
```

The suite has 20+ unit tests, a fuzz test and two invariant tests:

- every row of the spec's formula table, rounding, cliff == duration, retroactive start
- multiple releases add up to exactly `total`
- revoke before the cliff, in the middle, after a partial release and after the end
- over-allocation is impossible
- access control for every privileged function
- re-entrancy with an ERC-777-style callback token
- fuzz: `vestedAmount` never exceeds `total` and never decreases over time
- invariants: `balance >= totalAllocated`, and `totalAllocated` equals what all schedules still owe

## Security model

**Roles.** The owner creates and revokes schedules and withdraws surplus. Beneficiaries can only transfer their own schedule. Anyone can trigger `release`, but tokens always go to the beneficiary.

**If the owner is malicious or the owner key is stolen:**
- they can revoke every *revocable* schedule and take the unvested part. Already vested tokens stay with beneficiaries.
- they **cannot** touch non-revocable schedules, vested tokens or tokens promised to anyone: `withdrawUnallocated` only sends `balance - totalAllocated`.
- mitigation in production: put the owner behind a multisig or timelock, and make investor schedules non-revocable.

**Risks covered:**
- *Re-entrancy:* `nonReentrant` plus Checks → Effects → Interactions. `released` and `totalAllocated` are updated before any transfer. Tested with a callback token.
- *Over-promising:* `createSchedule` requires `balance - totalAllocated >= amount`.
- *Overflow:* Solidity 0.8 checked arithmetic. Time maths is done in `uint256`.
- *Precision:* multiply before divide, always rounding down (the vault never pays more than it owes).
- *Unsafe tokens:* `SafeERC20` handles tokens that return `false` or nothing.

**Not covered:**
- fee-on-transfer and rebasing tokens: the vault's accounting assumes the balance changes by exactly the transferred amount.
- the owner could renounce ownership, leaving surplus tokens stuck (vested tokens are still claimable).
- `schedulesOf` arrays are unbounded. Fine for normal use, but don't give one address thousands of schedules.

## Known limitations

- one token per vault
- revocation is all-or-nothing for the unvested part (no partial revoke)
- timestamps can be nudged by validators by a few seconds, which is irrelevant at vesting time scales
