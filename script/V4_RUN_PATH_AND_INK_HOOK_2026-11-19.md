# Section 0i: run() switched to the all-v4 routes; Ink hook 0xe449 read (2026-11-19 21:50Z)

Continues script/AUDIT_FIXES_V4_ROUTES_2026-11-19.md (0h). Nothing deployed, nothing sent.

## UPDATE 22:10Z: COMPILED AND TESTED (this replaces the status paragraph below)

- One compile fix, saved: _v4InputsFromEnv calls this.buildV4RegistryInputs. The internal call failed under
  via_ir (stack too deep by 2 slots).
- Founder decision 21:55Z applied in src/YuzuSeeder.sol: SEED_SLIPPAGE_BPS is replaced by
  CRYPTO_SEED_SLIPPAGE_BPS = 150 (US_BASKET legs) and XSTOCK_SEED_SLIPPAGE_BPS = 250 (NON_US_XSTOCK leg),
  chosen by seed mode in _seedLeg.
- Run on that code: test/YuzuFull17Integration.t.sol 7 of 7. test/YuzuInkForkDeployV4.t.sol 4 of 4 at fork
  block 61,627,709, mock oracles at pool spot, no liquidity added: deploy completes; #0000 and US_BASKET
  #0001 seed (kBTC 4 to 5 bps short, USDG 17 to 18 bps); the NON_US_XSTOCK mint now completes (171 bps short
  against the 250 limit); run() from env with the v4 routes completes (the CREATE2 factory has code on Ink).
  The eOracle + Pyth case still reverts InvalidOraclePrice(WETH).
- RE-RUN 22:25Z on the edited code: 27 phase, 10 integration, 2 adapter, 7 audit tests all pass, so with the
  7 full-17 tests local is 53 of 53. Still NOT re-run: test/YuzuInkFork.t.sol and test/YuzuInkForkDeploy.t.sol.
  Runtime sizes measured 22:25Z, all under 24,576: YuzuAccount 23,332, YuzuTreasury 19,378, YuzuSeeder 15,607,
  YuzuCartridge 15,105, YuzuAccountCompanion 10,616, Yuzu98v2 10,185, YuzuDistributor 9,604, YuzuSocketBay
  9,597, YuzuRegistry 8,696, YuzuRenderer 7,920, YuzuPoolHook 7,725, YuzuSwapRouterAdapter 7,457, YuzuNavLens
  5,360, YuzuRelativeStrengthAdapter 2,428, YuzuPriceArchive 1,891, YuzuToken 1,715.
- Founder 21:55Z also approved all of Gemini's audit behaviour changes (message was a paste of Gemini's reply).
  Gemini's list of what was being approved does not mention that cartridge settleExpiredCall's swap-and-pop
  shifts the unit's other call indexes. Flagged back to the founder.

### Ink oracles, read at head 61,627,149 (22:00Z)

Native Chainlink feeds (addresses from Chainlink's reference data directory, file
feeds-ethereum-mainnet-ink-1.json; each read on Ink):
- ETH / USD 0x963d5d3aD2Dfd3fe759d376fF62A0963176DBdF5, heartbeat 3600s, 0.1%, 159s old, 1,740.28
- BTC / USD 0x671A7714C8366F7E8732A230bfEFB69B2ab6f016, heartbeat 3600s, 0.1%, 255s old, 61,460.56
- USDG / USD 0xdb3B1fa77CF2c9597f9d4871Bed1Df03D096fdf3, heartbeat 43200s, 0.05%, 14,921s old, 0.99993
- USDC / USD 0x89991637dbaCd0999dE1bc8e86330302EAd2CD89, heartbeat 43200s, 37,203s old
- wSPYx-USD (Calculated) 0x713e7F6f38779DC38a64B26862f2CfF1C10cADbf, heartbeat 3600s, 437s old, 720.41
- L2 Sequencer Uptime Status Feed 0xFB6acA74A4069b69C4383e8BE8f7D34e4aFeC3Fb (answer 0). The lens does not
  read it.
- No SPY / USD, no SPYx / USD and no kBTC feed in that file.
RedStone push feeds: ETH 0xe5867B1d421f0b52697F16e2ac437e87d66D5fbF (387s old), BTC
0x13433B1949d9141Be52Ae13Ad7e7E4911228414e (387s), USDC 0x58fa68A373956285dDfb340EDf755246f8DfCA16 (13,698s).
eOracle ETH / BTC / USDC: 292 bytes of code each, latestRoundData reverts on all three (unchanged).
Pyth 0x2880aB155794e7179c9eE2e38200202908C17B43: stored ETH / BTC / USDC prices are months old, USDG and SPY
have never been posted; Hermes answered 401, so no update blob.

