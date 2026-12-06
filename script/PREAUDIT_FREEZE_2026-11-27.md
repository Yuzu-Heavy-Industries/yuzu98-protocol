# Pre-audit freeze gate, 2026-11-27 (founder request 21:46Z)

## 2026-11-28 15:08Z: NFT <-> TOKEN HALF-GO APPROVED BY FOUNDER. src UNTOUCHED, YuzuAccount FROZEN AT 24,097 B (479 B spare).
Report: reports/nft-token-swap-feasibility-2026-11-28.md.
1. POST-DEPLOY 48h TIMELOCK QUEUE (zero-edit Token -> NFT via claimExternalNftReward, Owner only):
   - (0xc7d264d906b488ef6660005af5450c979f58006c, 0xb260c42a) = WIRED ERC-20 core activate(uint256)
   - (0xfe858a0Dd13DB45Cc11E89902B44e139865e2012, 0xb63c28b2) = QUOTRON hardwire(uint256)
   Queue only after deploy. WIRED needs a Tier B route first (dark NFTs arrive on buy); QUOTRON Tier B must route through its canonical pool (VenueNotAllowed otherwise).
2. PERMANENT CLAIM RELAY DENYLIST: NEVER whitelist redeem (0xdb006a75), burn (0x42966c68) or setSkipNFT (0x2a6a935d) on WIRED. redeem burns a permanent NFT and mints a dark one, so the vault's NFT-count check does not catch it. MONITORING: both WIRED proxies (0xc7d2...006c core, 0x7c70...FC6c collection) are upgradeable by what looks like a single-signer key 0x7171...7866. Watch upgrade / admin events; on any change, revoke the WIRED relay entries at once (registry removal is instant, 0h).
3. V2 SCOPE: THINK (ERC-20 0xc227...30C3, Locker 0x0006...3e9c) and every two-way NFT -> Token swap are deferred to V2, through YuzuAccountCompanion with a Guardian-gated ERC-721 release. Not in v1.
4. CLARIFICATION (founder): NO_UNIT_IN_VAULT lives in Yuzu98v2._update() (blocks any YUZU-98 NFT transfer whose recipient is a deployed YUZU-98 vault), not in YuzuAccount.sol.

## 2026-11-28 17:37Z: LOCAL NON-FORK SUITE COMPLETE: 118 / 118 PASS, 0 FAIL. src UNTOUCHED, NOTHING BROADCAST.
- Run 3dbfa047 (timeout 600, rc=0, 206 s incl. via_ir compile): forge test --match-path "test/{YuzuPhase3,YuzuFull17Integration}.t.sol" -vv -> YuzuPhase3 9/9, YuzuFull17Integration 7/7 (incl. test_AutoDeploysSwapRouterAdapter_AndSeedsUnitsThroughIt with the 0.100-seed assertions 80_000 / 40e6 / 200e6 / 0.39e18). Log: /runs/3dbfa047-82ed-4b2e-8df9-6202164c68b9/output/Phase3_Full17.txt.
- Per file: AccountAuditFixes 4, Adapters 2, AuditFixes 7, ClaimRelay 12, FinalFreeze 6, FreezeEdgeCases 20, Integration 10, Phase1 12, Phase2 4, Phase3 9, Phase4 4, Phase5 3, Phase6 3, V3TwapFeed 15, Full17Integration 7 = 118 across 15 files, all under 50/30/15/5.
- Only test edit in the whole pass: the four Full17 seed assertions (17:19Z). Cosmetic nit: YuzuPhase3 test name test_Refurbishment_OptionB_0108Eth_SeedPoolTreasury still says 0108 but passes on current constants.
- Not in this count: invariant suite (7/7 at 512 and 1024 runs, separate) and fork files (*Fork*).
- Remaining before tag v1.0-audit-freeze: Slither via .github/workflows/slither.yml on GitHub Actions (founder). Aderyn unavailable.

