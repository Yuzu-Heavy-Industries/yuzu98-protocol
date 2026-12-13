// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ADDED 2026-11-28 (pre-audit freeze, gaps 1 + 2 and edge checks). Test-only, src untouched.

import {Test} from "forge-std/Test.sol";
import {YuzuAccount} from "../src/YuzuAccount.sol";
import {YuzuAccountCompanion} from "../src/YuzuAccountCompanion.sol";
import {YuzuCartridge} from "../src/YuzuCartridge.sol";
import {YuzuRegistry} from "../src/YuzuRegistry.sol";
import {Yuzu98v2} from "../src/Yuzu98v2.sol";
import {YuzuDistributor} from "../src/YuzuDistributor.sol";
import {YuzuSeeder} from "../src/YuzuSeeder.sol";
import {SeedMode as SeedMode4} from "../src/interfaces/IYuzuPhase4Interfaces.sol";
import {SeedMode as SeedMode3} from "../src/interfaces/IYuzuPhase3Interfaces.sol";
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
import {
    MockERC20,
    MockWETH3,
    MockPyth3,
    MockLens3,
    MockRouter3,
    MockRegistry3,
    MockSocketBay3,
    MockTreasury3,
    MockVault3,
    MockCartridge3
} from "./mocks/Phase3Mocks.sol";
import {MockTierBRouter} from "./YuzuFinalFreeze.t.sol";
import {YuzuPhase1Test} from "./YuzuPhase1.t.sol";

