// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, console} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IWETH} from "../src/interfaces/IYuzuV4Interfaces.sol";
import {SeedMode} from "../src/interfaces/IYuzuPhase3Interfaces.sol";
import {YuzuRegistry} from "../src/YuzuRegistry.sol";
import {YuzuCartridge} from "../src/YuzuCartridge.sol";
import {YuzuNavLens} from "../src/YuzuNavLens.sol";
import {YuzuSwapRouterAdapter} from "../src/adapters/YuzuSwapRouterAdapter.sol";
import {DeployYuzu98V50} from "../script/DeployYuzu98V50.s.sol";

interface IFeedTB {
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80);
}

interface IV3FactoryTB {
    function getPool(address tokenA, address tokenB, uint24 fee) external view returns (address);
}

interface IV3PoolTB {
    function slot0() external view returns (uint160, int24, uint16, uint16, uint16, uint8, bool);
}

interface IVaultTB {
    function lossBudgetBps() external view returns (uint16);
    function seedUnits(address asset) external view returns (uint256);
}

/// @notice ADDED 2026-11-28 (pre-audit freeze, Tier B fork pass). src untouched.
///         Forks Ink at block 62,309,270 (the pinned block where YuzuInkForkDeployV4 passed), deploys the whole
///         suite through run() with the patched 50/30/15/5 Seeder, mints #0001 (US_BASKET) and then exercises
///         YuzuCartridge.executeTierBSwap against a REAL thin pool: wMSTRx on its Uniswap V3 0.05% USDG pool
///         (moved to Tier B on 2026-11-27, so not a priced asset).
///         Real: deploy, mint, registry timelock, adapter, V3 pool swap, lens, cartridge cap math.
///         Mocked: ONLY the timestamps of the five Chainlink feeds (ETH, BTC, USDG, wSPYx, wNVDAx). After each
///         vm.warp, latestRoundData is re-mocked with the SAME answer the feed had at the fork block and
///         updatedAt = block.timestamp, so the feeds do not go stale across the 48h + 12h warps.
///         Nothing is broadcast: a fork is a local copy.
contract YuzuInkForkTierBTest is Test {
    using SafeERC20 for IERC20;

    uint256 constant FORK_BLOCK = 62_309_270;
    address constant WMSTRX = 0x30987adF0B11dc698438a99BA04ec3a1AB2c7EaB;
    uint24 constant MSTR_V3_FEE = 500;

    address pm;
    address weth;
    address usdc;
    address usdg;
    address wspyx;
    address kbtc;
    address universalRouter;
    address livePyth;

    DeployYuzu98V50 deployerScript;
    YuzuRegistry registry;
    YuzuCartridge cartridge;
    YuzuNavLens lens;
    YuzuSwapRouterAdapter adapter;
    address vault;
    address mstrPool;

    address[5] feeds;
    uint80[5] fRound;
    int256[5] fAnswer;
    uint80[5] fAnsweredIn;

    uint256 ts;

    address multisig = address(0xA11CE);
    address team = address(0xB0B);
    address founder;
    address guardian;
    address recovery;
    address alice; // owner of unit #0001
    address stranger;

    function setUp() public {
        string memory url = vm.envOr("INK_RPC_URL", string("https://rpc-gel.inkonchain.com"));
        vm.createSelectFork(url, FORK_BLOCK);
        require(block.chainid == 57073, "not Ink");
        require(block.number == FORK_BLOCK, "not the pinned block");

        pm = vm.parseAddress("0x360e68faccca8ca495c1b759fd9eee466db9fb32");
        weth = vm.parseAddress("0x4200000000000000000000000000000000000006");
        usdc = vm.parseAddress("0x2d270e6886d130d724215a266106e6832161eaed");
        usdg = vm.parseAddress("0xe343167631d89b6ffc58b88d6b7fb0228795491d");
        wspyx = vm.parseAddress("0xe7e553cd128f0011777323a0b44a7b96ea1cb540");
        kbtc = vm.parseAddress("0x73e0c0d45e048d25fc26fa3159b0aa04bfa4db98");
        universalRouter = vm.parseAddress("0x661e93cca42afacb172121ef892830ca3b70f08d");
        livePyth = vm.parseAddress("0x2880ab155794e7179c9ee2e38200202908c17b43");

        founder = makeAddr("founder");
        guardian = makeAddr("guardian");
        recovery = makeAddr("recovery");
        alice = makeAddr("alice");
        stranger = makeAddr("stranger");

        deployerScript = new DeployYuzu98V50();
        vm.deal(address(deployerScript), 1 ether);

        feeds[0] = vm.parseAddress("0x963d5d3ad2dfd3fe759d376ff62a0963176dbdf5"); // ETH / USD
        feeds[1] = vm.parseAddress("0x671a7714c8366f7e8732a230bfefb69b2ab6f016"); // BTC / USD
        feeds[2] = vm.parseAddress("0xdb3b1fa77cf2c9597f9d4871bed1df03d096fdf3"); // USDG / USD
        feeds[3] = vm.parseAddress("0x713e7f6f38779dc38a64b26862f2cff1c10cadbf"); // wSPYx-USD (Calculated)
        feeds[4] = deployerScript.INK_WNVDAX_CL_FEED(); // wNVDAx-USD (Calculated)
        // Read the real rounds BEFORE any mock exists
        for (uint256 i = 0; i < 5; i++) {
            (uint80 r, int256 a,, uint256 upd, uint80 ai) = IFeedTB(feeds[i]).latestRoundData();
            fRound[i] = r;
            fAnswer[i] = a;
            fAnsweredIn[i] = ai;
            console.log("feed", feeds[i]);
            console.log("  answer", uint256(a));
            console.log("  age at fork block, s", block.timestamp - upd);
        }

        DeployYuzu98V50.DeployedContracts memory d = _runDeploy();
        registry = d.registry;
        cartridge = d.cartridge;
        lens = d.lens;
        adapter = d.swapRouterAdapter;

        // #0001, US_BASKET, 0.2 ETH (patched 50/30/15/5 Seeder)
        vm.deal(alice, 10 ether);
        vm.prank(alice);
        d.seeder.commissionMainframe{value: 0.15 ether}(1, SeedMode.US_BASKET, guardian, recovery, new bytes[](0));
        assertEq(d.mainframe.ownerOf(1), alice, "#0001 owner");
        vault = d.deployedVaults[1];

        // Non-seed trading capital: 1 WETH + the USDG from 0.15 WETH through the registered WETH -> USDG route
        vm.deal(address(this), 10 ether);
        IWETH(weth).deposit{value: 2 ether}();
        IERC20(weth).safeTransfer(vault, 1 ether);
        IERC20(weth).forceApprove(address(adapter), 0.15 ether);
        uint256 funded =
            adapter.swapExactIn(weth, usdg, 0.15 ether, 1, vault, registry.routeFor(weth, usdg).path);
        IERC20(weth).forceApprove(address(adapter), 0);
        console.log("vault #0001", vault);
        console.log("  USDG seed units (6 dp)", IVaultTB(vault).seedUnits(usdg));
        console.log("  USDG funded on top (6 dp)", funded);
        console.log("  Liquid NAV at fork block (18 dp)", lens.getLiquidNavUsd(vault));

        mstrPool = IV3FactoryTB(deployerScript.INK_V3_FACTORY()).getPool(usdg, WMSTRX, MSTR_V3_FEE);
        assertTrue(mstrPool != address(0) && mstrPool.code.length > 0, "wMSTRx V3 0.05% pool");
        console.log("wMSTRx V3 0.05% USDG pool", mstrPool);
        console.log("  USDG held by pool (6 dp)", IERC20(usdg).balanceOf(mstrPool));
        console.log("  wMSTRx held by pool (18 dp)", IERC20(WMSTRX).balanceOf(mstrPool));

        ts = block.timestamp;
    }

    // ------------------------------------------------------------------ helpers

    function _runDeploy() internal returns (DeployYuzu98V50.DeployedContracts memory d) {
        uint256 pk = 0xA11CE5EED;
        vm.deal(vm.addr(pk), 1 ether);
        if (CREATE2_FACTORY.code.length == 0) {
            vm.etch(
                CREATE2_FACTORY,
                hex"7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe03601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3"
            );
        }
        vm.setEnv("PRIVATE_KEY", vm.toString(pk));
        vm.setEnv("MULTISIG_ADMIN", vm.toString(multisig));
        vm.setEnv("TEAM_RECIPIENT", vm.toString(team));
        vm.setEnv("FOUNDER_RECIPIENT", vm.toString(founder));
        vm.setEnv("INITIAL_GUARDIAN", vm.toString(guardian));
        vm.setEnv("RECOVERY_ADDRESS", vm.toString(recovery));
        vm.setEnv("POOL_MANAGER", vm.toString(pm));
        vm.setEnv("PYTH_CONTRACT", vm.toString(livePyth));
        vm.setEnv("WETH_TOKEN", vm.toString(weth));
        vm.setEnv("KBTC_TOKEN", vm.toString(kbtc));
        vm.setEnv("USDG_TOKEN", vm.toString(usdg));
        vm.setEnv("WSPYX_TOKEN", vm.toString(wspyx));
        vm.setEnv("USDC_TOKEN", vm.toString(usdc));
        vm.setEnv("ETH_CL_FEED", vm.toString(feeds[0]));
        vm.setEnv("BTC_CL_FEED", vm.toString(feeds[1]));
        vm.setEnv("USDG_CL_FEED", vm.toString(feeds[2]));
        vm.setEnv("SPY_CL_FEED", vm.toString(feeds[3]));
        vm.setEnv("NVDA_CL_FEED", vm.toString(feeds[4]));
        vm.setEnv("ETH_PYTH_ID", vm.toString(bytes32(0)));
        vm.setEnv("BTC_PYTH_ID", vm.toString(bytes32(0)));
        vm.setEnv("USDG_PYTH_ID", vm.toString(bytes32(0)));
        vm.setEnv("SPY_PYTH_ID", vm.toString(bytes32(0)));
        vm.setEnv("V3_SWAP_ROUTER", vm.toString(universalRouter));
        vm.setEnv("USE_V3_ROUTES", "false");
        vm.setEnv("PYTH_UPDATE_HEX", "0x");
        vm.setEnv("INITIAL_VAULT_BATCH", "3");
        d = deployerScript.run();
        assertEq(d.mainframe.ownerOf(0), founder, "#0000 owner");
        assertTrue(d.treasury.poolOpened(), "pool opened");
        assertFalse(d.registry.getAssetConfig(WMSTRX).isRegistered, "wMSTRx is not a priced asset (Tier B)");
        assertFalse(d.registry.isTierBToken(WMSTRX), "nothing flagged on day 0");
        console.log("run(): deployed, #0000 commissioned");
    }

    /// @dev Moves time and re-mocks the five Chainlink feeds: same answer as at the fork block, updatedAt = now.
    function _warp(uint256 dt) internal {
        ts += dt;
        vm.warp(ts);
        for (uint256 i = 0; i < 5; i++) {
            vm.mockCall(
                feeds[i],
                abi.encodeWithSelector(IFeedTB.latestRoundData.selector),
                abi.encode(fRound[i], fAnswer[i], block.timestamp, block.timestamp, fAnsweredIn[i])
            );
        }
    }

    function _route() internal view returns (YuzuRegistry.Route memory) {
        return YuzuRegistry.Route({
            router: address(adapter),
            routerType: 2,
            path: abi.encode(
                YuzuSwapRouterAdapter.V4Hop({
                    tokenIn: usdg, tokenOut: WMSTRX, fee: MSTR_V3_FEE, tickSpacing: 0, hooks: address(0)
                })
            ),
            isActive: true
        });
    }

    /// @dev 2% of the vault's current Liquid NAV, in USDG.
    function _twoPct() internal view returns (uint256 amt, uint256 nav) {
        nav = lens.getLiquidNavUsd(vault);
        amt = Math.mulDiv((nav * 200) / 10_000, 1e6, lens.requireFresh(usdg));
    }

    /// @dev The cartridge's own bps formula: ceil(spendUsd * 10,000 / nav).
    function _bps(uint256 amt, uint256 nav) internal view returns (uint256) {
        uint256 s = lens.valueOf(usdg, amt);
        return (s * 10_000 + nav - 1) / nav;
    }

    /// @dev wMSTRx out at the V3 pool's spot price, no fee, no impact.
    function _spotOut(uint256 usdgIn) internal view returns (uint256) {
        (uint160 q,,,,,,) = IV3PoolTB(mstrPool).slot0();
        uint256 q2 = uint256(q) * uint256(q);
        return usdg < WMSTRX ? Math.mulDiv(usdgIn, q2, 1 << 192) : Math.mulDiv(usdgIn, 1 << 192, q2);
    }

    function _buy(string memory label, uint256 amt) internal returns (uint256 out) {
        uint256 spot = _spotOut(amt);
        vm.prank(alice);
        out = cartridge.executeTierBSwap(1, usdg, WMSTRX, amt, (spot * 9_500) / 10_000);
        console.log(label);
        console.log("  USDG in (6 dp)", amt);
        console.log("  wMSTRx out (18 dp)", out);
        console.log("  at pool spot, no fee (18 dp)", spot);
        console.log("  shortfall vs spot, bps", spot > out ? ((spot - out) * 10_000) / spot : 0);
        assertEq(IERC20(usdg).balanceOf(address(cartridge)), 0, "no USDG left in the cartridge");
        assertEq(IERC20(WMSTRX).balanceOf(address(cartridge)), 0, "no wMSTRx left in the cartridge");
        assertEq(IERC20(usdg).balanceOf(address(adapter)), 0, "no USDG left in the adapter");
        assertEq(IERC20(WMSTRX).balanceOf(address(adapter)), 0, "no wMSTRx left in the adapter");
        assertEq(IERC20(usdg).allowance(address(cartridge), address(adapter)), 0, "approval cleared");
    }

    // ------------------------------------------------------------------ the pass

    function test_ForkTierB_wMSTRx_Timelock_ZeroNav_BuyOnly_OwnerOnly_Cap_Refill_Revoke() public {
        uint256 budget = IVaultTB(vault).lossBudgetBps();
        assertEq(budget, 300, "default Loss Budget 3.00%");
        YuzuRegistry.Route memory route = _route();

        // 0. Day 0: not flagged, no route -> off
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(YuzuCartridge.TierBNotAllowed.selector, usdg, WMSTRX));
        cartridge.executeTierBSwap(1, usdg, WMSTRX, 1e6, 1);
        console.log("STEP 0 day 0: buy refused (TierBNotAllowed)");

        // 1. Queue flag + route, both refuse at 48h - 1s with OpNotReady, both land at 48h
        vm.startPrank(multisig);
        registry.queueOperation(keccak256(abi.encode("SET_TIER_B", WMSTRX, true)), "tier b wMSTRx");
        registry.queueOperation(keccak256(abi.encode("SET_ROUTE", usdg, WMSTRX, route)), "route USDG -> wMSTRx");
        vm.stopPrank();
        _warp(48 hours - 1);
        vm.startPrank(multisig);
        vm.expectRevert(YuzuRegistry.OpNotReady.selector);
        registry.setTierBToken(WMSTRX, true);
        vm.expectRevert(YuzuRegistry.OpNotReady.selector);
        registry.executeSetRoute(usdg, WMSTRX, route);
        vm.stopPrank();
        _warp(1);
        vm.startPrank(multisig);
        registry.setTierBToken(WMSTRX, true);
        registry.executeSetRoute(usdg, WMSTRX, route);
        vm.stopPrank();
        assertTrue(registry.isTierBToken(WMSTRX), "flagged");
        assertTrue(registry.hasActiveRoute(usdg, WMSTRX), "route live");
        console.log("STEP 1 timelock: OpNotReady at 48h - 1s for flag and route, both executed at 48h");

        // 2. 2% buy lands in the vault and counts $0 toward NAV
        (uint256 amt1, uint256 nav1) = _twoPct();
        uint256 add1 = _bps(amt1, nav1);
        uint256 out1 = _buy("STEP 2 first 2% buy", amt1);
        assertGt(out1, 0, "wMSTRx received");
        assertEq(IERC20(WMSTRX).balanceOf(vault), out1, "output in the vault");
        assertEq(lens.valueOf(WMSTRX, out1), 0, "wMSTRx is worth $0 to the lens");
        uint256 navAfter1 = lens.getLiquidNavUsd(vault);
        assertApproxEqAbs(nav1 - navAfter1, lens.valueOf(usdg, amt1), 1, "NAV fell by the full USD spent");
        assertEq(cartridge.tierBUsedBps(1), add1, "meter = ceil(spend / NAV)");
        assertGe(add1, 199);
        assertLe(add1, 201);
        console.log("  Liquid NAV before (18 dp)", nav1);
        console.log("  Liquid NAV after  (18 dp)", navAfter1);
        console.log("  tierBUsedBps", add1);

        // 3. Buy only: the Tier B token cannot be sold back through the cartridge
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(YuzuCartridge.TierBNotAllowed.selector, WMSTRX, usdg));
        cartridge.executeTierBSwap(1, WMSTRX, usdg, out1, 1);
        console.log("STEP 3 sell wMSTRx -> USDG: refused (TierBNotAllowed)");

        // 4. Owner only
        address[2] memory callers = [stranger, guardian];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(YuzuCartridge.OnlyOwner.selector);
            cartridge.executeTierBSwap(1, usdg, WMSTRX, amt1, 1);
        }
        console.log("STEP 4 stranger and Guardian: refused (OnlyOwner)");

        // 5. A second 2% buy in the same block breaks the 3% rolling cap
        (uint256 amt2, uint256 nav2) = _twoPct();
        uint256 add2 = _bps(amt2, nav2);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(YuzuCartridge.TierBDailyCapExceeded.selector, add1 + add2, budget));
        cartridge.executeTierBSwap(1, usdg, WMSTRX, amt2, 1);
        console.log("STEP 5 second 2% buy: refused (TierBDailyCapExceeded), would be bps", add1 + add2);

        // 6. 12h later half the budget has refilled linearly and the same-size buy passes
        _warp(12 hours);
        uint256 drained = (budget * 12 hours) / 1 days;
        assertEq(drained, 150);
        (uint256 amt3, uint256 nav3) = _twoPct();
        uint256 add3 = _bps(amt3, nav3);
        uint256 expected = (add1 > drained ? add1 - drained : 0) + add3;
        assertLe(expected, budget);
        uint256 out3 = _buy("STEP 6 2% buy 12h later", amt3);
        assertEq(cartridge.tierBUsedBps(1), expected, "meter after linear refill");
        assertEq(IERC20(WMSTRX).balanceOf(vault), out1 + out3, "both buys in the vault");
        assertEq(lens.valueOf(WMSTRX, out1 + out3), 0, "still $0 NAV");
        console.log("  tierBUsedBps after refill + buy", expected);

        // 7. Revoke is instant (0h): the next buy is refused although the route is still registered
        vm.prank(multisig);
        registry.setTierBToken(WMSTRX, false);
        assertFalse(registry.isTierBToken(WMSTRX));
        assertTrue(registry.hasActiveRoute(usdg, WMSTRX), "route still there");
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(YuzuCartridge.TierBNotAllowed.selector, usdg, WMSTRX));
        cartridge.executeTierBSwap(1, usdg, WMSTRX, 1e6, 1);
        console.log("STEP 7 instant revoke: buy refused (TierBNotAllowed) in the same block");
    }
}
