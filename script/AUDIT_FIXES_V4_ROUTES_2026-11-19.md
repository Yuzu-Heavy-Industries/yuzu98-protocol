# Section 0h: Gemini v50 patch applied, all-v4 routes run on the Ink fork (2026-11-19 20:13Z)

Continues script/DEPLOY_SCRIPT_NOTES.md (0 to 0f) and script/INK_V4_POOLS_ORACLES_2026-11-19.md (0g).
Nothing deployed, nothing sent. A fork is a local copy of Ink.

## Source

github.com/mnemosyne1355/Yuzu, branch main, commit 15a7d9d9ad1d1fb944f1858f7b74ceefecda62ea
("Add files via upload", 2026-11-19 19:35Z). 69 files, all in the repo root (no folders, so the
repo does not compile as uploaded: imports use ../src/ paths).

Compared file by file with /yuzucorp/contracts/yuzu98-v49/ before applying anything:
- 58 files identical to the current source.
- 10 changed: script/DeployYuzu98V50.s.sol (+128), src/interfaces/IYuzuV4Interfaces.sol (+1),
  test/mocks/Phase1Mocks.sol (+5), src/YuzuCartridge.sol (+25 -10), src/YuzuDistributor.sol (+28 -12),
  src/YuzuNavLens.sol (+14 -2), src/YuzuRegistry.sol (+3 -1), src/YuzuSocketBay.sol (+7),
  src/YuzuTreasury.sol (+4), src/adapters/YuzuSwapRouterAdapter.sol (+20).
- 1 new: test/YuzuAuditFixes.t.sol (491 lines, 7 tests).
- Gemini's files were built on the current source: every earlier bankr fix is still in them.
Full diff: /runs/a8f12dd8-579f-45e6-94ea-b3c03e2fc70a/output/all_diffs.patch

All 11 were applied and saved. One FIX (marked in the file): test/YuzuAuditFixes.t.sol called
mainframe.markGuttedFromVault(1), which does not exist; changed to setGuttedFromVault(1).

## Results (forge 1.7.1, solc 0.8.24, via_ir, OpenZeppelin 5.0.2, forge-std 1.9.6)

Local, mocks only: 53 of 53.
- YuzuAuditFixes 7/7, YuzuPhase1-6 27/27, YuzuIntegration 10/10, YuzuAdapters 2/2, YuzuFull17Integration 7/7.

Runtime sizes (limit 24,576): Yuzu98v2 10,185; YuzuAccount 23,332; YuzuSeeder 15,466;
YuzuSocketBay 9,597; YuzuCartridge 15,105; YuzuRelativeStrengthAdapter 2,428; YuzuNavLens 5,360;
YuzuDistributor 9,604; YuzuTreasury 19,378; YuzuRenderer 7,920; YuzuRegistry 8,696; YuzuToken 1,715;
YuzuPriceArchive 1,891; YuzuPoolHook 7,725; YuzuAccountCompanion 10,616; YuzuSwapRouterAdapter 7,457.
The two SVG libraries are linked into YuzuRenderer.

Fork of Ink: existing YuzuInkFork 2/2 and YuzuInkForkDeploy 3/3 re-run on the changed code (same
outcomes as 04:45Z: V3 as-is deploy reverts, deepened deploy completes, wSPYx mint reverts).

## New: test/YuzuInkForkDeployV4.t.sol (3 tests, fork block 61,620,410, NO liquidity added)

Routes from buildV4RegistryInputs with the three keys read in 0g (fee 0x800000, tickSpacing 1,
hook 0xe449E013004DB4a5681E9622ca10c5Ba0eA610cc); setUp requires each key to hash to its pool id.
The three tests pass by logging outcomes; a revert is logged, not asserted away.

Deploy with mock oracles priced at each pool's own spot (most favourable case for the 1.50% check):
- all 17 contracts + adapter deploy and wire, YUZU/WETH pool opens, #0000 commissioned.
- #0000 seed: kBTC 85,038 sats vs 85,081 at spot (5 bps short); USDG 26.404643 vs 26.449733 (17 bps).
- #0001 US_BASKET: completes, same shortfalls.
- NON_US_XSTOCK: REVERTS SlippageExceeded(168,2029...e15 received, 168,5539...e15 minimum):
  1.70% short of spot against the 1.50% limit. Was 2.81% on the V3 route.

Every route through the adapter, shortfall vs pool spot:
- WETH -> kBTC 5 bps; kBTC -> WETH 4 bps
- WETH -> USDC -> USDG 17 bps; USDG -> USDC -> WETH 14 bps
- USDG -> wSPYx: 42 bps on 13 USDG, about 150 bps inside the 132 USDG seed; wSPYx -> USDG 17 bps
- WETH -> USDC -> USDG -> wSPYx 170 bps
- wSPYx -> USDG -> USDC -> WETH: came out 0.8% ABOVE spot, because it ran right after the buy had
  pushed the Quotrons price up. It shows the route executes; it is not a fair sell quote.
The adapter held no WETH, USDC, USDG, kBTC or wSPYx after any leg.
Inference: the wSPYx shortfall is the Quotrons pool's depth (price impact grows with size), not the
Ink v4 hops.

Deploy with the live oracle addresses as given, no Pyth update data:
REVERTS InvalidOraclePrice(WETH) at the first price read. Confirms 0g by a run. Re-read at block
61,619,949: the three eOracle feeds still revert 0xbc97cdd2, Pyth ETH / BTC / USDC timestamps unchanged,
Pyth SPY still not found.

## Open, for the founder

Behaviour changes in Gemini's fixes (from reading the diff; their tests are Gemini's own):
1. YuzuTreasury.configureCore and YuzuSocketBay.configureCore are deployer-only.
2. YuzuRegistry.executeAdminRotation can only be called by the pending admin (was the current admin).
3. YuzuSocketBay: a bolted or unbolting unit cannot add blades or post a ROM bond.
4. YuzuDistributor.claim reverts if the ETH refund fails; a gutted unit's unclaimed farm share is
   forfeited to the free pool at claim; unclaimed farm YUZU is now reserved.
5. YuzuCartridge.settleExpiredCall removes the call by swap-and-pop, so the remaining calls' indexes
   CHANGE after each settlement (the last call takes the settled call's index). Anything that settles
   several calls from a list of indexes read earlier can hit the wrong call or revert.
   supplyToCashLeg now requires the receipt token to be a priced asset and counts shares by balance.
6. YuzuNavLens: a wrapper price of 0 reverts; a token whose balanceOf reverts marks NAV stale; an NFT
   collection whose balanceOf reverts is skipped silently (NAV understated, not marked stale).

Gaps:
- run() still calls buildDefaultRegistryInputs (V3 routes). buildV4RegistryInputs is used only by the
  fork test, so the real deploy path would still register the near-empty V3 pools.
- Gemini's instruction prices USDG off the USDC push feed. Used as given in the live-oracle test; the
  mock-oracle test takes USDG as $1.
- hook 0xe449...10cc is still unread and every crypto leg now runs through it.
- oracles: no working push feed and no Pyth update blob.
- wSPYx seed: 1.70% vs 1.50%. Needs a founder decision (limit, size, or venue).
- not run: 1,000 vaults on the fork (3 used), real broadcast.