/// @notice Vault-side edges: Fence F5 downward budget edge, Tier B cap, 3-state bolt freeze.
///         Real YuzuAccount, YuzuAccountCompanion, YuzuCartridge, YuzuRegistry; the rest are mocks.
contract YuzuFreezeVaultEdgesTest is Test {
    uint256 constant T0 = 1_760_000_000;
    uint256 ts = T0;

    YuzuAccount vault;
    YuzuCartridge cartridge;
    YuzuRegistry registry;
    MockWETH4 weth;
    MockERC20_4 yuzu;
    MockERC20_4 usdg;
    MockERC20_4 think;
    MockMainframe4 mainframe;
    MockLens4 lens;
    MockRouter4 router;
    MockTierBRouter tierBRouter;
    MockSocketBayI socketBay;

    address owner = address(0x1111);
    address guardian = address(0x6A6A);
    address recovery = address(0x9999);
    address seeder = address(0x5EED);
    address multisig = address(0x5AFE);

    function setUp() public {
        vm.warp(T0);
        weth = new MockWETH4();
        yuzu = new MockERC20_4("Yuzu", "YUZU", 18);
        usdg = new MockERC20_4("Global Dollar", "USDG", 6);
        think = new MockERC20_4("Think", "THINK", 18);

        MockPyth4 pyth = new MockPyth4();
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
        YuzuRegistry.InitialRouteInput[] memory routes = new YuzuRegistry.InitialRouteInput[](3);
        routes[0] = YuzuRegistry.InitialRouteInput({
            tokenIn: address(weth), tokenOut: address(usdg), route: YuzuRegistry.Route(address(router), 1, "", true)
        });
        routes[1] = YuzuRegistry.InitialRouteInput({
            tokenIn: address(usdg), tokenOut: address(weth), route: YuzuRegistry.Route(address(router), 1, "", true)
        });
        routes[2] = YuzuRegistry.InitialRouteInput({
            tokenIn: address(weth), tokenOut: address(think), route: YuzuRegistry.Route(address(tierBRouter), 1, "", true)
        });
        registry = new YuzuRegistry(multisig, assets, routes);

        socketBay = new MockSocketBayI(yuzu, weth);
        MockDistributor4 distributor = new MockDistributor4();
        MockTreasury4 treasury = new MockTreasury4(weth, address(distributor));
        MockHook4 hook = new MockHook4();

        cartridge = new YuzuCartridge(
            address(mainframe), address(socketBay), address(lens), address(registry), address(treasury), address(weth)
        );
        YuzuAccountCompanion companion = new YuzuAccountCompanion(
            address(mainframe), address(lens), address(registry), address(socketBay), address(distributor),
            address(treasury), address(weth), address(yuzu)
        );
        vault = new YuzuAccount(
            address(mainframe), address(lens), address(registry), address(socketBay), address(distributor),
            address(treasury), address(hook), address(pyth), address(weth), address(yuzu), seeder,
            address(cartridge), address(0xDEF0), address(companion)
        );

        // Liquid NAV $3,000: 0.1 WETH seed + 0.9 WETH + 1,000 USDG, RAM Tier 1
        mainframe.setUnit(1, owner, address(vault));
        vm.startPrank(seeder);
        vault.initializeFromSeeder(1, guardian, recovery);
        weth.mint(address(vault), 0.1 ether);
        vault.recordSeed(address(weth), 0.1 ether, SeedMode4.US_BASKET);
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
        vm.prank(multisig);
        registry.queueOperation(keccak256(abi.encode("SET_TIER_B", address(think), true)), "tier b");
        _warp(48 hours);
        vm.prank(multisig);
        registry.setTierBToken(address(think), true);
    }

    function _lowerBudgetTo(uint16 b) internal {
        uint16 fast = vault.dailyFastLaneBps();
        uint256 cap = vault.slot4DailyFeeCap();
        vm.prank(owner);
        vault.lowerLimits(fast, b, cap);
    }

    /// Two ~85 bps losses. A Tier-1 swap cannot do this: F3 caps a swap at 20% of NAV and F8 caps its loss at 1% of
    /// the swap, so one Tier-1 swap moves the meter by at most ~20 bps. The run-fee buffer buy is the one path where
    /// the whole spend is a loss ($YUZU is unpriced), so it is what loads the meter here. Each call stays under F5's 1%.
    function _loadMeter() internal returns (uint256) {
        bytes[] memory e;
        vm.prank(owner);
        vault.buyRunFeeBuffer(0.0255 ether, 1_000e18, e); // spends 0.01275 WETH = $25.50 of $3,000 = 85 bps
        vm.prank(owner);
        vault.buyRunFeeBuffer(0.0255 ether, 1_000e18, e); // $25.50 of $2,974.50 = 86 bps (rounded up)
        return vault.lossUsedBps();
    }

    // ------------------------------------------------------------------ Gap 1: downward lossBudgetBps edge

    function test_Gap1_BudgetLoweredUnderLiveMeter_BlocksLossPathsUntilDecay() public {
        _flagThink();
        uint256 used = _loadMeter();
        assertEq(used, 171, "meter after two buffer buys");

        _lowerBudgetTo(50);
        assertEq(vault.lossBudgetBps(), 50);
        assertEq(vault.lossUsedBps(), 171, "lowerLimits does not touch the meter");

        bytes[] memory e;
        // Any Tier-1 swap reverts, even a near-zero-loss one: the meter is checked after decay, before the new loss
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.FenceF5LossBudgetExhausted.selector);
        vault.executeTier1Swap(address(weth), address(usdg), 0.01 ether, e);
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.FenceF5LossBudgetExhausted.selector);
        vault.buyRunFeeBuffer(0.002 ether, 100e18, e);

        // Tier B uses its OWN meter (tierBUsedBps) with the same size as lossBudgetBps. It is not blocked by the
        // loss meter: a buy over 50 bps reverts on the Tier B cap, a 34 bps buy goes through. Reported to founder.
        vm.prank(owner);
        vm.expectPartialRevert(YuzuCartridge.TierBDailyCapExceeded.selector);
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.01 ether, 1);
        vm.prank(owner);
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.005 ether, 1);
        assertLe(cartridge.tierBUsedBps(1), vault.lossBudgetBps());

        // The meter drains at lossBudgetBps per day, so lowering the budget also slows the refill:
        // 171 bps at 50 bps / day still blocks after 24h and after 48h.
        _warp(24 hours);
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.FenceF5LossBudgetExhausted.selector);
        vault.executeTier1Swap(address(weth), address(usdg), 0.01 ether, e);
        _warp(24 hours);
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.FenceF5LossBudgetExhausted.selector);
        vault.executeTier1Swap(address(weth), address(usdg), 0.01 ether, e);

        // After 2.5 days 125 bps have drained (171 -> 46), so a 1 bps swap fits under 50
        _warp(12 hours);
        vm.prank(owner);
        vault.executeTier1Swap(address(weth), address(usdg), 0.01 ether, e);
        assertLe(vault.lossUsedBps(), 50);
    }

    function test_Gap1_GuardianResetLossBudget_ZeroesMeter() public {
        _loadMeter();
        _lowerBudgetTo(50);
        bytes[] memory e;
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.FenceF5LossBudgetExhausted.selector);
        vault.executeTier1Swap(address(weth), address(usdg), 0.01 ether, e);

        vm.prank(owner);
        vm.expectRevert(YuzuAccount.OnlyGuardian.selector);
        vault.guardianResetLossBudget();

        vm.prank(guardian);
        vault.guardianResetLossBudget();
        assertEq(vault.lossUsedBps(), 0);

        vm.prank(owner);
        vault.executeTier1Swap(address(weth), address(usdg), 0.01 ether, e);
        assertLe(vault.lossUsedBps(), 50);
    }

    // ------------------------------------------------------------------ Tier B spend cap

    function test_TierBUsedNeverExceedsBudget_AcrossWarpsAndDownwardLimits() public {
        _flagThink();
        uint16[5] memory budgets = [uint16(300), 200, 120, 80, 50];
        uint256 ok;
        uint256 rev;
        for (uint256 i = 0; i < budgets.length; i++) {
            if (i > 0) _lowerBudgetTo(budgets[i]);
            for (uint256 j = 0; j < 4; j++) {
                vm.prank(owner);
                try cartridge.executeTierBSwap(1, address(weth), address(think), 0.02 ether, 1) {
                    ok++;
                    assertLe(cartridge.tierBUsedBps(1), vault.lossBudgetBps(), "tierBUsedBps over budget after a buy");
                } catch {
                    rev++;
                }
                _warp(5 hours);
            }
        }
        assertGt(ok, 0, "some buys landed");
        assertGt(rev, 0, "the cap fired");
        emit log_named_uint("tier B buys ok", ok);
        emit log_named_uint("tier B buys reverted", rev);
    }

    // ------------------------------------------------------------------ 3-state bolt freeze

    function test_BoltedAndUnbolting_FreezeSwapsFastLaneRamAndTierB() public {
        _flagThink();
        yuzu.mint(address(vault), 25_000e18);
        bytes[] memory e;
        for (uint8 s = 1; s <= 2; s++) { // 1 = BOLTED, 2 = UNBOLTING
            vm.mockCall(address(mainframe), abi.encodeWithSignature("boltState(uint256)", uint256(1)), abi.encode(s));
            vm.prank(owner);
            vm.expectRevert(YuzuAccount.VaultNotLive.selector);
            vault.executeTier1Swap(address(weth), address(usdg), 0.01 ether, e);
            vm.prank(owner);
            vm.expectRevert(YuzuAccount.VaultNotLive.selector);
            vault.withdrawFastLane(address(usdg), 1e6, owner, e);
            vm.prank(owner);
            vm.expectRevert(YuzuAccount.VaultNotLive.selector);
            vault.seatRamBlades(1);
            vm.prank(owner);
            vm.expectRevert(YuzuCartridge.VaultNotLive.selector);
            cartridge.executeTierBSwap(1, address(weth), address(think), 0.005 ether, 1);
        }
        vm.clearMockedCalls();

        // UNBOLTED again: the same calls work
        vm.prank(owner);
        vault.executeTier1Swap(address(weth), address(usdg), 0.01 ether, e);
        vm.prank(owner);
        cartridge.executeTierBSwap(1, address(weth), address(think), 0.005 ether, 1);
        vm.prank(owner);
        vault.seatRamBlades(1);
    }
}

