# Section 0g: Ink v4 pool keys and oracle reads (2026-11-19 19:09Z)

Continues script/DEPLOY_SCRIPT_NOTES.md (sections 0 to 0f). Read-only RPC calls against
https://rpc-gel.inkonchain.com at head block 61,616,979. Nothing deployed, nothing sent.
Raw output: /runs/03195be1-95bd-4334-9d07-2b9494ab2ea8/output/ink_pools_oracles.txt

## What was asked and what ran

Founder relayed two Gemini messages asking for: (1) apply an 11-file patch / zip and run all
suites, (2) read the Initialize logs for three v4 pools, (3) wire them into
test/YuzuInkForkDeploy.t.sol via buildV4RegistryInputs and check the live oracles, (4) run the
fork deploy on unmodified Ink.

- (1), (3) wiring, (4): NOT DONE. Neither attachment (yuzu98-v50-complete-repo-v2.zip,
  yuzu98-v50-11-file-patch.txt) reached the chat, only the message text. The repo
  github.com/mnemosyne1355/Yuzu returns 404 to the public API (the account's public repos are
  assets, mneme-art, mneme-docs, register), and GitHub is not connected to Bankr.
  buildV4RegistryInputs, encodeV4Hop, encodeV4Path, InvalidHopContinuity and
  test/YuzuAuditFixes.t.sol do not exist in /yuzucorp/contracts/yuzu98-v49/.
- (2) and the oracle part of (3): DONE, below.

## Pool keys (PoolManager 0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32)

The RPC caps eth_getLogs at 1,000 blocks, so each pool's init block was found by binary search
on its slot0 (extsload at historical blocks), then the Initialize log was read from that one
block. Each poolId was recomputed from the decoded key and matches.

All three: fee 0x800000 (dynamic), tickSpacing 1,
hooks 0xe449E013004DB4a5681E9622ca10c5Ba0eA610cc (11,512 bytes of code).
None uses native ETH: WETH is 0x4200000000000000000000000000000000000006 in both WETH pools.

| pool | poolId | currency0 | currency1 | init block | init tx |
|---|---|---|---|---|---|
| kBTC/WETH | 0x5697efeb250053d9ed30169545c9ac3807c4641cfcce25112709a552351b5ed3 | WETH 0x4200...0006 (18) | kBTC 0x73E0C0d45E048D25Fc26Fa3159b0aA04BfA4Db98 (8) | 57,711,470 | 0x7092cd233894bbefccba4c94a5709635d37de96e16f5f7963f417aaabaec98b7 |
| WETH/USDC | 0xa440c7fd3cf42fdb083109ee84da8ac6bf05aa3e736a587a6d1c0855a2f8350a | USDC 0x2D270e6886d130D724215A266106e6832161EAEd (6) | WETH 0x4200...0006 (18) | 57,711,487 | 0x8ac7eba416b5e67cdff85a7de3b2e9b3cb2a54f3d16355194ec59223760a0e1d |
| USDG/USDC | 0xf58608d5185583091b9724b7fd77a5b64b64ff84d9b69367b7edebf3bf07eb06 | USDC 0x2D27...EAEd (6) | USDG 0xe343167631d89B6Ffc58B88d6B7fB0228795491D (6) | 57,116,116 | 0x94c5b14851b5d4b8f4a7485459fba6867418d3b53bf27ba0eb8b9dd9c0b7a03e |

Live state at 19:08Z (head 61,616,891):

| pool | tick | in-range liquidity L | virtual reserves at spot |
|---|---|---|---|
| kBTC/WETH | -265,929 | 8,023,218,297,913,114 | 4,771 WETH / 134.9 kBTC |
| WETH/USDC | 201,516 | 19,574,381,963,486,967 | 824,217 USDC / 464.9 WETH |
| USDG/USDC | -1 | 160,536,504,414,441 | 160.5M / 160.5M |

