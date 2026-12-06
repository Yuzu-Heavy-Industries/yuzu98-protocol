# YUZU-98 v1.0 — Slither Triage

Status: 2026-12-05. Built from the CI SARIF (`slither-report.zip` → `results.sarif`, 303 results). Verdict: zero `src/` edits. Pending founder sign-off before tagging `v1.0-audit-freeze`.
Tool: Slither v0.11.4 via `.github/workflows/slither.yml` (crytic/slither-action), scope `src/` excluding `src/libraries/v4/` (unmodified Uniswap v4 math).
Codebase: `YuzuAccount` runtime 24,097 / 24,576 B (479 B spare). 118/118 local non-fork tests, 7/7 invariants (512 and 1024 runs, depth 64).

Severity mapping: every SARIF result is level `warning`; severity comes from each rule's `security-severity` (8.0 High, 4.0 Medium, 3.0 Low, 0.0 Informational / Optimization). The numeric prefix on each rule ID is Slither's impact-confidence code.

## 1. Totals per detector

| Severity | Detector | Count | Verdict |
|---|---|---|---|
| High | unchecked-transfer | 29 | False positive (2.2) |
| High | reentrancy-eth | 8 | Pass, locked (2.1) |
| High | arbitrary-send-erc20 | 3 | False positive (2.3) |
| High | arbitrary-send-eth | 2 | False positive (2.4) |
| High | weak-prng | 1 | Accepted design, documented (2.5) |
| **High total** | | **43** | |
| Medium | unused-return | 48 | Expected (3) |
| Medium | incorrect-equality | 17 | False positive (3) |
| Medium | reentrancy-no-eth | 8 | Pass (2.6) |
| Medium | uninitialized-local | 7 | False positive (3) |
| Medium | divide-before-multiply | 4 | Acceptable rounding (2.7) |
| Medium | pyth-unchecked-confidence | 1 | Accepted V1 design (2.8) |
| **Medium total** | | **85** | |
| Low | calls-loop | 59 | Expected, bounded loops |
| Low | timestamp | 44 | Expected, epoch / timelock windows |
| Low | reentrancy-benign | 17 | Expected |
| Low | reentrancy-events | 8 | Expected |
| Low | missing-zero-check | 7 | Expected, deploy-time params |
| Low | events-maths | 4 | Expected |
| **Low total** | | **139** | |
| Info / Opt | low-level-calls | 13 | ETH refunds, decimals() probe, relay call |
| Info / Opt | missing-inheritance | 10 | Minimal interfaces declared separately |
| Info / Opt | cyclomatic-complexity | 7 | Noted for auditors |
| Info / Opt | costly-loop | 2 | Bounded |
| Info / Opt | cache-array-length | 2 | Gas only |
| Info / Opt | assembly | 1 | `claimExternalNftReward` revert bubbling (706-708) |
| Info / Opt | too-many-digits | 1 | `DYNAMIC_FEE_FLAG = 0x800000` |
| **Info total** | | **36** | |
| **Grand total** | | **303** | |

## 2. High and Medium findings reviewed

### 2.1 reentrancy-eth (8) — PASS
Flagged: `YuzuDistributor.claim` (x2), `YuzuAccount.decommissionAndRaidSeed`, `YuzuSeeder.commissionFounderUnitZero`, `YuzuSeeder.commissionMainframe`, `YuzuSocketBay.buyAndSeat`, `YuzuSocketBay.buyAndBond`, `YuzuTreasury.distributeRoyalties`. All eight carry OZ `nonReentrant`.

- `claim` (316): `epochClaimed[epoch][tokenId] = true` at 329, before the Pyth call (335) and refund (338). Unlocked distributor functions were checked for reentry from the refund callback: `sweepExpiredEpoch` needs `currentEpoch > epoch + 8`, which `claim` already ruled out in the same block (324 vs 385); `finalizeEpoch` sees a consistent pre-claim balance; `checkpoint` only writes the open epoch; `cancelLockedCreditOnRaid` is vault-only (427). Moving the refund to the end would be style only.
- `decommissionAndRaidSeed` (777): Owner only, Guardian Tier-3 signature consumed (782) before `_updatePyth` (783); refund goes to the Owner. Every vault path depending on `seedUnits` shares the lock (304, 379, 395, 441, 496, 590, 689, 732). `recordSeed` / `clearSeedStorageForRecommission` are Seeder-only; recommission needs `isGutted`, set only at 813.
- Seeder: `unitZeroCommissioned = true` (139) before refund (144); `nextPublicTokenId++` (166) before refund (172).
- SocketBay `buyAndSeat` (159) / `buyAndBond` (199): refunds after all state writes. Treasury `distributeRoyalties` (630) locked.

### 2.2 unchecked-transfer (29) — FALSE POSITIVE
18 calls on `weth` (canonical WETH9 at 0x4200…0006, reverts on failure, returns true) and 11 on `yuzuToken` (fixed-supply OZ ERC-20, reverts on failure). Vault paths that move arbitrary assets use SafeERC20.

