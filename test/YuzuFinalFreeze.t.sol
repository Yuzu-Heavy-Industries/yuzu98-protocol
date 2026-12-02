// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {YuzuAccount} from "../src/YuzuAccount.sol";
import {YuzuAccountCompanion} from "../src/YuzuAccountCompanion.sol";
import {YuzuCartridge} from "../src/YuzuCartridge.sol";
import {YuzuRegistry} from "../src/YuzuRegistry.sol";
import {SeedMode} from "../src/interfaces/IYuzuPhase4Interfaces.sol";
import {
    MockERC20_4,
    MockWETH4,
    MockPyth4,
    MockMainframe4,
    MockLens4,
    MockRouter4,
    MockDistributor4,
    MockTreasury4,
    MockHook4
} from "./mocks/Phase4Mocks.sol";
import {MockSocketBayI} from "./mocks/IntegrationMocks.sol";

/// @dev A router for an unpriced token. It does NOT enforce minAmountOut and can be told to take only part of the
///      input or to send the output somewhere else, so the tests exercise the cartridge's own checks.
contract MockTierBRouter {
    uint256 public rate = 1000e18; // tokenOut per 1e18 tokenIn
    uint256 public takeBps = 10000;
    address public redirectTo;

    function set(uint256 rate_, uint256 takeBps_, address redirectTo_) external {
        rate = rate_;
        takeBps = takeBps_;
        redirectTo = redirectTo_;
    }

    function swapExactIn(address tIn, address tOut, uint256 amtIn, uint256, address recipient, bytes calldata)
        external
        returns (uint256 out)
    {
        uint256 taken = (amtIn * takeBps) / 10000;
        MockERC20_4(tIn).transferFrom(msg.sender, address(this), taken);
        out = (taken * rate) / 1e18;
        MockERC20_4(tOut).mint(redirectTo == address(0) ? recipient : redirectTo, out);
    }
}

/// @dev Claims to be unit #1 but is not the registered vault.
contract FakeVault {
    uint256 public tokenId = 1;
}

