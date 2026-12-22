# YUZU-98 Protocol (Yuzu Heavy Industries)

Immutable ERC-6551 smart portfolio vaults built natively for **Ink Mainnet (Chain ID 57073)** — pairing 24/7 autonomous rebalancing with hard on-chain loss fences, two-wallet asymmetric custody, and Uniswap v4 liquidity architecture.

- **Web App & Simulator:** [https://yuzu98.ink/app.html](https://yuzu98.ink/app.html)
- **Technical Specification:** [https://yuzu98.ink/docs.html](https://yuzu98.ink/docs.html)
- **Slither v0.11.4 Triage Report:** [`reports/SLITHER_TRIAGE.md`](reports/SLITHER_TRIAGE.md)
- **Pre-Audit Freeze Notes:** [`script/PREAUDIT_FREEZE_2026-11-27.md`](script/PREAUDIT_FREEZE_2026-11-27.md)

---

## Audit Scope & Frozen Architecture (`v1.0-audit-freeze`)

All **17 core contracts** are immutable (zero admin upgrade proxies over user custody) and compile cleanly beneath Ethereum's `24,576 B` EIP-170 runtime limit.

- **Total `src/` nSLOC (28 files):** `5,645`
- **Custom Audit Scope nSLOC:** `5,370` *(excludes `275` lines of unmodified Uniswap v4 `TickMath`, `BitMath`, and `CustomRevert`)*
- **Breakdown:** `4,303` across 14 core contracts | `376` adapters | `502` interfaces | `464` libraries

| Contract | Runtime Size / Limit | Role |
| :--- | :--- | :--- |
| **`YuzuAccount`** | `24,097 / 24,576 B` (`479 B` spare) | ERC-6551 smart vault, Two-Wallet Enclave, Fences `F1–F8`, Claim Relay |
| **`YuzuTreasury`** | `19,699 / 24,576 B` (`4,877 B` spare) | Fee escrow, Slot-2 skims, Uniswap v4 LP, `100%` `$YUZU` buy-and-burn (`0x...dEaD`) |
| **`YuzuCartridge`** | `18,312 / 24,576 B` (`6.1 KB` spare) | Modular Slot-2 yield venues & buy-only `$0`-NAV Tier B (`YuzuEcoDesk`, `3%` 24h cap) |
| **`YuzuSeeder`** | `15,605 / 24,576 B` (`17,033 B` init) | Atomic `0.150 ETH` `50/30/15/5` commissioning & `0.090 ETH` refurbishment loop |
| **`YuzuRegistry`** | `9,809 B` runtime (`32,790 / 49,152 B` init) | Day-0 routes (9 markets / 28 routes), `48h` 3-of-5 Safe timelock (`0h` revoke) |
| **Remaining 12 Contracts** | All EIP-170 Safe | `YuzuToken`, `Yuzu98v2`, `YuzuNavLens`, `YuzuPriceArchive`, `YuzuV3TwapFeed`, `YuzuSocketBay`, `YuzuPoolHook` (`0x2880`), `YuzuDistributor`, `YuzuStrategyRegistry`, `YuzuDefaultRom`, `YuzuRenderer` (100% on-chain SVG), `YuzuAccountCompanion` |

---

## Security Enclave & Hard On-Chain Fences

- **Two-Wallet Asymmetric Custody:** Separates daily rebalancing (Hot Owner or sandboxed Slot-3 AI Session Key) from external exits and parameter loosening (air-gapped Cold Guardian EIP-712 co-sign with monotonic `guardianNonce` + `guardianEpoch`, or vetoable `48h` timelock). Risk tightening and `guardianPanicFreeze()` execute in `0h`.
- **Zero Persistent Approvals:** `YuzuAccount` transfers exact `amountIn` per swap to `YuzuAccountCompanion` with zero standing ERC-20 router allowances.
- **Hard Fences (`F1–F8` + `9.3`):**
  - **F1:** Slot-3 AI session keys have `0%` withdrawal, Claim Relay, or Tier B authority.
  - **F2:** Single whitelisted route per asset pair enforced via `YuzuRegistry`.
  - **F3:** Single-swap notional capped at `20%` of Liquid NAV.
  - **F4:** Oracle freshness + `24/5` equity market guard (crypto remains `24/7`); governance policy prohibits listing any asset with Pyth as its sole price feed.
  - **F5:** Per-trade max loss `1.00%` (`99.00%` NAV retention) + linearly draining `24h` Loss Budget (`300 bps` default, configurable `50–500 bps`).
  - **F6:** Reserved `0.075 ETH` `seedUnits[]` floor untouchable by swaps or Slot-2 collateral.
  - **F7:** 3-state Listing Bolt (`UNBOLTED` / `BOLTED` / `UNBOLTING` with `24h` freeze + `24h` re-bolt cooldown) prevents mid-sale vault rugs and resets old Guardian/AI/Recovery keys on transfer.
  - **F8:** Swap output recipient hard-locked to `address(this)`.
  - **9.3 (`NO_UNIT_IN_VAULT`):** Enforced in `Yuzu98v2._update()` so no Mainframe can be trapped inside another Mainframe's vault.

---

## Economics & Tokenomics

- **Genesis Supply:** `1,000` units (`#0000` Founder HQ excluded from Eco Farm + `#0001`–`#0999` continuous open mint at `0.150 ETH`, zero allowlists or insider discounts).
- **Atomic `50/30/15/5` Commissioning Split (`0.150 ETH`):**
  - `50%` (`0.075 ETH`) seeds the buyer's own vault on block one (`US_BASKET`: 40% WETH / 40% kBTC / 20% USDG, or `NON_US_XSTOCK`: 100% wSPYx).
  - `30%` (`0.045 ETH`) routes to the 3-of-5 Treasury Safe.
  - `15%` (`0.0225 ETH`) pairs with `112,500 $YUZU` into permanent Uniswap v4 LP guarded by `YuzuPoolHook` (`0x2880`).
  - `5%` (`0.0075 ETH`) seeds the weekly `4.00%` WETH Epoch Pool.
- **`$YUZU` Token:** Fixed `1,000,000,000` supply (non-mintable). All protocol `$YUZU` buybacks burn permanently to `0x000000000000000000000000000000000000dEaD`.
- **Refurbishment Loop:** Raiding the `0.075 ETH` seed returns `80%` to the owner, drops weight to `0.00x`, and forfeits `20%` salvage WETH + `100%` seated RAM + unvested 26-week Eco Farm credits to active holders. Gutted shells can be restored via `recommissionMainframe` for `0.090 ETH` (`0.075` fresh seed + `0.0075` WETH Pool + `0.0075` Safe) + `150,000` market `$YUZU`.

---

## Verification & Static Analysis

| Suite | Result | Details |
| :--- | :--- | :--- |
| **Local Non-Fork Unit & Edge Suite** | **118 / 118 PASS** | 15 test files including `YuzuFreezeEdgeCases` (`20/20`) |
| **Stateful Invariant Suite (`YuzuInvariants`)** | **7 / 7 PASS** | `1,024` runs / depth `64` (`65,536` calls per invariant; active claims & sweeps) |
| **Live Ink Mainnet Fork Suite** | **8 / 8 PASS** | Forked at Ink block `62,309,270` (V4 burn, Day-0 oracles, Quotrons & WIRED Claim Relays) |
| **Slither v0.11.4 CI (`src/` only)** | **Triaged Clean** | `303` raw warnings (`43` High, `85` Medium, `139` Low, `36` Info/Opt) — zero exploitable bugs; full report in `reports/SLITHER_TRIAGE.md` |

### Reproducing Locally

```bash
# Build & check EIP-170 runtime bytecode sizes
forge build --sizes

# Run full local non-fork test suite (118 tests)
forge test --no-match-path "test/*Fork*"

# Run stateful invariant suite (7 invariants @ 1,024 runs)
forge test --match-contract YuzuInvariants --fuzz-runs 1024

# Run live Ink Mainnet (57073) fork suite
forge test --match-path "test/*Fork*" --fork-url [https://rpc-gel.inkonchain.com](https://rpc-gel.inkonchain.com)
