// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, console} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {PoolKey, IPoolManager, IWETH, V4StateLib} from "../src/interfaces/IYuzuV4Interfaces.sol";
import {SeedMode} from "../src/interfaces/IYuzuPhase3Interfaces.sol";
import {YuzuRegistry} from "../src/YuzuRegistry.sol";
import {YuzuSwapRouterAdapter} from "../src/adapters/YuzuSwapRouterAdapter.sol";
import {DeployYuzu98V50} from "../script/DeployYuzu98V50.s.sol";
import {YuzuV3TwapFeed} from "../src/adapters/YuzuV3TwapFeed.sol";
import {MockChainlinkFeed, MockPyth} from "./mocks/Phase2Mocks.sol";

interface IWrapperViewV4 {
    function convertToAssets(uint256 shares) external view returns (uint256);
}

interface IERC20MetaV4 {
    function symbol() external view returns (string memory);
    function decimals() external view returns (uint8);
}

interface IV3FactoryViewV4 {
    function getPool(address tokenA, address tokenB, uint24 fee) external view returns (address);
}

interface IV3PoolViewV4 {
    function slot0() external view returns (uint160, int24, uint16, uint16, uint16, uint8, bool);
    function liquidity() external view returns (uint128);
}

/// @notice ADDED (bankr 2026-11-19, founder request 19:05Z relaying Gemini). Runs the deploy script with the
///         all-v4 routes from buildV4RegistryInputs on a fork of Ink AS IT IS (no liquidity added anywhere):
///         the three Ink v4 pools kBTC/WETH, WETH/USDC and USDG/USDC (fee 0x800000, tickSpacing 1,
///         hook 0xe449...10cc, keys read from the PoolManager's Initialize logs) plus the Quotrons USDG/wSPYx pool.
/// @dev Needs INK_RPC_URL; without it every test is skipped. A fork is a local copy of Ink: nothing is sent.
///      Two oracle setups:
///      - mock feeds priced at each pool's own spot price (the most favourable case for the Seeder's 1.50% check),
///      - the live addresses Gemini supplied (eOracle ETH / BTC / USDC push feeds, Pyth 0x2880...7B43).
///      What hook 0xe449...10cc does on a swap has not been read; these tests only show what comes out.
contract YuzuInkForkDeployV4Test is Test {
    using SafeERC20 for IERC20;

    bytes32 constant ID_KBTC_WETH = 0x5697efeb250053d9ed30169545c9ac3807c4641cfcce25112709a552351b5ed3;
    bytes32 constant ID_WETH_USDC = 0xa440c7fd3cf42fdb083109ee84da8ac6bf05aa3e736a587a6d1c0855a2f8350a;
    bytes32 constant ID_USDG_USDC = 0xf58608d5185583091b9724b7fd77a5b64b64ff84d9b69367b7edebf3bf07eb06;
    uint24 constant V4_FEE = 0x800000;
    int24 constant V4_TICK_SPACING = 1;

    bytes32 constant PYTH_ETH = bytes32(uint256(1));
    bytes32 constant PYTH_BTC = bytes32(uint256(2));
    bytes32 constant PYTH_USDG = bytes32(uint256(3));
    bytes32 constant PYTH_SPY = bytes32(uint256(4));

    // Pyth feed ids from Hermes' price_feeds list (Crypto.ETH/USD, Crypto.BTC/USD, Crypto.USDG/USD, Equity.US.SPY/USD)
    bytes32 constant LIVE_PYTH_ETH = 0xff61491a931112ddf1bd8147cd1b641375f79f5825126d665480874634fd0ace;
    bytes32 constant LIVE_PYTH_BTC = 0xe62df6c8b4a85fe1a67db44dc12de5db330f7ac66b72dc658afedf0f4a415b43;
    bytes32 constant LIVE_PYTH_USDG = 0xdaa58c6a3ce7d4b9c46c32a6e646012c17c4a2b24c08dd8c5e476118b855a7da;
    bytes32 constant LIVE_PYTH_SPY = 0x19e09bb805456ada3979a7d1cbb4b6d63babc3a0f8e8a9509f68afa5c4c11cd5;

    address pm;
    address weth;
    address usdc;
    address usdg;
    address wspyx;
    address kbtc;
    address universalRouter;
    address inkHook;
    address livePyth;
    address eoEth;
    address eoBtc;
    address eoUsdc;
    bool forked;

    DeployYuzu98V50 deployerScript;
    MockPyth pyth;
    MockChainlinkFeed ethFeed;
    MockChainlinkFeed btcFeed;
    MockChainlinkFeed usdgFeed;
    MockChainlinkFeed spyFeed;
    // ADDED (bankr 2026-11-22): mock Chainlink feeds that price the WRAPPED token (wSPYx, wNVDAx), at pool spot.
    MockChainlinkFeed wspyxFeed;
    MockChainlinkFeed nvdaFeed;
    address v3Factory;
    uint256 eth8;
    uint256 btc8;
    uint256 wspyx8;
    uint256 spy8;

    address multisig = address(0xA11CE);
    address team = address(0xB0B);
    address founder;
    address guardian;
    address recovery;
    address alice;

    function _poolId(address a, address b, uint24 fee, int24 spacing, address hooks) internal pure returns (bytes32) {
        (address c0, address c1) = a < b ? (a, b) : (b, a);
        return keccak256(
            abi.encode(PoolKey({currency0: c0, currency1: c1, fee: fee, tickSpacing: spacing, hooks: hooks}))
        );
    }

    function setUp() public {
        string memory url = vm.envOr("INK_RPC_URL", string(""));
        if (bytes(url).length == 0) return;
        vm.createSelectFork(url);
        require(block.chainid == 57073, "not Ink");
        forked = true;

        pm = vm.parseAddress("0x360e68faccca8ca495c1b759fd9eee466db9fb32");
        weth = vm.parseAddress("0x4200000000000000000000000000000000000006");
        usdc = vm.parseAddress("0x2d270e6886d130d724215a266106e6832161eaed");
        usdg = vm.parseAddress("0xe343167631d89b6ffc58b88d6b7fb0228795491d");
        wspyx = vm.parseAddress("0xe7e553cd128f0011777323a0b44a7b96ea1cb540");
        kbtc = vm.parseAddress("0x73e0c0d45e048d25fc26fa3159b0aa04bfa4db98");
        universalRouter = vm.parseAddress("0x661e93cca42afacb172121ef892830ca3b70f08d");
        inkHook = vm.parseAddress("0xe449e013004db4a5681e9622ca10c5ba0ea610cc");
        livePyth = vm.parseAddress("0x2880ab155794e7179c9ee2e38200202908c17b43");
        eoEth = vm.parseAddress("0xdfc720e1ef024bfc768ed9e6f0e7fc80e28f8cfa");
        eoBtc = vm.parseAddress("0xc1a823069a4439f9a5c5008ea38346d587028d37");
        eoUsdc = vm.parseAddress("0xf1d7c07d6daa1200a137ea1146e1f8c5d6fc0223");

        founder = makeAddr("founder");
        guardian = makeAddr("guardian");
        recovery = makeAddr("recovery");
        alice = makeAddr("alice");

        // The three keys as read from the Initialize logs must hash to the three pool ids Gemini named
        require(_poolId(weth, kbtc, V4_FEE, V4_TICK_SPACING, inkHook) == ID_KBTC_WETH, "kBTC/WETH key");
        require(_poolId(weth, usdc, V4_FEE, V4_TICK_SPACING, inkHook) == ID_WETH_USDC, "WETH/USDC key");
        require(_poolId(usdg, usdc, V4_FEE, V4_TICK_SPACING, inkHook) == ID_USDG_USDC, "USDG/USDC key");
        require(usdc < weth && weth < kbtc, "token order");

        deployerScript = new DeployYuzu98V50();
        vm.deal(address(deployerScript), 1 ether);

        // Mock oracle prices = the v4 pools' own spot prices (USD, 8 decimals; USDC and USDG taken as $1)
        (uint160 s,) = V4StateLib.getSlot0(IPoolManager(pm), ID_WETH_USDC); // currency0 USDC, currency1 WETH
        eth8 = Math.mulDiv(1e20, 1 << 192, uint256(s) * uint256(s));
        (s,) = V4StateLib.getSlot0(IPoolManager(pm), ID_KBTC_WETH); // currency0 WETH, currency1 kBTC
        btc8 = Math.mulDiv(eth8, 1 << 192, uint256(s) * uint256(s) * 1e10);
        bool usdgIs0 = usdg < wspyx;
        bytes32 qPoolId = _poolId(
            usdg,
            wspyx,
            deployerScript.QUOTRON_DYNAMIC_FEE_FLAG(),
            deployerScript.QUOTRON_TICK_SPACING(),
            deployerScript.QUOTRON_STOCK_HOOK()
        );
        (uint160 q,) = V4StateLib.getSlot0(IPoolManager(pm), qPoolId);
        uint256 q2 = uint256(q) * uint256(q);
        wspyx8 = usdgIs0 ? Math.mulDiv(1e20, 1 << 192, q2) : Math.mulDiv(q2, 1e20, 1 << 192);
        spy8 = (wspyx8 * 1e18) / IWrapperViewV4(wspyx).convertToAssets(1e18);

        ethFeed = new MockChainlinkFeed(8, int256(eth8));
        btcFeed = new MockChainlinkFeed(8, int256(btc8));
        usdgFeed = new MockChainlinkFeed(8, 1e8);
        spyFeed = new MockChainlinkFeed(8, int256(spy8));
        pyth = new MockPyth();
        pyth.setPrice(PYTH_ETH, int64(int256(eth8)), -8, block.timestamp);
        pyth.setPrice(PYTH_BTC, int64(int256(btc8)), -8, block.timestamp);
        pyth.setPrice(PYTH_USDG, 1e8, -8, block.timestamp);
        pyth.setPrice(PYTH_SPY, int64(int256(spy8)), -8, block.timestamp);
        wspyxFeed = new MockChainlinkFeed(8, int256(wspyx8));
        v3Factory = deployerScript.INK_V3_FACTORY();
    }

    function _logPrices() internal view {
        console.log("fork block", block.number);
        console.log("v4 pool spot: ETH in USDC (8 dp)", eth8);
        console.log("v4 pool spot: BTC in USD (8 dp)", btc8);
        console.log("Quotrons pool spot: wSPYx in USDG (8 dp)", wspyx8);
    }

    function _inputs(address router, bool live)
        internal
        view
        returns (YuzuRegistry.InitialAssetInput[] memory, YuzuRegistry.InitialRouteInput[] memory)
    {
        DeployYuzu98V50.V4PoolSpec memory spec =
            DeployYuzu98V50.V4PoolSpec({fee: V4_FEE, tickSpacing: V4_TICK_SPACING, hooks: inkHook});
        if (live) {
            return deployerScript.buildV4RegistryInputs(
                weth, kbtc, usdc, usdg, wspyx,
                eoEth, eoBtc, eoUsdc, address(0),
                LIVE_PYTH_ETH, LIVE_PYTH_BTC, LIVE_PYTH_USDG, LIVE_PYTH_SPY,
                router, spec, spec, spec
            );
        }
        return deployerScript.buildV4RegistryInputs(
            weth, kbtc, usdc, usdg, wspyx,
            address(ethFeed), address(btcFeed), address(usdgFeed), address(spyFeed),
            PYTH_ETH, PYTH_BTC, PYTH_USDG, PYTH_SPY,
            router, spec, spec, spec
        );
    }

    function _params(uint256 vaultCount, bool live) internal view returns (DeployYuzu98V50.DeployParams memory p) {
        p.multisig = multisig;
        p.teamRecipient = team;
        p.founderRecipient = founder;
        p.initialGuardian = guardian;
        p.recoveryAddress = recovery;
        p.poolManager = pm;
        p.pyth = live ? livePyth : address(pyth);
        p.weth = weth;
        p.kbtc = kbtc;
        p.usdg = usdg;
        p.wspyx = wspyx;
        p.hookPermissionMask = deployerScript.DEFAULT_HOOK_PERMISSION_MASK();
        p.initialVaultBatchCount = vaultCount;
        p.v3SwapRouter = universalRouter;
        (p.initialAssets, p.initialRoutes) = _inputs(address(0), live);
        p.pythUpdateData = new bytes[](0);
    }

    function _usd8(address t) internal view returns (uint256 price8, uint256 dec) {
        if (t == weth) return (eth8, 18);
        if (t == kbtc) return (btc8, 8);
        if (t == usdg) return (1e8, 6);
        return (wspyx8, 18);
    }

    function _fair(address tokenIn, address tokenOut, uint256 amountIn) internal view returns (uint256) {
        (uint256 pIn, uint256 dIn) = _usd8(tokenIn);
        (uint256 pOut, uint256 dOut) = _usd8(tokenOut);
        return Math.mulDiv(amountIn * pIn, 10 ** dOut, pOut * (10 ** dIn));
    }

    function _assertAdapterEmpty(address adapter) internal view {
        assertEq(IERC20(weth).balanceOf(adapter), 0, "adapter WETH");
        assertEq(IERC20(usdc).balanceOf(adapter), 0, "adapter USDC");
        assertEq(IERC20(usdg).balanceOf(adapter), 0, "adapter USDG");
        assertEq(IERC20(kbtc).balanceOf(adapter), 0, "adapter kBTC");
        assertEq(IERC20(wspyx).balanceOf(adapter), 0, "adapter wSPYx");
    }

    function _leg(
        YuzuSwapRouterAdapter adapter,
        string memory label,
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        bytes memory path
    ) internal returns (bool ok, uint256 out) {
        console.log(label);
        if (amountIn == 0) {
            console.log("  SKIPPED: nothing to swap (the leg before it failed)");
            return (false, 0);
        }
        uint256 fair = _fair(tokenIn, tokenOut, amountIn);
        console.log("  amount in", amountIn);
        console.log("  output at pool spot, no fee", fair);
        IERC20(tokenIn).forceApprove(address(adapter), amountIn);
        uint256 before = IERC20(tokenOut).balanceOf(address(this));
        try adapter.swapExactIn(tokenIn, tokenOut, amountIn, 1, address(this), path) returns (uint256 o) {
            ok = true;
            out = o;
            console.log("  received", out);
            console.log("  shortfall vs spot, bps", fair > out ? ((fair - out) * 10_000) / fair : 0);
            assertEq(IERC20(tokenOut).balanceOf(address(this)) - before, out, "output delivered");
        } catch (bytes memory err) {
            console.log("  REVERTED, error data:");
            console.logBytes(err);
        }
        IERC20(tokenIn).forceApprove(address(adapter), 0);
        _assertAdapterEmpty(address(adapter));
    }

    /// @notice Every registered v4 route, buy side and sell side, through the adapter at the Seeder's sizes.
    ///         A leg that reverts is logged, not hidden.
    function test_ForkV4_AdapterLegs_BuyAndSell_OnInkAsItIs() public {
        if (!forked) {
            vm.skip(true);
            return;
        }
        _logPrices();
        YuzuSwapRouterAdapter adapter = new YuzuSwapRouterAdapter(pm, universalRouter);
        (, YuzuRegistry.InitialRouteInput[] memory r) = _inputs(address(adapter), false);
        vm.deal(address(this), 10 ether);
        IWETH(weth).deposit{value: 1 ether}();

        (, uint256 kb) = _leg(adapter, "A. 0.040 WETH -> kBTC (1 hop, US_BASKET kBTC leg)", weth, kbtc, 0.030 ether, r[0].route.path);
        _leg(adapter, "B. kBTC -> WETH (sell side, 1 hop)", kbtc, weth, kb, r[7].route.path);
        (, uint256 ug) = _leg(adapter, "C. 0.020 WETH -> USDC -> USDG (2 hops, US_BASKET USDG leg)", weth, usdg, 0.015 ether, r[1].route.path);
        _leg(adapter, "D. USDG -> USDC -> WETH (sell side, 2 hops), half of C", usdg, weth, ug / 2, r[6].route.path);
        (, uint256 sx) = _leg(adapter, "E. USDG -> wSPYx (Quotrons, 1 hop), other half of C", usdg, wspyx, ug - ug / 2, r[3].route.path);
        _leg(adapter, "F. wSPYx -> USDG (sell side, Quotrons, 1 hop)", wspyx, usdg, sx, r[4].route.path);
        (, uint256 sx2) = _leg(adapter, "G. 0.100 WETH -> USDC -> USDG -> wSPYx (3 hops, NON_US_XSTOCK seed)", weth, wspyx, 0.075 ether, r[2].route.path);
        _leg(adapter, "H. wSPYx -> USDG -> USDC -> WETH (sell side, 3 hops)", wspyx, weth, sx2, r[5].route.path);
    }

    function _logSeed(string memory label, address token, address vault, uint256 wethIn) internal view {
        uint256 got = IERC20(token).balanceOf(vault);
        uint256 fair = _fair(weth, token, wethIn);
        console.log(label, got);
        console.log("  at pool spot, no fee", fair);
        console.log("  shortfall vs spot, bps", fair > got ? ((fair - got) * 10_000) / fair : 0);
    }

    function _afterDeploy(DeployYuzu98V50.DeployedContracts memory d) internal {
        address adapter = address(d.swapRouterAdapter);
        assertGt(adapter.code.length, 0, "adapter deployed by the script");
        assertEq(d.registry.routeFor(weth, kbtc).router, adapter, "WETH -> kBTC router");
        assertEq(d.registry.routeFor(wspyx, weth).router, adapter, "wSPYx -> WETH router");
        assertEq(uint160(address(d.hook)) & 0x3FFF, 0x2880, "hook permission bits");
        assertEq(d.mainframe.ownerOf(0), founder, "#0000 owner");
        assertTrue(d.treasury.poolOpened(), "pool opened");
        console.log("#0000: commissioned, YUZU/WETH pool opened");
        _logSeed("#0000 kBTC seed", kbtc, d.deployedVaults[0], 0.030 ether);
        _logSeed("#0000 USDG seed", usdg, d.deployedVaults[0], 0.015 ether);

        uint256 nextId = 1;
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        try d.seeder.commissionMainframe{value: 0.15 ether}(1, SeedMode.US_BASKET, guardian, recovery, new bytes[](0)) {
            console.log("#0001 US_BASKET mint: completed");
            assertEq(d.mainframe.ownerOf(1), alice, "#0001 owner");
            _logSeed("#0001 kBTC seed", kbtc, d.deployedVaults[1], 0.030 ether);
            _logSeed("#0001 USDG seed", usdg, d.deployedVaults[1], 0.015 ether);
            nextId = 2;
        } catch (bytes memory err) {
            console.log("#0001 US_BASKET mint REVERTED, error data:");
            console.logBytes(err);
        }

        vm.prank(alice);
        try d.seeder.commissionMainframe{value: 0.15 ether}(
            1, SeedMode.NON_US_XSTOCK, guardian, recovery, new bytes[](0)
        ) {
            console.log("NON_US_XSTOCK mint: completed, unit id", nextId);
            assertEq(d.mainframe.ownerOf(nextId), alice, "xStock unit owner");
            _logSeed("  wSPYx seed", wspyx, d.deployedVaults[nextId], 0.075 ether);
        } catch (bytes memory err) {
            console.log("NON_US_XSTOCK mint REVERTED, error data:");
            console.logBytes(err);
        }
        _assertAdapterEmpty(adapter);
    }

    /// @notice Full 17-contract deploy with the all-v4 routes on Ink as it is (no liquidity added), oracles are
    ///         mocks priced at pool spot.
    function test_ForkV4_FullDeploy_OnInkAsItIs_MockOraclesAtPoolSpot() public {
        if (!forked) {
            vm.skip(true);
            return;
        }
        _logPrices();
        DeployYuzu98V50.DeployParams memory p = _params(3, false);
        try deployerScript.deployAndWireAll17(p) returns (DeployYuzu98V50.DeployedContracts memory d) {
            console.log("V4-ROUTE DEPLOY (mock oracles): completed");
            _afterDeploy(d);
        } catch (bytes memory err) {
            console.log("V4-ROUTE DEPLOY (mock oracles): REVERTED, error data:");
            console.logBytes(err);
        }
    }

    /// @notice The same deploy with the live oracle addresses as supplied and no Pyth update data.
    function test_ForkV4_FullDeploy_LiveOraclesAsGiven() public {
        if (!forked) {
            vm.skip(true);
            return;
        }
        DeployYuzu98V50.DeployParams memory p = _params(3, true);
        try deployerScript.deployAndWireAll17(p) returns (DeployYuzu98V50.DeployedContracts memory) {
            console.log("LIVE-ORACLE DEPLOY: completed");
        } catch (bytes memory err) {
            console.log("LIVE-ORACLE DEPLOY: REVERTED, error data:");
            console.logBytes(err);
        }
    }

    // =====================================================================================================
    // CHANGED (bankr 2026-11-22, founder requests 16:17Z and 17:26Z). Day-1 registry through run(), on REAL
    // oracles and REAL pools: 13 priced assets and 44 routes.
    //   - WETH, kBTC, USDG: Ink v4 routes, Chainlink ETH / BTC / USDG feeds on Ink, no Pyth id.
    //   - wSPYx, wNVDAx: Uniswap V3 0.05% USDG pools, Ink's Chainlink "(Calculated)" feeds, isWrapper false.
    //   - wAAPLx, wTSLAx, wMSTRx, wNFLXx, wSPCXx: Uniswap V3 0.05% USDG pools, each priced by a YuzuV3TwapFeed
    //     that run() deploys over that pool (30-minute window), isWrapper false.
    //   - wAMZNx, wGOOGLx, wMCDx: placeholders on Quotrons v4 with Pyth ids, isWrapper true.
    // Nothing is mocked for the deploy, the mints or the swaps, and no time is warped. The market-hours test
    // forks Ink at a block inside Friday's US session so the two Chainlink stock feeds are inside their 1-hour
    // window; the latest-block test is the same run on Ink as it is when the test runs. This replaces the
    // 10-asset / 32-route run() test of 2026-11-22 13:45Z.
    // Outcomes of the mints and swaps are logged. The asserts are: the deploy, the registry contents, TWAP feed
    // = lens price, the US_BASKET mint, and a Tier-1 USDG buy and sell of each of the five TWAP stocks.
    // =====================================================================================================

    uint256 constant D1_MARKET_HOURS_BLOCK = 61_700_000; // Friday 2026-11-20, inside the US session
    // ADDED (bankr 2026-11-23, founder request): wPLTRx, the sixth TWAP stock. pltrLegs counts its four Tier-1
    // legs that completed: USDG buy, sell to USDG, WETH 3-hop buy, sell to WETH (3 hops).
    address constant WPLTRX = 0x4A2df09536F62341C9f946427D16414C04e21342;
    uint256 pltrLegs;
    uint256 routesSeen;
    address d1ClEth;
    address d1ClBtc;
    address d1ClUsdg;
    address d1ClWspyx;

    function test_ForkDay1_Run_RealOracles_MarketHoursBlock() public {
        if (!forked) {
            vm.skip(true);
            return;
        }
        _day1(D1_MARKET_HOURS_BLOCK);
    }

    function test_ForkDay1_Run_RealOracles_LatestBlock() public {
        if (!forked) {
            vm.skip(true);
            return;
        }
        _day1(vm.envOr("D1_BLOCK", uint256(0))); // CHANGED 2026-11-27: optional D1_BLOCK env pins the block (default 0 = latest), used to re-run a past failure
    }

    function _day1(uint256 forkBlock) internal {
        string memory url = vm.envString("INK_RPC_URL");
        if (forkBlock == 0) vm.createSelectFork(url);
        else vm.createSelectFork(url, forkBlock);
        require(block.chainid == 57073, "not Ink");
        deployerScript = new DeployYuzu98V50();
        vm.deal(address(deployerScript), 1 ether);
        v3Factory = deployerScript.INK_V3_FACTORY();
        d1ClEth = vm.parseAddress("0x963d5d3ad2dfd3fe759d376ff62a0963176dbdf5");
        d1ClBtc = vm.parseAddress("0x671a7714c8366f7e8732a230bfefb69b2ab6f016");
        d1ClUsdg = vm.parseAddress("0xdb3b1fa77cf2c9597f9d4871bed1df03d096fdf3");
        d1ClWspyx = vm.parseAddress("0x713e7f6f38779dc38a64b26862f2cff1c10cadbf");
        console.log("fork block", block.number);
        console.log("block timestamp (unix)", block.timestamp);
        console.log("block gas limit", block.gaslimit);
        console.log("CRYPTO FEEDS (Chainlink on Ink, read as they are):");
        _feedD1("  ETH / USD", d1ClEth);
        _feedD1("  BTC / USD", d1ClBtc);
        _feedD1("  USDG / USD", d1ClUsdg);

        DeployYuzu98V50.XStockInput[] memory xs = _d1List();
        DeployYuzu98V50.DeployedContracts memory d = _runDay1();
        console.log("RUN() DAY-1 (real Chainlink feeds, real Pyth contract, real pools): completed");
        _checkDay1Registry(d, xs);
        _logDay1Gas(d, xs);
        (bool usOk,) = _day1Mints(d);
        uint256 twapBuys;
        uint256 twapSells;
        if (usOk) (twapBuys, twapSells) = _day1Swaps(d, xs);
        _day1NavChecks(d);
        assertTrue(usOk, "US_BASKET mint on real oracles");
        assertEq(twapBuys, 4, "Tier-1 USDG buy of each of the four TWAP stocks");
        assertEq(twapSells, 4, "Tier-1 sell of each of the four TWAP stocks");
        assertEq(pltrLegs, 4, "wPLTRx: USDG buy, sell to USDG, WETH buy, sell to WETH");
    }

    function _feedD1(string memory label, address feed) internal view returns (uint256 answer, uint256 age) {
        console.log(label, feed);
        try IFeedViewD1(feed).description() returns (string memory s) {
            console.log("      description():", s);
        } catch {
            console.log("      description(): reverted");
        }
        (, int256 a,, uint256 upd,) = IFeedViewD1(feed).latestRoundData();
        answer = a > 0 ? uint256(a) : 0;
        age = block.timestamp > upd ? block.timestamp - upd : 0;
        console.log("      decimals", uint256(IFeedViewD1(feed).decimals()));
        console.log("      answer", answer);
        console.log("      age, seconds", age);
    }

    function _d1List() internal view returns (DeployYuzu98V50.XStockInput[] memory xs) {
        DeployYuzu98V50.XStockInput[] memory rest = deployerScript.inkDayOneXStocks();
        xs = new DeployYuzu98V50.XStockInput[](rest.length + 1);
        xs[0] = DeployYuzu98V50.XStockInput({
            token: wspyx,
            pythFeedId: bytes32(0),
            chainlinkFeed: d1ClWspyx,
            isWrapper: false,
            v3Fee: deployerScript.INK_XSTOCK_V3_FEE(),
            twapFeed: false
        });
        for (uint256 k = 0; k < rest.length; k++) {
            xs[k + 1] = rest[k];
        }
    }

    function _runDay1() internal returns (DeployYuzu98V50.DeployedContracts memory d) {
        uint256 pk = 0xA11CE5EED;
        address eoa = vm.addr(pk);
        vm.deal(eoa, 1 ether);
        if (CREATE2_FACTORY.code.length == 0) {
            console.log("CREATE2 factory has no code on this fork: placed for the test");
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
        vm.setEnv("ETH_CL_FEED", vm.toString(d1ClEth));
        vm.setEnv("BTC_CL_FEED", vm.toString(d1ClBtc));
        vm.setEnv("USDG_CL_FEED", vm.toString(d1ClUsdg));
        vm.setEnv("SPY_CL_FEED", vm.toString(d1ClWspyx));
        vm.setEnv("NVDA_CL_FEED", vm.toString(deployerScript.INK_WNVDAX_CL_FEED()));
        vm.setEnv("ETH_PYTH_ID", vm.toString(bytes32(0)));
        vm.setEnv("BTC_PYTH_ID", vm.toString(bytes32(0)));
        vm.setEnv("USDG_PYTH_ID", vm.toString(bytes32(0)));
        vm.setEnv("SPY_PYTH_ID", vm.toString(bytes32(0)));
        vm.setEnv("V3_SWAP_ROUTER", vm.toString(universalRouter));
        vm.setEnv("USE_V3_ROUTES", "false");
        vm.setEnv("PYTH_UPDATE_HEX", "0x");
        vm.setEnv("INITIAL_VAULT_BATCH", "3");
        d = deployerScript.run();
        assertEq(d.seeder.deployer(), eoa, "seeder deployed by the broadcasting key");
        assertEq(d.deployedVaults.length, 3, "vault count");
        assertEq(uint160(address(d.hook)) & 0x3FFF, 0x2880, "hook permission bits");
        assertEq(d.mainframe.ownerOf(0), founder, "#0000 owner");
        assertTrue(d.treasury.poolOpened(), "pool opened");
        assertEq(d.yuzuToken.balanceOf(eoa), 0, "deployer keeps no YUZU");
        assertGt(IERC20(kbtc).balanceOf(d.deployedVaults[0]), 0, "#0000 kBTC seed");
        assertGt(IERC20(usdg).balanceOf(d.deployedVaults[0]), 0, "#0000 USDG seed");
    }

    function _qHop(address a, address b) internal view returns (YuzuSwapRouterAdapter.V4Hop memory) {
        return YuzuSwapRouterAdapter.V4Hop({
            tokenIn: a,
            tokenOut: b,
            fee: deployerScript.QUOTRON_DYNAMIC_FEE_FLAG(),
            tickSpacing: deployerScript.QUOTRON_TICK_SPACING(),
            hooks: deployerScript.QUOTRON_STOCK_HOOK()
        });
    }

    function _inkHop(address a, address b) internal view returns (YuzuSwapRouterAdapter.V4Hop memory) {
        return YuzuSwapRouterAdapter.V4Hop({
            tokenIn: a,
            tokenOut: b,
            fee: V4_FEE,
            tickSpacing: V4_TICK_SPACING,
            hooks: inkHook
        });
    }

    /// @dev The USDG <-> xStock hop: the Quotrons v4 pool, or a V3 hop (tickSpacing 0, hooks 0) at v3Fee.
    function _xHop(address a, address b, uint24 v3Fee) internal view returns (YuzuSwapRouterAdapter.V4Hop memory) {
        if (v3Fee == 0) return _qHop(a, b);
        return YuzuSwapRouterAdapter.V4Hop({tokenIn: a, tokenOut: b, fee: v3Fee, tickSpacing: 0, hooks: address(0)});
    }

    function _twoHop(address a, address b, address c) internal view returns (bytes memory) {
        YuzuSwapRouterAdapter.V4Hop[] memory h = new YuzuSwapRouterAdapter.V4Hop[](2);
        h[0] = _inkHop(a, b);
        h[1] = _inkHop(b, c);
        return abi.encode(h);
    }

    function _threeHop(address x, uint24 v3Fee, bool buy) internal view returns (bytes memory) {
        YuzuSwapRouterAdapter.V4Hop[] memory h = new YuzuSwapRouterAdapter.V4Hop[](3);
        if (buy) {
            h[0] = _inkHop(weth, usdc);
            h[1] = _inkHop(usdc, usdg);
            h[2] = _xHop(usdg, x, v3Fee);
        } else {
            h[0] = _xHop(x, usdg, v3Fee);
            h[1] = _inkHop(usdg, usdc);
            h[2] = _inkHop(usdc, weth);
        }
        return abi.encode(h);
    }

    function _assertRoute(YuzuRegistry reg, address adapter, address a, address b, bytes memory expected) internal {
        assertTrue(reg.hasActiveRoute(a, b), "route registered");
        YuzuRegistry.Route memory r = reg.routeFor(a, b);
        assertEq(r.router, adapter, "route router is the adapter");
        assertEq(keccak256(r.path), keccak256(expected), "route path");
        routesSeen++;
    }

    function _checkDay1Registry(
        DeployYuzu98V50.DeployedContracts memory d,
        DeployYuzu98V50.XStockInput[] memory xs
    ) internal {
        address adapter = address(d.swapRouterAdapter);
        assertGt(adapter.code.length, 0, "adapter deployed by the script");
        address[] memory pa = d.registry.getPricedAssets();
        assertEq(pa.length, 9, "9 priced assets (Tier A, 2026-11-27)");
        assertEq(pa[0], weth, "asset 0 WETH");
        assertEq(pa[1], kbtc, "asset 1 kBTC");
        assertEq(pa[2], usdg, "asset 2 USDG");
        assertEq(d.seeder.wspyx(), wspyx, "Seeder seed token is still wSPYx");
        assertEq(d.twapFeeds.length, 4, "four TWAP feeds deployed");
        assertEq(d.registry.getAssetConfig(weth).chainlinkFeed, d1ClEth, "WETH on Chainlink ETH/USD");
        assertEq(d.registry.getAssetConfig(kbtc).chainlinkFeed, d1ClBtc, "kBTC on Chainlink BTC/USD");
        assertEq(d.registry.getAssetConfig(usdg).chainlinkFeed, d1ClUsdg, "USDG on Chainlink USDG/USD");

        routesSeen = 0;
        _assertRoute(d.registry, adapter, weth, kbtc, abi.encode(_inkHop(weth, kbtc)));
        _assertRoute(d.registry, adapter, kbtc, weth, abi.encode(_inkHop(kbtc, weth)));
        _assertRoute(d.registry, adapter, weth, usdg, _twoHop(weth, usdc, usdg));
        _assertRoute(d.registry, adapter, usdg, weth, _twoHop(usdg, usdc, weth));
        console.log("xSTOCKS (6), as registered by run():");
        uint256 t;
        for (uint256 i = 0; i < xs.length; i++) {
            assertEq(pa[3 + i], xs[i].token, "xStock asset order");
            address twap = xs[i].twapFeed ? d.twapFeeds[t++] : address(0);
            _checkDay1Stock(d, adapter, xs[i], twap);
        }
        assertEq(routesSeen, 28, "28 routes");
        console.log("REGISTRY: 9 priced assets and 28 routes registered by run(), every path checked");
    }

    function _checkDay1Stock(
        DeployYuzu98V50.DeployedContracts memory d,
        address adapter,
        DeployYuzu98V50.XStockInput memory x,
        address twap
    ) internal {
        console.log(IERC20MetaV4(x.token).symbol(), x.token);
        YuzuRegistry.AssetConfig memory c = d.registry.getAssetConfig(x.token);
        assertTrue(c.isRegistered, "xStock registered");
        assertFalse(c.isPaused, "xStock not paused");
        assertFalse(c.isCryptoLeg, "xStock is not a crypto leg");
        assertEq(uint256(c.tokenDecimals), 18, "registry decimals");
        assertEq(uint256(c.maxAge), 3600, "maxAge");
        assertEq(c.chainlinkFeed, x.twapFeed ? twap : x.chainlinkFeed, "price feed");
        assertEq(c.pythFeedId, x.pythFeedId, "Pyth feed id");
        assertEq(c.isWrapper, x.isWrapper, "isWrapper flag");
        _assertRoute(d.registry, adapter, usdg, x.token, abi.encode(_xHop(usdg, x.token, x.v3Fee)));
        _assertRoute(d.registry, adapter, x.token, usdg, abi.encode(_xHop(x.token, usdg, x.v3Fee)));
        _assertRoute(d.registry, adapter, weth, x.token, _threeHop(x.token, x.v3Fee, true));
        _assertRoute(d.registry, adapter, x.token, weth, _threeHop(x.token, x.v3Fee, false));

        if (x.v3Fee == 0) {
            assertTrue(c.isWrapper && c.chainlinkFeed == address(0) && c.pythFeedId != bytes32(0), "placeholder config");
            console.log("    placeholder: Quotrons v4 USDG pool, Pyth only, isWrapper true");
            try d.lens.requireFresh(x.token) returns (uint256 p18) {
                console.log("    lens.requireFresh: OK, price (18 dp)", p18);
            } catch (bytes memory err) {
                console.log("    lens.requireFresh REVERTED (cannot be priced today), error data:");
                console.logBytes(err);
            }
            return;
        }
        uint256 spot8 = _v3PoolD1(x);
        if (x.twapFeed) {
            assertFalse(c.isWrapper, "TWAP stock is not wrapper-priced");
            _checkTwapStock(d, x, spot8, twap);
        } else {
            assertFalse(c.isWrapper, "Chainlink stock on a wrapped-token feed");
            _checkChainlinkStock(d, x, spot8);
        }
    }

    function _v3PoolD1(DeployYuzu98V50.XStockInput memory x) internal returns (uint256 spot8) {
        address pool = IV3FactoryViewV4(v3Factory).getPool(usdg, x.token, x.v3Fee);
        assertTrue(pool != address(0) && pool.code.length > 0, "V3 pool exists");
        console.log("    venue: Uniswap V3 0.05% USDG pool", pool);
        (uint160 q,,, uint16 card, uint16 cardNext,,) = IV3PoolViewV4(pool).slot0();
        console.log("    observationCardinality", uint256(card));
        console.log("    observationCardinalityNext", uint256(cardNext));
        if (cardNext < 64) {
            IV3PoolD1(pool).increaseObservationCardinalityNext(64);
            console.log("    cardinality was under 64: increaseObservationCardinalityNext(64) called on the fork");
        }
        console.log("    in-range liquidity L", uint256(IV3PoolViewV4(pool).liquidity()));
        console.log("    USDG held by the pool (6 dp)", IERC20(usdg).balanceOf(pool));
        uint256 q2 = uint256(q) * uint256(q);
        spot8 = usdg < x.token ? Math.mulDiv(1e20, 1 << 192, q2) : Math.mulDiv(q2, 1e20, 1 << 192);
        console.log("    pool spot, USDG per token (8 dp)", spot8);
    }

    function _gapD1(string memory label, uint256 a, uint256 b) internal pure {
        if (b == 0) return;
        if (a >= b) console.log(label, "above, bps", ((a - b) * 10_000) / b);
        else console.log(label, "below, bps", ((b - a) * 10_000) / b);
    }

    function _checkChainlinkStock(
        DeployYuzu98V50.DeployedContracts memory d,
        DeployYuzu98V50.XStockInput memory x,
        uint256 spot8
    ) internal view {
        (uint256 ans, uint256 age) = _feedD1("    oracle: Chainlink feed", x.chainlinkFeed);
        console.log("    convertToAssets(1e18)", IWrapperViewV4(x.token).convertToAssets(1e18));
        _gapD1("    V3 pool spot vs Chainlink answer:", spot8, ans);
        console.log(age > 3600 ? "    feed is OLDER than the 1-hour maxAge" : "    feed is inside the 1-hour maxAge");
        try d.lens.requireFresh(x.token) returns (uint256 p18) {
            console.log("    lens.requireFresh: OK, price (18 dp)", p18);
        } catch (bytes memory err) {
            console.log("    lens.requireFresh REVERTED, error data:");
            console.logBytes(err);
        }
    }

    function _checkTwapStock(
        DeployYuzu98V50.DeployedContracts memory d,
        DeployYuzu98V50.XStockInput memory x,
        uint256 spot8,
        address feedAddr
    ) internal view {
        YuzuV3TwapFeed f = YuzuV3TwapFeed(feedAddr);
        console.log("    oracle: YuzuV3TwapFeed deployed by run()", feedAddr);
        assertEq(address(f.pool()), IV3FactoryViewV4(v3Factory).getPool(usdg, x.token, x.v3Fee), "feed pool");
        assertEq(f.baseToken(), x.token, "feed base token");
        assertEq(f.quoteToken(), usdg, "feed quote token");
        assertEq(address(f.quoteUsdFeed()), d1ClUsdg, "feed USDG/USD source");
        assertEq(uint256(f.twapWindow()), 1800, "feed window");
        assertEq(uint256(f.quoteMaxAge()), 86400, "feed quote max age");
        (int24 tick, uint256 qpb18, uint256 usd18) = f.consult();
        console.log("    30-minute mean tick:");
        console.logInt(int256(tick));
        console.log("    30-minute TWAP, USDG per token (18 dp)", qpb18);
        console.log("    feed answer, USD per token (18 dp)", usd18);
        console.log("    convertToAssets(1e18)", IWrapperViewV4(x.token).convertToAssets(1e18));
        _gapD1("    pool spot vs 30-minute TWAP:", spot8, qpb18 / 1e10);
        (, int256 ans,, uint256 upd,) = f.latestRoundData();
        assertEq(uint256(ans), usd18, "latestRoundData answer");
        assertEq(upd, block.timestamp, "latestRoundData updatedAt");
        assertEq(d.lens.requireFresh(x.token), usd18, "lens.requireFresh = TWAP feed answer (isWrapper false)");
        console.log("    lens.requireFresh equals the feed answer exactly: yes");
    }

    function _d1Route(YuzuRegistry reg, address a, address b)
        internal
        view
        returns (YuzuRegistry.InitialRouteInput memory r)
    {
        r.tokenIn = a;
        r.tokenOut = b;
        r.route = reg.routeFor(a, b);
    }

    /// @dev Reads back what run() registered and deploys a second registry from exactly that, only to measure it.
    function _logDay1Gas(DeployYuzu98V50.DeployedContracts memory d, DeployYuzu98V50.XStockInput[] memory xs)
        internal
    {
        address[] memory pa = d.registry.getPricedAssets();
        YuzuRegistry.InitialAssetInput[] memory a = new YuzuRegistry.InitialAssetInput[](pa.length);
        for (uint256 i = 0; i < pa.length; i++) {
            a[i].asset = pa[i];
            a[i].config = d.registry.getAssetConfig(pa[i]);
        }
        YuzuRegistry.InitialRouteInput[] memory r = new YuzuRegistry.InitialRouteInput[](4 + 4 * xs.length);
        uint256 k;
        r[k++] = _d1Route(d.registry, weth, kbtc);
        r[k++] = _d1Route(d.registry, kbtc, weth);
        r[k++] = _d1Route(d.registry, weth, usdg);
        r[k++] = _d1Route(d.registry, usdg, weth);
        for (uint256 i = 0; i < xs.length; i++) {
            address t = xs[i].token;
            r[k++] = _d1Route(d.registry, weth, t);
            r[k++] = _d1Route(d.registry, usdg, t);
            r[k++] = _d1Route(d.registry, t, usdg);
            r[k++] = _d1Route(d.registry, t, weth);
        }
        assertEq(k, 28, "28 routes read back");
        bytes memory init = abi.encodePacked(type(YuzuRegistry).creationCode, abi.encode(multisig, a, r));
        uint256 nonZero;
        for (uint256 i = 0; i < init.length; i++) {
            if (init[i] != bytes1(0)) nonZero++;
        }
        uint256 calldataGas = nonZero * 16 + (init.length - nonZero) * 4;
        uint256 g = gasleft();
        new YuzuRegistry(multisig, a, r);
        g -= gasleft();
        console.log("GAS:");
        console.log("    registry initcode with 9 assets + 28 routes, bytes (limit 49,152)", init.length);
        console.log("    registry deploy, execution gas", g);
        console.log("    registry deploy, calldata gas of the initcode (16 / 4 per byte)", calldataGas);
        console.log("    registry deploy, estimated transaction total (21,000 + calldata + execution)", 21_000 + calldataGas + g);
        assertLt(init.length, 49_152, "registry initcode under the EIP-3860 limit");
        assertLt(21_000 + calldataGas + g, 30_000_000, "registry deploy under 30M");
        assertLt(21_000 + calldataGas + g, block.gaslimit, "registry deploy under this block's gas limit");

        YuzuV3TwapFeed f0 = YuzuV3TwapFeed(d.twapFeeds[0]);
        g = gasleft();
        new YuzuV3TwapFeed(address(f0.pool()), f0.baseToken(), usdg, d1ClUsdg, 1800, 86400);
        g -= gasleft();
        console.log("    one YuzuV3TwapFeed deploy, execution gas incl. its constructor reads", g);
        console.log("    YuzuV3TwapFeed runtime size, bytes", d.twapFeeds[0].code.length);
    }

    function _seedVsOracleD1(
        DeployYuzu98V50.DeployedContracts memory d,
        string memory label,
        address token,
        address vault,
        uint256 wethIn
    ) internal view {
        uint256 got = IERC20(token).balanceOf(vault);
        console.log(label, got);
        try d.lens.quote(weth, token, wethIn) returns (uint256 fair) {
            console.log("      oracle fair output, no fee", fair);
            console.log("      shortfall vs oracle, bps", fair > got ? ((fair - got) * 10_000) / fair : 0);
        } catch {
            console.log("      oracle quote reverted");
        }
    }

    function _day1Mints(DeployYuzu98V50.DeployedContracts memory d) internal returns (bool usOk, bool xOk) {
        console.log("MINTS on real oracles:");
        console.log("  #0000: commissioned inside run(), YUZU/WETH pool opened");
        _seedVsOracleD1(d, "    #0000 kBTC seed", kbtc, d.deployedVaults[0], 0.030 ether);
        _seedVsOracleD1(d, "    #0000 USDG seed", usdg, d.deployedVaults[0], 0.015 ether);
        vm.deal(alice, 10 ether);
        vm.prank(alice);
        try d.seeder.commissionMainframe{value: 0.15 ether}(1, SeedMode.US_BASKET, guardian, recovery, new bytes[](0)) {
            usOk = d.mainframe.ownerOf(1) == alice;
            console.log("  #0001 US_BASKET mint: completed");
            _seedVsOracleD1(d, "    #0001 kBTC seed", kbtc, d.deployedVaults[1], 0.030 ether);
            _seedVsOracleD1(d, "    #0001 USDG seed", usdg, d.deployedVaults[1], 0.015 ether);
        } catch (bytes memory err) {
            console.log("  #0001 US_BASKET mint REVERTED, error data:");
            console.logBytes(err);
        }
        uint256 nextId = usOk ? 2 : 1;
        vm.prank(alice);
        try d.seeder.commissionMainframe{value: 0.15 ether}(
            1, SeedMode.NON_US_XSTOCK, guardian, recovery, new bytes[](0)
        ) {
            xOk = true;
            console.log("  NON_US_XSTOCK mint (wSPYx through the V3 0.05% pool, Chainlink price): completed, unit", nextId);
            _seedVsOracleD1(d, "    wSPYx seed", wspyx, d.deployedVaults[nextId], 0.075 ether);
        } catch (bytes memory err) {
            console.log("  NON_US_XSTOCK mint (wSPYx) REVERTED, error data:");
            console.logBytes(err);
        }
    }

    function _tier1D1(
        DeployYuzu98V50.DeployedContracts memory d,
        address vault,
        string memory label,
        address tIn,
        address tOut,
        uint256 amt
    ) internal returns (bool ok, uint256 got) {
        uint256 fair;
        try d.lens.quote(tIn, tOut, amt) returns (uint256 f) {
            fair = f;
        } catch {}
        bytes[] memory emptyPyth = new bytes[](0);
        uint256 before = IERC20(tOut).balanceOf(vault);
        vm.prank(alice);
        try IYuzuAccountD1(vault).executeTier1Swap(tIn, tOut, amt, emptyPyth) {
            ok = true;
            got = IERC20(tOut).balanceOf(vault) - before;
            console.log(label, "completed, received", got);
            console.log("        oracle fair output, before fees", fair);
            console.log("        shortfall vs oracle incl. 0.25% desk fee, bps", fair > got ? ((fair - got) * 10_000) / fair : 0);
        } catch (bytes memory err) {
            console.log(label, "REVERTED, error data:");
            console.logBytes(err);
        }
    }

    function _day1Swaps(DeployYuzu98V50.DeployedContracts memory d, DeployYuzu98V50.XStockInput[] memory xs)
        internal
        returns (uint256 twapBuys, uint256 twapSells)
    {
        address vault = d.deployedVaults[1];
        address adapter = address(d.swapRouterAdapter);
        vm.deal(address(this), 10 ether);
        IWETH(weth).deposit{value: 2 ether}();
        IERC20(weth).safeTransfer(vault, 1 ether);
        IERC20(weth).forceApprove(adapter, 0.15 ether);
        uint256 funded = d.swapRouterAdapter.swapExactIn(
            weth, usdg, 0.15 ether, 1, vault, d.registry.routeFor(weth, usdg).path
        );
        console.log("TIER-1 SWAPS from vault #0001 by its owner, real oracles.");
        console.log("  vault funded first with 1 WETH and this much USDG (6 dp):", funded);
        for (uint256 i = 0; i < xs.length; i++) {
            if (xs[i].v3Fee == 0) continue;
            string memory sym = IERC20MetaV4(xs[i].token).symbol();
            (bool ok, uint256 got) =
                _tier1D1(d, vault, string.concat("  ", sym, " buy, 20 USDG -> token (1 hop, V3 0.05%):"), usdg, xs[i].token, 20e6);
            bool sold;
            if (ok) {
                (sold,) = _tier1D1(d, vault, string.concat("  ", sym, " sell, all of it -> USDG (1 hop):"), xs[i].token, usdg, got);
            }
            (bool ok3, uint256 got3) =
                _tier1D1(d, vault, string.concat("  ", sym, " buy, 0.003 WETH -> token (3 hops):"), weth, xs[i].token, 0.003 ether);
            if (xs[i].token == WPLTRX) {
                bool sold3;
                if (ok3) {
                    (sold3,) = _tier1D1(d, vault, string.concat("  ", sym, " sell, all of it -> WETH (3 hops):"), xs[i].token, weth, got3);
                }
                pltrLegs = (ok ? 1 : 0) + (sold ? 1 : 0) + (ok3 ? 1 : 0) + (sold3 ? 1 : 0);
            }
            if (xs[i].twapFeed) {
                if (ok) twapBuys++;
                if (sold) twapSells++;
            }
        }
    }

    function _navD1(DeployYuzu98V50.DeployedContracts memory d, address vault, string memory label) internal view {
        try d.lens.getLiquidNavUsd(vault) returns (uint256 nav) {
            console.log(label, "readable, Liquid NAV (18 dp)", nav);
        } catch (bytes memory err) {
            console.log(label, "getLiquidNavUsd REVERTED, error data:");
            console.logBytes(err);
        }
    }

    /// @dev What a vault's NAV read does when it holds one of the three placeholders. The holding is simulated
    ///      by mocking that token's balanceOf for the vault; nothing else is mocked.
    function _day1NavChecks(DeployYuzu98V50.DeployedContracts memory d) internal {
        address vault = d.deployedVaults[1];
        console.log("NAV READS for vault #0001 (the read every Tier-1 swap starts with):");
        _navD1(d, vault, "  as it is:");
        // CHANGE 2026-11-27: the wAMZNx placeholder check is gone; the three Quotrons placeholders left the Day-0
        // registry (Tier B). An unregistered token in a vault is not read by the lens at all.
    }
}

interface IFeedViewD1 {
    function description() external view returns (string memory);
    function decimals() external view returns (uint8);
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80);
}

interface IV3PoolD1 {
    function increaseObservationCardinalityNext(uint16 observationCardinalityNext) external;
}

interface IYuzuAccountD1 {
    function executeTier1Swap(address tokenIn, address tokenOut, uint256 amountIn, bytes[] calldata pythUpdateData)
        external
        payable;
}
