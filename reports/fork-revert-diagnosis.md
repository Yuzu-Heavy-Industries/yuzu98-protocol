# Fork revert diagnosis, 2026-11-27 (Final Freeze Patch, Step 1)

Nothing was broadcast. A fork is a local copy of Ink. Run on the Option B code as saved at 15:20Z, before any
Final Freeze Patch edit. Test: test/YuzuInkForkDeployV4.t.sol, test_ForkDay1_Run_RealOracles_LatestBlock.
The repo has no test/fork/ folder; the fork tests are test/YuzuInkFork*.t.sol.

## Result

The morning failure reproduces at a pinned block and is NOT a wiring or routing bug.

- Pinned block 62,293,900 (unix 1795792311 = 10:11:51 AM ET, about 3 minutes before the original run): FAIL with the
  same message, "wPLTRx: USDG buy, sell to USDG, WETH buy, sell to WETH: 2 != 4".
- Latest block at 2:27 PM ET (62,309,270, unix 1795807681): PASS. Only the wNVDAx 3-hop WETH buy reverted.

So the result is block-dependent, as on 2026-11-23.

## Revert selector

Every reverted swap returned the same custom error:

    0x71c4efed = SlippageExceeded(uint256 amountOut, uint256 minAmountOut)

It is raised by the swap router adapter when the fill is below the minimum the vault passed in. The vault's minimum
is 99% of the oracle quote (Fence F5 per-trade limit, 9900 bps), taken after the 0.25% desk fee.

Decoded at block 62,293,900 (how far the fill was under the vault's minimum):

| swap | under minimum |
|---|---|
| wSPYx buy, 0.003 WETH, 3 hops | 38 bps |
| wNVDAx buy, 20 USDG, 1 hop | 21 bps |
| wNVDAx buy, 0.003 WETH, 3 hops | 123 bps |
| wAAPLx buy, 0.003 WETH, 3 hops | 16 bps |
| wTSLAx buy, 0.003 WETH, 3 hops | 43 bps |
| wMSTRx buy, 0.003 WETH, 3 hops | 28 bps |
| wSPCXx buy, 0.003 WETH, 3 hops | 36 bps |
| wPLTRx buy, 0.003 WETH, 3 hops | 57 bps |

(bps worked by hand from the two uint256 values in the error data; raw data is in the log.)
The wNFLXx 3-hop buy completed at that block, 123 bps under oracle including the desk fee (within the limit only
because the stock hop went in its favour).

## Root-cause checklist from the handoff

(a) Stale or paused Chainlink equity feed: NO. At the failing block the wSPYx feed was 279 seconds old and the
    wNVDAx feed 50 seconds old; ETH / USD 54 s, BTC / USD 71 s. USDG / USD was 33,430 s old, inside its 86,400 s
    limit. The three InvalidOraclePrice (0x59bfa365) lines in the log are the Quotrons placeholders wAMZNx / wGOOGLx
    / wMCDx, which cannot be priced on any day; they are expected and are not the failure.
(b) Tick or liquidity exhaustion in an intermediate pool: NOT SHOWN. No swap failed inside a pool. Every swap
    executed and returned an amount; the adapter then refused it as too small.
(c) Per-trade minOut tripping: YES. This is the cause.

Why the minimum tripped: the WETH to USDG crypto leg (WETH -> USDC -> USDG, two Ink v4 pools under AegisHook) was
about 96 bps under the Chainlink quote at the failing block. Evidence: the US basket seed's USDG leg came out
96 bps under oracle there (kBTC leg 41 bps), against 33 to 34 bps at the 2026-11-20 market-hours block. A 3-hop WETH
buy pays that leg, then the 0.25% desk fee, then the stock pool's 0.05% fee and its distance from the 30-minute
average, which puts the total past 100 bps. One-hop USDG buys and all sells stayed inside the limit (0 to 79 bps).

NOT ISOLATED: which of the two v4 pools carried the 96 bps (WETH / USDC, pool id 0xa440..., or USDG / USDC, pool id
0xf586..., both inside PoolManager 0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32), and whether it was AegisHook's
dynamic fee or the pool price sitting away from Chainlink. Neither was read per hop. So there is no single failing
pool address to give; the failing step is the adapter's own minimum check.

The wNVDAx reverts are a separate, known cause: its V3 pool sat 115 bps above the Chainlink feed at the failing
block (97 bps at 2:27 PM ET) and is thin (663 USDG when last measured on 2026-11-22).

## What this means

- Seeds were not affected: the deploy, #0000, the US basket mint and the wSPYx-only mint all completed at the
  failing block (wSPYx-only seed 128 bps under oracle, limit 250).
- A vault owner who tries a 3-hop WETH buy while the crypto leg is about 1% off gets a clean revert and loses
  nothing. Buying the stock with USDG, or swapping WETH to USDG first and then buying, each stayed inside the limit.
- "100% green on the current block" cannot be promised for this test as written: it asserts that all four wPLTRx
  swaps complete, and that depends on the crypto leg at the block it runs on.

## Other fork files

See script/FINAL_FREEZE_2026-11-27.md for the fork files run after the patch.

## Reproduce

    D1_BLOCK=62293900 INK_RPC_URL=https://rpc-gel.inkonchain.com forge test \
      --match-path test/YuzuInkForkDeployV4.t.sol --match-test test_ForkDay1_Run_RealOracles_LatestBlock -vv

D1_BLOCK is a new optional env variable in the test (default 0 = latest block), added 2026-11-27.
