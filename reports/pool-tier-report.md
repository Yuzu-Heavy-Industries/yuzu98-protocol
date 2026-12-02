# Pool tier report — Ink mainnet (57073), pre-audit freeze step 1

Read 2026-11-27 ~4:48 PM ET, Ink block 62,317,681 (live RPC, read-only; script diag/pools.mjs, raw JSON in /runs/51d6d46f-.../output/pool-diag.json).
Chainlink ETH/USD 1,664.01, BTC/USD 59,731.29 at that block.

Tier A floor used (founder handoff, Final Freeze Patch Handoff.md step 6): >= $15,000 two-sided liquidity, cardinality >= 600.
I applied it as: the THINNER side of the pool (USD value of the token held by the pool) must be >= $15,000.
Chainlink-core assets (WETH, kBTC, USDG, wSPYx, wNVDAx) are Tier A by the handoff regardless of depth.
USD of an xStock side is pool spot x USDG = $1; not checked against market.

## Uniswap V3 0.05% xStock / USDG pools (registered Day-0)

| xStock | pool | USDG side | xStock side | thinner side | cardinality | tier |
|---|---|---|---|---|---|---|
| wSPYx | 0x06fB...0F47 | $27,316 | $27,660 | $27,316 | 600 | A (Chainlink core) |
| wNVDAx | 0x0195...4727 | $3,058 | $36,831 | $3,058 | 600 | A by handoff (Chainlink core), FAILS depth floor |
| wAAPLx | 0x8986...89D6 | $35,659 | $17,925 | $17,925 | 600 | A |
| wTSLAx | 0x0944...ED5E | $31,948 | $20,732 | $20,732 | 600 | A |
| wSPCXx | 0xDf15...1406 | $23,779 | $25,852 | $23,779 | 600 | A |
| wPLTRx | 0xe5D0...6506 | $21,768 | $26,595 | $21,768 | 600 | A |
| wNFLXx | 0x111D...99ff | $7,976 | $34,108 | $7,976 | 600 | B (moved) |
| wMSTRx | 0x169F...069D | $1,939 | $37,270 | $1,939 | 600 | B (moved) |

wNVDAx, wNFLXx and wMSTRx are lopsided: the stock side is deep, the USDG side thin, so BUYING the stock with USDG
runs out first. wNVDAx is kept on the founder's 2026-11-22 decision; its buys reverted on the fork before.

## Quotrons v4 xStock / USDG pools (fee 0x800000, tick spacing 60, QuotronStockHook)

| xStock | in-range liquidity | tier |
|---|---|---|
| wSPYx | 396,395,444,047,733 (~$22k virtual in range) | not routed Day-0 (V3 pool used) |
| wAMZNx | 1000 units (~$0) | B (moved) |
| wGOOGLx | 1000 units (~$0) | B (moved) |
| wMCDx | 1000 units (~$0) | B (moved) |

v4 is a singleton, so per-pool token balances are not readable; only in-range virtual depth is shown.

## Crypto legs

Ink v4 pools (fee 0x800000, tick spacing 1, AegisHook 0xe449...10cc), in-range virtual depth:
- kBTC/WETH: ~$18.4M virtual
- WETH/USDC: ~$2.48M virtual
- USDG/USDC: ~$321M virtual (tick 0, stable range)
- WETH/USDT0: ~$6.53M virtual (2.6x the WETH/USDC pool) — not used by the routes
- WETH/USDG direct v4 (same key): initialized, liquidity 0

Uniswap V3 (factory 0x6408...3424), WETH against each dollar token, thinner side:
- WETH/USDG 1.00%: $6,474 (tvl $16,722), cardinality 1
- WETH/USDG 0.30%: empty
- WETH/USDT0 0.30%: $793 (tvl $4,019), cardinality 1800
- WETH/USDC.e 0.30%: $9,087 (tvl $26,890), cardinality 600
- every other V3 WETH pair read: under $500

Reading: the current route WETH -> USDC -> USDG on Ink v4 is the deepest path to USDG. WETH/USDT0 on v4 is deeper
than WETH/USDC, but a USDT0 route would need a USDT0/USDG hop that I did not read. No route change made.

## What changed in the Day-0 registry

script/DeployYuzu98V50.s.sol inkDayOneXStocks(): 10 entries -> 5 (wNVDAx, wAAPLx, wTSLAx, wSPCXx, wPLTRx); with wSPYx
from env that is 6 xStocks. Day-0 = 9 priced assets / 28 routes (was 14 / 48). Removed: wMSTRx, wNFLXx (TWAP feeds no
longer deployed), wAMZNx, wGOOGLx, wMCDx. Re-adding any goes through the registry's 48h timelock; as Tier B they need
no registry asset entry.

Registry initcode with 9 assets + 28 routes: 32,790 of 49,152 bytes (was 47,030). Estimated deploy 10,829,017 gas (was
17,450,055). Measured on the fork at block 62,309,270.
