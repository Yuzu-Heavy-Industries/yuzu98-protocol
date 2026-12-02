# Day-0 registry: 10 priced assets, 32 routes (2026-11-22)

Founder request 2026-11-21 14:14Z. src/ is frozen and untouched: the 27 files under src/ in the sandbox are byte-identical to the saved copies and none carries a Nov 21 / Nov 22 change marker. Only two files changed:

- script/DeployYuzu98V50.s.sol
- test/YuzuInkForkDeployV4.t.sol

Nothing was deployed. Every run below is a fork (a local copy of Ink) with stand-in oracles set to each pool's own price.

## What the script does now

- wSPYx: Chainlink only. SPY_CL_FEED is required, SPY_PYTH_ID is optional and defaults to bytes32(0). Registered isWrapper false, because Ink's "wSPYx-USD (Calculated)" feed prices the wrapped token. SPY_CL_FEED_PRICES_UNDERLYING=true flips it if a plain SPY feed is ever used.
- wNVDAx: Chainlink only, on "wNVDAx-USD (Calculated)" 0x2328B6602e93d07f69099a8b120846409B9D3047, isWrapper false. NVDA_CL_FEED overrides it.
- wAAPLx, wTSLAx, wMSTRx, wNFLXx, wSPCXx: Pyth only (Equity.US.<TICKER>/USD), isWrapper true. Chainlink's reference data directory for Ink lists no AAPL, TSLA, MSTR, NFLX or SPCX feed (it does list wSPYx, wNVDAx and wQQQx calculated feeds).
- wSPCXx 0x8e2eeD8b8B5E13Ea7BF38e50d7821d2C57309072 (symbol wSPCXx, 18 decimals, "Wrapped SpaceX xStock"), Uniswap V3 USDG pool at fee 500: 0xDf1531451f6D97f847B27FaC671738D113db1406, from the V3 factory the Universal Router uses. Routes: USDG <-> wSPCXx one V3 hop, WETH <-> USDC <-> USDG (v4) <-> wSPCXx (V3 fee 500).
- Dropped from Day 0: wAMZNx, wGOOGLx, wMCDx. Addresses and Pyth ids are kept in the comment above inkDayZeroXStocks() for a later 48h timelock listing.
- XSTOCK_TOKENS / XSTOCK_PYTH_IDS (added 2026-11-21) are no longer read. New optional env: NVDA_CL_FEED, V3_FACTORY, SPY_CL_FEED_PRICES_UNDERLYING.
- run() reverts before deploying anything if a Quotrons v4 pool is not initialized (V4PoolNotInitialized) or the V3 pool does not exist (V3PoolNotFound). That checks existence, not liquidity.
- xStock maxAge stays 3600 (XSTOCK_MAX_AGE_SECONDS, a script constant).

## Fork run, block 61,856,246, YuzuInkForkDeployV4.t.sol 4 of 4

- run() registers 10 priced assets and 32 routes, every path checked.
- Registry deploy: initcode 34,525 bytes (limit 49,152), execution gas 12,556,223, calldata gas 333,184, estimated transaction total 12,910,407 of Ink's 30M block (was about 15.5M with 12 assets / 40 routes).
- #0000 and a US_BASKET mint complete (kBTC 4 to 5 bps, USDG 24 to 25 bps under pool spot).
- wSPYx-only mint completes, 171 bps short against the 250 limit.
- All 7 xStock pools trade both ways on a 10 USDG buy. Buy shortfall vs pool spot: wSPCXx 5 bps, wMSTRx 37, wSPYx 39, wNFLXx 40, wAAPLx 41, wNVDAx 42, wTSLAx 62. The 3-hop WETH route: 41 bps (wSPCXx) to 120 bps (wTSLAx).
- Also re-run: YuzuFull17Integration.t.sol 7 of 7. NOT re-run: the other 50 local tests and the other three fork files.

## Pool spot against the market (Yahoo, Friday 2026-11-20 4 PM ET close)

Wrapped value = share price x convertToAssets.

| token | pool spot, USDG | market-implied | pool vs market |
|---|---|---|---|
| wAAPLx | 351.51 | 343.86 | +2.2% |
| wSPCXx (V3) | 130.30 | 127.79 | +2.0% |
| wTSLAx | 362.89 | 345.82 | +4.9% |
| wSPYx | 772.84 | 694.97 | +11.2% |
| wNFLXx | 796.37 | 567.30 (10 x 56.73) | +40% |
| wMSTRx | 121.05 | 77.80 | +56% |
| wNVDAx | 210.22 | 125.74 | +67% (Chainlink feed 128.95) |

wNFLXx sanity check FAILS: convertToAssets(1e18) is 10e18 and NFLX closed 56.73, so one wNFLXx should be about 567.30; the pool says 796.37. A Pyth-only oracle (share price x 10) lines up with the wrapper, not with the pool.

With real oracles, a buy through a pool trading above the oracle by more than the slippage limit reverts. On these numbers that is wSPYx, wNFLXx, wMSTRx and wNVDAx; wTSLAx is over the 2.50% limit too. Sells into those pools would pass. Measured on a weekend, against Friday's regular close; after-hours prices not checked.

## Chainlink feeds stop outside US market hours

Read at 2026-11-22 13:39Z (Sunday):
- wSPYx-USD (Calculated) 0x713e7F6f38779DC38a64B26862f2CfF1C10cADbf: 702.59, last update Fri 7:43 PM ET, 36.9 hours old.
- wNVDAx-USD (Calculated): 128.95, last update Fri 8:00 PM ET.
- The directory lists a 3600 s heartbeat for both, but neither has updated since Friday evening.

So with maxAge 3600, any call that needs a fresh wSPYx or wNVDAx price reverts OraclePriceStale while the feed is idle (nights, weekends, holidays). I have not traced every caller; the wSPYx-only (NON_US_XSTOCK) mint is one. The 96h Liquid NAV ceiling was not hit: a normal weekend gap is about 56h if the feed resumes Monday pre-market (my estimate, not observed).

## Still open

- Pyth: Hermes is still 401 from the sandbox, so no update blob; the five Pyth-only xStocks are untested on real Pyth. None of those feeds had ever been posted on Ink when read earlier on 2026-11-22.
- run() with live feeds and 1,000 vaults: not run. The fork used mock oracles and 3 vaults.
- Founder decisions: what to do about stale xStock pools (wait for Quotrons to re-peg / deepen, or drop wNVDAx, wMSTRx, wNFLXx from Day 0), and whether xStock mints being closed outside market hours is acceptable at maxAge 3600.
