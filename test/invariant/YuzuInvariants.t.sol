// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ADDED 2026-11-28 (pre-audit freeze gate step 2): stateful invariant suite. Local mocks only, src untouched.

import {Test, console} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {Yuzu98v2} from "../../src/Yuzu98v2.sol";
import {YuzuDistributor} from "../../src/YuzuDistributor.sol";
import {YuzuSeeder} from "../../src/YuzuSeeder.sol";
import {YuzuAccount} from "../../src/YuzuAccount.sol";
import {YuzuAccountCompanion} from "../../src/YuzuAccountCompanion.sol";
import {YuzuCartridge} from "../../src/YuzuCartridge.sol";
import {YuzuRegistry} from "../../src/YuzuRegistry.sol";
import {SeedMode as SeedMode3} from "../../src/interfaces/IYuzuPhase3Interfaces.sol";
import {SeedMode as SeedMode4} from "../../src/interfaces/IYuzuPhase4Interfaces.sol";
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
} from "../mocks/Phase3Mocks.sol";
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
} from "../mocks/Phase4Mocks.sol";
import {MockSocketBayI} from "../mocks/IntegrationMocks.sol";
import {DistributorHandler, VaultHandler} from "./YuzuInvariantHandler.sol";

/// @notice Distributor WETH ledger. Real Yuzu98v2, YuzuSeeder, YuzuDistributor; Phase-3 mocks elsewhere.
contract YuzuDistributorInvariants is Test {
    Yuzu98v2 mainframe;
    YuzuDistributor distributor;
    YuzuSeeder seeder;
    MockWETH3 weth;
    MockERC20 yuzu;
    MockLens3 lens;
    MockSocketBay3 socketBay;
    MockVault3 vault0;
    MockVault3 vault1;
    MockVault3 vault2;
    DistributorHandler h;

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
        vault0 = new MockVault3();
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

        bytes[] memory emptyPyth;
        seeder.commissionFounderUnitZero{value: 0.15 ether}(address(0xF00D), address(0x10), address(0x20), emptyPyth);

        address user1 = address(0x1111);
        vm.deal(user1, 1 ether);
        vm.prank(user1);
        seeder.commissionMainframe{value: 0.4 ether}(2, SeedMode3.US_BASKET, address(0xABCD), address(0x9999), emptyPyth);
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

        h = new DistributorHandler(distributor, weth, lens, socketBay, address(vault1), address(vault2));
        bytes4[] memory s = new bytes4[](13);
        s[11] = h.claimAll.selector;
        s[12] = h.warpAndSweepExpiredEpoch.selector;
        s[9] = h.epochTick.selector;
        s[10] = h.epochTick.selector; // weighted x2
        s[0] = h.fund.selector;
        s[1] = h.warp.selector;
        s[2] = h.warpToNextBoundary.selector;
        s[3] = h.setNav.selector;
        s[4] = h.setTier.selector;
        s[5] = h.checkpoint.selector;
        s[6] = h.finalize.selector;
        s[7] = h.claim.selector;
        s[8] = h.sweep.selector;
        targetSelector(StdInvariant.FuzzSelector({addr: address(h), selectors: s}));
        targetContract(address(h));
    }

    /// Strict: totalUnclaimedWeth == ghostReleased - ghostClaimed - ghostSwept (written as a sum, so an
    /// over-claim shows as a mismatch instead of an underflow panic).
    function invariant_UnclaimedWethLedgerExact() public view {
        assertEq(
            distributor.totalUnclaimedWeth() + h.ghostClaimed() + h.ghostSwept(),
            h.ghostReleased(),
            "totalUnclaimedWeth != released - claimed - swept"
        );
    }

    function invariant_WethBalanceBacksUnclaimed() public view {
        assertGe(weth.balanceOf(address(distributor)), distributor.totalUnclaimedWeth(), "WETH under-backed");
    }

    function invariant_PerEpochClaimedNeverExceedsReleased() public view {
        uint256 cur = distributor.currentEpoch();
        if (cur > 200) cur = 200;
        for (uint256 e = 1; e <= cur; e++) {
            (,,, uint256 rel,,, uint256 cl,,,) = distributor.epochPools(e);
            assertLe(cl, rel, "epoch over-claimed");
        }
    }

    function afterInvariant() public view {
        console.log("DIST ok/revert: checkpoint", h.nCheckpointOk(), h.nCheckpointRevert());
        console.log("DIST ok/revert: finalize", h.nFinalizeOk(), h.nFinalizeRevert());
        console.log("DIST ok/revert: claim", h.nClaimOk(), h.nClaimRevert());
        console.log("DIST ok/revert: sweep", h.nSweepOk(), h.nSweepRevert());
        console.log("DIST fund / skipped", h.nFund(), h.nSkipped());
        console.log("DIST ghost released / claimed", h.ghostReleased(), h.ghostClaimed());
        console.log("DIST ghost swept / epoch", h.ghostSwept(), distributor.currentEpoch());
        console.log("DIST sweep warps", h.nSweepWarp());
    }
}