/// @notice Distributor edges on the real Yuzu98v2 + YuzuSeeder + YuzuDistributor (Phase-3 mocks elsewhere).
contract YuzuFreezeDistributorEdgesTest is Test {
    Yuzu98v2 mainframe;
    YuzuDistributor distributor;
    YuzuSeeder seeder;
    MockWETH3 weth;
    MockERC20 yuzu;
    MockLens3 lens;
    MockSocketBay3 socketBay;
    MockVault3 vault1;
    MockVault3 vault2;
    address user1 = address(0x1111);
    bytes[] empty;

    function setUp() public {
        vm.warp(1_760_572_800);
        vm.roll(100);
        weth = new MockWETH3();
        yuzu = new MockERC20("Yuzu", "YUZU", 18);
        MockERC20 kbtc = new MockERC20("Kraken BTC", "kBTC", 8);
        MockERC20 usdg = new MockERC20("Global Dollar", "USDG", 6);
        MockERC20 wspyx = new MockERC20("Wrapped SPYx", "wSPYx", 18);
        MockPyth3 pyth = new MockPyth3();
        lens = new MockLens3();
        lens.setAssetPrice(address(weth), 2000e18, 18);
        lens.setAssetPrice(address(kbtc), 100_000e18, 8);
        lens.setAssetPrice(address(usdg), 1e18, 6);
        lens.setAssetPrice(address(wspyx), 600e18, 18);
        MockRouter3 router = new MockRouter3(lens);
        MockRegistry3 registry = new MockRegistry3(address(router));
        socketBay = new MockSocketBay3();
        MockTreasury3 treasury = new MockTreasury3(yuzu);
        MockCartridge3 cartridge = new MockCartridge3();

        mainframe = new Yuzu98v2();
        MockVault3 vault0 = new MockVault3();
        vault1 = new MockVault3();
        vault2 = new MockVault3();
        address[] memory vaults = new address[](3);
        vaults[0] = address(vault0);
        vaults[1] = address(vault1);
        vaults[2] = address(vault2);
        mainframe.registerVaultAddresses(0, vaults);

        distributor = new YuzuDistributor(
            address(mainframe), address(socketBay), address(treasury), address(lens), address(pyth),
            address(weth), address(yuzu), 7 days
        );
        seeder = new YuzuSeeder(
            address(mainframe), address(socketBay), address(treasury), address(distributor), address(lens),
            address(registry), address(pyth), address(weth), address(yuzu), address(kbtc), address(usdg),
            address(wspyx)
        );
        mainframe.configureCore(address(seeder), address(treasury), address(cartridge), address(0));
        yuzu.mint(address(seeder), 150_100_000e18);
        seeder.commissionFounderUnitZero{value: 0.15 ether}(address(0xF00D), address(0x10), address(0x20), empty);

        vm.deal(user1, 1 ether);
        vm.prank(user1);
        seeder.commissionMainframe{value: 0.4 ether}(2, SeedMode3.US_BASKET, address(0xABCD), address(0x9999), empty);
        vm.prank(user1);
        mainframe.commitUnseal(1);
        vm.prank(user1);
        mainframe.commitUnseal(2);
        vm.roll(105);
        mainframe.revealUnseal(1);
        mainframe.revealUnseal(2);

        socketBay.setRamTier(1, 1);
        socketBay.setRamTier(2, 5);
        lens.setVaultNav(address(vault1), 8_000e18);
        lens.setVaultNav(address(vault2), 50_000e18);
        weth.mint(address(distributor), 5 ether);
        distributor.syncEpoch1Start();
    }

    function _start(uint256 ep) internal view returns (uint256) {
        return distributor.epoch1Start() + (ep - 1) * 7 days;
    }

    function _cp(uint256 ep) internal {
        vm.warp(_start(ep) + 10 minutes);
        distributor.checkpoint(1);
        distributor.checkpoint(2);
    }

    function _relClaimed(uint256 e) internal view returns (uint256 rel, uint256 cl) {
        (,,, rel,,, cl,,,) = distributor.epochPools(e);
    }

    // ------------------------------------------------------------------ Gap 2: sweepExpiredEpoch

    function test_Gap2_SweepExpiredEpoch_StrictLedger_ClaimAfterExpiryReverts() public {
        _cp(1);
        _cp(2);
        vm.warp(_start(2) + 6 hours + 1);
        distributor.finalizeEpoch(1);
        (uint256 ghostReleased,) = _relClaimed(1);
        assertGt(ghostReleased, 0, "epoch 1 released WETH");

        uint256 b = weth.balanceOf(address(vault1));
        distributor.claim(1, 1, empty);
        uint256 ghostClaimed = weth.balanceOf(address(vault1)) - b;
        assertGt(ghostClaimed, 0, "unit 1 claimed");

        // Epoch 9 = 1 + CLAIM_EXPIRY_EPOCHS: still open
        vm.warp(_start(9) + 1);
        vm.expectRevert(YuzuDistributor.EpochWindowStillOpen.selector);
        distributor.sweepExpiredEpoch(1);

        vm.warp(_start(10) + 1);
        (uint256 rel, uint256 cl) = _relClaimed(1);
        uint256 ghostSwept = rel - cl;
        distributor.sweepExpiredEpoch(1);
        assertGt(ghostSwept, 0, "unit 2's share was swept");

        assertEq(distributor.totalUnclaimedWeth(), ghostReleased - ghostClaimed - ghostSwept, "strict ledger");
        assertEq(distributor.totalUnclaimedWeth(), 0);
        assertGe(weth.balanceOf(address(distributor)), distributor.totalUnclaimedWeth());

        vm.expectRevert(YuzuDistributor.ClaimExpired.selector);
        distributor.claim(1, 2, empty);
        vm.expectRevert(YuzuDistributor.NothingToClaim.selector);
        distributor.sweepExpiredEpoch(1);
    }

    // ------------------------------------------------------------------ RAM NAV cap monotonicity

    function test_NavCap_OpeningTierWins_NoMidEpochInflation() public {
        lens.setVaultNav(address(vault1), 12_000e18);
        _cp(1);
        vm.warp(_start(1) + 3 days);
        socketBay.setRamTier(1, 5); // T1 -> T5 mid-epoch
        _cp(2);

        uint256 g = mainframe.gradeMultiplierBps(1);
        assertGt(g, 0);
        uint256 capW = (uint256(2_500e18) * g * 10000) / 1e8; // opening cap $2,500 x grade x 1.00x
        assertLe(distributor.unitWeight(1, 1), capW, "no mid-epoch cap inflation");
        assertEq(distributor.unitWeight(1, 1), capW);

        // Epoch 2 opened at T5: cap $20,000, RAM 2.00x, NAV $12,000 under the cap
        _cp(3);
        assertEq(distributor.unitWeight(2, 1), (uint256(12_000e18) * g * 20000) / 1e8);
    }

    // ------------------------------------------------------------------ gutted weight

    function test_GuttedBeforeClose_ZeroWeight_UntilRefurbished() public {
        _cp(1);
        vm.warp(_start(1) + 2 days);
        vm.prank(address(vault1));
        mainframe.setGuttedFromVault(1);
        vm.prank(address(vault1));
        distributor.noteOutflow(1, 0); // the real vault records a 0-NAV outflow on a raid

        _cp(2); // closes epoch 1 for a gutted unit, opens epoch 2 at 0 NAV
        assertEq(distributor.unitWeight(1, 1), 0, "gutted before close: 0 weight");
        assertGt(distributor.unitWeight(1, 2), 0, "other unit unaffected");

        // Refurbish mid-epoch 2: 0.090 ETH + 150,000 $YUZU
        vm.warp(_start(2) + 1 days);
        yuzu.mint(user1, 150_000e18);
        vm.prank(user1);
        yuzu.approve(address(seeder), 150_000e18);
        vm.deal(user1, 1 ether);
        uint256 ethBefore = user1.balance;
        uint256 yuzuBefore = yuzu.balanceOf(user1);
        vm.prank(user1);
        seeder.recommissionMainframe{value: 0.2 ether}(1, SeedMode3.US_BASKET, empty);
        assertEq(ethBefore - user1.balance, 0.090 ether, "0.090 ETH");
        assertEq(yuzuBefore - yuzu.balanceOf(user1), 150_000e18, "150k YUZU");
        assertFalse(mainframe.isGutted(1));

        _cp(3); // epoch 2 was opened at 0 NAV while gutted: still 0
        assertEq(distributor.unitWeight(2, 1), 0, "epoch opened while gutted stays 0");
        _cp(4); // epoch 3 opened after the refurb
        assertGt(distributor.unitWeight(3, 1), 0, "weight back after refurbishment");
    }
}

