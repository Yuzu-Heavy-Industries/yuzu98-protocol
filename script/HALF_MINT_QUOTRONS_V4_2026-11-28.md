# 2026-11-28 pass: half the mint into the machine + Quotrons v4 readiness (NOTHING BROADCAST)

## Part 1: 50/30/15/5 (SAVED, NOT COMPILED, NO TEST RUN)
- src/YuzuSeeder.sol: SEED_SHARE 0.1000, TREASURY_SHARE 0.0600, LP 0.0300 and DISTRIBUTOR 0.0100 unchanged; US_BASKET legs 0.040 / 0.040 / 0.020; RECOMMISSION_PRICE 0.1200, RECOMMISSION_FEE_HALF 0.0100. Comments updated. Slippage limits unchanged (150 / 250 bps).
- grep of every other src file for 0.090 / 0.0900 / 0.108 / 0.070 / 45% / 35% / 0.009 / 0.036 / 0.018: no hits (YuzuRenderer has none).
- YuzuAccount.sol not touched.
- Tests updated: YuzuPhase3 (seed WETH 0.040; refurb charges 0.120, 0.010 pool, 0.010 Treasury, 0.040 WETH leg; underpay check now sends 0.108). YuzuInkForkDeployV4 + YuzuInkForkDeploy seed amounts 0.040 / 0.020 / 0.100 (sed). Leftovers: YuzuInkForkDeploy log strings still say 0.018 / 0.036 / 0.09; YuzuPhase3 line 144 comment says 0.0360; YuzuPhase1 / YuzuInkFork call receiveCommissioningWeth(0.03, 0.07) directly (treasury unit tests, arbitrary values).
- Sandbox: setup call (forge 1.7.1 + forge-std 1.9.6 + OZ) hung ~8 min silent, killed; next call never left the queue, cancelled. No build, no sizes.

## Part 2: Quotrons v4 readiness (read from src, not run)
1. Registry: executeSetRoute(tokenIn, tokenOut, Route{router, routerType, path, isActive}) after queueOperation(keccak256(abi.encode("SET_ROUTE", ...))) + 48h. Path is opaque bytes; the adapter decodes it as V4Hop{tokenIn, tokenOut, fee, tickSpacing, hooks}, so hook 0x8bb4...30cc, fee 0x800000, tickSpacing 60 are expressible. Registry does no path validation.
2. swapFor -> registry.routeFor -> router.swapExactIn(path). Adapter builds PoolKey from the hop and calls PoolManager.swap: arbitrary hook + dynamic fee flag, no bytecode edit. Already exercised on the real Quotrons wSPYx pool 2026-11-18. Hook owner can pause pools (known).
3. Lens accepts only (a) any contract implementing IAggregatorV3 decimals/latestRoundData as chainlinkFeed, and/or (b) a Pyth feed id; _setAsset requires one. YuzuV3TwapFeed needs a V3 pool, so v4-only pools need either a Chainlink/RedStone push feed, Pyth with update blobs (Ink Pyth stale, Hermes 401), or a NEW peripheral IAggregatorV3 adapter (v4 has no built-in TWAP). No src change needed for any of these.
4. Limits: no MAX constants in registry; pricedAssets is an unbounded array (getLiquidNavUsd loops it, gas grows per asset). Adapter's QUOTRON_STOCK_HOOK / QUOTRON_TICK_SPACING are only used in encoder helpers, not enforced. routerType is informational. Cartridge / other contracts not re-read for caps this pass. wAMZNx / wGOOGLx / wMCDx were moved to Tier B on 2026-11-27: promotion = SET_ASSET + 4 SET_ROUTE ops (+ clear the Tier B flag).

## Part 1 VERIFIED 2026-11-28 04:11Z
- Sandbox setup that works: foundry v1.7.1 linux_arm64 tarball (sandbox is aarch64) via curl --max-time 60, extracted with npm tar@7.4.3 into ~/.foundry/bin (~4s total). forge-std 1.9.6 tarball into lib/forge-std plus symlink lib/forge-std-1.9.6 (foundry.toml remaps to that name). OZ 5.0.2 copied into node_modules.
- forge build src --sizes (src only, 47s): every contract under 24,576 runtime. YuzuAccount 24,097 (479 spare, unchanged), YuzuSeeder 15,605 / initcode 17,033, YuzuTreasury 19,699, YuzuCartridge 18,312, YuzuRegistry 9,809 runtime / 12,438 bare initcode (the 32,790 with 9 assets / 28 routes is constructor-args dependent, not re-measured), largest initcode YuzuAccount 25,078 of 49,152.
- YuzuPhase3: first run 8/9, test_Commissioning_4WaySplit still asserted treasuryWethReceived 0.1400 (2 x 0.070); fixed to 0.1200 (2 x 0.060). Re-run 9/9.
- Not run: other local files, any fork file.

## Part 3: Tier B fork test: NOT WRITTEN, NOT RUN.
