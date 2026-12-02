# Pre-broadcast pass, 2026-11-23 (founder request 14:30Z)

Nothing was broadcast to Ink mainnet. Fork runs are local copies of Ink.

## 1. Workspace
- wip-day1, wip-fixes, wip-split, wip-v4: no files left in any of them. The empty folder names can still show in the file listing.
- Repo top level as mounted: foundry.toml, REVIEW.md, script/, src/, test/.
- There is no git repository in these files, so `git status` was not run.

## 2. Buyback burn (src/YuzuTreasury.sol, the only src file changed)
- `address public constant BURN_ADDRESS = 0x000000000000000000000000000000000000dEaD;`
- executeBuyback(): the PoolManager pays 100% of the bought YUZU straight to BURN_ADDRESS. Nothing goes to YuzuDistributor.
- Events: `BuybackExecuted(wethSpent, yuzuBought)` kept, new `BuybackBurned(address indexed burnAddress, uint256 wethSpent, uint256 yuzuBurned)`.
- YuzuToken.sol not edited. totalSupply() stays 1,000,000,000e18 because the burn is a transfer to 0x...dEaD.
- Tests: test/YuzuPhase1.t.sol `test_Buyback_BurnsExactlyWhatWasBought_DistributorUntouched` (burn balance up by the exact bought amount, distributor YUZU unchanged, farm / ecosystem / R&D / team / treasury WETH ledgers unchanged, event checked). test/YuzuInkFork.t.sol asserts the same on the real Ink PoolManager (3,834.13 YUZU bought and burned in that run).
- YuzuTreasury runtime: 19,437 bytes (limit 24,576).

## 3. wPLTRx, 14 priced assets / 48 routes
- Token 0x4A2df09536F62341C9f946427D16414C04e21342, 18 decimals, convertToAssets(1e18) = 1e18.
- Uniswap V3 0.05% USDG pool 0xe5D0EB7705889631adCB2550db0f8447D5cb6506. observationCardinality 600, next 600: no bump needed. In-range liquidity 9953510288868426.
- USDG in the pool: 11,640.99 at the market-hours block, 15,604.99 at today's block.
- Oracle: a YuzuV3TwapFeed deployed by run() (30-minute TWAP x Chainlink USDG/USD, isWrapper false). lens.requireFresh equals the feed answer exactly.
- 30-minute TWAP: 146.56 USDG at the market-hours block (spot 0.11% below), 156.78 USDG at today's block 61,947,627 (spot 0.39% below).
- Registry: 14 priced assets, 48 routes, every path checked. Initcode with constructor args 45,917 bytes (limit 49,152). Deploy: 16,771,558 execution gas, about 17,206,578 for the whole transaction (limit 30,000,000).
- wPLTRx fills from a vault, shortfall vs oracle including the 0.25% desk fee:

| trade | market-hours block | today's block 61,947,627 |
|---|---|---|
| buy, 20 USDG (1 hop) | 0.20% | 0.00% |
| sell to USDG (1 hop) | 0.39% | 0.67% |
| buy, 0.003 WETH (3 hops) | 0.66% | 1.12% |
| sell to WETH (3 hops) | 0.71% | 0.82% |

## 4. Tests (run 2026-11-23, 14:57Z to 16:20Z)
Local, all passing, 73 tests: YuzuFull17Integration 7, YuzuPhase1-6 28, YuzuIntegration 10, YuzuAuditFixes 7, YuzuAccountAuditFixes 4, YuzuV3TwapFeed 15, YuzuAdapters 2.

Ink fork, real oracles, real pools, no warp, no liquidity added:
- YuzuInkFork.t.sol: 2 of 2.
- YuzuInkForkDeployV4 day-1 test at the market-hours block: PASS. wNVDAx buys revert there (as on 2026-11-22).
- YuzuInkForkDeployV4 day-1 test at today's block 61,947,627 (run about 15:00Z): FAIL on its own check "Tier-1 sell of each of the six TWAP stocks: 5 != 6". The deploy, #0000, the US basket mint and the wSPYx-only mint (1.00% short vs 2.50%) completed. What reverted, each just under the vault's minimum output:
  - wMSTRx sell to USDG (received 19.930 USDG, minimum 19.963).
  - 0.003 WETH three-hop buys of wSPYx, wNVDAx, wAAPLx, wTSLAx, wSPCXx.
  - At that block the WETH to USDG seed leg was 1.07% under oracle (0.33% at the market-hours block).