Open points from those reads:
- The Chainlink wSPYx feed says 720.41. The Quotrons pool spot was 772.84 USDG per wSPYx at block 61,627,709,
  about 7.3% above the feed. A wSPYx seed priced off that feed would come out about 8% short and revert at
  either limit. This is arithmetic from the two reads until test/YuzuInkForkLiveOracles.t.sol records a run.
- That feed is already per wSPYx share (the wrapper's convertToAssets is 1.00747). buildV4RegistryInputs
  registers wSPYx with isWrapper true, which would apply the ratio a second time.
- wSPYx maxAge is 3600s and the feed's heartbeat is 3600s, so outside market hours the price can be a few
  seconds past the limit just before each heartbeat update.
- kBTC is priced off BTC / USD; there is no kBTC feed.

### Live Chainlink run, 22:19Z (new test/YuzuInkForkLiveOracles.t.sol, 6 tests, fork block 61,628,343)

These tests log outcomes; a pass does not mean a seed works. Registry assets used the four native Chainlink
feeds above, all Pyth ids zero (single anchor, no second source), all-v4 routes, no liquidity added.
- Full deploy COMPLETES with live feeds. #0000 seeded and a public US_BASKET mint works (kBTC 5 bps, USDG 17
  to 18 bps short of pool spot). First run of the deploy against real oracles instead of mocks.
- The NON_US_XSTOCK (wSPYx-only) mint REVERTS on the minimum-output check, with wSPYx registered either way:
  received about 0.16673 wSPYx; minimum about 0.17597 as a wrapper (about 7.6% under the oracle's fair
  amount) and about 0.17729 not as a wrapper (about 8.3% under). Limit is 2.50%. Cause: the Quotrons pool
  prices wSPYx at 772.84 USDG while the Chainlink calculated feed says 720.41.
- Which of the two prices is right was not established. The pool spot was the same at blocks 61,627,709 and
  61,628,343.

Quotrons USDG -> wSPYx hop on its own, each size from untouched pool state (shortfall vs pool spot):
- 1 USDG: 30 bps. 13 USDG: 42 bps. 130 USDG: 150 bps. 500 USDG: 477 bps.
- Reading: about 30 bps is the fee, and at seed size (about 130 USDG) about 120 bps is price impact. The 171
  bps on the full 3-hop seed is that plus about 20 bps on the two crypto hops.
- NOT RUN, arithmetic only: an impact of about 120 bps on the average fill means the pool's spot moves
  roughly twice that after each seed, so a second wSPYx-only mint straight after the first would land near
  4% short and revert at 250 bps until the pool is traded back. A batch of several wSPYx-only units in one
  transaction would hit the same wall.

### AegisHook owner

owner() = 0x6CB1C9A1A31186170F6e6746640A1D5fCa8cc032: a Safe v1.4.1 with 7 owners and a threshold of 3. Not an
EOA. No timelock was found on it (getMinDelay reverts). The fee manager and limit order manager are unread.

## STATUS AS OF 21:50Z (superseded by the update above): THE EDITS BELOW WERE SAVED BUT NOT COMPILED AND NOT TESTED

The sandbox stopped responding twice during this pass (once about 14 minutes into the fork test with
no output, once during setup). No forge build or test has run on these edits. The last tested state
is 0h (20:13Z): 53 of 53 local, fork tests as listed there. Treat the three files below as unverified
until a compile pass is recorded here.

## What was edited (founder 20:23Z: "yes, fix everything", after "switch the real deploy path to the v4 routes?")

1. script/DeployYuzu98V50.s.sol
   - run() now registers the all-v4 routes by default, through a new internal _v4InputsFromEnv, which
     calls Gemini's buildV4RegistryInputs.
   - New required env var on that path: USDC_TOKEN (middle token of the WETH <-> USDG hops).
   - New optional env vars INK_V4_FEE, INK_V4_TICK_SPACING, INK_V4_HOOK. Defaults are new constants:
     0x800000, 1, 0xe449E013004DB4a5681E9622ca10c5Ba0eA610cc (the values read in 0g).
   - New check _requireV4Pool and error V4PoolNotInitialized(tokenA, tokenB): run() reverts before
     deploying anything if any of the four pools the routes name is not initialized in POOL_MANAGER.
     It checks the price is set, not that the pool holds liquidity.
   - USE_V3_ROUTES=true keeps the older route set (buildDefaultRegistryInputs).
   - V3_SWAP_ROUTER is still required when SWAP_ROUTER is unset, because the adapter's constructor
     takes it, even though no v4 route uses it.
   - Import line now also pulls IPoolManager and V4StateLib.
