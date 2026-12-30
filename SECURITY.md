# Security

YUZU-98 has not had a formal human audit. Treat it as unaudited software.

## Custody architecture

- **Vaults.** Each unit is an immutable ERC-6551 smart vault (`YuzuAccount`). There are no upgrade proxies over user custody and no `delegatecall`.
- **Two wallets.** A Hot Owner handles daily operation. A Cold Guardian co-signs external exits and loosening of limits (or they wait out a 48h timelock). Risk tightening and `guardianPanicFreeze()` take effect immediately.
- **Slot-3 AI session keys.** A session key cannot withdraw from the vault and has no Tier B authority. It can trade inside the vault, run the mounted strategy, lend to the active cash leg, write covered calls within the owner's desk policy (collateral can be called away at the strike), and call allowlisted NFT reward claims.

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

### F7 in detail

A unit is `UNBOLTING` for 24h after `requestUnbolt`, then counts as `UNBOLTED`.

**Reverts while `BOLTED` or `UNBOLTING`:**

- Swaps and strategy runs: `executeTier1Swap`, `executeSlot4Strategy`
- External NFT reward claims: `claimExternalNftReward`
- Withdrawals and Tier 3 actions: `withdrawFastLane`, `executeTier3Action`, `decommissionAndRaidSeed`
- Slot-2: cash-leg supply and withdrawal, new covered calls, Tier B buys, `loosenDeskPolicy`
- Setup: `seatRamBlades`, `buyRunFeeBuffer`, `setAiSessionKey`, `seatSlot4Adapter`, `executeQueuedGuardianChange`

**Still works:**

- Plain inflows: ETH, ERC-20 and NFT transfers into the vault (a YUZU unit is always rejected)
- Protocol rewards: `YuzuDistributor.claim` pays WETH and `$YUZU` into the vault, and `releaseCredit` pays unlocked farm credit. Auto-compounding is skipped
- Owner settings on the vault that move no assets: `lowerLimits`, `setRewardPayoutAsset`, `queueTier3Action`, `cancelQueuedAction`, `queueGuardianChange`, `revokeAiSessionKey`
- Guardian safety actions, including `guardianPanicFreeze` and `guardianForceUnbolt`

## Registry timelock

Additions and updates in `YuzuRegistry` wait 48 hours. Pauses and removals are immediate. On mainnet the registry admin is intended to be a Safe.

## Review scope (executable nSLOC)

| Scope | nSLOC |
|---|---|
| Path A: protocol contracts and adapters | 4,640 |
| Path B: Path A without `YuzuPoolHook` and `YuzuToken` | 4,404 |
| Custody Core: `YuzuAccount`, `YuzuCartridge`, `YuzuAccountCompanion`, `YuzuRegistry` | 2,025 |

Both paths exclude interface files (512 nSLOC), the stateless SVG renderer (909 nSLOC) and unmodified Uniswap v4 libraries (275 nSLOC). Counted at commit `ec51f90`.

## Verification posture

- Public source with MIT SPDX identifiers.
- Slither runs in CI as a report. It does not fail the build. The written triage in `reports/SLITHER_TRIAGE.md` is dated 2026-12-05 and predates later changes.
- More than 150 Foundry unit, adversarial and fork tests.
- 7 stateful invariants across 2 invariant test contracts.

Planned, not yet done:

- A multi-agent AI security review pass before mainnet. This is not a human audit.
- A permissionless Hats Finance on-chain bug bounty, funded from early protocol revenue.
- A milestone-triggered solo human review of the Custody Core.

## External dependency watch list

These contracts are outside our control. Their upgrade keys can change how a claim behaves. Addresses and signer setups were read on Ink (chain 57073) on 2026-12-30.

| Dependency | What to monitor |
|---|---|
| WIRED `0x7c701C0148E0e965065AA05E008AC9341E6eFC6c` | Upgradeable proxy. Proxy admin `0xbe14250fa027e8d52a429d6966d577924fdffa3d`. |
| WIRED and Quotrons owner `0x7171E64E979265aeD6588577D1c6b60A701d7866` | A single-key account with an EIP-7702 delegation. |
| Templars of the Storm `0x46625E7de9894D83fca49E79cB53B5C25550cE99` | Upgradeable proxy. Proxy admin `0xe099810844088f9974d105a1897d7a2b8ac608e7`, owned by a 4-of-7 Safe (`0xe95Da347a513e770664C7b1229ce64D3d8Ae88Ca`). |

**WIRED `redeem` and `burn` must never be allowlisted.** This is an operating rule, not a code-level denylist: the registry would accept either selector after the 48h timelock. They are blocked today because they are not allowlisted. On the AI claim path the vault also reverts any call that lowers its holdings of a registered NFT collection.

**Emergency response.** The registry admin revokes a claim relay with no delay by calling `setClaimRelay(target, selector, false)` on `YuzuRegistry`.

## Reporting a vulnerability

Report privately through GitHub Security Advisories on this repository: open the **Security** tab and choose **Report a vulnerability**. Please do not open a public issue or pull request.