### 2.3 arbitrary-send-erc20 (3) — FALSE POSITIVE
`seatBladesFromVault` (check 186-187, transfer 194), `postBondFromVault` (221-222, 226), `buyBufferFor` (236-237, 244, 50k lifetime cap). The `from` is always `units.getVaultAddress(tokenId)` and `msg.sender` must equal it. All three `nonReentrant`.

### 2.4 arbitrary-send-eth (2) — FALSE POSITIVE
- `YuzuAccount._executeRescueAsset` (658-674, ETH send at 662): reached only through `executeTier3Action` (590), which is Owner only, `nonReentrant`, requires UNBOLTED and a Cold Guardian EIP-712 signature (`_authorizeTier3`, 594) binding the target and amount.
- `YuzuTreasury._convertEscrow` (572-600): the "arbitrary" recipient is the Pyth contract fee payment (581); the excess refund goes to `msg.sender` (584).

### 2.5 weak-prng (1) — ACCEPTED DESIGN, documented
`Yuzu98v2.revealUnseal` (197-218): grade roll = `keccak256(blockhash(commitBlock), tokenId) % 999`, two-block commit-reveal (commit at 187-195 fixes `block.number + 2`).
- The owner cannot re-roll: the commit fixes the target block, and a missed 256-block window resolves to GRADE_PRODUCTION (1.00x, the lowest), so waiting gives no advantage.
- Residual trust: Ink is an OP-stack chain with a single sequencer, which could in principle influence the target block's hash. Impact is bounded to the grade multiplier (1.00x to 2.50x reward weight), not to custody.
- Marketplace note: once the target block exists the grade is computable off-chain before reveal, so an owner who sees a bad roll could sell the unit still SEALED. `revealUnseal` is permissionless, so buyers and marketplaces can reveal or compute it themselves.

### 2.6 reentrancy-no-eth (8) — PASS
Flagged: SocketBay `seatBladesFromVault`, `postBondFromVault`; Treasury `sweepSelloutLpLeftovers`, `_openPoolWithUnitZero`, `executeBuyback`, `_addMintLiquidity`; Distributor `finalizeEpoch`; `Yuzu98v2.guardianRecoveryTransfer`.
- External calls go to protocol contracts or the canonical v4 PoolManager / own hook (`yuzuToken`, `poolManager`, `hook`, `treasury.emitWeeklyFarm`, the unit's own vault for `verifyGuardianRecoverySig`).
- Treasury and SocketBay entry points are `nonReentrant` (340, 606, 244; 185, 220). `finalizeEpoch` sets `p.finalized = true` (290) before `emitWeeklyFarm` (305), so re-entry returns early (281).

### 2.7 divide-before-multiply (4) — ACCEPTABLE ROUNDING
`YuzuNavLens.quote` (128-129), `YuzuDistributor.checkpoint` (218 then 224), `YuzuCartridge.writeCoveredCall` (364), `YuzuRelativeStrengthAdapter.evaluate` (98). All operate on 18-decimal USD values or bps weights; truncation is wei-level and cannot be steered by a caller for profit.

### 2.8 pyth-unchecked-confidence (1) — ACCEPTED V1 DESIGN
`YuzuNavLens._tryReadPyth` (254-272) ignores `p.conf`. Mitigations in code: `maxAge` in `requireFresh` (69) and a 96h ceiling in `priceOf` (101); when both feeds exist they must agree within 150 bps and Chainlink is used (74-80); last-known reads try Chainlink first (218); swaps stay behind Fence F5 and the loss budget.
Operational rule: no asset is registered Pyth-only in V1. Any later Pyth-only listing goes through the 48h `SET_ASSET` timelock with a reviewed confidence policy.

## 3. Remaining Medium classes
- unused-return (48): v4 PoolManager / adapter return values discarded by design or re-checked by balance.
- incorrect-equality (17): `== 0` sentinels on timelocks, counters and epoch markers (e.g. Registry 170, Treasury 397 / 431 / 609, NavLens 111 / 139 / 162 / 200, Yuzu98v2 150 / 199 / 207). No check compares a donatable balance to an exact non-zero value.
- uninitialized-local (7): intentional zero defaults (`roll`, `missed` in `revealUnseal`; `clPrice`, `pythPrice`, `bal`, `count` in the lens; `leds` in the SVG library).

## 4. Out of Slither's view (for auditors)
- Trust in external admins: the AegisHook owner on the Ink v4 pools and the WIRED / QUOTRON upgrade key 0x7171…7866 (relay entries only, revocable instantly).
- Approved V1 design: `tierBUsedBps` is a separate 24h meter sized to `lossBudgetBps` (worst-case daily ceiling 2x `lossBudgetBps`, only after a Tier B token is flagged via the 48h timelock; none on day 0).
- `isValidSignature` permanently returns `0xffffffff` in V1 (ERC-1271 deferred to V2).

## 5. Verdict
0 real High / 0 real Medium findings. No `src/` change recommended. Items 2.5 and 2.8 are documented design choices.
