# All 9 Quotrons xStock pools registered on Day 0 (2026-11-21)

Founder request 2026-11-21 03:43Z. src/ untouched (hash of the tested src tree equals the stored one).
Nothing deployed or sent. A fork is a local copy of Ink.

## What changed (2 files)

script/DeployYuzu98V50.s.sol
- NEW struct XStockInput, struct V4RegistryParams, error XStockListInvalid.
- NEW inkQuotronXStocks(): the 8 wrapped xStocks other than wSPYx, each with its Pyth Equity.US.<TICKER>/USD id.
- NEW buildV4RegistryInputs(V4RegistryParams): 3 + n assets, 4 + 4n routes. With 9 xStocks: 12 assets, 40 routes.
  Every xStock: isWrapper true, isCryptoLeg false, 18 decimals, maxAge 3600, chainlinkFeed address(0), Pyth id.
  Routes 0 to 7 are the same eight as before (wSPYx is xStocks[0]); four per further xStock from index 8.
- The old 17-argument buildV4RegistryInputs (4 assets / 8 routes) is kept unchanged, marked LEGACY. run() no
  longer calls it; the older fork tests still do.
- run() / _v4InputsFromEnv: now registers all 9. New optional env XSTOCK_TOKENS and XSTOCK_PYTH_IDS (comma
  separated, same order) replace the built-in list of 8. wSPYx still comes from WSPYX_TOKEN + SPY_PYTH_ID and
  stays the Seeder's seed token. SPY_CL_FEED is NO LONGER READ on the v4 path.
- run() stops before deploying anything if any of the 12 pools is not initialized or an xStock is not 18
  decimals. It checks the pool exists, not that it has liquidity.

test/YuzuInkForkDeployV4.t.sol
- The run()-from-env test now asserts 12 priced assets, each xStock's registry config, and all 40 route paths
  byte for byte, then logs each Quotrons pool (spot, in-range liquidity, a 10 USDG buy and sell back, a 0.01 WETH
  3-hop buy and sell back). Trades are undone with a state snapshot before the mints.

## The 9 wrapped xStocks (Initialize logs with hooks = QuotronStockHook; 9 pools, all paired with USDG,
## all fee 0x800000 / tickSpacing 60; symbol, 18 decimals and convertToAssets read on the fork)

| token | address | convertToAssets(1e18) | Pyth id (Hermes list, re-checked 12:42Z) |
|---|---|---|---|
| wSPYx | 0xE7E553Cd128F0011777323A0b44a7b96EA1CB540 | 1.00747 | 0x19e09bb805456ada3979a7d1cbb4b6d63babc3a0f8e8a9509f68afa5c4c11cd5 |
| wAAPLx | 0x943BF64D566c32A2Bcd41AC92FB63C111cC9De8f | 1.00380 | 0x49f6b65cb1de6b10eaf75e7c03ca029c306d0357e91b5311b175084a5ad55688 |
| wAMZNx | 0x910cabdE3EBa7Fc1Ce64fD14bD680b9f60fA0F90 | 1.00000 | 0xb5d0e0fa58a1f8b81498ae670ce93c872d14434b72c364885d4fa1b257cbb07a |
| wGOOGLx | 0xf8c5308F80E459bb53d9EbE689854d9cBb2Caa6f | 1.00238 | 0x5a48c03e9b9cb337801073ed9d166817473697efff0d138874e0f6a33d6d5aa6 |
| wMCDx | 0xc6639026a3a862cd4fcbae3f67cB2D25A2959d37 | 1.02118 | 0xd3178156b7c0f6ce10d6da7d347952a672467b51708baaf1a57ffe1fb005824a |
| wMSTRx | 0x30987adF0B11dc698438a99BA04ec3a1AB2c7EaB | 1.00000 | 0xe1e80251e5f5184f2195008382538e847fafc36f751896889dd3d1b1f6111f09 |
| wNFLXx | 0x7d87fD6A379714194a797c0bBB8B40c30D250856 | 10.00000 | 0x8376cfd7ca8bcdf372ced05307b24dced1f15b1afafdeff715664598f15a3dd2 |
| wNVDAx | 0xa8ddb5Cd96b5222AFe198316E9A57CAA642850D5 | 1.00170 | 0xb1073854ed24cbc755dc527418f52b7d271f6cc967bbf8d8129112b18860a593 |
| wTSLAx | 0xc3FdBe3A68EE5dE461D30415a8165cf9Aefe1171 | 1.00000 | 0x16dad506d7db8da01c87581c87ca897a012a153557d4d578c3b9c9e1bc0632f1 |

