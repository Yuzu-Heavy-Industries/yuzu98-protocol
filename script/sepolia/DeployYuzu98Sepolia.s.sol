// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {console2} from "forge-std/console2.sol";
import {DeployYuzu98V50} from "../DeployYuzu98V50.s.sol";
import {YuzuRegistry} from "../../src/YuzuRegistry.sol";
import {IWETH} from "../../src/interfaces/IYuzuV4Interfaces.sol";
import {MockV4PoolManager, MockWETH} from "../../test/mocks/Phase1Mocks.sol";
import {MockPyth} from "../../test/mocks/Phase2Mocks.sol";
import {
    SepoliaMockToken,
    SepoliaMockFeed,
    SepoliaMockRouter,
    SepoliaRewardNFT,
    SepoliaRewardDripper,
    SepoliaFaucetHelper
} from "./SepoliaMocks.sol";

/// @title DeployYuzu98Sepolia: Ink Sepolia (chain 763373) testnet deployment of the 17 unmodified src/ contracts
/// @dev Inherits the mainnet script so deployAndWireAll17 (constructor order, hook 0x2880 CREATE2 mining, vault
///      registration, configureCore, #0000) is reused as is. TESTNET ONLY. The mainnet run() of the parent is NOT
///      the entry point here: call `runSepolia()` (forge script ... --sig "runSepolia()").
///      Canonical OP Stack WETH and the canonical ERC-6551 registry exist on Ink Sepolia (checked with eth_getCode),
///      so this script uses the real WETH and deploys no registry copy (the protocol's vaults are standalone and do
///      not call the ERC-6551 registry anyway).
///      Mocks: 3 tokens (USDC, USDG 6 dec, kBTC 8 dec) + 6 xStock tokens (wSPYx, wNVDAx, wAAPLx, wTSLAx, wSPCXx,
///      wPLTRx, 18 dec), 9 fixed-price feeds with updatedAt = block.timestamp, the MockV4PoolManager and MockPyth from
///      test/mocks, a price-synced mock router, a reward NFT + dripper for the Claim Relay, and a faucet helper.
///      Registry = the same 9 priced assets / 28 routes shape as the Day-0 mainnet config (3 crypto + 6 xStocks).
contract DeployYuzu98Sepolia is DeployYuzu98V50 {
    address public constant CANONICAL_WETH = 0x4200000000000000000000000000000000000006;
    address public constant ERC6551_REGISTRY = address(bytes20(hex"000000006551c19487814612e58fe06813775758"));
    uint256 public constant INK_SEPOLIA_CHAIN_ID = 763373;
    uint256 public constant REGISTRY_INITCODE_LIMIT = 49_152;
    uint256 public constant REWARD_PER_NFT = 0.01e18;

    error WrongChain(uint256 chainId);
    error RegistryInitcodeTooLarge(uint256 size);

    struct SepoliaParams {
        address admin;          // registry admin / treasury multisig / testnet Safe: the deployer
        address founder;        // receives #0000, team recipient
        address txSender;       // the broadcasting account (address(0) = this contract, for tests)
        address create2Deployer; // CREATE2_FACTORY on broadcast, address(0) in tests
        address guardian;
        address recovery;
        uint256 vaultCount;     // pre-deployed vaults = how many units testers can mint (#0000 .. count-1)
        uint256 routerWethSeed; // WETH the mock router holds to pay out sells
    }

    struct Mocks {
        address weth;
        bool wethIsMock;
        address poolManager;
        address pyth;
        address router;
        address usdc;
        address usdg;
        address kbtc;
        address[6] xStocks; // wSPYx, wNVDAx, wAAPLx, wTSLAx, wSPCXx, wPLTRx
        address ethFeed;
        address btcFeed;
        address usdgFeed;
        address[6] xFeeds;
        address rewardNft;
        address dripper;
        address faucetHelper;
        uint256 registryInitcodeBytes;
    }

    struct SepoliaDeployment {
        DeployedContracts core;
        Mocks mocks;
    }

    // ---------------------------------------------------------------------------------------------
    // entry point
    // ---------------------------------------------------------------------------------------------

    function runSepolia() external returns (SepoliaDeployment memory s) {
        if (block.chainid != INK_SEPOLIA_CHAIN_ID) revert WrongChain(block.chainid);

        uint256 pk = vm.envOr("PRIVATE_KEY", uint256(0));
        address deployer = pk != 0 ? vm.addr(pk) : vm.envOr("DEPLOYER_ADDRESS", msg.sender);
        // Dry run only: give the deployer play money on the fork so the 0.15 ETH for #0000 and the router seed fit.
        if (vm.envOr("DRY_RUN_FUND", false)) vm.deal(deployer, 5 ether);

        SepoliaParams memory sp = SepoliaParams({
            admin: deployer,
            founder: deployer,
            txSender: deployer,
            create2Deployer: CREATE2_FACTORY,
            guardian: vm.envOr("GUARDIAN_ADDRESS", deployer),
            recovery: vm.envOr("RECOVERY_ADDRESS", deployer),
            vaultCount: vm.envOr("SEPOLIA_VAULT_COUNT", uint256(50)),
            routerWethSeed: vm.envOr("ROUTER_WETH_SEED", uint256(0.5 ether))
        });

        if (pk != 0) vm.startBroadcast(pk);
        else vm.startBroadcast(deployer);
        s = deploySepolia(sp);
        // Claim Relay whitelist: adding needs a 48h timelock in YuzuRegistry, so only the queue step can happen now.
        // FinalizeClaimRelaySepolia.s.sol executes it once 48h have passed (and within the registry's expiry window).
        uint256 readyAt = YuzuRegistry(address(s.core.registry))
            .queueOperation(claimRelayOpHash(s.mocks.dripper), "SET_CLAIM_RELAY mock dripper claimRewards");
        vm.stopBroadcast();

        _writeDeployment(s, deployer, readyAt);
        console2.log("Ink Sepolia deploy simulated/complete. Claim Relay executable at", readyAt);
    }

    function claimRelayOpHash(address dripper) public pure returns (bytes32) {
        return keccak256(abi.encode("SET_CLAIM_RELAY", dripper, SepoliaRewardDripper.claimRewards.selector, true));
    }

    // ---------------------------------------------------------------------------------------------
    // the deployment itself (also called from the fork smoke test)
    // ---------------------------------------------------------------------------------------------

    function deploySepolia(SepoliaParams memory sp) public returns (SepoliaDeployment memory s) {
        Mocks memory m = s.mocks;
        _deployInfra(m);
        _deployTokensAndFeeds(m);
        _deployRouter(m, sp);
        DeployParams memory p = _buildParams(m, sp);
        s.core = deployAndWireAll17(p);
        _deployRewardKit(m);
        s.mocks = m;
    }

    function _deployInfra(Mocks memory m) internal {
        m.wethIsMock = CANONICAL_WETH.code.length == 0;
        m.weth = m.wethIsMock ? address(new MockWETH()) : CANONICAL_WETH;
        m.poolManager = address(new MockV4PoolManager());
        m.pyth = address(new MockPyth());
        if (ERC6551_REGISTRY.code.length == 0) {
            console2.log("WARNING: canonical ERC-6551 registry missing on this chain (protocol does not call it)");
        }
    }

    function _token(string memory n, string memory sym, uint8 d, uint256 faucetAmt) internal returns (address) {
        return address(new SepoliaMockToken(n, sym, d, faucetAmt));
    }

    function _feed(string memory d, int256 a) internal returns (address) {
        return address(new SepoliaMockFeed(d, a));
    }

    function _deployTokensAndFeeds(Mocks memory m) internal {
        m.usdc = _token("Mock USDC", "USDC", 6, 3_000e6);
        m.usdg = _token("Mock Global Dollar", "USDG", 6, 3_000e6);
        m.kbtc = _token("Mock Kraken BTC", "kBTC", 8, 0.06e8);
        m.xStocks[0] = _token("Mock wSPYx", "wSPYx", 18, 5e18);
        m.xStocks[1] = _token("Mock wNVDAx", "wNVDAx", 18, 20e18);
        m.xStocks[2] = _token("Mock wAAPLx", "wAAPLx", 18, 12e18);
        m.xStocks[3] = _token("Mock wTSLAx", "wTSLAx", 18, 9e18);
        m.xStocks[4] = _token("Mock wSPCXx", "wSPCXx", 18, 25e18);
        m.xStocks[5] = _token("Mock wPLTRx", "wPLTRx", 18, 37e18);

        m.ethFeed = _feed("ETH / USD (mock)", 1465e8);
        m.btcFeed = _feed("BTC / USD (mock)", 47_500e8);
        m.usdgFeed = _feed("USDG / USD (mock)", 1e8);
        m.xFeeds[0] = _feed("wSPYx / USD (mock)", 600e8);
        m.xFeeds[1] = _feed("wNVDAx / USD (mock)", 140e8);
        m.xFeeds[2] = _feed("wAAPLx / USD (mock)", 255e8);
        m.xFeeds[3] = _feed("wTSLAx / USD (mock)", 330e8);
        m.xFeeds[4] = _feed("wSPCXx / USD (mock)", 120e8);
        m.xFeeds[5] = _feed("wPLTRx / USD (mock)", 80e8);
    }

    function _deployRouter(Mocks memory m, SepoliaParams memory sp) internal {
        SepoliaMockRouter r = new SepoliaMockRouter();
        m.router = address(r);
        r.setAsset(m.weth, m.ethFeed, 18, false);
        r.setAsset(m.kbtc, m.btcFeed, 8, true);
        SepoliaMockToken(m.kbtc).setMinter(m.router, true);
        r.setAsset(m.usdg, m.usdgFeed, 6, true);
        SepoliaMockToken(m.usdg).setMinter(m.router, true);
        for (uint256 i = 0; i < 6; i++) {
            r.setAsset(m.xStocks[i], m.xFeeds[i], 18, true);
            SepoliaMockToken(m.xStocks[i]).setMinter(m.router, true);
        }
        // WETH the router pays out on sells (the real WETH cannot be minted)
        if (sp.routerWethSeed > 0) {
            IWETH(m.weth).deposit{value: sp.routerWethSeed}();
            IWETH(m.weth).transfer(m.router, sp.routerWethSeed);
        }
    }

    function _buildParams(Mocks memory m, SepoliaParams memory sp) internal view returns (DeployParams memory p) {
        V4RegistryParams memory q;
        q.weth = m.weth;
        q.kbtc = m.kbtc;
        q.usdc = m.usdc;
        q.usdg = m.usdg;
        q.ethClFeed = m.ethFeed;
        q.btcClFeed = m.btcFeed;
        q.usdgClFeed = m.usdgFeed;
        q.swapRouter = m.router;
        V4PoolSpec memory spec = V4PoolSpec({fee: INK_V4_FEE, tickSpacing: INK_V4_TICK_SPACING, hooks: INK_V4_HOOK});
        q.wethKbtcPool = spec;
        q.wethUsdcPool = spec;
        q.usdcUsdgPool = spec;
        q.xStocks = new XStockInput[](6);
        for (uint256 i = 0; i < 6; i++) {
            q.xStocks[i] = XStockInput({
                token: m.xStocks[i],
                pythFeedId: bytes32(0),
                chainlinkFeed: m.xFeeds[i],
                isWrapper: false,
                v3Fee: INK_XSTOCK_V3_FEE,
                twapFeed: false
            });
        }
        (p.initialAssets, p.initialRoutes) = buildV4RegistryInputs(q);

        // Registry initcode (creation code + constructor args) must stay under the 49,152 byte initcode limit
        uint256 initcode =
            abi.encodePacked(type(YuzuRegistry).creationCode, abi.encode(sp.admin, p.initialAssets, p.initialRoutes)).length;
        m.registryInitcodeBytes = initcode;
        console2.log("YuzuRegistry initcode bytes (limit 49152):", initcode);
        console2.log("priced assets:", p.initialAssets.length);
        console2.log("routes:", p.initialRoutes.length);
        if (initcode >= REGISTRY_INITCODE_LIMIT) revert RegistryInitcodeTooLarge(initcode);

        p.create2Deployer = sp.create2Deployer;
        p.multisig = sp.admin;
        p.teamRecipient = sp.founder;
        p.founderRecipient = sp.founder;
        p.initialGuardian = sp.guardian;
        p.recoveryAddress = sp.recovery;
        p.poolManager = m.poolManager;
        p.pyth = m.pyth;
        p.weth = m.weth;
        p.kbtc = m.kbtc;
        p.usdg = m.usdg;
        p.wspyx = m.xStocks[0];
        p.hookPermissionMask = DEFAULT_HOOK_PERMISSION_MASK; // 0x2880, mined for real
        p.initialVaultBatchCount = sp.vaultCount;
        p.pythUpdateData = new bytes[](0);
        p.txSender = sp.txSender;
        p.swapRouter = m.router;
        p.twapFeeds = new TwapFeedSpec[](0);
    }

    function _deployRewardKit(Mocks memory m) internal {
        SepoliaRewardNFT nft = new SepoliaRewardNFT();
        SepoliaRewardDripper dr = new SepoliaRewardDripper(address(nft), m.xStocks[0], REWARD_PER_NFT);
        SepoliaMockToken(m.xStocks[0]).setMinter(address(dr), true);

        address[] memory toks = new address[](9);
        toks[0] = m.usdc;
        toks[1] = m.usdg;
        toks[2] = m.kbtc;
        for (uint256 i = 0; i < 6; i++) {
            toks[3 + i] = m.xStocks[i];
        }
        SepoliaFaucetHelper fh = new SepoliaFaucetHelper(toks, address(nft));
        nft.setMinter(address(fh), true);

        m.rewardNft = address(nft);
        m.dripper = address(dr);
        m.faucetHelper = address(fh);
    }

    // ---------------------------------------------------------------------------------------------
    // deployments/ink-sepolia.json
    // ---------------------------------------------------------------------------------------------

    function _writeDeployment(SepoliaDeployment memory s, address deployer, uint256 claimRelayReadyAt) internal {
        bool live = vm.envOr("WRITE_DEPLOYMENT", false);
        string memory path = live ? "deployments/ink-sepolia.json" : "deployments/ink-sepolia.dryrun.json";
        string memory k = "sepolia";
        vm.serializeUint(k, "chainId", block.chainid);
        vm.serializeAddress(k, "deployer_admin", deployer);
        vm.serializeAddress(k, "YuzuToken", address(s.core.yuzuToken));
        vm.serializeAddress(k, "YuzuRegistry", address(s.core.registry));
        vm.serializeAddress(k, "YuzuNavLens", address(s.core.lens));
        vm.serializeAddress(k, "YuzuPriceArchive", address(s.core.archive));
        vm.serializeAddress(k, "YuzuRelativeStrengthAdapter", address(s.core.rsAdapter));
        vm.serializeAddress(k, "Yuzu98v2", address(s.core.mainframe));
        vm.serializeAddress(k, "YuzuSocketBay", address(s.core.socketBay));
        vm.serializeAddress(k, "YuzuRenderer", address(s.core.renderer));
        vm.serializeAddress(k, "YuzuTreasury", address(s.core.treasury));
        vm.serializeAddress(k, "YuzuPoolHook", address(s.core.hook));
        vm.serializeAddress(k, "YuzuDistributor", address(s.core.distributor));
        vm.serializeAddress(k, "YuzuCartridge", address(s.core.cartridge));
        vm.serializeAddress(k, "YuzuAccountCompanion", address(s.core.companion));
        vm.serializeAddress(k, "YuzuSeeder", address(s.core.seeder));
        vm.serializeAddress(k, "YuzuAccountVaults", s.core.deployedVaults);
        vm.serializeAddress(k, "WETH", s.mocks.weth);
        vm.serializeBool(k, "WETH_is_mock", s.mocks.wethIsMock);
        vm.serializeAddress(k, "MockV4PoolManager", s.mocks.poolManager);
        vm.serializeAddress(k, "MockPyth", s.mocks.pyth);
        vm.serializeAddress(k, "SepoliaMockRouter", s.mocks.router);
        vm.serializeAddress(k, "USDC", s.mocks.usdc);
        vm.serializeAddress(k, "USDG", s.mocks.usdg);
        vm.serializeAddress(k, "kBTC", s.mocks.kbtc);
        vm.serializeAddress(k, "xStocks_wSPYx_wNVDAx_wAAPLx_wTSLAx_wSPCXx_wPLTRx", _toDyn(s.mocks.xStocks));
        vm.serializeAddress(k, "ETH_USD_feed", s.mocks.ethFeed);
        vm.serializeAddress(k, "BTC_USD_feed", s.mocks.btcFeed);
        vm.serializeAddress(k, "USDG_USD_feed", s.mocks.usdgFeed);
        vm.serializeAddress(k, "xStock_feeds", _toDyn(s.mocks.xFeeds));
        vm.serializeAddress(k, "SepoliaRewardNFT", s.mocks.rewardNft);
        vm.serializeAddress(k, "SepoliaRewardDripper", s.mocks.dripper);
        vm.serializeUint(k, "claimRelayReadyAt", claimRelayReadyAt);
        vm.serializeBytes32(k, "claimRelayOpHash", claimRelayOpHash(s.mocks.dripper));
        vm.serializeUint(k, "registryInitcodeBytes", s.mocks.registryInitcodeBytes);
        string memory out = vm.serializeAddress(k, "SepoliaFaucetHelper", s.mocks.faucetHelper);
        vm.writeJson(out, path);
        console2.log("wrote", path);
    }

    function _toDyn(address[6] memory a) internal pure returns (address[] memory r) {
        r = new address[](6);
        for (uint256 i = 0; i < 6; i++) {
            r[i] = a[i];
        }
    }
}
