// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script} from "forge-std/Script.sol";
// CHANGE (bankr 2026-11-19): IPoolManager and V4StateLib added for run()'s check that the v4 pools exist.
import {PoolKey, IPoolManager, V4StateLib} from "../src/interfaces/IYuzuV4Interfaces.sol";
import {YuzuToken} from "../src/YuzuToken.sol";
import {YuzuRegistry} from "../src/YuzuRegistry.sol";
import {YuzuNavLens} from "../src/YuzuNavLens.sol";
import {YuzuPriceArchive} from "../src/YuzuPriceArchive.sol";
import {YuzuRelativeStrengthAdapter} from "../src/adapters/YuzuRelativeStrengthAdapter.sol";
import {YuzuRenderer} from "../src/YuzuRenderer.sol";
import {Yuzu98v2} from "../src/Yuzu98v2.sol";
import {YuzuPoolHook} from "../src/YuzuPoolHook.sol";
import {YuzuSocketBay} from "../src/YuzuSocketBay.sol";
import {YuzuDistributor} from "../src/YuzuDistributor.sol";
import {YuzuTreasury} from "../src/YuzuTreasury.sol";
import {YuzuCartridge} from "../src/YuzuCartridge.sol";
import {YuzuAccountCompanion} from "../src/YuzuAccountCompanion.sol";
import {YuzuSeeder} from "../src/YuzuSeeder.sol";
import {YuzuAccount} from "../src/YuzuAccount.sol";
// CHANGE (founder 2026-11-18 17:48Z): imported for its V4Hop struct, so the registry paths are encoded with the
// same type the adapter decodes.
import {YuzuSwapRouterAdapter} from "../src/adapters/YuzuSwapRouterAdapter.sol";
// ADDED (bankr 2026-11-22, founder request 16:17Z): the peripheral TWAP price adapter run() deploys for five xStocks.
import {YuzuV3TwapFeed, IUniswapV3PoolOracle} from "../src/adapters/YuzuV3TwapFeed.sol";

/// @dev CHANGE (founder 2026-11-18): added so step 15 can add the Pyth update fee to #0000's payment.
interface IPythUpdateFee {
    function getUpdateFee(bytes[] calldata updateData) external view returns (uint256);
}

/// @dev ADDED (bankr 2026-11-21): run() checks every wrapped xStock reports 18 decimals before registering it.
interface IXStockDecimals {
    function decimals() external view returns (uint8);
}

/// @dev ADDED (bankr 2026-11-22): run() checks that the Uniswap V3 pool of a V3-routed xStock exists.
interface IUniswapV3FactoryMinimal {
    function getPool(address tokenA, address tokenB, uint24 fee) external view returns (address pool);
}