2. test/YuzuFull17Integration.t.sol
   - test_Run_FromEnvironment_WithBroadcastKey sets USE_V3_ROUTES=true. The local mocks have no v4
     pools for the crypto legs, so this local test still covers the older route set only.
3. test/YuzuInkForkDeployV4.t.sol
   - New test_ForkV4_Run_FromEnvironment_RegistersV4Routes: calls run() from env on the Ink fork with
     mock oracles at pool spot and 3 vaults; asserts the 8 registered path lengths (160 / 384 / 544),
     the WETH -> kBTC path bytes, and that #0000 and #0001 hold kBTC and USDG.

Known risks in these edits, from reading, not from a run:
- vm.envOr("USE_V3_ROUTES", false), vm.envOr("INK_V4_HOOK", address) and vm.envOr(name, int256) are
  assumed to exist in forge-std 1.9.6. Not checked.
- The new fork test uses names from the existing test file (forked, pm, weth, kbtc, usdg, usdc, wspyx,
  universalRouter, inkHook, V4_FEE, V4_TICK_SPACING, team, multisig, founder, guardian, recovery,
  PYTH_*, the mock feeds, _logPrices, _afterDeploy, IERC20, YuzuSwapRouterAdapter). Any that differ
  will fail to compile.
- PYTH_UPDATE_HEX is set to "0x" in the new test; whether forge parses that as empty bytes is unchecked.
- Path lengths 384 and 544 are the ABI sizes of a 2-hop and 3-hop V4Hop[] by my arithmetic
  (64 + 160 per hop).
- vm.setEnv is process-wide. The local run() test sets USE_V3_ROUTES=true and the fork test sets it to
  false; they are in different files and each sets its own value before calling run().

If the compile fails and cannot be fixed quickly, reverting is three edits: restore the
buildDefaultRegistryInputs call in run(), drop the USE_V3_ROUTES line in the Full17 test, delete the new
fork test.

## Ink v4 hook 0xe449E013004DB4a5681E9622ca10c5Ba0eA610cc (read, not run)

Source: Ink explorer (explorer.inkonchain.com API), contract name AegisHook, solc 0.8.26, verified
(the explorer marks it partially verified, not fully). Only the main file contracts/AegisHook.sol was
read. Saved copy: /runs/c3df3d9d-7f6b-4b8f-a6c9-f03b13a65754/output/ink_hook_0xe449_main.sol (expires).
Not read: its dependencies DynamicFeeManager, OracleManager, AegisEngine, LimitOrderManager; who the
owner is; the live fee values. This hook sits on every crypto leg of the v4 routes (kBTC/WETH,
WETH/USDC, USDG/USDC).

From the main file:
- Permissions: afterInitialize, beforeSwap, afterSwap, beforeSwapReturnDelta, afterSwapReturnDelta.
  No liquidity hooks.
- pause(bool) is owner-only, but in this file it only stops fee reinvestment (_tryReinvest returns
  early). beforeSwap and afterSwap do not check paused. So, unlike the Quotrons hook, pausing does not
  block swaps as far as this file shows.
- Swap fee is dynamic: beforeSwap takes it from DYNAMIC_FEE_MANAGER.prepareSwap and overrides the pool
  fee. If that call fails or returns 0, the swap reverts InvalidFee. So the fee manager can stop every
  swap on these pools, and it sets the fee level. Its code is unread.
- Hook fee on top: a share of the swap fee, hookFeePpm per pool, taken in the input token.
  setHookFeePpm is owner-only and allows up to 100% (PPM_SCALE), which by the file's own comment about
  doubles the all-in fee. The owner can change it at any time.
- afterSwap calls LIMIT_ORDER_MANAGER.onAfterSwap with no try/catch (the file says this is deliberate).
  If that contract reverts, every swap on these pools reverts. Its code is unread.
- Oracle and fee-manager finalize calls in afterSwap are wrapped in try/catch and cannot block a swap.

What it means for YUZU: the kBTC and USDG seed legs, salvage and fee conversion all depend on the Aegis
fee manager and limit order manager staying live, and their cost depends on a fee the hook owner and
fee manager control. The Seeder's 1.50% check would revert a seed if fees rose past it rather than
overpay. The 5 to 17 bps shortfalls measured in 0h are today's fees, not a fixed number.

## Still open (unchanged from 0h unless noted)

- Compile and test the three edited files (above).
- Oracles: no working push feed and no Pyth update blob. Not attempted this pass.
- wSPYx seed: 1.70% short vs the 1.50% limit. Founder decision (limit, size or venue).
- USDG priced off the USDC feed, per Gemini.
- Gemini's six behaviour changes (0h) await founder review; cartridge settleExpiredCall index shift is
  the one that can hit the wrong call.
- Not run: 1,000 vaults on the fork, real broadcast.