/// @notice Real YuzuToken + real YuzuTreasury buyback (inherits the Phase-1 v4 setup; its tests re-run here).
contract YuzuFreezeTokenBurnTest is YuzuPhase1Test {
    function test_RealYuzuToken_FixedSupply_BuybackBurnsAllToDead() public {
        address dead = 0x000000000000000000000000000000000000dEaD;
        assertEq(yuzu.totalSupply(), 1_000_000_000e18);
        assertEq(yuzu.TOTAL_SUPPLY(), 1_000_000_000e18);
        assertEq(treasury.BURN_ADDRESS(), dead);

        vm.warp(block.timestamp + 90 days + 1);
        hook.liftGate();

        uint256 deadStart = yuzu.balanceOf(dead);
        uint256 total;
        for (uint256 i = 0; i < 3; i++) {
            _fundBuybackReserve(0.005 ether);
            uint256 before = yuzu.balanceOf(dead);
            uint256 treasYuzu = yuzu.balanceOf(address(treasury));
            (, uint256 bought) = treasury.executeBuyback();
            assertGt(bought, 0);
            assertEq(yuzu.balanceOf(dead) - before, bought, "100% of bought YUZU at 0xdEaD");
            assertEq(yuzu.balanceOf(address(treasury)), treasYuzu, "treasury keeps none");
            assertEq(yuzu.totalSupply(), 1_000_000_000e18, "supply fixed");
            total += bought;
            vm.warp(block.timestamp + 1 hours);
        }
        assertEq(yuzu.balanceOf(dead) - deadStart, total);

        // No mint path on the token
        (bool ok,) = address(yuzu).call(abi.encodeWithSignature("mint(address,uint256)", address(this), 1));
        assertFalse(ok, "no mint()");
        assertEq(yuzu.totalSupply(), 1_000_000_000e18);
    }
}
