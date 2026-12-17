# Token Vesting Vault

Token Vesting Vault is a Solidity smart contract designed to distribute ERC-20 tokens to multiple beneficiaries over a predefined period of time.

The contract supports cliff periods, linear vesting, optional revocation, and beneficiary transfers. It can be used for distributing tokens among team members, investors, and advisors.

## Tech Stack

- Solidity 0.8.x
- OpenZeppelin Contracts v5
- Foundry

## Features

- Multiple vesting schedules within a single vault
- Configurable cliff and vesting duration
- Linear token distribution
- Optional schedule revocation
- Transferable vesting schedules
- Withdrawal of unallocated tokens
- Protection against reentrancy and over-allocation
- Unit, fuzz, and invariant testing

## Vesting Mechanism

The amount of vested tokens depends on the current timestamp, the start date, the cliff period, and the total vesting duration.

```text
t <  start + cliff       → vested = 0
t >= start + duration    → vested = total
otherwise                → vested = total * (t - start) / duration
```

Where `t` represents the current block timestamp or the revocation timestamp if the schedule has been revoked.

Tokens accumulate from the beginning of the vesting period. Once the cliff ends, all accumulated tokens become available immediately. The remaining tokens are unlocked linearly until the end of the schedule.

### Example

Consider a vesting schedule with the following parameters.

- Total allocation — 1,000,000 tokens
- Cliff period — 12 months
- Vesting duration — 48 months

| Month | Vested Tokens | Percentage |
|-------|--------------:|-----------:|
| 0–11  | 0             | 0%         |
| 12    | 250,000       | 25%        |
| 24    | 500,000       | 50%        |
| 36    | 750,000       | 75%        |
| 48+   | 1,000,000     | 100%       |

After the first 12 months, 25% of the total allocation becomes available. The remaining 75% is gradually unlocked over the next 36 months.

## Contract Functions

| Function | Access | Description |
|----------|--------|-------------|
| `createSchedule()` | Owner | Creates a new vesting schedule using available tokens |
| `vestedAmount()` | Public | Returns the total amount of vested tokens |
| `releasable()` | Public | Returns the amount currently available for withdrawal |
| `release()` | Public | Transfers available tokens to the beneficiary |
| `revoke()` | Owner | Revokes a revocable schedule and returns unvested tokens |
| `withdrawUnallocated()` | Owner | Withdraws tokens that have not been allocated |
| `schedulesOf()` | Public | Returns all schedule IDs associated with an address |
| `transferSchedule()` | Beneficiary | Transfers a vesting schedule to another address |

## Project Structure

```text
token-vesting-vault/
├── src/
│   └── VestingVault.sol
├── test/
│   ├── VestingVault.t.sol
│   ├── invariant/
│   │   └── VestingInvariant.t.sol
│   └── mocks/
│       ├── CallbackToken.sol
│       └── MockERC20.sol
├── foundry.toml
├── setup.sh
└── README.md
```

## Installation

Make sure [Foundry](https://getfoundry.sh/) is installed on your system.

Clone the repository.

```bash
git clone https://github.com/AtakOskonbaev/token-vesting-vault.git
cd token-vesting-vault
```

Run the setup script to install dependencies, compile the contracts, and execute the tests.

```bash
./setup.sh
```

Alternatively, you can build the project manually after installing the dependencies.

```bash
forge build
```

## Testing

Run the complete test suite.

```bash
forge test -vvv
```

Generate a coverage report.

```bash
forge coverage
```

The project includes more than 20 unit tests, a fuzz test, and two invariant tests.

### Unit Tests

- Vesting calculations and rounding
- Cliff and duration boundary conditions
- Retroactive vesting schedules
- Multiple token releases
- Schedule revocation at different stages
- Prevention of token over-allocation
- Access control
- Reentrancy protection using a callback token

### Fuzz Testing

Fuzz testing verifies that the vested amount never exceeds the total allocation and never decreases as time progresses.

### Invariant Testing

Two accounting properties are continuously checked during invariant testing.

- The vault balance must always cover all outstanding allocations.
- `totalAllocated` must equal the sum of all remaining token obligations across vesting schedules.

## Security Considerations

### Access Control

The contract uses OpenZeppelin's `Ownable` implementation to restrict administrative operations.

The owner can create schedules, revoke eligible schedules, and withdraw unallocated tokens.

Beneficiaries can transfer their own schedules to another address. Anyone can trigger a token release, but the funds are always transferred to the designated beneficiary.

### Reentrancy Protection

The contract uses `ReentrancyGuard` together with the Checks-Effects-Interactions pattern.

Internal accounting variables are updated before external token transfers are performed.

### Token Allocation

The vault checks whether sufficient unallocated tokens are available before creating a new vesting schedule.

```solidity
balance - totalAllocated >= amount
```

This prevents the contract from allocating more tokens than it holds.

### Arithmetic and Precision

Solidity 0.8.x provides built-in overflow and underflow checks. Timestamp calculations use `uint256`, and vesting calculations perform multiplication before division to minimize precision loss.

### Token Transfers

OpenZeppelin's `SafeERC20` library is used to handle ERC-20 transfers, including tokens with non-standard return values.

### Owner Privileges

If the owner's private key is compromised, an attacker could revoke eligible schedules and withdraw their unvested portions.

Already vested tokens and non-revocable allocations remain protected under the intended contract logic.

For production deployments, a multisig wallet or timelock is recommended for administrative operations.

## Limitations

- Each vault supports a single ERC-20 token.
- Partial revocation is not supported.
- Fee-on-transfer and rebasing tokens are not supported.
- Renouncing ownership may permanently lock unallocated tokens.
- Large numbers of schedules associated with a single address may increase query costs.
- Vesting calculations depend on `block.timestamp`.

## Dependencies

- [OpenZeppelin Contracts](https://github.com/OpenZeppelin/openzeppelin-contracts)
- [Forge Standard Library](https://github.com/foundry-rs/forge-std)
- [Foundry](https://github.com/foundry-rs/foundry)