## Fork run: forge test --match-path test/YuzuInkForkDeployV4.t.sol, 4 of 4, block 61,766,717
Mock oracles set to pool spot, no liquidity added, run() with 3 vaults.

- run() completes; 12 priced assets and 40 routes registered, every path checked.
- Registry initcode 40,221 bytes (limit 49,152). Registry deploy 15,495,812 execution gas, calldata gas not
  included; Ink block gas limit read as 30,000,000.
- #0000 and a US_BASKET mint complete (kBTC 5 bps short, USDG 67 to 68 bps short).
- wSPYx-only mint completes at 214 bps short against the 250 limit. It was 170 on Nov 20. The WETH -> USDG
  hops went from 17 to 67 bps (AegisHook fee is dynamic); headroom is now 36 bps.
- Lens price for each xStock = mock Pyth price x convertToAssets (asserted), with no Chainlink feed.

Pools, shortfall vs pool spot:

| token | pool spot USDG | in-range L | 10 USDG buy | 0.01 WETH 3-hop buy | result |
|---|---|---|---|---|---|
| wSPYx | 772.84 | 3.8e14 | 0.39% | 1.22% | has liquidity |
| wAAPLx | 347.39 | 4.6e14 | 0.41% | 1.26% | has liquidity |
| wMSTRx | 121.05 | 1.2e15 | 0.37% | 1.19% | has liquidity |
| wNFLXx | 796.37 | 3.3e14 | 0.40% | 1.24% | has liquidity |
| wNVDAx | 210.22 | 5.4e14 | 0.42% | 1.28% | has liquidity |
| wTSLAx | 362.89 | 1.6e14 | 0.62% | 1.61% | has liquidity, thinnest |
| wAMZNx | 264.26 | 1000 | reverts 0x5212cba1 | reverts | NO usable liquidity |
| wGOOGLx | 352.31 | 1000 | reverts 0x5212cba1 | reverts | NO usable liquidity |
| wMCDx | 281.26 | 1000 | reverts 0x5212cba1 | reverts | NO usable liquidity |

Error 0x5212cba1 not decoded. All sell-back legs on the six live pools executed.

## Open, read at Ink block 61,766,898 (12:48Z)

1. NO xStock CAN BE PRICED ON INK TODAY WITH THESE SETTINGS. Pyth on Ink reverts on getPriceUnsafe for all 9
   equity ids (never posted). With chainlinkFeed = address(0), Pyth is the only source, so every call that
   prices an xStock needs Pyth update data in the same transaction. Hermes still returns 401 from here, so no
   blob was obtained and nothing was run on real Pyth data. One source also means no second price to check
   against.
2. wSPYx lost its Chainlink feed under this instruction (it had the calculated wSPYx-USD feed 0x713e...ADbf).
   That feed read 702.59 (updated 00:43Z) against pool spot 772.84: the pool is now 10.0% above it (7.3% on
   Nov 19). A wSPYx-only mint on real prices still fails on that gap, whichever oracle is used.
3. Pool prices of the other 8 were not compared with real stock prices (no oracle data obtained).
4. Three pools (wAMZNx, wGOOGLx, wMCDx) are registered but cannot be traded at today's liquidity.
5. Not re-run: the 57 local tests and the other three fork files. The whole repo compiled in this run.
   run() used 3 vaults, not 1,000.