Virtual reserves are L/sqrtP and L*sqrtP: they describe the price curve at the current tick,
not tokens that can be withdrawn, and with tickSpacing 1 the liquidity is likely concentrated.
They are not a depth measurement. Implied prices (0.0283 BTC per ETH, 1,773 USDC per WETH)
match the market at read time. NO SWAP WAS RUN through any of the three pools.

The kBTC in this pool is the same address used in the 04:45Z fork runs (0x73E0...Db98).

NOT READ: what hook 0xe449...10cc does. Its address ends 0x10cc; if the v4 flag layout is as I
remember it (unverified), that is afterInitialize, beforeSwap, afterSwap, and both
swap-returns-delta flags, i.e. it runs on every swap and may change swap amounts. The Quotrons
hook 0x8bb4...30cc has the same swap flags and the adapter did swap through it on the fork.
slot0 lpFee is 0 on all three, so the fee charged is whatever the hook sets per swap: unknown.

## Oracles

### eOracle push feeds: have code, return no price
- ETH 0xdFc720E1ef024bfc768ed9E6F0e7Fc80E28f8CFA, BTC 0xc1a823069a4439f9A5C5008eA38346d587028D37,
  USDC 0xF1d7c07d6DAA1200a137ea1146E1f8c5D6Fc0223
- each is a 292-byte beacon proxy (beacon 0x6d900d96f7cd051c00a617d047261c1d405eaeb7),
  decimals() = 8, description() = ETH/USD, BTC/USD, USDC/USD
- latestRoundData(), latestAnswer() and latestTimestamp() all REVERT with selector 0xbc97cdd2
  and arguments 2, 1 and 54. The openchain signature database names that selector
  FeedNotSupported(uint256). Same result with a non-zero from address.
- so the lens's Chainlink-style read would revert on all three today.
- no USDG feed was supplied (USDC only). SPY was given as address(0).

### Pyth 0x2880aB155794e7179c9eE2e38200202908C17B43: has code, prices months old
- 708 bytes of code, getValidTimePeriod() = 60 seconds
- stored prices (getPriceUnsafe), age measured against the Ink block timestamp:
  - ETH/USD 0xff61...0ace: 2,289.80, about 206 days old (17,761,672 s)
  - BTC/USD 0xe62d...5b43: 78,302.23, about 210 days old (18,117,862 s)
  - USDC/USD 0xeaa0...c94a: 0.99989, about 443 days old (38,298,303 s)
- never posted on Ink (priceFeedExists false, getPriceUnsafe reverts 0x14aebe68, which the
  same database names PriceFeedNotFound()): Equity.US.SPY/USD 0x19e0...1cd5,
  Crypto.SPYX/USD 0x2817...4e14, Crypto.USDG/USD 0xdaa5...a7da. Feed ids came from Hermes'
  price_feeds list.
- Pyth is pull-based, so a missing or stale feed can be posted by whoever sends update data
  with the transaction. That is what PYTH_UPDATE_HEX and the seeder's pythUpdateData are for.
  NOT TESTED: posting an update on the fork. Hermes' updates/price/latest endpoint answered
  "unauthorized" from the sandbox, so I have no update blob.

## What this means (inference from the reads above, not from a test run)

- With these addresses and no update data, the fork deploy would revert at the first price
  read: the eOracle leg reverts and every Pyth price is far outside any maxAge.
- The lens is dual-anchor. If the eOracle feeds stay unsupported, either a different push
  source is needed or the lens has to accept Pyth-only for those assets, which is a design
  change for the founder to decide.
- The three v4 pools are a better seed venue than the near-empty v3 pools on paper (prices
  track the market, liquidity is in range), but routing through USDC adds USDC as a registry
  asset and a third hop for anything that ends in USDG, and it runs every crypto leg through an
  unread hook.

## Open
- founder: make the repo public or connect GitHub, or paste the 11-file patch (one FILE
  section per message). State whether the repo holds Gemini's v50 files or the 04:45Z zip.
- per the 03:58Z rule, Gemini's files get diffed against src before anything is applied.
- read hook 0xe449...10cc before routing seed swaps through it.
- get a Pyth update blob and re-run the fork deploy with it.