/// @notice ADDED 2026-11-27 for the Final Freeze Patch: the Tier B swap in YuzuCartridge, the Tier B flag in
///         YuzuRegistry and the RAM-tier desk fee in YuzuAccountCompanion. Real YuzuAccount, YuzuAccountCompanion,
///         YuzuCartridge and YuzuRegistry; mainframe, lens, routers, socket bay, distributor, treasury, hook and
///         Pyth are mocks.
contract YuzuFinalFreezeTest is Test {
    uint256 constant T0 = 1_760_000_000;
    uint256 ts = T0;

    YuzuAccount vault;
    YuzuAccountCompanion companion;
    YuzuCartridge cartridge;
    YuzuRegistry registry;

    MockWETH4 weth;
    MockERC20_4 yuzu;
    MockERC20_4 usdg;
    MockERC20_4 think;

    MockPyth4 pyth;
    MockMainframe4 mainframe;
    MockLens4 lens;
    MockRouter4 router;
    MockTierBRouter tierBRouter;
    MockSocketBayI socketBay;
    MockDistributor4 distributor;
    MockTreasury4 treasury;
    MockHook4 hook;

    address owner = address(0x1111);
    address aiAgent = address(0xA1A1);
    address guardian = address(0x6A6A);
    address recovery = address(0x9999);
    address seeder = address(0x5EED);
    address multisig = address(0x5AFE);
    address stranger = address(0xBAD);
    address thief = address(0x7EF);

    function setUp() public {
        vm.warp(T0);

        weth = new MockWETH4();
        yuzu = new MockERC20_4("Yuzu", "YUZU", 18);
        usdg = new MockERC20_4("Global Dollar", "USDG", 6);
        think = new MockERC20_4("Think", "THINK", 18);

        pyth = new MockPyth4();
        mainframe = new MockMainframe4();
        lens = new MockLens4();
        lens.addAsset(address(weth), 2000e18, 18);
        lens.addAsset(address(usdg), 1e18, 6);
        router = new MockRouter4(lens);
        tierBRouter = new MockTierBRouter();

        YuzuRegistry.InitialAssetInput[] memory assets = new YuzuRegistry.InitialAssetInput[](2);
        assets[0] = YuzuRegistry.InitialAssetInput({
            asset: address(weth),
            config: YuzuRegistry.AssetConfig({
                isRegistered: true, isPaused: false, isWrapper: false, isCryptoLeg: true, tokenDecimals: 18,
                maxAge: 86400, chainlinkFeed: address(0xFEED1), pythFeedId: bytes32(0)
            })
        });
        assets[1] = YuzuRegistry.InitialAssetInput({
            asset: address(usdg),
            config: YuzuRegistry.AssetConfig({
                isRegistered: true, isPaused: false, isWrapper: false, isCryptoLeg: true, tokenDecimals: 6,
                maxAge: 86400, chainlinkFeed: address(0xFEED2), pythFeedId: bytes32(0)
            })
        });
        // A route to THINK exists from the start. It is not enough on its own: THINK is not flagged as Tier B.
        YuzuRegistry.InitialRouteInput[] memory routes = new YuzuRegistry.InitialRouteInput[](2);
        routes[0] = YuzuRegistry.InitialRouteInput({
            tokenIn: address(weth),
            tokenOut: address(usdg),
            route: YuzuRegistry.Route(address(router), 1, "", true)
        });
        routes[1] = YuzuRegistry.InitialRouteInput({
            tokenIn: address(weth),
            tokenOut: address(think),
            route: YuzuRegistry.Route(address(tierBRouter), 1, "", true)
        });
        registry = new YuzuRegistry(multisig, assets, routes);

        socketBay = new MockSocketBayI(yuzu, weth);
        distributor = new MockDistributor4();
        treasury = new MockTreasury4(weth, address(distributor));
        hook = new MockHook4();

        cartridge = new YuzuCartridge(
            address(mainframe), address(socketBay), address(lens), address(registry), address(treasury), address(weth)
        );
        companion = new YuzuAccountCompanion(
            address(mainframe), address(lens), address(registry), address(socketBay), address(distributor),
            address(treasury), address(weth), address(yuzu)
        );
        vault = new YuzuAccount(
            address(mainframe), address(lens), address(registry), address(socketBay), address(distributor),
            address(treasury), address(hook), address(pyth), address(weth), address(yuzu), seeder,
            address(cartridge), address(0xDEF0), address(companion)
        );

        // Unit #1: 0.1 WETH seed + 0.9 WETH + 1,000 USDG of trading capital -> Liquid NAV $3,000, RAM Tier 1
        mainframe.setUnit(1, owner, address(vault));
        vm.startPrank(seeder);
        vault.initializeFromSeeder(1, guardian, recovery);
        weth.mint(address(vault), 0.1 ether);
        vault.recordSeed(address(weth), 0.1 ether, SeedMode.US_BASKET);
        vm.stopPrank();
        weth.mint(address(vault), 0.9 ether);
        usdg.mint(address(vault), 1000e6);
        socketBay.setTier(1, 1);
    }

    function _warp(uint256 dt) internal {
        ts += dt;
        vm.warp(ts);
    }

    function _flagThink() internal {
        bytes32 op = keccak256(abi.encode("SET_TIER_B", address(think), true));
        vm.prank(multisig);
        registry.queueOperation(op, "tier b");
        _warp(48 hours);
        vm.prank(multisig);
        registry.setTierBToken(address(think), true);
    }

    function _notAllowed(address a, address b) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(YuzuCartridge.TierBNotAllowed.selector, a, b);
    }

    // ------------------------------------------------------------------ registry flag + the happy path

    function test_TierB_OffOnDay0_48hToFlag_BuyLandsInVaultAtZeroNav_InstantRevoke() public {
        // Day 0: a route exists but nothing is flagged, so the swap is off
        assertFalse(registry.isTierBToken(address(think)));
        vm.prank(owner);
        vm.expectRevert(_notAllowed(address(weth), address(think)));
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 1);

        // Registry: admin only, no zero token, never a priced asset, 48h to add
        vm.prank(stranger);
        vm.expectRevert(YuzuRegistry.OnlyAdmin.selector);
        registry.setTierBToken(address(think), true);
        vm.startPrank(multisig);
        vm.expectRevert(YuzuRegistry.ZeroAddress.selector);
        registry.setTierBToken(address(0), true);
        vm.expectRevert(YuzuRegistry.InvalidAssetConfig.selector);
        registry.setTierBToken(address(weth), true);
        vm.expectRevert(YuzuRegistry.OpNotQueued.selector);
        registry.setTierBToken(address(think), true);
        registry.queueOperation(keccak256(abi.encode("SET_TIER_B", address(think), true)), "tier b");
        vm.stopPrank();

        _warp(48 hours - 1);
        vm.prank(multisig);
        vm.expectRevert(YuzuRegistry.OpNotReady.selector);
        registry.setTierBToken(address(think), true);
        _warp(1);
        vm.prank(multisig);
        registry.setTierBToken(address(think), true);
        assertTrue(registry.isTierBToken(address(think)));

        // Owner buys 10 THINK with 0.01 WETH ($20)
        uint256 navBefore = lens.getLiquidNavUsd(address(vault));
        assertEq(navBefore, 3000e18);
        vm.prank(owner);
        uint256 out = cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 9.9e18);
        assertEq(out, 10e18);
        assertEq(think.balanceOf(address(vault)), 10e18, "output is in the vault");
        assertEq(weth.balanceOf(address(vault)), 0.99 ether);
        assertEq(weth.balanceOf(address(cartridge)), 0, "nothing left in the cartridge");
        assertEq(think.balanceOf(address(cartridge)), 0);
        assertEq(weth.allowance(address(cartridge), address(tierBRouter)), 0, "approval cleared");
        assertEq(weth.allowance(address(vault), address(cartridge)), 0);

        // The THINK counts for nothing: Liquid NAV fell by the full $20 spent
        assertEq(navBefore - lens.getLiquidNavUsd(address(vault)), 20e18);
        assertEq(cartridge.tierBUsedBps(1), 67, "ceil(20 / 3000) in bps");

        // No desk fee on a Tier B swap
        assertEq(weth.balanceOf(address(distributor)), 0);
        assertEq(treasury.buybackWeth(), 0);
        assertEq(treasury.treasuryWeth(), 0);

        // The seed is untouched
        assertEq(vault.seedUnits(address(weth)), 0.1 ether);

        // Removal is instant
        vm.prank(multisig);
        registry.setTierBToken(address(think), false);
        vm.prank(owner);
        vm.expectRevert(_notAllowed(address(weth), address(think)));
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 1);
    }

    // ------------------------------------------------------------------ who may call, and vault state

    function test_TierB_OwnerOnly_AndBlockedWhenFrozenBoltedOrGutted() public {
        _flagThink();
        vm.prank(owner);
        vault.setAiSessionKey(aiAgent, T0 + 30 days);

        // A live AI session key, the Guardian and a stranger are all refused
        address[3] memory callers = [aiAgent, guardian, stranger];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(YuzuCartridge.OnlyOwner.selector);
            cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 1);
        }

        // Guardian panic freeze
        vm.prank(guardian);
        vault.guardianPanicFreeze();
        vm.prank(owner);
        vm.expectRevert(YuzuCartridge.VaultNotLive.selector);
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 1);
        vm.prank(guardian);
        vault.guardianUnfreeze();

        // Bolted for sale
        mainframe.boltForSaleFromVault(1);
        vm.prank(owner);
        vm.expectRevert(YuzuCartridge.VaultNotLive.selector);
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 1);
        mainframe.guardianForceUnbolt(1);

        // Live again: works
        vm.prank(owner);
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 1);
        assertEq(think.balanceOf(address(vault)), 10e18);

        // Gutted
        mainframe.setGuttedFromVault(1);
        vm.prank(owner);
        vm.expectRevert(YuzuCartridge.VaultNotLive.selector);
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 1);
        assertEq(think.balanceOf(address(vault)), 10e18);
    }

    // ------------------------------------------------------------------ inputs, seed, output and router behaviour

    function test_TierB_BadInputs_SeedReserve_BuyOnly_MinOut_AndHostileRouter() public {
        _flagThink();

        vm.startPrank(owner);
        vm.expectRevert(YuzuCartridge.TierBInvalidAmount.selector);
        cartridge.executeTierBSwap(1, address(weth), address(think), 0, 1);
        vm.expectRevert(YuzuCartridge.TierBInvalidAmount.selector);
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 0);

        // The output must be a flagged Tier B token: a priced asset is refused
        vm.expectRevert(_notAllowed(address(weth), address(usdg)));
        cartridge.executeTierBSwap(1, address(weth), address(usdg), 0.01 ether, 1);

        // Only the part above the factory seed can be spent: 1.0 WETH held, 0.1 is seed
        vm.expectRevert(YuzuCartridge.SeedReserveBreached.selector);
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.95 ether, 1);

        // A router that takes half the input: the rest goes straight back to the vault
        tierBRouter.set(1000e18, 5000, address(0));
        uint256 out = cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 5e18);
        assertEq(out, 5e18);
        assertEq(weth.balanceOf(address(vault)), 0.995 ether);
        assertEq(weth.balanceOf(address(cartridge)), 0);
        assertEq(weth.allowance(address(cartridge), address(tierBRouter)), 0);
        tierBRouter.set(1000e18, 10000, address(0));

        // BUY ONLY: a Tier B token cannot be the input, here or anywhere
        vm.expectRevert(_notAllowed(address(think), address(weth)));
        cartridge.executeTierBSwap(1, address(think), address(weth), 1e18, 1);
        vm.expectRevert(_notAllowed(address(think), address(think)));
        cartridge.executeTierBSwap(1, address(think), address(think), 1e18, 1);
        vm.stopPrank();
        // ...because the vault itself refuses to hand an unpriced asset to the cartridge
        vm.prank(address(cartridge));
        vm.expectRevert(YuzuAccount.UnpricedOrSeedAssetInFastLane.selector);
        vault.pullSlot2Asset(address(think), 1e18, address(cartridge));

        // The router does not enforce the minimum: the cartridge does, on the vault's own balance
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(YuzuCartridge.TierBOutputShort.selector, 10e18, 10e18 + 1));
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 10e18 + 1);

        // A router that sends the output somewhere else: the vault received nothing, everything rolls back
        tierBRouter.set(1000e18, 10000, thief);
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(YuzuCartridge.TierBOutputShort.selector, 0, 1));
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 1);
        assertEq(think.balanceOf(thief), 0);
        assertEq(weth.balanceOf(address(vault)), 0.995 ether);
        tierBRouter.set(1000e18, 10000, address(0));

        // Removing the route closes it at once, even with the token still flagged
        vm.prank(multisig);
        registry.removeRoute(address(weth), address(think));
        assertTrue(registry.isTierBToken(address(think)));
        vm.prank(owner);
        vm.expectRevert();
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 1);
    }

    // ------------------------------------------------------------------ rolling 24h cap (not in the handoff)

    function test_TierB_Rolling24hCap_IsTheVaultsLossBudget() public {
        _flagThink();
        assertEq(vault.lossBudgetBps(), 300);

        // $100 of a $3,000 Liquid NAV is 334 bps: over the 3.00% budget in one shot
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(YuzuCartridge.TierBDailyCapExceeded.selector, 334, 300));
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.05 ether, 1);

        // $80 is 267 bps: allowed
        vm.prank(owner);
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.04 ether, 1);
        assertEq(cartridge.tierBUsedBps(1), 267);
        assertEq(lens.getLiquidNavUsd(address(vault)), 2920e18);

        // Another $20 (69 bps of the $2,920 left) would make 336
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(YuzuCartridge.TierBDailyCapExceeded.selector, 336, 300));
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 1);

        // 12 hours later half the budget has refilled: 267 - 150 = 117, plus 69 = 186
        _warp(12 hours);
        vm.prank(owner);
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 1);
        assertEq(cartridge.tierBUsedBps(1), 186);
        assertEq(think.balanceOf(address(vault)), 50e18);
    }

    // ------------------------------------------------------------------ RAM-tier desk fee

    function test_DeskFee_RateFollowsRamTier_OnlyForTheRegisteredVault() public {
        uint8[7] memory tiers = [0, 1, 2, 3, 4, 5, 9];
        uint256[7] memory bps = [uint256(25), 25, 20, 15, 10, 5, 5];
        for (uint256 i = 0; i < tiers.length; i++) {
            socketBay.setTier(1, tiers[i]);
            assertEq(companion.deskFeeBpsFor(address(vault)), bps[i]);
        }

        // Unit #1 is Tier 5 here (set to 9, read as 5). Nobody else gets its rate.
        assertEq(companion.deskFeeBpsFor(stranger), 25, "an EOA");
        assertEq(companion.deskFeeBpsFor(address(this)), 25, "a contract with no tokenId()");
        FakeVault fake = new FakeVault();
        assertEq(companion.deskFeeBpsFor(address(fake)), 25, "a contract that claims unit #1 but is not its vault");
    }

    function test_DeskFee_Tier5Swap_Charges5Bps_Split70_20_10() public {
        socketBay.setTier(1, 5);
        bytes[] memory emptyPyth;

        // 0.1 WETH -> USDG: 0.05% = 0.00005 WETH fee, taken on the WETH leg
        vm.prank(owner);
        vault.executeTier1Swap(address(weth), address(usdg), 0.1 ether, emptyPyth);

        assertEq(weth.balanceOf(address(distributor)), 0.000035 ether, "70% to the reward pool");
        assertEq(treasury.buybackWeth(), 0.00001 ether, "20% to the buyback");
        assertEq(treasury.treasuryWeth(), 0.000005 ether, "10% to Treasury funds");
        // 0.09995 WETH = $199.90 -> 199.9 USDG fair, less the mock router's 0.30%
        assertEq(usdg.balanceOf(address(vault)), 1000e6 + 199_300_300);
        assertEq(weth.balanceOf(address(companion)), 0);
    }
}