/// @notice Vault loss budget + seed reserve. Real YuzuAccount, YuzuAccountCompanion, YuzuCartridge, YuzuRegistry.
contract YuzuVaultInvariants is Test {
    YuzuAccount vault;
    MockWETH4 weth;
    MockERC20_4 usdg;
    MockRouter4 router;
    VaultHandler h;

    address owner = address(0x1111);
    address seederAddr = address(0x5EED);
    address multisig = address(0x5AFE);

    function setUp() public {
        vm.warp(1_760_000_000);

        weth = new MockWETH4();
        MockERC20_4 yuzu = new MockERC20_4("Yuzu", "YUZU", 18);
        usdg = new MockERC20_4("Global Dollar", "USDG", 6);

        MockPyth4 pyth = new MockPyth4();
        MockMainframe4 mainframe = new MockMainframe4();
        MockLens4 lens = new MockLens4();
        lens.addAsset(address(weth), 2000e18, 18);
        lens.addAsset(address(usdg), 1e18, 6);
        router = new MockRouter4(lens);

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
        YuzuRegistry.InitialRouteInput[] memory routes = new YuzuRegistry.InitialRouteInput[](2);
        routes[0] = YuzuRegistry.InitialRouteInput({
            tokenIn: address(weth), tokenOut: address(usdg), route: YuzuRegistry.Route(address(router), 1, "", true)
        });
        routes[1] = YuzuRegistry.InitialRouteInput({
            tokenIn: address(usdg), tokenOut: address(weth), route: YuzuRegistry.Route(address(router), 1, "", true)
        });
        YuzuRegistry registry = new YuzuRegistry(multisig, assets, routes);

        MockSocketBayI socketBay = new MockSocketBayI(yuzu, weth);
        MockDistributor4 distributor = new MockDistributor4();
        MockTreasury4 treasury = new MockTreasury4(weth, address(distributor));
        MockHook4 hook = new MockHook4();

        YuzuCartridge cartridge = new YuzuCartridge(
            address(mainframe), address(socketBay), address(lens), address(registry), address(treasury), address(weth)
        );
        YuzuAccountCompanion companion = new YuzuAccountCompanion(
            address(mainframe), address(lens), address(registry), address(socketBay), address(distributor),
            address(treasury), address(weth), address(yuzu)
        );
        vault = new YuzuAccount(
            address(mainframe), address(lens), address(registry), address(socketBay), address(distributor),
            address(treasury), address(hook), address(pyth), address(weth), address(yuzu), seederAddr,
            address(cartridge), address(0xDEF0), address(companion)
        );

        mainframe.setUnit(1, owner, address(vault));
        vm.startPrank(seederAddr);
        vault.initializeFromSeeder(1, address(0x6A6A), address(0x9999));
        weth.mint(address(vault), 0.1 ether);
        vault.recordSeed(address(weth), 0.1 ether, SeedMode4.US_BASKET);
        vm.stopPrank();
        weth.mint(address(vault), 0.9 ether);
        usdg.mint(address(vault), 1000e6);
        socketBay.setTier(1, 1);

        h = new VaultHandler(vault, weth, usdg, router, owner, seederAddr);
        bytes4[] memory s = new bytes4[](7);
        s[6] = h.lowerBelowUsed.selector;
        s[0] = h.swapWethToUsdg.selector;
        s[1] = h.swapUsdgToWeth.selector;
        s[2] = h.lowerBudget.selector;
        s[3] = h.setSlippage.selector;
        s[4] = h.warp.selector;
        s[5] = h.refurb.selector;
        targetSelector(StdInvariant.FuzzSelector({addr: address(h), selectors: s}));
        targetContract(address(h));
    }

    /// Fence F5: no successful swap may leave the 24h meter above the budget, including right after the
    /// budget was lowered under the live meter.
    function invariant_NoSwapLeavesLossMeterOverBudget() public view {
        assertEq(h.ghostSwapLeftUsedOverBudget(), 0, "swap succeeded with lossUsedBps > lossBudgetBps");
    }

    /// Without the Guardian the budget only moves down, and never below the 0.50% floor.
    function invariant_LossBudgetBoundedAndMonotoneDown() public view {
        uint16 b = vault.lossBudgetBps();
        assertGe(b, 50, "below MIN_LOSS_BUDGET_BPS");
        assertLe(b, 500, "above MAX_LOSS_BUDGET_BPS");
        assertEq(uint256(b), h.ghostBudgetCeiling(), "budget moved without lowerLimits");
    }

    /// Post-refurb seedUnits equal exactly the new legs (old record cleared, not added to).
    function invariant_SeedUnitsMatchLatestRefurb() public view {
        assertEq(vault.seedUnits(address(weth)), h.ghostSeedWeth(), "seedUnits(WETH)");
        assertEq(vault.seedUnits(address(usdg)), h.ghostSeedUsdg(), "seedUnits(USDG)");
    }

    /// The seed is never spent by a swap.
    function invariant_SeedReserveHeld() public view {
        assertGe(weth.balanceOf(address(vault)), vault.seedUnits(address(weth)), "WETH seed breached");
        assertGe(usdg.balanceOf(address(vault)), vault.seedUnits(address(usdg)), "USDG seed breached");
    }

    function afterInvariant() public view {
        console.log("VAULT swaps ok/revert", h.nSwapOk(), h.nSwapRevert());
        console.log("VAULT lower / downEdgeHits", h.nLower(), h.downEdgeHits());
        console.log("VAULT refurbs / skipped", h.nRefurb(), h.nSkipped());
        console.log("VAULT budget / used", vault.lossBudgetBps(), vault.lossUsedBps());
    }
}