- wNVDAx 20 USDG buy and sell completed at today's block; the pool held 9,812 USDG (663 on 2026-11-22).
- Same test re-run at block 61,952,877 (about 16:27Z): PASS. Reverted there: both wNVDAx buys (20 USDG and 0.003 WETH three-hop) and the wSPCXx 0.003 WETH three-hop buy. Everything else completed. So the result depends on the block: small trades land close to the vault's minimum output.
- wPLTRx at block 61,952,877: 30-minute TWAP 158.80 USDG, pool holds 16,743.98 USDG, cardinality 600. Fills incl. the 0.25% desk fee: buy 20 USDG 0.46% short, sell to USDG 0.13%, buy 0.003 WETH (3 hops) 1.10%, sell to WETH (3 hops) 0.69%.
- Not re-run: YuzuInkForkDeploy.t.sol, YuzuInkForkLiveOracles.t.sol, the older tests inside YuzuInkForkDeployV4.t.sol.

Compiler: one warning (test/YuzuInkForkDeployV4.t.sol line 683, `_gapD1` could be pure), fixed in the saved file. Recompiled from scratch at 16:24Z with that fix: zero warnings. No warnings in the local-suite and YuzuInkFork compiles either.

Runtime sizes (limit 24,576) and initcode without constructor args:

| contract | runtime | initcode |
|---|---|---|
| YuzuAccount | 23,771 | 24,850 |
| YuzuTreasury | 19,437 | 20,191 |
| YuzuSeeder | 15,607 | 17,035 |
| YuzuCartridge | 15,105 | 15,713 |
| YuzuAccountCompanion | 10,616 | 11,319 |
| Yuzu98v2 | 10,185 | 10,975 |
| YuzuDistributor | 9,604 | 10,209 |
| YuzuSocketBay | 9,597 | 10,020 |
| YuzuRegistry | 8,696 | 11,325 (45,917 with its 14 assets + 48 routes) |
| YuzuRenderer | 7,920 | 8,268 |
| YuzuPoolHook | 7,725 | 8,356 |
| YuzuSwapRouterAdapter | 7,457 | 7,777 |
| YuzuSvgChassisLib | 6,015 | 6,046 |
| YuzuNavLens | 5,360 | 5,629 |
| YuzuV3TwapFeed | 4,141 | 5,501 |
| YuzuSvgCrateLib | 2,946 | 2,977 |
| YuzuRelativeStrengthAdapter | 2,428 | 2,725 |
| YuzuPriceArchive | 1,891 | 2,062 |
| YuzuToken | 1,715 | 2,703 |

## 5. 1,000-vault dry run
NOT DONE. Two attempts (16:15Z, 16:24Z), neither ran the script. The local fork node (anvil 1.7.1) cannot start in the sandbox: its binary needs GLIBC 2.35, which the sandbox does not have. So there is no measured total gas, no measured ETH figure and no 1,000-vault run of this version.

What is known without it:
- #0000 commissioning sends 0.15 ETH from the deployer.
- Ink gas price read 2026-11-23 16:15Z: 1,000,278 wei (base fee 279 wei).
- One full vault deploy measured 4,804,066 gas on 2026-11-18 (vault was 23,332 bytes then, 23,771 now). At that figure 1,000 vaults are about 4.8B gas, about 0.0048 ETH of L2 execution at today's gas price. ESTIMATE, not a run.
- The L1 data fee for about 25 MB of vault initcode is NOT measured and could be the larger part.
- The largest run so far is 3 vaults, in the fork test.

Way to do it without anvil (not started): a fork test that sets INITIAL_VAULT_BATCH=1000, raises the test gas limit and calls run(), logging gas used, then GasPriceOracle.getL1FeeUpperBound for the calldata size.

Sandbox notes: the forge / cast wrappers return exit code 0 even when they fail, so never trust their exit codes. No `find`, no git.

## Env read by run() in script/DeployYuzu98V50.s.sol
Required: PRIVATE_KEY, MULTISIG_ADMIN, TEAM_RECIPIENT, FOUNDER_RECIPIENT, INITIAL_GUARDIAN, RECOVERY_ADDRESS, POOL_MANAGER, PYTH_CONTRACT, WETH_TOKEN, KBTC_TOKEN, USDG_TOKEN, USDC_TOKEN, WSPYX_TOKEN, ETH_CL_FEED, BTC_CL_FEED, USDG_CL_FEED, SPY_CL_FEED.
Optional (defaults in the script): V3_SWAP_ROUTER or SWAP_ROUTER (one of the two is needed), INITIAL_VAULT_BATCH (1000), USE_V3_ROUTES (false), HOOK_PERMISSION_MASK (0x2880), INK_V4_FEE, INK_V4_TICK_SPACING, INK_V4_HOOK, V3_FACTORY, NVDA_CL_FEED, SPY_PYTH_ID (0), SPY_CL_FEED_PRICES_UNDERLYING (false), PYTH_UPDATE_HEX (empty).
Not env variables: the hook's CREATE2 salt is mined by the script itself; the RPC URL and Blockscout verification are forge command-line flags.
This list comes from a text search of the script for vm.env calls on one line; a call split across lines would be missed.