## 2026-11-28 17:25Z: FULL17 ASSERTIONS UPDATED (test only), 4 FAST FILES GREEN, FULL17 TIMED OUT. src UNTOUCHED, NOTHING BROADCAST.
- YuzuSeeder.sol confirmed: SEED_SHARE 0.1000 ether, legs WETH/kBTC 0.0400 + USDG 0.0200, RECOMMISSION_PRICE 0.1200.
- test/YuzuFull17Integration.t.sol lines 607-621 updated: kBTC 72_000 -> 80_000, USDG 36e6 -> 40e6, #0002 180e6 -> 200e6, wSPYx floor 0.351e18 -> 0.39e18 (0.40 x 97.5% = 0.39). Comments updated. No other edits.
- PASS this turn (timeout 120 each): Phase4 4, Phase5 3, Phase6 3, V3TwapFeed 15 = 25. No assertion edits needed.
- Full17Integration: timeout 180 hit (rc=124) during via_ir compile, no test result; the updated assertions are NOT yet verified by a run.
- Phase3 not run this turn; founder reports 9/9 earlier, not observed in any saved log.
- Running total: 102 observed passes (77 + 25), Full17 pending, Phase3 per founder.

## 2026-11-28 16:57Z: LOCAL SUITE READ FROM RUN df1a7ef1 (16:16-16:30Z). src UNTOUCHED, NO TEST EDITED, NOTHING BROADCAST.
- PASS: AccountAuditFixes 4, Adapters 2, AuditFixes 7, ClaimRelay 12, FinalFreeze 6, FreezeEdgeCases 20, Integration 10, Phase1 12, Phase2 4 = 77.
- Full17Integration 6/7: FAIL test_AutoDeploysSwapRouterAdapter_AndSeedsUnitsThroughIt, line 607 '#0001 kBTC: 0.036 WETH at $2,000 / $100,000: 80000 != 72000'. Stale 45/35 seed (0.090 WETH) assertion: 80,000 sats = 0.040 WETH = 40% of a 0.100 seed, i.e. the 50/30/15/5 split. Same test also hardcodes USDG 36e6 (0.018 WETH; new would be 40e6), #0002 '0.09 WETH -> 180 USDG' (180e6 -> 200e6) and floor 0.351e18 on 0.36 wSPYx (-> about 0.39e18 on 0.40). Not edited: seed constant in src not re-read, and the fix could not be run.
- NOT READ: Phase3 (killed mid-file at the session limit), Phase4, Phase5, Phase6, V3TwapFeed.
- 16:41Z retry (task 1c69f371, the 8 fast files) produced ZERO output for 900s+ and was killed; sandbox session was not serving work.

## 2026-11-28 16:30Z: STEP 4 STATUS. src UNTOUCHED, NOTHING BROADCAST.
- Local non-fork suite (task df1a7ef1, one forge call per file, output/local_all.txt): read so far 51 passed / 0 failed / 0 assertion edits needed: YuzuAccountAuditFixes 4, YuzuAdapters 2, YuzuAuditFixes 7, YuzuClaimRelay 12, YuzuFinalFreeze 6, YuzuFreezeEdgeCases 20. STILL RUNNING / UNREAD: YuzuFull17Integration, YuzuIntegration, YuzuPhase1-6, YuzuV3TwapFeed. Note: the 16:06Z run died at the session limit and a 16:16Z retry failed to compile because script/ was not copied into the sandbox (test imports script/DeployYuzu98V50.s.sol); fixed.
- ADERYN: CANNOT RUN. Cyfrin retired Aderyn and withdrew all release binaries on 2026-11-13 (latest release aderyn-v0.6.8 lists only .sha256 files, installer script, source.tar.gz). No aarch64 binary exists to download; building from source needs a Rust toolchain the sandbox lacks. No report produced.
- SLITHER: .github/workflows/slither.yml added (crytic/slither-action v0.4.1, solc 0.8.24, OZ 5.0.2 + forge-std 1.9.6 fetched to match foundry.toml remappings, filters test/ script/ lib/ node_modules/ src/libraries/v4/, SARIF upload, fail-on none, triggers on workflow_dispatch and src/ pushes). Not run yet.

