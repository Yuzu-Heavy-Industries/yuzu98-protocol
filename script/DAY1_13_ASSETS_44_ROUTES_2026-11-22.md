# Day-1 registry: 13 priced assets / 44 routes, TWAP bridge (2026-11-22 18:05Z)

Founder requests 2026-11-22 16:17Z and 17:26Z. Nothing deployed or broadcast; every run below is a local fork of Ink.

## What changed
- NEW (step 1, 16:17Z pass): `src/adapters/YuzuV3TwapFeed.sol`, `test/YuzuV3TwapFeed.t.sol`.
- CHANGED (this pass): `script/DeployYuzu98V50.s.sol`, `test/YuzuInkForkDeployV4.t.sol`. The save wrote only these two files (the identical copies in `wip-day1/` were deleted 2026-11-22 18:30Z at the founder's request). No other file in `src/` was written.

Script:
- `inkDayOneXStocks()` replaces `inkDayZeroXStocks()`. run() registers wSPYx first, then these nine.
- `XStockInput.twapFeed` flag; `DeployParams.twapFeeds` (`TwapFeedSpec[]`); `DeployedContracts.twapFeeds`.
- `_twapFeedSpecs` builds one spec per TWAP stock and calls the pool's `observe([1800, 0])` as a pre-deploy check, so run() stops before deploying anything if a pool lacks 30 minutes of observations.
- `_deployTwapFeeds` deploys each `YuzuV3TwapFeed(pool, token, USDG, USDG_CL_FEED, 1800, 86400)` before the registry and writes its address into that asset's `chainlinkFeed`. Reverts `TwapFeedAssetInvalid` unless the asset has no Chainlink feed, no Pyth id and isWrapper false.
- wSPYx now routes through its Uniswap V3 0.05% USDG pool (was Quotrons v4). `SPY_CL_FEED` required, `SPY_PYTH_ID` default 0, isWrapper false (`SPY_CL_FEED_PRICES_UNDERLYING=true` flips it).
- wNVDAx: V3 0.05%, Chainlink 0x2328B6602e93d07f69099a8b120846409B9D3047, `description()` = "wNVDAx-USD (Calculated)" (same family as "wSPYx-USD (Calculated)"), so isWrapper false. `NVDA_CL_FEED` overrides.
- wAAPLx, wTSLAx, wMSTRx, wNFLXx, wSPCXx: V3 0.05%, TWAP feed, isWrapper false, pythFeedId 0. Their Pyth ids are no longer in the script (see QUOTRONS_9_XSTOCKS_2026-11-21.md).
- wAMZNx, wGOOGLx, wMCDx: placeholders on Quotrons v4 with Pyth ids, isWrapper true.
- Crypto: WETH / kBTC / USDG on Ink v4 routes, Chainlink feeds only in the test (eOracle feeds reverted when last read, not used).
- Optional env `V3_FACTORY` (default INK_V3_FACTORY).

## Fork test (real Chainlink feeds, real Pyth contract with no update data, real pools, no time warp, 3 vaults)
Two tests run the same body through run():
- `test_ForkDay1_Run_RealOracles_MarketHoursBlock`: block 61,700,000 (unix 1795198411, Friday 2026-11-20 about 1:13 PM ET).
- `test_ForkDay1_Run_RealOracles_LatestBlock`: Ink as it is when run (61,871,982, Sunday 2026-11-22 about 18:00Z).
Asserts: deploy, 13 assets, 44 route paths byte for byte, TWAP feed answer = lens.requireFresh, US_BASKET mint, Tier-1 20 USDG buy and sell of each of the five TWAP stocks. Everything else is logged, so read the logs.
Both PASS. The 10-asset / 32-route run() test is replaced.

### Friday block 61,700,000
- All seven V3 pools: observationCardinality 600 / next 600. No increase needed.
- Chainlink ages: ETH 56 s, BTC 123 s, USDG 1,344 s, wSPYx 167 s, wNVDAx 46 s.
- wSPYx pool 706.14 vs Chainlink 705.04 (+15 bps). wNVDAx pool 136.71 vs Chainlink 133.99 (+203 bps).
- 30-minute TWAPs (USDG per token): wAAPLx 346.75, wTSLAx 352.17, wMSTRx 80.73, wNFLXx 576.56, wSPCXx 128.65. Spot vs TWAP within 44 bps.
- USDG held per pool: wSPYx 20,028; wNVDAx 663; wAAPLx 32,972; wTSLAx 23,361; wMSTRx 1,153; wNFLXx 4,624; wSPCXx 22,097.
- #0000 and #0001 US_BASKET: completed, kBTC 29 bps and USDG 33 bps under oracle.
- NON_US_XSTOCK (wSPYx via V3, Chainlink price): completed, 64 bps under oracle vs the 250 limit.
- Tier-1 swaps from vault #0001 (shortfall vs oracle, incl. 0.25% desk fee): 20 USDG buy / sell-back / 0.003 WETH 3-hop buy
  - wSPYx 62 / 0 / 107 bps
  - wAAPLx 40 / 19 / 85
  - wTSLAx 25 / 34 / 70
  - wMSTRx 48 / 11 / 93
  - wNFLXx 0 / 62 / 43
  - wSPCXx 75 / 0 / 121
  - wNVDAx: BOTH BUYS REVERTED, error 0x71c4efed (name not decoded). Its two values read as received and minimum: 20 USDG buy 4.5% under the minimum, 0.003 WETH buy 2.7% under. Sell not tested.
- Placeholders: lens.requireFresh reverts for all three (no Pyth price). A vault NAV read still works with a mocked 1 wAMZNx balance and returns the same NAV (the placeholder counts as zero). That balance is the only mock in the test.
- Gas: registry initcode 43,069 bytes (limit 49,152); registry deploy estimated 15,988,791 gas total (execution 15,573,035 + calldata 394,756 + 21,000) of 30M. One TWAP feed deploy 872,273 gas, runtime 4,141 bytes.

### Sunday block 61,871,982
- Chainlink wSPYx feed 148,591 s old, wNVDAx 147,570 s old (about 41 hours). lens.requireFresh reverts for both (error 0x17fa8176 with maxAge 3600).
- run(), #0000 and US_BASKET complete (7 to 8 bps).
- NON_US_XSTOCK (wSPYx) mint REVERTS, and every wSPYx / wNVDAx Tier-1 buy reverts.
- All five TWAP stocks: buy, sell and 3-hop buy complete (wSPCXx 3-hop 43 bps).
- wNVDAx pool 134.85 vs stale Chainlink 128.95 (+457 bps).

## Other runs this pass
- YuzuFull17Integration 7/7, YuzuV3TwapFeed 15/15, the three older tests in YuzuInkForkDeployV4 3/3. Whole repo compiled (71 files).
- NOT re-run: the other 50 local tests, the other three fork files, 1,000 vaults.

## Open
- wNVDAx cannot be bought through its V3 pool at these sizes. FOUNDER DECIDED 2026-11-22 18:30Z: leave it registered as-is.
- wSPYx / wNVDAx are unpriceable outside US market hours at maxAge 3600, so the wSPYx-only mint fails nights and weekends.
- Registry initcode is at 88% of the 49,152-byte limit; that limit binds before gas if more Day-0 assets are added.
- The five TWAP stocks are priced by their own pool (accepted by founder 17:26Z). The wMSTRx pool holds about 1,150 USDG and wNFLXx about 4,600, the smallest of the five. No test tries to move a TWAP.
- Full logs: /runs/534573e7-a12b-4979-b386-3c5cbd70413c/output/fork_mkt.txt and /runs/a89636dc-6579-4196-94fa-735a71a6d874/output/fork_latest.txt (kept about 14 days).
