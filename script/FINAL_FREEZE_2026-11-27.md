# Final Freeze Patch pass, 2026-11-27 (founder handoff "Final Freeze Patch Handoff.md")

Nothing was broadcast. Nothing was deployed. A fork is a local copy of Ink.

## STATE AT 19:56Z

THE SIX EDITED src FILES NOW COMPILE (solc 0.8.24, via_ir) and test/YuzuFull17Integration.t.sol passes 7 of 7 on
them. No other suite has run on the new code yet, and the tests that assert the old numbers are not updated.

Sizes read from out/*.json after that compile (runtime / initcode, bytes; limit 24,576 runtime):
- YuzuAccount 24,097 / 25,078 (runtime unchanged, 479 spare)
- YuzuAccountCompanion 11,290 / 12,007
- YuzuCartridge 18,312 / 18,948
- YuzuRegistry 9,809 / 12,438 WITHOUT its constructor arguments; the initcode with the 14 assets and 48 routes was
  46,648 before this patch and has NOT been re-measured (limit 49,152)
- YuzuTreasury 19,699 / 20,453
- YuzuDistributor 10,217 / 10,902
- YuzuSeeder 15,635 / 17,063, YuzuSocketBay 9,597 / 10,020, YuzuNavLens 5,360 / 5,629, YuzuPoolHook 7,725 / 8,356,
  Yuzu98v2 10,185 / 10,975, YuzuRenderer 7,920 / 8,268, YuzuToken 1,715 / 2,703, YuzuPriceArchive 1,891 / 2,062

forge build --sizes itself was not completed: the sandbox died during it. Sizes above come from the artifacts.

## STATE AT 19:46Z (superseded by the section above where they differ)

Step 1 (diagnosis) DONE: reports/fork-revert-diagnosis.md.

Steps 2, 3, 4, 5.1 are WRITTEN INTO src AND SAVED, BUT NOT YET COMPILED AND NO TEST HAS RUN ON THEM.
Until a compile and the local suites pass, treat these six files as unverified:

- src/YuzuAccountCompanion.sol: DESK_FEE_DISTRIBUTOR_BPS 5500 -> 7000; new DESK_FEE_STEP_BPS 5 and
  deskFeeBpsFor(vault) (Tier 1 25 bps down to Tier 5 5 bps, read from YuzuSocketBay.ramTier for the calling vault);
  swapFor uses it.
- src/YuzuTreasury.sol: DESK_FEE_TREASURY_BPS 2500 -> 1000, SKIM_TREASURY_BPS 3000 -> 2000 (non-WETH escrow path).
- src/YuzuCartridge.sol: SKIM_DISTRIBUTOR_BPS 4000 -> 5000 (30% buyback, 20% Treasury remainder); new
  executeTierBSwap + _chargeTierBCap + tierBUsedBps / tierBStamp + three local interfaces.
- src/YuzuDistributor.sol: NAV_CAP_USD removed; navCapUsdForTier(tier) = 2,500 / 5,000 / 10,000 / 15,000 / 20,000,
  using the tier recorded at the epoch's opening checkpoint.
- src/YuzuAccount.sol: claimExternalNftReward is _onlyOwner() (was _onlyOwnerOrAi()). One line.
- src/YuzuRegistry.sol: isTierBToken mapping, TierBTokenSet event, setTierBToken (48h to add, instant to remove,
  refuses a registered priced asset).

Tests NOT yet updated for any of this (expected to fail until they are): YuzuPhase4 (desk fee split), YuzuPhase5
(skim split), YuzuIntegration (splits), YuzuClaimRelay (AI key claims), YuzuPhase3 (NAV cap), plus new tests to
write for the Tier B swap, the RAM-tier fee and the RAM-tier cap.

To back the patch out: the six files' previous versions are the 2026-11-27 15:20Z Option B state (file version
history), and every edit is marked "Final Freeze Patch 2026-11-27".

## Things in the handoff that do not match the code (decided as below, each needs the founder's eye)

1. Tier B "pulls only non-seed input tokens via pullSlot2Asset": works for BUYING a Tier B token with a priced
   asset. It cannot SELL one: pullSlot2Asset in YuzuAccount refuses unpriced assets, and the handoff forbids any
   change that adds bytes to YuzuAccount. So executeTierBSwap is BUY ONLY. A Tier B token leaves the vault through
   a Tier-3 withdrawal (Guardian co-sign or 48h).
2. A Tier B buy removes its whole cost from Liquid NAV and no oracle prices the output. Owner-only plus a
   caller-chosen minOut would let a stolen Owner key empty every non-seed asset through a thin pool in one
   transaction, past the Guardian and the 48h timelock. I ADDED a rolling 24h cap: Tier B spending is limited to
   the vault's own lossBudgetBps (3.00% of Liquid NAV per day by default, 5.00% at most). NOT IN THE HANDOFF.
3. "YuzuCartridge ships switched OFF on day 0": implemented as no Tier B token being flagged at deployment. There
   is no separate on / off switch.
4. Tier B allowlist: a token flag (setTierBToken) plus the existing route registry (executeSetRoute, 48h;
   removeRoute, instant). No separate adapter allowlist was added.
5. Handoff says YuzuCartridge is 15,105 bytes. That was the 2026-11-23 figure; re-measured below.
6. Paths in the handoff (test/fork/*, reports/, slither.config.json, Invariant contracts) do not exist in this
   repo. reports/ was created. Fork tests are test/YuzuInkFork*.t.sol.

## Results

### Local suites, 21:17Z: 97 of 97 pass on the patched src and the updated tests

Run one file per forge call (--match-path). The first six ran 20:10Z to 20:15Z, the other eight 21:10Z to 21:17Z;
src did not change in between. No compiler error or warning line in any of the 14 logs.

- YuzuFinalFreeze 6 (NEW: Tier B swap, Tier B registry flag, rolling 24h cap, RAM-tier desk fee)
- YuzuPhase1 12, YuzuPhase2 4, YuzuPhase3 8 (one new: cap table), YuzuPhase4 4, YuzuPhase5 3, YuzuPhase6 3
- YuzuIntegration 10, YuzuFull17Integration 7, YuzuClaimRelay 12
- YuzuAuditFixes 7, YuzuAccountAuditFixes 4, YuzuAdapters 2, YuzuV3TwapFeed 15

Tests changed to the new numbers: YuzuPhase4 (desk fee 70/20/10), YuzuPhase5 (skim 50/30/20), YuzuIntegration
(29 edits: both splits, and the unit there is RAM Tier 2 so its desk fee is 20 bps), YuzuClaimRelay (11 edits: a
live AI session key now gets OnlyOwner).

Limits of these tests:
- The cap table test checks navCapUsdForTier only. No test drives a full epoch to show a Tier 1 unit's qualifying
  NAV being cut at 2,500 and a Tier 5 unit's at 20,000.
- YuzuFinalFreeze uses mocks for the mainframe, lens, routers, socket bay, distributor, treasury and hook. Tier B
  has not run on a fork of Ink or against a real pool.
- All new tests are mine. Nobody else has reviewed them.

### Sizes, read from out/*.json at 21:17Z (runtime / initcode, bytes; runtime limit 24,576)

Same as the 19:56Z table above for all 14 listed there. Adapters: YuzuV3TwapFeed 4,141 / 5,501,
YuzuSwapRouterAdapter 7,457 / 7,777, YuzuRelativeStrengthAdapter 2,428 / 2,725. Largest is YuzuAccount at 24,097.
YuzuRegistry initcode WITH the 14 assets and 48 routes: see the fork section below.

### Ink fork, on the patched code (run 21:18Z to 21:24Z)

- test/YuzuInkForkDeployV4.t.sol with D1_BLOCK=62309270: 5 of 5 pass. THAT BLOCK IS PINNED. It is the 2:27 PM ET
  block where the same test already passed before this patch, so the test named ..._LatestBlock did NOT run at the
  latest block here. The patched code has not been run at the current block or at the failing 62,293,900 block.
- From that run: YuzuRegistry initcode with 14 assets + 48 routes is 47,030 bytes of 49,152 (2,122 spare; it was
  46,648 before the Tier B flag). Registry deploy estimate 17,450,055 gas of Ink's 30M (execution 16,997,275,
  calldata 431,780, base 21,000).
- test/YuzuInkFork.t.sol at the latest block: 2 of 2 pass (treasury, hook, socket bay on the real PoolManager;
  adapter swaps on the real Quotrons pool). Block number not recorded.
- test/YuzuInkForkClaimRelay.t.sol at the latest block, re-run 21:27Z after the first attempt hit the sandbox
  session limit: 2 of 2 pass (real WIRED claimRewards and real Quotrons claimAndWithdraw, with the Owner-only
  claim relay). Block number not recorded.
- NOT RUN on the patched code: YuzuInkForkDeploy.t.sol, YuzuInkForkLiveOracles.t.sol, and YuzuInkForkDeployV4 with
  no pinned block.

So handoff gate 4 ("100% green on current block") is NOT met, and per reports/fork-revert-diagnosis.md it cannot
be promised: the result depends on how far the WETH to USDG leg sits under the oracle at that block.

### Not done from the handoff
- Step 6, reports/ink-pool-tiers.md: not started.
- Step 7.1, forge build --sizes: not run as a command (it kills the sandbox). Sizes come from the artifacts.
- Step 7.3, invariant fuzzing: no Invariant contracts exist in this repo. Not written.
- Step 7.5, slither and aderyn: not run. No python or rust toolchain was set up in the sandbox.
- Ink Sepolia burn-in: not started.
- Master spec and website: not updated for Option B+ or Tier B.