/// @title DeployYuzu98V50 — Complete 17-Contract Deployment, CREATE2 Hook Mining (0x2880), Vault Registration & #0000 Pool Open
/// @dev Third version from argon, pasted by the founder 2026-11-18 02:34Z. Changes made when saving are marked
///      `FIX (bankr 2026-11-18)`. See DEPLOY_SCRIPT_NOTES.md in this folder.
contract DeployYuzu98V50 is Script {
    uint256 public constant SEEDER_SUPPLY_SHARE = 150_100_000e18;   // 15.01% (999 * 150k + 250k #0000 T5 RAM)
    uint256 public constant TREASURY_SUPPLY_SHARE = 849_900_000e18; // 84.99% (250M LP + 349.9M Farm + 50M R&D + 200M Team)
    uint160 public constant HOOK_ALL_FLAGS_MASK = 0x3FFF;           // Low 14 bits for Uniswap v4 hook permissions
    // beforeInitialize (1 << 13 = 0x2000) | beforeAddLiquidity (1 << 11 = 0x0800) | beforeSwap (1 << 7 = 0x0080) = 0x2880
    uint160 public constant DEFAULT_HOOK_PERMISSION_MASK = 0x2880;
    uint256 public constant VAULT_REGISTER_CHUNK = 250;
    // CHANGE (founder 2026-11-18 17:48Z): wSPYx routes go through the Quotrons v4 xStock/USDG pool. The first three
    // values repeat the constants in YuzuSwapRouterAdapter and must stay equal to them. The hook address is the
    // one argon supplied. Read on Ink (57073) through the public RPC on 2026-11-18 20:24Z: there is code at this
    // address, and the USDG / wSPYx pool with this fee flag, tick spacing and hook is initialized with liquidity
    // in the PoolManager. What the hook does on a swap was not read.
    uint24 public constant QUOTRON_DYNAMIC_FEE_FLAG = 0x800000;
    int24 public constant QUOTRON_TICK_SPACING = 60;
    address public constant QUOTRON_STOCK_HOOK = 0x8bb4516059F9149Bc3b89018Fc7537f1F14a30cc;
    uint24 public constant V3_WETH_USDG_FEE = 3000;
    // CHANGE (founder 2026-11-18): per-asset freshness windows. 24h for the crypto legs (WETH, kBTC, USDG),
    // 1h for wSPYx. The lens applies the window to both the Chainlink and the Pyth timestamp.
    uint32 public constant CRYPTO_MAX_AGE_SECONDS = 86_400;
    uint32 public constant XSTOCK_MAX_AGE_SECONDS = 3_600;
    uint256 public constant UNIT_ZERO_PRICE = 0.15 ether; // CHANGED 2026-12-12 (live website pricing)
    // CHANGE (founder 2026-11-19 20:23Z): run() now registers the all-v4 routes. These are the key values shared
    // by the three Ink v4 pools the crypto legs use (kBTC/WETH, WETH/USDC, USDG/USDC), read from the Ink
    // PoolManager's Initialize logs on 2026-11-19; each key hashes to its pool id (checked in
    // test/YuzuInkForkDeployV4.t.sol). run() takes INK_V4_FEE, INK_V4_TICK_SPACING and INK_V4_HOOK from the
    // environment when they are set. What this hook does on a swap has not been read.
    uint24 public constant INK_V4_FEE = 0x800000;
    int24 public constant INK_V4_TICK_SPACING = 1;
    address public constant INK_V4_HOOK = 0xe449E013004DB4a5681E9622ca10c5Ba0eA610cc;
    // ADDED (bankr 2026-11-22, founder request 2026-11-21 14:14Z).
    // The Uniswap V3 factory Ink's Universal Router (0x661E...F08d) swaps through. Overridable with V3_FACTORY.
    address public constant INK_V3_FACTORY = 0x640887A9ba3A9C53Ed27D0F7e8246A4F933f3424;
    // Chainlink "wNVDAx-USD (Calculated)" on Ink, from Chainlink's reference data directory for Ink, read
    // 2026-11-22. It prices the wrapped token. Overridable with NVDA_CL_FEED.
    address public constant INK_WNVDAX_CL_FEED = 0x2328B6602e93d07f69099a8b120846409B9D3047;
    // ADDED (bankr 2026-11-22, founder request 16:17Z): Day-1 xStock venue and TWAP feed settings. The seven
    // liquid xStocks trade in Uniswap V3 USDG pools at the 0.05% tier; a YuzuV3TwapFeed averages its pool over
    // 30 minutes and accepts a USDG/USD price up to 24 hours old.
    uint24 public constant INK_XSTOCK_V3_FEE = 500;
    uint32 public constant TWAP_WINDOW_SECONDS = 1_800;
    uint32 public constant TWAP_QUOTE_MAX_AGE_SECONDS = 86_400;

    error ZeroCriticalAddress();
    error HookSaltNotFound();
    error HookCreate2AddressMismatch(address actual, address predicted);
    error InsufficientEthForUnitZero(uint256 available, uint256 required);
    error PoolNotOpenedAfterUnitZero();
    error NoSwapRouterConfigured();
    error V4PoolNotInitialized(address tokenA, address tokenB);
    error XStockListInvalid();
    error V3PoolNotFound(address tokenA, address tokenB, uint24 fee);
    error TwapFeedAssetInvalid(address asset);

    struct DeployParams {
        address create2Deployer;        // CREATE2_FACTORY (0x4e59...956C) on broadcast; address(this) on direct test call
        address multisig;
        address teamRecipient;
        address founderRecipient;
        address initialGuardian;
        address recoveryAddress;
        address poolManager;
        address pyth;
        address weth;
        address kbtc;
        address usdg;
        address wspyx;
        uint160 hookPermissionMask;     // Defaults to 0x2880 (beforeInitialize | beforeAddLiquidity | beforeSwap)
        uint256 initialVaultBatchCount; // Defaults to 1000 (full fleet) on run()
        // CHANGE (founder 2026-11-18): the EIP-1167 clone flag is removed. Every vault is a full standalone
        // YuzuAccount, so there is no delegatecall anywhere in the stack.
        YuzuRegistry.InitialAssetInput[] initialAssets;
        YuzuRegistry.InitialRouteInput[] initialRoutes;
        bytes[] pythUpdateData;
        // FIX (bankr 2026-11-18): added. The account that sends the transactions: the broadcasting key's address
        // on run(), or address(0) for this contract when a test calls deployAndWireAll17 directly. It receives
        // the 1B $YUZU mint (it is the account that then transfers it) and pays the 0.15 ETH for #0000.
        address txSender;
        // CHANGE (founder 2026-11-18 20:18Z): swap router selection. swapRouter is an already deployed
        // YuzuSwapRouterAdapter to register on the routes. If it is address(0), deployAndWireAll17 first deploys
        // a new YuzuSwapRouterAdapter(poolManager, v3SwapRouter) and registers that one; v3SwapRouter (the
        // chain's Uniswap Universal Router, called with execute(bytes,bytes[]); changed 2026-11-19, it was SwapRouter02) is then required. v3SwapRouter is ignored when
        // swapRouter is supplied.
        address swapRouter;
        address v3SwapRouter;
        // ADDED (bankr 2026-11-22, founder request 16:17Z): TWAP feeds to deploy before the registry. Each one's
        // address is written into the matching initialAssets entry as its chainlinkFeed. Empty = none.
        TwapFeedSpec[] twapFeeds;
    }

    /// @dev ADDED (bankr 2026-11-22, founder request 16:17Z): constructor arguments of one YuzuV3TwapFeed.
    struct TwapFeedSpec {
        address asset;        // the priced asset = the pool's base token (a wrapped xStock)
        address pool;         // Uniswap V3 pool of asset / quoteToken
        address quoteToken;   // USDG
        address quoteUsdFeed; // Chainlink-style USD feed of quoteToken
        uint32 twapWindow;
        uint32 quoteMaxAge;
    }

    struct V4PoolSpec {
        uint24 fee;
        int24 tickSpacing;
        address hooks;
    }

    /// @dev ADDED (bankr 2026-11-21, founder request): one wrapped xStock for the registry.
    ///      CHANGE (bankr 2026-11-22, founder request 2026-11-21 14:14Z): the oracle and the venue are now set
    ///      per xStock, so one list can mix Chainlink-only and Pyth-only assets, and Quotrons v4 and V3 pools.
    struct XStockInput {
        address token;         // ERC-4626 wrapped xStock (18 decimals), traded against USDG
        bytes32 pythFeedId;    // Pyth Equity.US.<TICKER>/USD id of the underlying stock; bytes32(0) = Chainlink-only
        address chainlinkFeed; // Chainlink feed; address(0) = Pyth-only
        // true: the feed prices the UNDERLYING stock, so the lens multiplies it by convertToAssets (Pyth ids).
        // false: the feed already prices the WRAPPED token (Ink's Chainlink "wSPYx-USD (Calculated)" and
        // "wNVDAx-USD (Calculated)" feeds); multiplying again would count the wrapper ratio twice.
        bool isWrapper;
        uint24 v3Fee;          // 0 = Quotrons v4 USDG pool; otherwise the fee tier of a Uniswap V3 USDG pool
        // ADDED (bankr 2026-11-22, founder request 16:17Z). true: priced by a YuzuV3TwapFeed over its own V3 USDG
        // pool, deployed by deployAndWireAll17. Then pythFeedId and chainlinkFeed must be zero, isWrapper false
        // and v3Fee non-zero.
        bool twapFeed;
    }

    /// @dev ADDED (bankr 2026-11-21, founder request): inputs of the registry builder (13 assets / 44 routes with the 10 Day-1 xStocks).
    ///      xStocks[0] must be the Seeder's NON_US_XSTOCK seed token (wSPYx).
    struct V4RegistryParams {
        address weth;
        address kbtc;
        address usdc;
        address usdg;
        address ethClFeed;
        address btcClFeed;
        address usdgClFeed;
        bytes32 ethPythId;
        bytes32 btcPythId;
        bytes32 usdgPythId;
        address swapRouter;
        V4PoolSpec wethKbtcPool;
        V4PoolSpec wethUsdcPool;
        V4PoolSpec usdcUsdgPool;
        XStockInput[] xStocks;
    }

    struct DeployedContracts {
        YuzuToken yuzuToken;
        YuzuRegistry registry;
        YuzuNavLens lens;
        YuzuPriceArchive archive;
        YuzuRelativeStrengthAdapter rsAdapter;
        Yuzu98v2 mainframe;
        YuzuSocketBay socketBay;
        YuzuRenderer renderer;
        YuzuTreasury treasury;
        YuzuPoolHook hook;
        YuzuDistributor distributor;
        YuzuCartridge cartridge;
        YuzuAccountCompanion companion;
        YuzuSeeder seeder;
        address[] deployedVaults;
        // CHANGE (founder 2026-11-18 20:18Z): the adapter this run deployed, or address(0) when
        // DeployParams.swapRouter was supplied.
        YuzuSwapRouterAdapter swapRouterAdapter;
        // ADDED (bankr 2026-11-22): the YuzuV3TwapFeed contracts this run deployed, in DeployParams.twapFeeds order.
        address[] twapFeeds;
    }

    /// @notice Computes the opening sqrtPriceX96 for 1 WETH = 6,666,666.67 $YUZU (0.0225 WETH : 150,000 $YUZU, which is
    ///         150 ETH for the 1,000,000,000 supply), based on whether $YUZU sorts below WETH (currency0) or above
    ///         WETH (currency1). CHANGED 2026-12-12 (live website pricing): back to 6,666,666.67 (0.0225 WETH : 150,000); Option B had 5,000,000.
    ///         sqrt(150,000 / 0.0225) = sqrt(6,666,666.67) = 2581.98889747161... = 2,581,988,897,472 / 1,000,000,000.
    /// @dev ADDED 2026-11-27: seconds between the first public commissioning and the Eco Farm opening.
    ///      Optional env ECO_FARM_COUNTDOWN_SECONDS, default 7 days; YuzuDistributor accepts 7 to 14 days.
    function _ecoFarmCountdown() internal view returns (uint256) {
        return vm.envOr("ECO_FARM_COUNTDOWN_SECONDS", uint256(7 days));
    }

    function computeOpeningSqrtPriceX96(address yuzuTokenAddr, address wethAddr) public pure returns (uint160) {
        if (yuzuTokenAddr < wethAddr) {
            // currency0 = $YUZU, currency1 = WETH -> price = WETH / $YUZU = 0.0225 / 150,000
            return uint160((uint256(1_000_000_000) << 96) / 2_581_988_897_472);
        } else {
            // currency0 = WETH, currency1 = $YUZU -> price = $YUZU / WETH = 150,000 / 0.0225
            return uint160((uint256(2_581_988_897_472) << 96) / 1_000_000_000);
        }
    }

    /// @notice Mines a CREATE2 salt so `new YuzuPoolHook{salt: salt}(...)` deploys at an address whose low 14 bits
    ///         equal `desiredFlagMask`.
    function mineHookSalt(
        address create2Deployer,
        uint160 desiredFlagMask,
        bytes memory creationCodeWithArgs
    ) public pure returns (bytes32 salt, address predictedHook) {
        bytes32 initCodeHash = keccak256(creationCodeWithArgs);
        for (uint256 i = 0; i < 500_000; i++) {
            salt = bytes32(i);
            predictedHook = address(
                uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), create2Deployer, salt, initCodeHash))))
            );
            if ((uint160(predictedHook) & HOOK_ALL_FLAGS_MASK) == desiredFlagMask) {
                return (salt, predictedHook);
            }
        }
        revert HookSaltNotFound();
    }

    /// @notice Builds the standard 4 initial priced assets (WETH, kBTC, USDG, wSPYx) and 8 routes.
    /// @dev FIX (bankr 2026-11-18): the paste filled flat struct fields that do not exist (decimals, isCrypto,
    ///      isErc4626XStock, maxAgeSeconds, maxDivergenceBps on the asset; router, routerType, path on the route),
    ///      so it did not compile. The registry takes InitialAssetInput{asset, config} and
    ///      InitialRouteInput{tokenIn, tokenOut, route}. Values are mapped one to one: isCrypto -> isCryptoLeg,
    ///      isErc4626XStock -> isWrapper, maxAgeSeconds -> maxAge. maxDivergenceBps is dropped: the registry has
    ///      no such field and the lens uses a fixed 150 bps.
    function buildDefaultRegistryInputs(
        address weth,
        address kbtc,
        address usdg,
        address wspyx,
        address ethClFeed,
        address btcClFeed,
        address usdgClFeed,
        address spyClFeed,
        bytes32 ethPythId,
        bytes32 btcPythId,
        bytes32 usdgPythId,
        bytes32 spyPythId,
        address swapRouter
    )
        public
        pure
        returns (
            YuzuRegistry.InitialAssetInput[] memory assets,
            YuzuRegistry.InitialRouteInput[] memory routes
        )
    {
        assets = new YuzuRegistry.InitialAssetInput[](4);
        assets[0] = _assetInput(weth,  true,  false, 18, CRYPTO_MAX_AGE_SECONDS, ethClFeed,  ethPythId);
        assets[1] = _assetInput(kbtc,  true,  false, 8,  CRYPTO_MAX_AGE_SECONDS, btcClFeed,  btcPythId);
        assets[2] = _assetInput(usdg,  true,  false, 6,  CRYPTO_MAX_AGE_SECONDS, usdgClFeed, usdgPythId);
        // CHANGE (founder 2026-11-18): wSPYx is flagged as an ERC-4626 wrapper, so the lens multiplies the SPY
        // feed by wSPYx.convertToAssets(1 share). The token at WSPYX_TOKEN must implement convertToAssets.
        assets[3] = _assetInput(wspyx, false, true,  18, XSTOCK_MAX_AGE_SECONDS, spyClFeed,  spyPythId);

        routes = new YuzuRegistry.InitialRouteInput[](8);
        routes[0] = _routeInput(weth,  kbtc,  swapRouter);
        routes[1] = _routeInput(weth,  usdg,  swapRouter);
        // CHANGE (founder 2026-11-18 17:48Z): the four wSPYx routes carry a path for YuzuSwapRouterAdapter instead
        // of an empty one (an empty path is a V3 swap at fee 3000, and wSPYx trades in the Quotrons v4 pool).
        //   USDG <-> wSPYx: one 160-byte V4Hop on the Quotrons v4 pool.
        //   WETH <-> wSPYx: a two-hop V4Hop[] (WETH <-> USDG on V3 at fee 3000, USDG <-> wSPYx on Quotrons v4).
        // The router on these routes must therefore be a YuzuSwapRouterAdapter. Call this with swapRouter =
        // address(0) to have deployAndWireAll17 point the routes at the adapter it deploys (DeployParams.swapRouter).
        routes[2] = _routeInputWithPath(weth,  wspyx, swapRouter, _twoHopPath(weth, usdg, wspyx, true));
        routes[3] = _routeInputWithPath(usdg,  wspyx, swapRouter, _quotronHopPath(usdg, wspyx));
        routes[4] = _routeInputWithPath(wspyx, usdg,  swapRouter, _quotronHopPath(wspyx, usdg));
        routes[5] = _routeInputWithPath(wspyx, weth,  swapRouter, _twoHopPath(wspyx, usdg, weth, false));
        routes[6] = _routeInput(usdg,  weth,  swapRouter);
        // CHANGE (founder 2026-11-18): 8th route. Salvage routing and fee/salvage conversion look up
        // asset -> WETH, and kBTC is in every US_BASKET seed.
        routes[7] = _routeInput(kbtc,  weth,  swapRouter);
    }

    /// @notice CHANGED (bankr 2026-11-22, founder requests 16:17Z and 17:26Z). The nine Day-1 wrapped xStocks on
    ///         Ink (57073) other than wSPYx. run() registers wSPYx first, then these, so 10 xStocks in all.
    ///         CHANGED (bankr 2026-11-23, founder request): wPLTRx added as a sixth TWAP stock at index [6], so
    ///         this list is now ten long, 11 xStocks in all: 14 priced assets and 48 routes. The three
    ///         placeholders moved to [7..9].
    /// @dev Replaces inkDayZeroXStocks() (the 10-asset / 32-route list of 2026-11-22 13:45Z).
    ///      [0] wNVDAx: Uniswap V3 0.05% USDG pool, Chainlink-only on Ink's "wNVDAx-USD (Calculated)" feed. That
    ///          feed prices the wrapped token, so isWrapper is false.
    ///      [1..5] wAAPLx, wTSLAx, wMSTRx, wNFLXx, wSPCXx: Uniswap V3 0.05% USDG pool, priced by a YuzuV3TwapFeed
    ///          that deployAndWireAll17 deploys over that same pool (30-minute window, USDG/USD from
    ///          USDG_CL_FEED). No Chainlink feed, no Pyth id, isWrapper false. The oracle of these five is the
    ///          pool's own average price, not an outside price (header of src/adapters/YuzuV3TwapFeed.sol).
    ///      [6] wPLTRx (ADDED 2026-11-23): same as [1..5], Uniswap V3 0.05% USDG pool
    ///          0xe5D0EB7705889631adCB2550db0f8447D5cb6506, priced by its own YuzuV3TwapFeed.
    ///      [7..9] wAMZNx, wGOOGLx, wMCDx: placeholders. Registered on their Quotrons v4 USDG pools with the
    ///          Hermes Equity.US.<TICKER>/USD Pyth id and isWrapper true. Those pools had no usable liquidity
    ///          and Pyth had never posted those feeds on Ink when read (2026-11-21), so these three cannot be
    ///          priced or traded until both change.
    ///      The Pyth ids of the five TWAP stocks are no longer in the script; they are listed in
    ///      script/QUOTRONS_9_XSTOCKS_2026-11-21.md.
    function inkDayOneXStocks() public pure returns (XStockInput[] memory xs) {
        // CHANGE (founder 2026-11-27, pre-audit freeze step 1): Day-0 Tier A only. Pools under the Tier A floor
        // (>= $15,000 on the thinner side of the pool, cardinality >= 600, read on Ink block 62,317,681) moved to
        // Tier B (post-launch, $0 NAV, YuzuCartridge queue): wMSTRx (~$1,939 USDG side), wNFLXx (~$7,976 USDG
        // side), and the three Quotrons v4 placeholders wAMZNx / wGOOGLx / wMCDx (liquidity 1000 units). wNVDAx
        // stays (Chainlink core, founder decision 2026-11-22) although its USDG side is ~$3,058. Details:
        // reports/pool-tier-report.md. Re-adding any of them goes through the registry's 48h timelock.
        xs = new XStockInput[](5);
        xs[0] = XStockInput({
            token: 0xa8ddb5Cd96b5222AFe198316E9A57CAA642850D5, // wNVDAx
            pythFeedId: bytes32(0),
            chainlinkFeed: INK_WNVDAX_CL_FEED,
            isWrapper: false,
            v3Fee: INK_XSTOCK_V3_FEE,
            twapFeed: false
        });
        xs[1] = _twapStock(0x943BF64D566c32A2Bcd41AC92FB63C111cC9De8f); // wAAPLx
        xs[2] = _twapStock(0xc3FdBe3A68EE5dE461D30415a8165cf9Aefe1171); // wTSLAx
        xs[3] = _twapStock(0x8e2eeD8b8B5E13Ea7BF38e50d7821d2C57309072); // wSPCXx
        xs[4] = _twapStock(0x4A2df09536F62341C9f946427D16414C04e21342); // wPLTRx
    }

    /// @dev ADDED (bankr 2026-11-22): an xStock on its Uniswap V3 0.05% USDG pool, priced by a YuzuV3TwapFeed.
    function _twapStock(address token) internal pure returns (XStockInput memory) {
        return XStockInput({
            token: token,
            pythFeedId: bytes32(0),
            chainlinkFeed: address(0),
            isWrapper: false,
            v3Fee: INK_XSTOCK_V3_FEE,
            twapFeed: true
        });
    }

    /// @dev ADDED (bankr 2026-11-22): an xStock on its Quotrons v4 USDG pool, Pyth-only, wrapper-priced.
    function _quotronPythStock(address token, bytes32 pythId) internal pure returns (XStockInput memory) {
        return XStockInput({
            token: token,
            pythFeedId: pythId,
            chainlinkFeed: address(0),
            isWrapper: true,
            v3Fee: 0,
            twapFeed: false
        });
    }

    /// @notice ADDED (bankr 2026-11-21), CHANGED (bankr 2026-11-22, founder request 2026-11-21 14:14Z). Builds
    ///         the Day-0 registry for Ink: 3 + n priced assets (WETH, kBTC, USDG, then the n wrapped xStocks) and
    ///         4 + 4n routes. With the 10 Day-1 xStocks (2026-11-22 16:17Z) that is 13 assets and 44 routes:
    ///         - 4 crypto routes: WETH <-> kBTC (1 hop), WETH <-> USDC <-> USDG (2 hops), all Ink v4
    ///         - per xStock: USDG <-> xStock (1 hop) and WETH <-> USDC <-> USDG <-> xStock (3 hops). The xStock
    ///           hop is the Quotrons v4 pool, or the Uniswap V3 pool at v3Fee when v3Fee is not 0.
    ///         Every xStock is registered isCryptoLeg false, 18 decimals, maxAge 3600, with the oracle fields and
    ///         isWrapper flag of its XStockInput. At least one of chainlinkFeed / pythFeedId must be set.
    /// @dev Layout. assets: [0] WETH, [1] kBTC, [2] USDG, [3 + i] xStocks[i]. routes: [0] WETH->kBTC,
    ///      [1] WETH->USDG, [2..5] xStocks[0] (WETH->x, USDG->x, x->USDG, x->WETH), [6] USDG->WETH,
    ///      [7] kBTC->WETH, then four per further xStock in the same order from index 8. Indexes 0 to 7 are the
    ///      same routes as the legacy 4-asset builder below.
    function buildV4RegistryInputs(V4RegistryParams memory q)
        public
        pure
        returns (
            YuzuRegistry.InitialAssetInput[] memory assets,
            YuzuRegistry.InitialRouteInput[] memory routes
        )
    {
        uint256 n = q.xStocks.length;
        if (n == 0) revert XStockListInvalid();

        assets = new YuzuRegistry.InitialAssetInput[](3 + n);
        assets[0] = _assetInput(q.weth, true, false, 18, CRYPTO_MAX_AGE_SECONDS, q.ethClFeed, q.ethPythId);
        assets[1] = _assetInput(q.kbtc, true, false, 8, CRYPTO_MAX_AGE_SECONDS, q.btcClFeed, q.btcPythId);
        assets[2] = _assetInput(q.usdg, true, false, 6, CRYPTO_MAX_AGE_SECONDS, q.usdgClFeed, q.usdgPythId);

        routes = new YuzuRegistry.InitialRouteInput[](4 + 4 * n);
        routes[0] = _routeInputWithPath(q.weth, q.kbtc, q.swapRouter, _v4SinglePath(q.weth, q.kbtc, q.wethKbtcPool));
        routes[7] = _routeInputWithPath(q.kbtc, q.weth, q.swapRouter, _v4SinglePath(q.kbtc, q.weth, q.wethKbtcPool));
        routes[1] = _routeInputWithPath(
            q.weth, q.usdg, q.swapRouter, _v4TwoHopPath(q.weth, q.usdc, q.usdg, q.wethUsdcPool, q.usdcUsdgPool)
        );
        routes[6] = _routeInputWithPath(
            q.usdg, q.weth, q.swapRouter, _v4TwoHopPath(q.usdg, q.usdc, q.weth, q.usdcUsdgPool, q.wethUsdcPool)
        );

        for (uint256 i = 0; i < n; i++) {
            XStockInput memory x = q.xStocks[i];
            // CHANGE (bankr 2026-11-22): a twapFeed xStock carries no oracle here; its feed is deployed later.
            if (
                x.token == address(0)
                    || (x.pythFeedId == bytes32(0) && x.chainlinkFeed == address(0) && !x.twapFeed)
                    || (x.twapFeed
                        && (x.pythFeedId != bytes32(0) || x.chainlinkFeed != address(0) || x.isWrapper || x.v3Fee == 0))
            ) {
                revert XStockListInvalid();
            }
            for (uint256 j = 0; j < i; j++) {
                if (q.xStocks[j].token == x.token) revert XStockListInvalid();
            }
            assets[3 + i] = _assetInput(
                x.token, false, x.isWrapper, 18, XSTOCK_MAX_AGE_SECONDS, x.chainlinkFeed, x.pythFeedId
            );

            uint256 base = i == 0 ? 2 : 4 + 4 * i;
            routes[base] = _routeInputWithPath(q.weth, x.token, q.swapRouter, _xStockBuyPath(q, x));
            routes[base + 1] = _routeInputWithPath(
                q.usdg, x.token, q.swapRouter, abi.encode(_xStockHop(q.usdg, x.token, x.v3Fee))
            );
            routes[base + 2] = _routeInputWithPath(
                x.token, q.usdg, q.swapRouter, abi.encode(_xStockHop(x.token, q.usdg, x.v3Fee))
            );
            routes[base + 3] = _routeInputWithPath(x.token, q.weth, q.swapRouter, _xStockSellPath(q, x));
        }
    }

    /// @dev ADDED (bankr 2026-11-22): the USDG <-> xStock hop. v3Fee 0 is the Quotrons v4 pool. Otherwise a hop
    ///      with tickSpacing 0 and hooks 0, which the adapter sends to the V3 router at that fee tier.
    function _xStockHop(address tokenIn, address tokenOut, uint24 v3Fee)
        internal
        pure
        returns (YuzuSwapRouterAdapter.V4Hop memory)
    {
        if (v3Fee == 0) return _quotronHop(tokenIn, tokenOut);
        return YuzuSwapRouterAdapter.V4Hop({
            tokenIn: tokenIn,
            tokenOut: tokenOut,
            fee: v3Fee,
            tickSpacing: 0,
            hooks: address(0)
        });
    }

    /// @dev ADDED (bankr 2026-11-22): WETH -> USDC -> USDG (Ink v4) -> xStock (Quotrons v4 or V3), 3 hops.
    function _xStockBuyPath(V4RegistryParams memory q, XStockInput memory x) internal pure returns (bytes memory) {
        YuzuSwapRouterAdapter.V4Hop[] memory hops = new YuzuSwapRouterAdapter.V4Hop[](3);
        hops[0] = YuzuSwapRouterAdapter.V4Hop(
            q.weth, q.usdc, q.wethUsdcPool.fee, q.wethUsdcPool.tickSpacing, q.wethUsdcPool.hooks
        );
        hops[1] = YuzuSwapRouterAdapter.V4Hop(
            q.usdc, q.usdg, q.usdcUsdgPool.fee, q.usdcUsdgPool.tickSpacing, q.usdcUsdgPool.hooks
        );
        hops[2] = _xStockHop(q.usdg, x.token, x.v3Fee);
        return abi.encode(hops);
    }

    /// @dev ADDED (bankr 2026-11-22): xStock -> USDG (Quotrons v4 or V3) -> USDC -> WETH (Ink v4), 3 hops.
    function _xStockSellPath(V4RegistryParams memory q, XStockInput memory x) internal pure returns (bytes memory) {
        YuzuSwapRouterAdapter.V4Hop[] memory hops = new YuzuSwapRouterAdapter.V4Hop[](3);
        hops[0] = _xStockHop(x.token, q.usdg, x.v3Fee);
        hops[1] = YuzuSwapRouterAdapter.V4Hop(
            q.usdg, q.usdc, q.usdcUsdgPool.fee, q.usdcUsdgPool.tickSpacing, q.usdcUsdgPool.hooks
        );
        hops[2] = YuzuSwapRouterAdapter.V4Hop(
            q.usdc, q.weth, q.wethUsdcPool.fee, q.wethUsdcPool.tickSpacing, q.wethUsdcPool.hooks
        );
        return abi.encode(hops);
    }

    /// @dev LEGACY (bankr 2026-11-21): the 4-asset / 8-route builder. run() no longer calls it; it is kept
    ///      unchanged because the existing fork tests call it with these 17 arguments.
    /// @notice Builds the 4 initial priced assets and 8 all-v4 routes for Ink Mainnet (57073):
    ///         - WETH <-> kBTC : 1-hop Ink v4 pool (0x5697efeb...)
    ///         - WETH <-> USDG : 2-hop Ink v4 route WETH <-> USDC (0xa440c7fd...) <-> USDG (0xf58608d5...)
    ///         - USDG <-> wSPYx: 1-hop Quotrons v4 pool (0x84b421dc...)
    ///         - WETH <-> wSPYx: 3-hop pure Ink v4 route WETH <-> USDC <-> USDG <-> wSPYx
    function buildV4RegistryInputs(
        address weth,
        address kbtc,
        address usdc,
        address usdg,
        address wspyx,
        address ethClFeed,
        address btcClFeed,
        address usdgClFeed,
        address spyClFeed,
        bytes32 ethPythId,
        bytes32 btcPythId,
        bytes32 usdgPythId,
        bytes32 spyPythId,
        address swapRouter,
        V4PoolSpec memory wethKbtcPool,
        V4PoolSpec memory wethUsdcPool,
        V4PoolSpec memory usdcUsdgPool
    )
        public
        pure
        returns (
            YuzuRegistry.InitialAssetInput[] memory assets,
            YuzuRegistry.InitialRouteInput[] memory routes
        )
    {
        assets = new YuzuRegistry.InitialAssetInput[](4);
        assets[0] = _assetInput(weth,  true,  false, 18, CRYPTO_MAX_AGE_SECONDS, ethClFeed,  ethPythId);
        assets[1] = _assetInput(kbtc,  true,  false, 8,  CRYPTO_MAX_AGE_SECONDS, btcClFeed,  btcPythId);
        assets[2] = _assetInput(usdg,  true,  false, 6,  CRYPTO_MAX_AGE_SECONDS, usdgClFeed, usdgPythId);
        assets[3] = _assetInput(wspyx, false, true,  18, XSTOCK_MAX_AGE_SECONDS, spyClFeed,  spyPythId);

        routes = new YuzuRegistry.InitialRouteInput[](8);
        // 0 & 7: WETH <-> kBTC (1-hop v4)
        routes[0] = _routeInputWithPath(weth, kbtc, swapRouter, _v4SinglePath(weth, kbtc, wethKbtcPool));
        routes[7] = _routeInputWithPath(kbtc, weth, swapRouter, _v4SinglePath(kbtc, weth, wethKbtcPool));

        // 1 & 6: WETH <-> USDG (2-hop v4 via USDC)
        routes[1] = _routeInputWithPath(
            weth, usdg, swapRouter, _v4TwoHopPath(weth, usdc, usdg, wethUsdcPool, usdcUsdgPool)
        );
        routes[6] = _routeInputWithPath(
            usdg, weth, swapRouter, _v4TwoHopPath(usdg, usdc, weth, usdcUsdgPool, wethUsdcPool)
        );

        // 3 & 4: USDG <-> wSPYx (1-hop Quotrons v4)
        routes[3] = _routeInputWithPath(usdg,  wspyx, swapRouter, _quotronHopPath(usdg, wspyx));
        routes[4] = _routeInputWithPath(wspyx, usdg,  swapRouter, _quotronHopPath(wspyx, usdg));

        // 2 & 5: WETH <-> wSPYx (3-hop pure v4: WETH <-> USDC <-> USDG <-> wSPYx)
        routes[2] = _routeInputWithPath(
            weth, wspyx, swapRouter, _v4ThreeHopBuyXStock(weth, usdc, usdg, wspyx, wethUsdcPool, usdcUsdgPool)
        );
        routes[5] = _routeInputWithPath(
            wspyx, weth, swapRouter, _v4ThreeHopSellXStock(wspyx, usdg, usdc, weth, usdcUsdgPool, wethUsdcPool)
        );
    }

    function _v4SinglePath(address tokenIn, address tokenOut, V4PoolSpec memory p)
        internal
        pure
        returns (bytes memory)
    {
        return abi.encode(
            YuzuSwapRouterAdapter.V4Hop({
                tokenIn: tokenIn,
                tokenOut: tokenOut,
                fee: p.fee,
                tickSpacing: p.tickSpacing,
                hooks: p.hooks
            })
        );
    }

    function _v4TwoHopPath(
        address a,
        address b,
        address c,
        V4PoolSpec memory ab,
        V4PoolSpec memory bc
    ) internal pure returns (bytes memory) {
        YuzuSwapRouterAdapter.V4Hop[] memory hops = new YuzuSwapRouterAdapter.V4Hop[](2);
        hops[0] = YuzuSwapRouterAdapter.V4Hop(a, b, ab.fee, ab.tickSpacing, ab.hooks);
        hops[1] = YuzuSwapRouterAdapter.V4Hop(b, c, bc.fee, bc.tickSpacing, bc.hooks);
        return abi.encode(hops);
    }

    function _v4ThreeHopBuyXStock(
        address weth,
        address usdc,
        address usdg,
        address xStock,
        V4PoolSpec memory wethUsdc,
        V4PoolSpec memory usdcUsdg
    ) internal pure returns (bytes memory) {
        YuzuSwapRouterAdapter.V4Hop[] memory hops = new YuzuSwapRouterAdapter.V4Hop[](3);
        hops[0] = YuzuSwapRouterAdapter.V4Hop(weth, usdc, wethUsdc.fee, wethUsdc.tickSpacing, wethUsdc.hooks);
        hops[1] = YuzuSwapRouterAdapter.V4Hop(usdc, usdg, usdcUsdg.fee, usdcUsdg.tickSpacing, usdcUsdg.hooks);
        hops[2] = _quotronHop(usdg, xStock);
        return abi.encode(hops);
    }

    function _v4ThreeHopSellXStock(
        address xStock,
        address usdg,
        address usdc,
        address weth,
        V4PoolSpec memory usdcUsdg,
        V4PoolSpec memory wethUsdc
    ) internal pure returns (bytes memory) {
        YuzuSwapRouterAdapter.V4Hop[] memory hops = new YuzuSwapRouterAdapter.V4Hop[](3);
        hops[0] = _quotronHop(xStock, usdg);
        hops[1] = YuzuSwapRouterAdapter.V4Hop(usdg, usdc, usdcUsdg.fee, usdcUsdg.tickSpacing, usdcUsdg.hooks);
        hops[2] = YuzuSwapRouterAdapter.V4Hop(usdc, weth, wethUsdc.fee, wethUsdc.tickSpacing, wethUsdc.hooks);
        return abi.encode(hops);
    }

    function _assetInput(
        address asset,
        bool isCryptoLeg,
        bool isWrapper,
        uint8 decimals_,
        uint32 maxAge_,
        address chainlinkFeed,
        bytes32 pythFeedId
    ) internal pure returns (YuzuRegistry.InitialAssetInput memory a) {
        a.asset = asset;
        a.config = YuzuRegistry.AssetConfig({
            isRegistered: true,
            isPaused: false,
            isWrapper: isWrapper,
            isCryptoLeg: isCryptoLeg,
            tokenDecimals: decimals_,
            maxAge: maxAge_,
            chainlinkFeed: chainlinkFeed,
            pythFeedId: pythFeedId
        });
    }

    function _routeInput(address tokenIn, address tokenOut, address swapRouter)
        internal
        pure
        returns (YuzuRegistry.InitialRouteInput memory r)
    {
        r.tokenIn = tokenIn;
        r.tokenOut = tokenOut;
        r.route = YuzuRegistry.Route({router: swapRouter, routerType: 1, path: "", isActive: true});
    }

    /// @dev CHANGE (founder 2026-11-18 17:48Z): a route with an encoded hop path. routerType 2 is the registry's
    ///      label for V4/Quotrons; no contract in src reads routerType, the adapter decides by path length.
    function _routeInputWithPath(address tokenIn, address tokenOut, address swapRouter, bytes memory path)
        internal
        pure
        returns (YuzuRegistry.InitialRouteInput memory r)
    {
        r.tokenIn = tokenIn;
        r.tokenOut = tokenOut;
        r.route = YuzuRegistry.Route({router: swapRouter, routerType: 2, path: path, isActive: true});
    }

    function _quotronHop(address tokenIn, address tokenOut)
        internal
        pure
        returns (YuzuSwapRouterAdapter.V4Hop memory)
    {
        return YuzuSwapRouterAdapter.V4Hop({
            tokenIn: tokenIn,
            tokenOut: tokenOut,
            fee: QUOTRON_DYNAMIC_FEE_FLAG,
            tickSpacing: QUOTRON_TICK_SPACING,
            hooks: QUOTRON_STOCK_HOOK
        });
    }

    /// @dev A hop with tickSpacing 0 and hooks 0 is what the adapter sends to the V3 router.
    function _v3Hop(address tokenIn, address tokenOut)
        internal
        pure
        returns (YuzuSwapRouterAdapter.V4Hop memory)
    {
        return YuzuSwapRouterAdapter.V4Hop({
            tokenIn: tokenIn,
            tokenOut: tokenOut,
            fee: V3_WETH_USDG_FEE,
            tickSpacing: 0,
            hooks: address(0)
        });
    }

    /// @dev One V4Hop, 160 bytes: the adapter's single-hop v4 branch.
    function _quotronHopPath(address tokenIn, address tokenOut) internal pure returns (bytes memory) {
        return abi.encode(_quotronHop(tokenIn, tokenOut));
    }

    /// @dev A V4Hop[] of two hops through `mid` (USDG), 384 bytes. v3First: V3 then Quotrons v4 (buying the
    ///      xStock); otherwise Quotrons v4 then V3 (selling it).
    function _twoHopPath(address tokenIn, address mid, address tokenOut, bool v3First)
        internal
        pure
        returns (bytes memory)
    {
        YuzuSwapRouterAdapter.V4Hop[] memory hops = new YuzuSwapRouterAdapter.V4Hop[](2);
        if (v3First) {
            hops[0] = _v3Hop(tokenIn, mid);
            hops[1] = _quotronHop(mid, tokenOut);
        } else {
            hops[0] = _quotronHop(tokenIn, mid);
            hops[1] = _v3Hop(mid, tokenOut);
        }
        return abi.encode(hops);
    }

    /// @dev ADDED (bankr 2026-11-19): reverts unless the v4 pool for this pair and key is initialized in the
    ///      PoolManager (sqrtPriceX96 != 0). It does not check that the pool holds any liquidity.
    function _requireV4Pool(address poolManager, address a, address b, V4PoolSpec memory s) internal view {
        (address c0, address c1) = a < b ? (a, b) : (b, a);
        bytes32 id = keccak256(
            abi.encode(PoolKey({currency0: c0, currency1: c1, fee: s.fee, tickSpacing: s.tickSpacing, hooks: s.hooks}))
        );
        (uint160 sqrtPriceX96,) = V4StateLib.getSlot0(IPoolManager(poolManager), id);
        if (sqrtPriceX96 == 0) revert V4PoolNotInitialized(a, b);
    }

    /// @dev ADDED (bankr 2026-11-19, founder 20:23Z): run()'s default registry inputs, the all-v4 routes, with
    ///      USDC_TOKEN as the middle token of the WETH <-> USDG hops and one key (INK_V4_FEE /
    ///      INK_V4_TICK_SPACING / INK_V4_HOOK, defaulting to the constants above) for the three crypto pools.
    ///      CHANGE (bankr 2026-11-21, founder request): registers the wrapped xStocks through
    ///      buildV4RegistryInputs(V4RegistryParams). CHANGE (bankr 2026-11-22, founder request 2026-11-21
    ///      14:14Z): 7 xStocks, so 10 priced assets and 32 routes. CHANGE (bankr 2026-11-22, founder request 16:17Z): 10 xStocks, so 13 priced assets and 44 routes, plus the TWAP feed specs. wSPYx (WSPYX_TOKEN) stays first and stays the
    ///      Seeder's seed token; it is back on SPY_CL_FEED. Reverts V4PoolNotInitialized / V3PoolNotFound if
    ///      any of the 10 pools the routes name does not exist, so a wrong address or key stops the run before
    ///      anything is deployed.
    function _v4InputsFromEnv(DeployParams memory p)
        internal
        view
        returns (
            YuzuRegistry.InitialAssetInput[] memory assets,
            YuzuRegistry.InitialRouteInput[] memory routes,
            TwapFeedSpec[] memory twapFeeds
        )
    {
        V4RegistryParams memory q;
        q.weth = p.weth;
        q.kbtc = p.kbtc;
        q.usdc = vm.envAddress("USDC_TOKEN");
        q.usdg = p.usdg;
        q.ethClFeed = vm.envAddress("ETH_CL_FEED");
        q.btcClFeed = vm.envAddress("BTC_CL_FEED");
        q.usdgClFeed = vm.envAddress("USDG_CL_FEED");
        q.ethPythId = vm.envBytes32("ETH_PYTH_ID");
        q.btcPythId = vm.envBytes32("BTC_PYTH_ID");
        q.usdgPythId = vm.envBytes32("USDG_PYTH_ID");
        q.swapRouter = p.swapRouter;
        V4PoolSpec memory spec = V4PoolSpec({
            fee: uint24(vm.envOr("INK_V4_FEE", uint256(INK_V4_FEE))),
            tickSpacing: int24(vm.envOr("INK_V4_TICK_SPACING", int256(INK_V4_TICK_SPACING))),
            hooks: vm.envOr("INK_V4_HOOK", INK_V4_HOOK)
        });
        q.wethKbtcPool = spec;
        q.wethUsdcPool = spec;
        q.usdcUsdgPool = spec;
        _requireV4Pool(p.poolManager, p.weth, p.kbtc, spec);
        _requireV4Pool(p.poolManager, p.weth, q.usdc, spec);
        _requireV4Pool(p.poolManager, p.usdg, q.usdc, spec);
        q.xStocks = _xStocksFromEnv(p);
        // CHANGE (bankr 2026-11-22, founder request 16:17Z): the TWAP feeds of the five TWAP-priced xStocks.
        twapFeeds = _twapFeedSpecs(q.xStocks, p.usdg, q.usdgClFeed, vm.envOr("V3_FACTORY", INK_V3_FACTORY));
        (assets, routes) = buildV4RegistryInputs(q);
    }

    /// @dev ADDED (bankr 2026-11-21), CHANGED (bankr 2026-11-22, founder requests 16:17Z and 17:26Z): the xStock
    ///      list run() registers: wSPYx, then inkDayOneXStocks(), 10 in all (13 priced assets, 44 routes).
    ///      Index 0 is wSPYx from WSPYX_TOKEN, routed through its Uniswap V3 0.05% USDG pool, on the Chainlink
    ///      feed SPY_CL_FEED (required). SPY_PYTH_ID is optional and defaults to bytes32(0), which is
    ///      Chainlink-only; if it is set to a non-zero id the lens needs both sources fresh. The feed is taken to
    ///      price the WRAPPED token, as Ink's "wSPYx-USD (Calculated)" feed does, so wSPYx is registered
    ///      isWrapper false. Set SPY_CL_FEED_PRICES_UNDERLYING=true only if SPY_CL_FEED is a plain SPY feed.
    ///      NVDA_CL_FEED replaces wNVDAx's built-in Chainlink feed when set.
    ///      Every token must report 18 decimals and have its USDG pool: the Uniswap V3 pool at its fee tier in
    ///      V3_FACTORY (default INK_V3_FACTORY), or an initialized Quotrons v4 pool in POOL_MANAGER. This checks
    ///      the pool exists, not that it holds liquidity.
    function _xStocksFromEnv(DeployParams memory p) internal view returns (XStockInput[] memory xs) {
        XStockInput[] memory rest = inkDayOneXStocks();
        rest[0].chainlinkFeed = vm.envOr("NVDA_CL_FEED", rest[0].chainlinkFeed);
        xs = new XStockInput[](rest.length + 1);
        xs[0] = XStockInput({
            token: p.wspyx,
            pythFeedId: vm.envOr("SPY_PYTH_ID", bytes32(0)),
            chainlinkFeed: vm.envAddress("SPY_CL_FEED"),
            isWrapper: vm.envOr("SPY_CL_FEED_PRICES_UNDERLYING", false),
            v3Fee: INK_XSTOCK_V3_FEE,
            twapFeed: false
        });
        if (xs[0].chainlinkFeed == address(0)) revert XStockListInvalid();
        for (uint256 i = 0; i < rest.length; i++) {
            xs[i + 1] = rest[i];
        }
        address v3Factory = vm.envOr("V3_FACTORY", INK_V3_FACTORY);
        V4PoolSpec memory qs =
            V4PoolSpec({fee: QUOTRON_DYNAMIC_FEE_FLAG, tickSpacing: QUOTRON_TICK_SPACING, hooks: QUOTRON_STOCK_HOOK});
        for (uint256 i = 0; i < xs.length; i++) {
            if (xs[i].v3Fee == 0) {
                _requireV4Pool(p.poolManager, p.usdg, xs[i].token, qs);
            } else {
                _requireV3Pool(v3Factory, p.usdg, xs[i].token, xs[i].v3Fee);
            }
            if (IXStockDecimals(xs[i].token).decimals() != 18) revert XStockListInvalid();
        }
    }

    /// @dev ADDED (bankr 2026-11-22, founder request 16:17Z): one TwapFeedSpec per xStock flagged twapFeed, over
    ///      its Uniswap V3 USDG pool, with USDG/USD from `usdgUsdFeed`. Pre-deploy check: calls the pool's
    ///      observe() for the full window, so run() stops before deploying anything if a pool does not yet hold
    ///      TWAP_WINDOW_SECONDS of observations (the pool reverts "OLD").
    function _twapFeedSpecs(XStockInput[] memory xs, address usdg, address usdgUsdFeed, address v3Factory)
        internal
        view
        returns (TwapFeedSpec[] memory specs)
    {
        uint256 n;
        for (uint256 i = 0; i < xs.length; i++) {
            if (xs[i].twapFeed) n++;
        }
        specs = new TwapFeedSpec[](n);
        uint32[] memory secondsAgos = new uint32[](2);
        secondsAgos[0] = TWAP_WINDOW_SECONDS;
        secondsAgos[1] = 0;
        uint256 k;
        for (uint256 i = 0; i < xs.length; i++) {
            if (!xs[i].twapFeed) continue;
            address pool = IUniswapV3FactoryMinimal(v3Factory).getPool(usdg, xs[i].token, xs[i].v3Fee);
            if (pool == address(0) || pool.code.length == 0) revert V3PoolNotFound(usdg, xs[i].token, xs[i].v3Fee);
            IUniswapV3PoolOracle(pool).observe(secondsAgos);
            specs[k++] = TwapFeedSpec({
                asset: xs[i].token,
                pool: pool,
                quoteToken: usdg,
                quoteUsdFeed: usdgUsdFeed,
                twapWindow: TWAP_WINDOW_SECONDS,
                quoteMaxAge: TWAP_QUOTE_MAX_AGE_SECONDS
            });
        }
    }

    /// @dev ADDED (bankr 2026-11-22, founder request 16:17Z): deploys one YuzuV3TwapFeed per spec and writes its
    ///      address into the matching initial asset's chainlinkFeed, before the registry is deployed. The asset
    ///      must be in initialAssets with no Chainlink feed, no Pyth id and isWrapper false.
    function _deployTwapFeeds(DeployParams memory p) internal returns (address[] memory feeds) {
        feeds = new address[](p.twapFeeds.length);
        for (uint256 i = 0; i < p.twapFeeds.length; i++) {
            TwapFeedSpec memory s = p.twapFeeds[i];
            uint256 k = 0;
            for (; k < p.initialAssets.length; k++) {
                if (p.initialAssets[k].asset == s.asset) break;
            }
            if (k == p.initialAssets.length) revert TwapFeedAssetInvalid(s.asset);
            YuzuRegistry.AssetConfig memory c = p.initialAssets[k].config;
            if (c.chainlinkFeed != address(0) || c.pythFeedId != bytes32(0) || c.isWrapper) {
                revert TwapFeedAssetInvalid(s.asset);
            }
            feeds[i] = address(
                new YuzuV3TwapFeed(s.pool, s.asset, s.quoteToken, s.quoteUsdFeed, s.twapWindow, s.quoteMaxAge)
            );
            p.initialAssets[k].config.chainlinkFeed = feeds[i];
        }
    }

    /// @dev ADDED (bankr 2026-11-22): reverts unless the factory has a deployed pool for this pair and fee tier.
    function _requireV3Pool(address factory, address a, address b, uint24 fee) internal view {
        address pool = IUniswapV3FactoryMinimal(factory).getPool(a, b, fee);
        if (pool == address(0) || pool.code.length == 0) revert V3PoolNotFound(a, b, fee);
    }

    function run() external returns (DeployedContracts memory d) {
        uint256 pk = vm.envUint("PRIVATE_KEY");

        DeployParams memory p;
        // On broadcast, Foundry routes salted CREATE2 deployments through CREATE2_FACTORY (0x4e59...956C)
        p.create2Deployer = CREATE2_FACTORY;
        // FIX (bankr 2026-11-18): added, see DeployParams.txSender.
        p.txSender = vm.addr(pk);

        // Strict envAddress checks with zero fallback to deployer
        p.multisig = vm.envAddress("MULTISIG_ADMIN");
        p.teamRecipient = vm.envAddress("TEAM_RECIPIENT");
        p.founderRecipient = vm.envAddress("FOUNDER_RECIPIENT");
        p.initialGuardian = vm.envAddress("INITIAL_GUARDIAN");
        p.recoveryAddress = vm.envAddress("RECOVERY_ADDRESS");
        p.poolManager = vm.envAddress("POOL_MANAGER");
        p.pyth = vm.envAddress("PYTH_CONTRACT");
        p.weth = vm.envAddress("WETH_TOKEN");
        p.kbtc = vm.envAddress("KBTC_TOKEN");
        p.usdg = vm.envAddress("USDG_TOKEN");
        p.wspyx = vm.envAddress("WSPYX_TOKEN");

        if (
            p.multisig == address(0) || p.teamRecipient == address(0) || p.founderRecipient == address(0)
                || p.initialGuardian == address(0) || p.recoveryAddress == address(0)
        ) revert ZeroCriticalAddress();

        p.hookPermissionMask = uint160(vm.envOr("HOOK_PERMISSION_MASK", uint256(DEFAULT_HOOK_PERMISSION_MASK)));
        p.initialVaultBatchCount = vm.envOr("INITIAL_VAULT_BATCH", uint256(1000));

        // CHANGE (founder 2026-11-18 20:18Z): SWAP_ROUTER is now optional. Unset (or zero) means this run deploys
        // its own YuzuSwapRouterAdapter over POOL_MANAGER and V3_SWAP_ROUTER, which is then required. If
        // SWAP_ROUTER is set it is used as is and V3_SWAP_ROUTER is ignored.
        p.swapRouter = vm.envOr("SWAP_ROUTER", address(0));
        p.v3SwapRouter = vm.envOr("V3_SWAP_ROUTER", address(0));
        if (p.swapRouter == address(0) && p.v3SwapRouter == address(0)) revert NoSwapRouterConfigured();

        // Populate initial registry assets & routes from environment. With no SWAP_ROUTER the routes are built
        // with router address(0) and deployAndWireAll17 points them at the adapter it deploys.
        // CHANGE (founder 2026-11-19 20:23Z): the default is now the all-v4 routes (needs USDC_TOKEN). The Ink V3
        // pools the older routes use are near empty (section 0f of DEPLOY_SCRIPT_NOTES.md). USE_V3_ROUTES=true
        // registers the older routes from buildDefaultRegistryInputs instead. V3_SWAP_ROUTER is still required
        // when SWAP_ROUTER is unset, because the adapter's constructor takes it, even though no v4 route uses it.
        if (vm.envOr("USE_V3_ROUTES", false)) {
            (p.initialAssets, p.initialRoutes) = buildDefaultRegistryInputs(
                p.weth,
                p.kbtc,
                p.usdg,
                p.wspyx,
                vm.envAddress("ETH_CL_FEED"),
                vm.envAddress("BTC_CL_FEED"),
                vm.envAddress("USDG_CL_FEED"),
                vm.envAddress("SPY_CL_FEED"),
                vm.envBytes32("ETH_PYTH_ID"),
                vm.envBytes32("BTC_PYTH_ID"),
                vm.envBytes32("USDG_PYTH_ID"),
                vm.envBytes32("SPY_PYTH_ID"),
                p.swapRouter
            );
        } else {
            (p.initialAssets, p.initialRoutes, p.twapFeeds) = _v4InputsFromEnv(p);
        }
        // CHANGE (founder 2026-11-18): optional Pyth update for #0000's commissioning, as one hex blob.
        // Empty means no update is sent and the on-chain Pyth prices must already be inside their windows.
        bytes memory pythUpdateHex = vm.envOr("PYTH_UPDATE_HEX", bytes(""));
        if (pythUpdateHex.length > 0) {
            p.pythUpdateData = new bytes[](1);
            p.pythUpdateData[0] = pythUpdateHex;
        } else {
            p.pythUpdateData = new bytes[](0);
        }

        vm.startBroadcast(pk);
        d = deployAndWireAll17(p);
        vm.stopBroadcast();
    }

    function deployAndWireAll17(DeployParams memory p) public payable returns (DeployedContracts memory d) {
        if (
            p.multisig == address(0) || p.teamRecipient == address(0) || p.founderRecipient == address(0)
        ) revert ZeroCriticalAddress();

        // FIX (bankr 2026-11-18): the paste minted the 1B $YUZU to address(this) and checked address(this).balance.
        // On a broadcast the transfers in step 12 and the 0.15 ETH in step 15 are sent by the broadcasting key,
        // not by this script, so the mint goes to that account and its balance is the one checked.
        address txSender = p.txSender == address(0) ? address(this) : p.txSender;

        // 1. Deploy YuzuToken(txSender) -> mints 1B $YUZU to the sending account for immediate split
        d.yuzuToken = new YuzuToken(txSender);

        // 2. Compute the opening sqrtPriceX96 for 1 WETH = 6,666,666.67 $YUZU
        uint160 openingSqrtPriceX96 = computeOpeningSqrtPriceX96(address(d.yuzuToken), p.weth);

        // CHANGE (founder 2026-11-18 20:18Z): resolve the swap router before the registry is built. With no router
        // supplied, deploy YuzuSwapRouterAdapter over this chain's PoolManager and V3 router. Routes built with
        // router address(0) are then pointed at the resolved router; routes that already name a router are left
        // as they are.
        address resolvedRouter = p.swapRouter;
        if (resolvedRouter == address(0)) {
            if (p.v3SwapRouter == address(0)) revert NoSwapRouterConfigured();
            d.swapRouterAdapter = new YuzuSwapRouterAdapter(p.poolManager, p.v3SwapRouter);
            resolvedRouter = address(d.swapRouterAdapter);
        }
        for (uint256 i = 0; i < p.initialRoutes.length; i++) {
            if (p.initialRoutes[i].route.router == address(0)) {
                p.initialRoutes[i].route.router = resolvedRouter;
            }
        }

        // 3. Deploy YuzuRegistry with initial priced assets & verified swap routes
        // ADDED (bankr 2026-11-22, founder request 16:17Z): deploy the TWAP feeds first; each address is written
        // into its asset's config before the registry takes the asset list.
        d.twapFeeds = _deployTwapFeeds(p);
        d.registry = new YuzuRegistry(p.multisig, p.initialAssets, p.initialRoutes);

        // 4. Deploy YuzuNavLens, YuzuPriceArchive & YuzuRelativeStrengthAdapter(registry, lens, archive)
        d.lens = new YuzuNavLens(address(d.registry), p.pyth);
        d.archive = new YuzuPriceArchive(address(d.lens));
        d.rsAdapter = new YuzuRelativeStrengthAdapter(address(d.registry), address(d.lens), address(d.archive));

        // 5. Deploy Yuzu98v2(), YuzuSocketBay(poolManager, yuzuToken, weth) & YuzuRenderer(mainframe, socketBay, lens)
        d.mainframe = new Yuzu98v2();
        d.socketBay = new YuzuSocketBay(p.poolManager, address(d.yuzuToken), p.weth);
        d.renderer = new YuzuRenderer(address(d.mainframe), address(d.socketBay), address(d.lens));

        // 6. Deploy YuzuTreasury(poolManager, yuzuToken, weth, multisig, teamRecipient, openingSqrtPriceX96)
        d.treasury = new YuzuTreasury(
            p.poolManager,
            address(d.yuzuToken),
            p.weth,
            p.multisig,
            p.teamRecipient,
            openingSqrtPriceX96
        );

        // 7. Mine CREATE2 salt & deploy YuzuPoolHook at an address matching p.hookPermissionMask (0x2880)
        address hookDeployer = p.create2Deployer == address(0) ? address(this) : p.create2Deployer;
        bytes memory hookCreationCode = abi.encodePacked(
            type(YuzuPoolHook).creationCode,
            abi.encode(
                p.poolManager,
                address(d.yuzuToken),
                p.weth,
                address(d.treasury),
                address(d.socketBay),
                address(d.mainframe),
                openingSqrtPriceX96
            )
        );
        (bytes32 hookSalt, address predictedHook) =
            mineHookSalt(hookDeployer, p.hookPermissionMask, hookCreationCode);
        d.hook = new YuzuPoolHook{salt: hookSalt}(
            p.poolManager,
            address(d.yuzuToken),
            p.weth,
            address(d.treasury),
            address(d.socketBay),
            address(d.mainframe),
            openingSqrtPriceX96
        );
        if (address(d.hook) != predictedHook) {
            revert HookCreate2AddressMismatch(address(d.hook), predictedHook);
        }

        // 8. Deploy YuzuDistributor(mainframe, socketBay, treasury, lens, pyth, weth, yuzuToken)
        d.distributor = new YuzuDistributor(
            address(d.mainframe),
            address(d.socketBay),
            address(d.treasury),
            address(d.lens),
            p.pyth,
            p.weth,
            address(d.yuzuToken),
            _ecoFarmCountdown()
        );

        // 9. Deploy YuzuCartridge(mainframe, socketBay, lens, registry, treasury, weth)
        d.cartridge = new YuzuCartridge(
            address(d.mainframe),
            address(d.socketBay),
            address(d.lens),
            address(d.registry),
            address(d.treasury),
            p.weth
        );

        // 10. Deploy Contract 17: YuzuAccountCompanion
        d.companion = new YuzuAccountCompanion(
            address(d.mainframe),
            address(d.lens),
            address(d.registry),
            address(d.socketBay),
            address(d.distributor),
            address(d.treasury),
            p.weth,
            address(d.yuzuToken)
        );

        // 11. Deploy YuzuSeeder (12 arguments)
        d.seeder = new YuzuSeeder(
            address(d.mainframe),
            address(d.socketBay),
            address(d.treasury),
            address(d.distributor),
            address(d.lens),
            address(d.registry),
            p.pyth,
            p.weth,
            address(d.yuzuToken),
            p.kbtc,
            p.usdg,
            p.wspyx
        );

        // 12. Distribute the 1,000,000,000 $YUZU supply: 150.1M to YuzuSeeder, 849.9M to YuzuTreasury
        d.yuzuToken.transfer(address(d.seeder), SEEDER_SUPPLY_SHARE);
        d.yuzuToken.transfer(address(d.treasury), TREASURY_SUPPLY_SHARE);

        // 13. Pre-deploy and register all requested YuzuAccount vaults BEFORE calling d.mainframe.configureCore(...)
        d.deployedVaults = new address[](p.initialVaultBatchCount);
        // CHANGE (founder 2026-11-18): full standalone vaults only. The EIP-1167 clone path is removed, so there
        // is no delegatecall anywhere in the stack. On a broadcast each vault is its own transaction.
        for (uint256 i = 0; i < p.initialVaultBatchCount; i++) {
            YuzuAccount v = new YuzuAccount(
                address(d.mainframe),
                address(d.lens),
                address(d.registry),
                address(d.socketBay),
                address(d.distributor),
                address(d.treasury),
                address(d.hook),
                p.pyth,
                p.weth,
                address(d.yuzuToken),
                address(d.seeder),
                address(d.cartridge),
                address(d.rsAdapter),
                address(d.companion)
            );
            d.deployedVaults[i] = address(v);
        }

        // Register vault addresses in chunks of 250 so 1,000 vaults register cleanly
        uint256 registered = 0;
        while (registered < p.initialVaultBatchCount) {
            uint256 chunkLen = p.initialVaultBatchCount - registered;
            if (chunkLen > VAULT_REGISTER_CHUNK) chunkLen = VAULT_REGISTER_CHUNK;
            address[] memory chunk = new address[](chunkLen);
            for (uint256 j = 0; j < chunkLen; j++) {
                chunk[j] = d.deployedVaults[registered + j];
            }
            d.mainframe.registerVaultAddresses(registered, chunk);
            registered += chunkLen;
        }

        // 14. Configure core wiring on YuzuTreasury, YuzuSocketBay, and Yuzu98v2
        PoolKey memory poolKey = PoolKey({
            currency0: address(d.yuzuToken) < p.weth ? address(d.yuzuToken) : p.weth,
            currency1: address(d.yuzuToken) < p.weth ? p.weth : address(d.yuzuToken),
            fee: 10000,
            tickSpacing: 200,
            hooks: address(d.hook)
        });

        d.treasury.configureCore(
            address(d.hook),
            address(d.socketBay),
            address(d.mainframe),
            address(d.seeder),
            address(d.distributor),
            address(d.lens),
            address(d.registry),
            poolKey
        );

        d.socketBay.configureCore(
            address(d.mainframe),
            address(d.seeder),
            address(d.distributor),
            poolKey
        );

        d.mainframe.configureCore(
            address(d.seeder),
            address(d.treasury),
            address(d.cartridge),
            address(d.renderer)
        );

        // 15. Mandatory Unit #0000 commissioning in the same run (never silently skipped!)
        // FIX (bankr 2026-11-18): checks the sending account's balance, not address(this).balance.
        // CHANGE (founder 2026-11-18): the Seeder charges 0.15 ETH plus the Pyth update fee, so the fee is added
        // when update data is supplied (sending exactly 0.15 ETH would revert). The Seeder only accepts this
        // call from the account that deployed it, which is the account sending these transactions.
        uint256 unitZeroValue = UNIT_ZERO_PRICE;
        if (p.pythUpdateData.length > 0) {
            unitZeroValue += IPythUpdateFee(p.pyth).getUpdateFee(p.pythUpdateData);
        }
        if (txSender.balance < unitZeroValue) {
            revert InsufficientEthForUnitZero(txSender.balance, unitZeroValue);
        }
        d.seeder.commissionFounderUnitZero{value: unitZeroValue}(
            p.founderRecipient,
            p.initialGuardian,
            p.recoveryAddress,
            p.pythUpdateData
        );
        if (!d.treasury.poolOpened()) revert PoolNotOpenedAfterUnitZero();
    }
}
