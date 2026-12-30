# YUZU-98 Protocol (Yuzu Heavy Industries)

Immutable ERC-6551 smart portfolio vaults for Ink, with policy-bounded agent autonomy, two-wallet custody and on-chain loss fences.

**Status:** live on Ink Sepolia (chain 763373, Dec 27, 2026 deployment). Ink Mainnet (chain 57073) is not deployed yet. YUZU-98 has not had a formal human audit. Treat it as unaudited software.

- **Web app (Sepolia):** [yuzu98.ink/app?mode=sepolia](https://yuzu98.ink/app?mode=sepolia)
- **Technical specification:** [yuzu98.ink/docs](https://yuzu98.ink/docs)
- **Agent skill:** [Yuzu-Heavy-Industries/yuzu98-skill](https://github.com/Yuzu-Heavy-Industries/yuzu98-skill)
- **Security policy, fences and review scope:** [`SECURITY.md`](SECURITY.md)
- **Slither triage:** [`reports/SLITHER_TRIAGE.md`](reports/SLITHER_TRIAGE.md) (dated 2026-12-05, predates later changes)

---

## Custody architecture

- **Vaults.** Each unit is an immutable ERC-6551 smart vault (`YuzuAccount`). There are no upgrade proxies over user custody and no `delegatecall`.
- **Two wallets.** A Hot Owner handles daily operation. A Cold Guardian co-signs external exits and loosening of limits (or they wait out a 48h timelock). Risk tightening and `guardianPanicFreeze()` take effect immediately.
- **Transfers reset authority.** A sale or recovery transfer clears the Guardian, recovery address and AI session key (`onNftTransferReset`).
- **No nesting.** `Yuzu98v2` rejects moving a unit into a YUZU vault (`NoUnitInVault`).

## Slot-3 AI session keys

The owner binds a key with an expiry (`setAiSessionKey`). A session key cannot withdraw from the vault and has no Tier B authority (0% external withdrawal or Tier B). It can:

| Action | Function | Limits |
|---|---|---|
| Trade inside the vault | `YuzuAccount.executeTier1Swap` | Fences F2 to F8 |
| Run the mounted strategy | `YuzuAccount.executeSlot4Strategy` | 24h cooldown, same swap fences |
| Lend to the active cash leg | `YuzuCartridge.supplyToCashLeg`, `withdrawFromCashLeg` | Registry-approved venue, RAM-tier cap shared with covered calls |
| Write covered calls | `YuzuCartridge.writeCoveredCall` | Owner's desk policy. Collateral can be called away at the strike |
| Claim NFT rewards | `YuzuAccount.claimExternalNftReward` | Allowlisted relays only, 0% relay fee, checked by `YuzuAccountCompanion` |

The shared Slot-2 cap is 20% of NAV per RAM tier. Claim relays are allowlisted per target and selector. NFT conversions such as `hardwire` or `activate` use the same claim path, so a session key can run them if they are ever allowlisted.

The default Slot-4 strategy is `YuzuRelativeStrengthAdapter`. It needs `YuzuPriceArchive` snapshots 14 to 19 days old for at least two assets, and a return spread above 2.50%, before it trades. Neither deploy script seeds that history. Only the owner can seat a different adapter (`seatSlot4Adapter`).

## Trading fences

| Fence | Rule |
|---|---|
| F1 | AI session keys have no withdrawal or Tier B authority |
| F2 | One registry-approved swap route per asset pair |
| F3 | A single swap is capped at 20% of liquid NAV |
| F4 | Oracle prices must be fresh |
| F5 | At most 1.00% NAV loss per trade, plus a 24h loss budget (3.00% default, 0.50% to 5.00%) |
| F6 | The 0.075 ETH seed reserve cannot be traded away or used as covered-call collateral |
| F7 | A bolted or unbolting vault cannot trade, withdraw or claim external NFT rewards. Deposits and protocol epoch rewards still arrive |
| F8 | Swap input is exact and output returns to the vault |

On F7: `claimExternalNftReward` requires a live, unbolted vault, so external NFT claims are not available while a unit is bolted or unbolting. Unbolting takes 24h.

## Registry timelock

Additions and updates in `YuzuRegistry` wait 48 hours. Pauses and removals are immediate. On mainnet the registry admin is intended to be a Safe.

---

## Economics

- **Units:** 1,000 (`#0000` to `#0999`).
- **Mint:** 0.150 ETH (`YuzuSeeder.commissionMainframe`), split 50/30/15/5:

| Share | ETH | Destination |
|---|---|---|
| 50% | 0.075 | The buyer's own vault, as the reserved seed floor |
| 30% | 0.045 | Treasury |
| 15% | 0.0225 | Protocol-owned Uniswap v4 liquidity |
| 5% | 0.0075 | Weekly WETH reward pool (`YuzuDistributor` releases 4% per 7-day epoch) |

  The seed is either `US_BASKET` (40% WETH, 40% kBTC, 20% USDG) or `NON_US_XSTOCK` (wSPYx).
- **Refurbishment:** 0.090 ETH plus 150,000 `$YUZU` (`recommissionMainframe`). The ETH is 0.075 fresh seed, 0.0075 to the reward pool and 0.0075 to Treasury. `recommissionWithPoolBlade` buys the `$YUZU` from the pool during the launch gate.
- **Seed raid:** `decommissionAndRaidSeed` returns 80% of each seed asset to the owner and routes 20% to salvage. The unit forfeits seated RAM, ROM bonds and locked farm credit, and is marked gutted.
- **`$YUZU`:** fixed supply of 1,000,000,000. Protocol buybacks are sent to `0x000000000000000000000000000000000000dEaD`.

## Day-0 markets

`script/DeployYuzu98V50.s.sol` registers 9 assets and 28 routes: WETH, kBTC, USDG, wSPYx, wNVDAx, wAAPLx, wTSLAx, wSPCXx and wPLTRx.

---

## Contracts

13 contracts in `src/`, 3 adapters and 6 SVG libraries. Runtime sizes are from commit `ec51f90` (forge 1.7.1, solc 0.8.24, via-IR, 200 runs). The EIP-170 limit is 24,576 bytes.

| Contract | Runtime bytes | Headroom | Role |
|---|---|---|---|
| `YuzuAccount` | 24,081 | 495 | ERC-6551 vault, two-wallet rules, fences, claim relay |
| `YuzuCartridge` | 20,039 | 4,537 | Slot-2 covered calls and cash leg, owner-only Tier B buys (`executeTierBSwap`) |
| `YuzuTreasury` | 19,699 | 4,877 | Fee escrow, protocol liquidity, buybacks |
| `YuzuSeeder` | 15,603 | 8,973 | Mint and refurbishment |
| `YuzuAccountCompanion` | 14,049 | 10,527 | Fence constants, claim checks, salvage and fee routing |
| `YuzuRegistry` | 9,809 | 14,767 | Assets, routes, venues, claim relays, timelock |
| `YuzuSocketBay` | 9,597 | 14,979 | RAM and blades |

Also in `src/`: `Yuzu98v2` (the ERC-721 units), `YuzuToken`, `YuzuDistributor`, `YuzuNavLens`, `YuzuPoolHook`, `YuzuPriceArchive` and `YuzuRenderer` (on-chain SVG). Adapters: `YuzuRelativeStrengthAdapter`, `YuzuSwapRouterAdapter`, `YuzuV3TwapFeed`.

Non-blank, non-comment line counts and the two review paths are in [`SECURITY.md`](SECURITY.md#review-scope-executable-nsloc).

---

## Ink Sepolia deployment

Chain 763373. Source of truth: [`deployments/ink-sepolia.json`](deployments/ink-sepolia.json). Apart from the WETH predeploy, the tokens, price feeds, pool manager, router and reward contracts on this testnet are mocks.

| Contract | Address |
|---|---|
| `YuzuSvgChassisLib` | [`0x422D1AA635C87588947403638925e233A8378009`](https://explorer-sepolia.inkonchain.com/address/0x422D1AA635C87588947403638925e233A8378009) |
| `YuzuSvgCrateLib` | [`0xa76C5Fb0b5e649c1B82262a1F2EE8656aF8D5d44`](https://explorer-sepolia.inkonchain.com/address/0xa76C5Fb0b5e649c1B82262a1F2EE8656aF8D5d44) |
| `YuzuToken` | [`0xAdc0d5a4792b502736d03766C40cE024eeBeD888`](https://explorer-sepolia.inkonchain.com/address/0xAdc0d5a4792b502736d03766C40cE024eeBeD888) |
| `YuzuRegistry` | [`0x09c370701837eE4ea4436e3f476D8EfCb4a4B515`](https://explorer-sepolia.inkonchain.com/address/0x09c370701837eE4ea4436e3f476D8EfCb4a4B515) |
| `YuzuNavLens` | [`0xe17bACb39249Ba277F42B242957242581E8e0DE1`](https://explorer-sepolia.inkonchain.com/address/0xe17bACb39249Ba277F42B242957242581E8e0DE1) |
| `YuzuPriceArchive` | [`0x3D967eCc903177D4cC7FC5f51c00AfB97EB60905`](https://explorer-sepolia.inkonchain.com/address/0x3D967eCc903177D4cC7FC5f51c00AfB97EB60905) |
| `YuzuRelativeStrengthAdapter` | [`0x19153C7Df099Bed680f44e148EfBf163C5285766`](https://explorer-sepolia.inkonchain.com/address/0x19153C7Df099Bed680f44e148EfBf163C5285766) |
| `Yuzu98v2` | [`0xe4cEDd89C251e2132C3c576500b7e33F27CC9b7E`](https://explorer-sepolia.inkonchain.com/address/0xe4cEDd89C251e2132C3c576500b7e33F27CC9b7E) |
| `YuzuSocketBay` | [`0xD1e2A2253402531B0C91aa16774be54FA23F8F4b`](https://explorer-sepolia.inkonchain.com/address/0xD1e2A2253402531B0C91aa16774be54FA23F8F4b) |
| `YuzuRenderer` | [`0x2a1bCeAbF539dFfbf4A72efbCB82d9C81bdF5f0f`](https://explorer-sepolia.inkonchain.com/address/0x2a1bCeAbF539dFfbf4A72efbCB82d9C81bdF5f0f) |
| `YuzuTreasury` | [`0x1F1a2f5EafeC07Dd4BFdB702EB5Bb0a630bab35c`](https://explorer-sepolia.inkonchain.com/address/0x1F1a2f5EafeC07Dd4BFdB702EB5Bb0a630bab35c) |
| `YuzuPoolHook` | [`0xEd47B900cd01B385fE706522d37Bf1ca2518E880`](https://explorer-sepolia.inkonchain.com/address/0xEd47B900cd01B385fE706522d37Bf1ca2518E880) |
| `YuzuDistributor` | [`0x059de3D1784B49da0dF586bE175ac5db8867f1dB`](https://explorer-sepolia.inkonchain.com/address/0x059de3D1784B49da0dF586bE175ac5db8867f1dB) |
| `YuzuCartridge` | [`0x054E117F7741366f312054A8dE0Ba2b68bF6475B`](https://explorer-sepolia.inkonchain.com/address/0x054E117F7741366f312054A8dE0Ba2b68bF6475B) |
| `YuzuAccountCompanion` | [`0xEF69589BCD7721c1eCa7d97a4c8Cf9b2bfc01464`](https://explorer-sepolia.inkonchain.com/address/0xEF69589BCD7721c1eCa7d97a4c8Cf9b2bfc01464) |
| `YuzuSeeder` | [`0x85BFdf13506AC51c2668d0c6Ba7eB4E2E374C606`](https://explorer-sepolia.inkonchain.com/address/0x85BFdf13506AC51c2668d0c6Ba7eB4E2E374C606) |
| Vault `#0000` | [`0x8A84e292F18792967537b32bD71c61339Ce98C54`](https://explorer-sepolia.inkonchain.com/address/0x8A84e292F18792967537b32bD71c61339Ce98C54) |
| Vault `#0001` | [`0x0C51C355D72f66f760f81cAC551FBFE4e8Dd9657`](https://explorer-sepolia.inkonchain.com/address/0x0C51C355D72f66f760f81cAC551FBFE4e8Dd9657) |
| Mock faucet helper | [`0x9E5DEA2cb003a2Cb2cd18e7B92AfCe35F06F2394`](https://explorer-sepolia.inkonchain.com/address/0x9E5DEA2cb003a2Cb2cd18e7B92AfCe35F06F2394) |
| Test ETH drip | [`0x2E11f61147f10d47049E5621eac5a7049Ea0b13c`](https://explorer-sepolia.inkonchain.com/address/0x2E11f61147f10d47049E5621eac5a7049Ea0b13c) |
| Mock reward NFT | [`0xcbf1a8E9936241581dc4092d3B3CC5E4D082F263`](https://explorer-sepolia.inkonchain.com/address/0xcbf1a8E9936241581dc4092d3B3CC5E4D082F263) |
| Mock reward dripper | [`0x643D13e369f2cc52Db6163093300C8641Ff01226`](https://explorer-sepolia.inkonchain.com/address/0x643D13e369f2cc52Db6163093300C8641Ff01226) |

---

## Verification posture

- Public source with MIT SPDX identifiers.
- Slither runs in CI as a report. It does not fail the build.
- More than 150 Foundry unit, adversarial and fork tests.
- 7 stateful invariants across 2 invariant test contracts (`YuzuDistributorInvariants`, `YuzuVaultInvariants`).

Planned, not yet done:

- A multi-agent AI security review pass before mainnet. This is not a human audit.
- A permissionless Hats Finance on-chain bug bounty, funded from early protocol revenue.
- A milestone-triggered solo human review of the Custody Core after launch.

To report a vulnerability, follow [`SECURITY.md`](SECURITY.md#reporting-a-vulnerability).

### Declared tests

| Group | Test files | Test and invariant functions |
|---|---|---|
| Local (no RPC) | 20 | 187, including the 7 invariants |
| Ink Mainnet fork | 7 | 28 |

These are counts of declared functions, not a pass report. Fork tests need `INK_RPC_URL`, and most skip without it. `YuzuInkForkLiveOracles` logs deploy outcomes and can pass even when a deploy reverts, so read its log.

### Reproducing locally

```bash
# Dependencies
npm install --no-save @openzeppelin/contracts@5.0.2
mkdir -p lib
curl -fsSL https://github.com/foundry-rs/forge-std/archive/refs/tags/v1.9.6.tar.gz | tar -xz -C lib

# Build and check runtime sizes
forge build --sizes

# Local tests
forge test --no-match-path "test/*Fork*"

# Invariants only
forge test --match-path "test/invariant/*"

# Ink Mainnet fork tests (nothing is broadcast)
INK_RPC_URL=https://rpc-gel.inkonchain.com forge test --match-path "test/*Fork*"
```
