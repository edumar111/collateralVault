# CollateralVault

[![CI](https://github.com/edumar111/collateralVault/actions/workflows/test.yml/badge.svg)](https://github.com/edumar111/collateralVault/actions/workflows/test.yml)

A CDP-style lending protocol on **Arbitrum One**: deposit ETH as collateral and borrow **vUSD**, a stablecoin minted by the vault. Prices come from Chainlink, with an L2 sequencer-uptime check. Built with Foundry, deployed on mainnet, administered by a 2-of-3 Safe.

**Live dApp:** https://collateral-vault-arbitrum.vercel.app

> **Unaudited demo.** The contracts are extensively tested (unit, fuzz, invariant, mutation and symbolic testing, plus fork tests against Arbitrum One) but have **not** been externally audited. Total borrowing is capped at 1,000 vUSD. Only deposit what you can afford to lose.

---

## Deployments (Arbitrum One)

| Contract | Address |
|---|---|
| **CollateralVault** (v2, active) | [`0x4eF5d520A851f18f63dE3fe051592D981ED03F87`](https://arbiscan.io/address/0x4eF5d520A851f18f63dE3fe051592D981ED03F87#code) |
| **VaultUSD** (vUSD) | [`0xA07E235ed334e7ac3B1B1950496A6A45b68f780f`](https://arbiscan.io/address/0xA07E235ed334e7ac3B1B1950496A6A45b68f780f#code) |
| **ChainlinkOracle** | [`0x90800ebC3A4af1E36D40c959306c78B5ce1d4039`](https://arbiscan.io/address/0x90800ebC3A4af1E36D40c959306c78B5ce1d4039#code) |
| **Admin** (2-of-3 Safe) | [`0x14aAD59c9451e179fbe1c9537655E6157424b051`](https://arbiscan.io/address/0x14aAD59c9451e179fbe1c9537655E6157424b051) |
| CollateralVault v1 (paused) | [`0x8E66255C021B964ca51B47c97d6761F3d01adB63`](https://arbiscan.io/address/0x8E66255C021B964ca51B47c97d6761F3d01adB63) |

All contracts are verified on Arbiscan. Deployment records: [`deployments/42161.json`](deployments/42161.json) (v2) and [`deployments/42161-v1.json`](deployments/42161-v1.json).

**Why v2:** v1 had a flaw found after deployment: the protocol's last borrower could never fully repay (see [Closing a position](#closing-a-position)). v2 fixes it; v1 is paused and held no funds.

### Ecosystem
| Project | Role | Address |
|---|---|---|
| **CollateralVault** (this repo) | Borrow vUSD against ETH | `0x4eF5…3F87` |
| [vUSD Staking Vault](https://github.com/edumar111/vusd-staking-vault) | Stake vUSD as svUSD (ERC-4626) and earn most of the interest borrowers pay, streamed over 7 days | [`0x8b8B…9564`](https://arbiscan.io/address/0x8b8BbFCFFe92140A63F10dC09B28fc516e179564#code) |
| [vUSD PSM Swap](https://github.com/edumar111/vusd-psm-swap) | Swap vUSD ↔ USDC at exactly 1:1 from treasury reserves, with a daily net limit | [`0xF217…D0DC`](https://arbiscan.io/address/0xF217783704cB00D3689Ea815a5923c72dd9Dd0DC#code) |

Borrowers turn vUSD into USDC through the PSM; savers buy vUSD there and stake it; the interest borrowers pay funds the stakers' yield, with 10% kept by the treasury as a reserve. All three contracts are owned by the same 2-of-3 Safe.

---

## How it works

```mermaid
flowchart LR
    U[User] -- "deposit ETH / borrow vUSD<br/>repay / withdraw" --> V[CollateralVault]
    L[Liquidator] -- "liquidate (HF < 1)" --> V
    V -- "mint / burn" --> T[VaultUSD vUSD]
    V -- "getLatestPrice()" --> O[ChainlinkOracle]
    O --> F[Chainlink ETH/USD]
    O --> S[Chainlink L2 Sequencer Uptime]
    V -- "interest (vUSD)" --> TR[Treasury = Safe]
    A[Safe 2-of-3] -. "pause, tune capped params" .-> V
```

### Risk parameters
| Parameter | Value | Meaning |
|---|---|---|
| Max loan-to-value | 50% | Borrowing and withdrawing must keep debt ≤ 50% of collateral value |
| Liquidation threshold | 65% | Health factor = collateral × 65% / debt; liquidatable below 1 |
| Liquidation bonus | 5% | Extra collateral a liquidator receives |
| Close factor | 50% | Max share of a debt liquidated per call (100% for debts under 20 vUSD) |
| Minimum debt | 10 vUSD | No dust positions |
| Stability fee | 3.5% / year | Owner-adjustable, capped at 20% (raised from 2% on 2026-12-05, before any debt existed) |
| Debt ceiling | 1,000 vUSD | Owner-adjustable, capped at 10M |

### Interest
Debt is stored *normalized* by a global rate index (27 decimals) that grows every second with the stability fee — the same mechanism used by Aave, Compound and MakerDAO. Interest is minted as vUSD to the treasury. All USD values use 18 decimals, and rounding always favors the protocol.

### Oracle
`ChainlinkOracle` adapts Chainlink's ETH/USD feed and **reverts instead of returning a bad price**:
- rejects non-positive answers and prices older than the feed's heartbeat (1,755 s) plus 5 minutes;
- blocks prices while the **Arbitrum sequencer is down** and for a 1-hour grace period after it restarts, so users can react before liquidations resume;
- converts 8 decimals to 18.

Repaying and withdrawing collateral that backs no debt never touch the oracle, so they keep working if it is down.

### Closing a position
Interest is minted to the treasury, so a borrower always holds a little less vUSD than they owe. Normally they buy the difference on a market, as in any CDP. Without a market — or for the protocol's last borrower — that was impossible in v1.

In v2, **`repay(type(uint256).max)` ("Repay all") covers the shortfall with the treasury's interest vUSD, and pays the treasury the same value in ETH from the borrower's collateral** at the Chainlink price, rounded up. Closing always works, interest is always paid in full, and every vUSD stays backed. Verified on mainnet with a real borrow/repay cycle.

### Admin powers (deliberately narrow)
The owner (a 2-of-3 Safe) can only: adjust the debt ceiling and stability fee within hard caps, set the guardian, and pause/unpause. It **cannot** change the oracle, move user funds or mint vUSD; renouncing ownership is disabled. A guardian can pause but not unpause. **A pause never traps funds:** deposits (to defend a position), repayments, liquidations and debt-free withdrawals keep working.

---

## Security

| Technique | Result |
|---|---|
| Unit, fuzz and fork tests | **156 tests**; **100% line, statement, branch and function coverage** of `src/` (non-fork tests) |
| Invariant testing (stateful fuzzing) | **11 invariants** over random sequences of deposits, loans, repayments, liquidations, price moves and time jumps; deep campaign of **200,000 calls** and 300,000 fuzz inputs with 0 failures |
| Mutation testing (`slither-mutate`) | Every non-equivalent mutant killed. It exposed real test gaps — 20 in the full campaign (e.g. no test checked that interest is minted inside `borrow`/`repay`) and 10 more in the v2 code (exact boundaries, emitted events) — all closed |
| Formal verification (Halmos) | 7 properties proven for all inputs: admin-only access, vault-only mint/burn, who can pause, withdrawal bounds, and oracle soundness, staleness and decimal scaling |
| Static analysis | Slither: 0 findings (remaining detectors justified inline); `forge lint`: 0; Semgrep (Decurity rules): informational only |
| Manual review | Threat model and checklist; 2 low-severity findings, both fixed (one required v2) |
| Fork tests | Against real Chainlink feeds, the real Safe contracts and a full mainnet deployment rehearsal |
| Frontend | `npm audit` 0 vulnerabilities, Semgrep clean, strict security headers with a CSP that limits network calls to the Arbitrum RPC and blocks framing |

### Known limitations
- **Bad debt is not socialized:** if collateral falls below debt before liquidation, the remainder stays unbacked. The low debt ceiling bounds it.
- **No timelock** on parameter changes (capped, and behind a 2-of-3 Safe).
- **Peg** relies on overcollateralization, borrower arbitrage and the PSM's reserves; there are no redemptions, so a fully drained PSM leaves only the arbitrage.
- **Not upgradeable** by design: fixes require a new deployment, as with v2.
- A sequencer outage freezes liquidations for its duration plus the grace period (Chainlink's recommended design).

---

## Development

Requires [Foundry](https://book.getfoundry.sh/) and, for the dApp, Node.js.

```shell
git clone --recursive https://github.com/edumar111/collateralVault.git
cd collateralVault
forge build
forge test                    # fork tests are skipped unless ARBITRUM_RPC_URL is set
```

| Task | Command |
|---|---|
| Single test | `forge test --match-test <name> -vvv` |
| Fork tests (Arbitrum One / Sepolia) | set `ARBITRUM_RPC_URL` / `ARBITRUM_SEPOLIA_RPC_URL` in `.env` (see `.env.example`), then `forge test --match-path 'test/fork/*'` |
| Invariant campaign | `forge test --match-path 'test/invariant/*' -vv` |
| Deep fuzz campaign | `FOUNDRY_FUZZ_RUNS=50000 FOUNDRY_INVARIANT_RUNS=2000 FOUNDRY_INVARIANT_DEPTH=100 forge test --match-test 'testFuzz_\|invariant_' --no-match-path 'test/fork/*'` |
| Coverage | `forge coverage --no-match-path 'test/{fork,gas}/*'` |
| Gas benchmark | `forge test --match-path test/gas/GasBenchmark.t.sol --isolate` (writes `snapshots/`) |
| Static analysis | `slither .` (config in `slither.config.json`) |
| Symbolic proofs | `FOUNDRY_DYNAMIC_TEST_LINKING=false halmos --contract SymbolicVaultTest --solver z3` |
| Format | `forge fmt` (CI runs `forge fmt --check`) |

### Gas (optimizer on, 200 runs; each call measured as its own transaction)
| Operation | Gas |
|---|---|
| deposit (first / again) | 59,613 / 36,013 |
| borrow (first / with interest accrual) | 134,750 / 115,578 |
| repay (partial / all) | 55,659 / 53,654 |
| withdraw (no debt / with debt) | 37,175 / 67,907 |
| liquidate | 93,919 |

Hot storage is packed (rate index, last accrual and fee share one slot), and the reentrancy guard uses transient storage. On Arbitrum a borrow costs well under a cent.

### Deploy
```shell
OWNER=<safe> forge script script/Deploy.s.sol --rpc-url arbitrum \
  --account deployer --sender <deployer> --broadcast --verify
```
Optional environment: `OWNER` (gets a two-step ownership transfer it must accept), `TREASURY` (defaults to `OWNER`), `GUARDIAN` (defaults to the deployer) and `DEBT_CEILING` in whole vUSD (defaults to 1,000 on Arbitrum One). The script writes `deployments/<chainId>.json`, including the real L2 block (on Arbitrum, `block.number` is the L1 block). Scripts to create and drive a Safe without its web app (`script/CreateSafe.s.sol`, `script/SafeExec.s.sol`) cover networks the Safe UI does not support, such as Arbitrum Sepolia.

### dApp
```shell
cd frontend
npm install
npm run dev        # http://localhost:3000
```
Next.js 16, wagmi 3, viem and Tailwind 4. Every action validates the amount with the vault's own math, previews the resulting health factor and **simulates the transaction before asking for a signature**. The app never requests token approvals or message signatures. ABIs and addresses are generated from the Foundry build with `npm run generate`.

---

## Repository layout

```
src/
  CollateralVault.sol        vault: collateral, debt, interest, liquidations
  VaultUSD.sol               vUSD (only the vault can mint and burn)
  oracles/ChainlinkOracle.sol
script/                      deployment and Safe helper scripts
test/
  *.t.sol                    unit and fuzz tests
  invariant/                 stateful fuzzing handler and invariants
  fork/                      Arbitrum One / Sepolia fork tests
  halmos/                    symbolic properties
  gas/                       gas benchmark
deployments/                 deployment records
frontend/                    the dApp
```

## License

The Solidity sources are released under the MIT license (see their SPDX headers).