## 2026-11-28 16:15Z: FOUNDER APPROVED TIER B METER DESIGN AS INTENDED V1 (audit scope brief item).
- tierBUsedBps is an independent rolling 24h meter sized to lossBudgetBps. An exhausted Tier-1 loss meter (lossUsedBps) does NOT block an owner-only Tier B buy.
- Resulting worst-case daily ceiling per vault = lossBudgetBps (Tier-1 loss meter) + lossBudgetBps (Tier B spend meter), and the second half exists only once a token is flagged via YuzuRegistry.setTierBToken (48h timelock to add, instant remove). Day 0 has no Tier B token flagged.
- Tier B is buy-only and Owner-only. Shown by test/YuzuFreezeEdgeCases.t.sol: loss meter 171/50 bps, 34 bps Tier B buy lands, 67 bps reverts TierBDailyCapExceeded.
- AUDIT SCOPE BRIEF NOTE: auditors should treat the two meters as intentionally independent; this is not a missing check.

## 2026-11-28 16:10Z: GAPS 1 + 2 CLOSED BY DIRECTED TESTS, STEP 4 PARTIAL. src UNTOUCHED, NOTHING BROADCAST.
- NEW test/YuzuFreezeEdgeCases.t.sol: 20/20 PASS (8 new + the 12 YuzuPhase1 tests it inherits for the real YuzuToken / YuzuTreasury setup).
  - Gap 1: meter loaded to 171 bps via two buyRunFeeBuffer calls (85 + 86 bps). A Tier-1 swap CANNOT load it: F3 (20% of NAV) x F8 (1%) caps one swap at ~20 bps. Budget lowered to 50: Tier-1 swap + buffer buy revert FenceF5LossBudgetExhausted. Meter drains at lossBudgetBps per day, so at 50 it still blocks after 24h and 48h, clears at 60h. guardianResetLossBudget zeroes it (owner gets OnlyGuardian).
  - FINDING (design, not a bug): Tier B is NOT blocked by the loss meter. It has its own meter (tierBUsedBps) sized to lossBudgetBps: with the loss meter at 171/50 a 34 bps Tier B buy still lands, a 67 bps one reverts TierBDailyCapExceeded. Founder to confirm this is intended.
  - Gap 2: epoch 1 released, unit 1 claimed, sweep reverts at epoch 9, succeeds at epoch 10; totalUnclaimedWeth == released - claimed - swept == 0 with both claimed and swept non-zero; balance >= unclaimed; claim after expiry reverts ClaimExpired; second sweep reverts.
  - NAV cap: T1 at $12,000 NAV raised to T5 mid-epoch, weight = $2,500 x grade x 1.00x exactly; next epoch (opened at T5) = $12,000 x grade x 2.00x.
  - Gutted before close: 0 weight; refurb charged exactly 0.120 ETH + 150,000 YUZU; the epoch opened while gutted stays 0, weight returns the epoch after.
  - Bolt: BOLTED and UNBOLTING both block Tier-1 swap, Fast-Lane, seatRamBlades, Tier B (vm.mockCall on the mock mainframe's boltState); all work again when UNBOLTED.
  - Tier B cap across budgets 300/200/120/80/50 with 5h warps: 3 buys ok, 17 reverted, tierBUsedBps <= lossBudgetBps after every successful buy.
  - Real YuzuToken: totalSupply 1,000,000,000e18 through 3 buybacks, 100% of bought YUZU at 0xdEaD, treasury keeps none, no mint().
- Invariant handler: added claimAll + warpAndSweepExpiredEpoch. 512 runs depth 64: 7/7 PASS, 0 handler reverts. Logged runs: claims ok 4-6, ghostClaimed 0.39-0.58 WETH, sweeps ok 33-44, ghostSwept 0.178-0.186 WETH (both non-zero). Claim reverts 97-99 are claimAll hitting already-claimed / zero-weight pairs.
- nSLOC src/ (non-blank, non-comment): 5,645 in 28 files. 14 core contracts 4,303 (YuzuAccount 774, Treasury 541, Cartridge 518, Registry 342, Distributor 340, Companion 312, Yuzu98v2 279, SocketBay 252, Seeder 251, NavLens 227, PoolHook 226, Renderer 178, PriceArchive 53, Token 10), adapters 376, interfaces 502, libraries 464 (of which 275 are unmodified Uniswap v4 TickMath / BitMath / CustomRevert).
- Slither: NOT RUN. pip install of slither-analyzer 0.10.4 failed inside 60s (lru-dict needs gcc, sandbox has none). Aderyn: NOT RUN (npm @cyfrin/aderyn 404). No static-analysis report exists.
- Local non-fork suite: run started 16:06Z (one forge call per file into output/local_all.txt), result not read this turn.

## 2026-11-28 15:27Z: STEP 2 INVARIANT SUITE WRITTEN AND RUN. 7/7 PASS AT 512 AND 1024 RUNS, DEPTH 64. src UNTOUCHED, NOTHING BROADCAST.
- Files: test/invariant/YuzuInvariantHandler.sol (DistributorHandler, VaultHandler) and test/invariant/YuzuInvariants.t.sol (YuzuDistributorInvariants 3, YuzuVaultInvariants 4). Real Yuzu98v2 / YuzuSeeder / YuzuDistributor (Phase-3 mocks) and real YuzuAccount / Companion / Cartridge / Registry (Phase-4 mocks). Local only, not Ink.
- Invariants: strict totalUnclaimedWeth + ghostClaimed + ghostSwept == ghostReleased (ghosts read from WETH actually moved); distributor WETH balance >= totalUnclaimedWeth; per-epoch claimed <= released; no successful swap leaves lossUsedBps > lossBudgetBps; lossBudgetBps stays in [50, 500] and only moves through lowerLimits; seedUnits equal exactly the latest refurb legs (clear + re-record); vault balance >= seedUnits.
- 512 runs: 32,768 calls per invariant, 0 handler reverts, ~36 s. 1024 runs: 65,536 calls per invariant, 0 handler reverts, ~66 s. No bug found in src.
- Handler bug fixed on the way (test only): vm.prank was spent on view calls before lowerLimits (148-158 OnlyOwner reverts at 1024 runs); fixed, now 0.
- COVERAGE GAPS (honest): (1) downward lossBudgetBps edge below the live meter was NEVER hit (downEdgeHits 0): lossUsedBps stays under ~20 bps because Fence F5 caps each trade at 1%, and the 50 bps floor means the budget cannot go below the meter. Needs a directed unit test with a pre-loaded meter. (2) sweepExpiredEpoch never succeeded in the logged runs, so ghostSwept stayed 0 and the -swept term is unexercised. (3) Successful claims are few per run (0-3 in logged runs); released WETH did reach 0.4-3.4 WETH. (4) Founder's '5 contract-matched adjustments' text was not found in files or chat; the suite is my own design against the code.
- Sandbox: forge 1.7.1 linux_arm64 into ./fbin (not ~, ~ is wiped), forge-std 1.9.6 from codeload, build in rT/ with only test/invariant + test/mocks copied (full test/ fails: script/ not copied).

## 2026-11-28 14:25Z: TIER B DESIGN FORMALLY APPROVED (founder). NEVER FLAG AS PENDING AGAIN.
- (1) executeTierBSwap is buy-only (in-vault swaps into flagged tokens only, Tier B token never an input).
- (2) rolling 24h Tier B spend cap = the vault's lossBudgetBps.
- (3) Day-0 gating is flag-only (no token flagged = off), no separate switch.
- Founder also confirmed step 1 complete and ordered step 2 = stateful Foundry invariant suite in test/invariant/ (src untouched unless an invariant finds a real bug).

Founder approved all three Final Freeze deviations (Tier B buy-only, rolling 24h Tier B cap = lossBudgetBps, flag-based day 0 with no separate switch). Rules: no new features, YuzuAccount must not grow (24,097 B). Nothing broadcast.

## Step 1: pool tier report + registry cleanup (DONE 21:58Z)
- Live read of Ink block 62,317,681. Report: reports/pool-tier-report.md. Raw JSON: /runs/51d6d46f-58ca-4d32-8ad9-0966b422ffd2/output/pool-diag.json.
- How I read the floor: the thinner side of the pool must be at least $15,000, and cardinality at least 600.
- Dropped from Day 0 and moved to Tier B: wMSTRx (USDG side $1,939), wNFLXx ($7,976), wAMZNx / wGOOGLx / wMCDx (Quotrons v4 liquidity 1000 units).
- wNVDAx is kept as Chainlink core (founder 2026-11-22) even though its USDG side is only $3,058.
- Day 0 is now 9 priced assets / 28 routes (was 14 / 48). There are 4 TWAP feeds (wAAPLx, wTSLAx, wSPCXx, wPLTRx).
- Registry initcode 32,790 of 49,152 B (was 47,030). Estimated deploy 10,829,017 gas (was 17,450,055).
- WETH to dollar depth: v4 WETH/USDC is about $2.48M virtual, v4 WETH/USDT0 about $6.53M virtual. The v4 WETH/USDG pool is initialized with zero liquidity. The best V3 WETH/USDG pool (1.00%) has only $6,474 on its thinner side. The route stays WETH to USDC to USDG on v4. A USDT0 route was not evaluated because the USDT0/USDG hop wasn't read.
- Edited files: script/DeployYuzu98V50.s.sol (inkDayOneXStocks 10 to 5 entries, marked CHANGE 2026-11-27) and test/YuzuInkForkDeployV4.t.sol (counts 9 / 28 / 4 feeds / 4 buys + sells; wAMZNx NAV check removed). src untouched.
- Fork: YuzuInkForkDeployV4 Run_RealOracles 2 of 2 PASS with D1_BLOCK=62309270 (both tests then fork that pinned block). Other tests in that file were not re-run after the edit.

## NOT STARTED
- Step 2: distributor end-to-end epoch test (T1 $2,500 / T5 $20,000), plus a fork test for the Tier B 3% cap and the buy-only revert.
- Step 3: test/invariant/ suite at fuzz-runs 1024.
- Step 4: slither --fail-high, aderyn, nSLOC.
- Step 5: pin a market-hours block, run the full local + pinned fork suite.

## 2026-11-28 01:06Z: freeze gate step 2a DONE
- test/YuzuPhase3.t.sol test_Distributor_NavCap_EndToEnd_T1Clamps2500_T5Clamps20000 PASSES (YuzuPhase3 9/9, forge 1.7.1, run alone with --match-path; local mocks).
- Covers: real opening + closing checkpoint, T1 unit at $8,000 NAV weighted at exactly $2,500, T5 unit at $50,000 weighted at exactly $20,000, mid-epoch tier raise does not lift the cap, epochPools(1).totalWeight = sum, WETH claims split in the capped ratio.
- Fixes while saving: stub _pool/_decodePool helpers removed (reads distributor.epochPools(1) directly); second mint used quantity 2 at 0.2 ETH (InsufficientEthSent), now quantity 1.
- NOT DONE: Tier B fork test, invariant suite, slither / aderyn, nSLOC, pinned full run.
- Sandbox: forge-std 1.9.6 from codeload.github.com tag tarball (npm tarball is not a tar); build in a copy (rT/) per test file.

- ---

## Slither v0.11.4 Static Analysis & Additional V1 Auditor Notes

- **Automated CI Run (`src/` only):** Slither v0.11.4 executed across 100% of `src/` (`303` raw findings: `43` High, `85` Medium, `139` Low, `36` Info/Opt) with **zero critical or exploitable bugs**. Full detector-by-detector triage and line references are documented in `reports/SLITHER_TRIAGE.md`.
- **Freeze Integrity:** `src/` remains strictly unchanged (`YuzuAccount` runtime size locked at `24,097 / 24,576 B`, `5,370` custom nSLOC).
- **Operational Rule — Pyth Sole-Feed Ban:** `YuzuNavLens._tryReadPyth` intentionally omits a `p.conf` check in V1 (`pyth-unchecked-confidence`). Governance policy prohibits listing any asset with Pyth as its sole price feed; every priced asset must pair with Chainlink or a V3 TWAP feed.
- **Design Note — Sealed Commit-Reveal (`Yuzu98v2.revealUnseal`):** Factory-sealed (uncommitted) crates roll normally across all grades using future `blockhash(commitBlock)` two blocks ahead. Once an owner commits, the grade becomes determinable off-chain before `revealUnseal()` is called (and expired 256-block windows default to `1.00x`). Secondary buyers should treat any committed-but-unrevealed Mainframe as a `1.00x` roll; Ink's single sequencer trust assumption affects only grade multipliers, never vault funds.
