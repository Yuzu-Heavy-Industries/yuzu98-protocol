// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {Yuzu98v2} from "../src/Yuzu98v2.sol";
import {YuzuDistributor} from "../src/YuzuDistributor.sol";
import {YuzuSeeder} from "../src/YuzuSeeder.sol";
import {SeedMode, BoltState} from "../src/interfaces/IYuzuPhase3Interfaces.sol";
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

contract YuzuPhase3Test is Test {
    Yuzu98v2 mainframe;
    YuzuDistributor distributor;
    YuzuSeeder seeder;

    MockWETH3 weth;
    MockERC20 yuzu;
    MockERC20 kbtc;
    MockERC20 usdg;
    MockERC20 wspyx;

    MockPyth3 pyth;
    MockLens3 lens;
    MockRouter3 router;
    MockRegistry3 registry;
    MockSocketBay3 socketBay;
    MockTreasury3 treasury;
    MockCartridge3 cartridge;

    MockVault3 vault0;
    MockVault3 vault1;
    MockVault3 vault2;

    address founder = address(0xF00D);
    address user1 = address(0x1111);
    address user2 = address(0x2222);
    address guardian1 = address(0xABCD);
    address recovery1 = address(0x9999);

    function setUp() public {
        vm.warp(1_760_000_000);
        vm.roll(100);

        weth = new MockWETH3();
        yuzu = new MockERC20("Yuzu", "YUZU", 18);
        kbtc = new MockERC20("Kraken BTC", "kBTC", 8);
        usdg = new MockERC20("Global Dollar", "USDG", 6);
        wspyx = new MockERC20("Wrapped SPYx", "wSPYx", 18);

        pyth = new MockPyth3();
        lens = new MockLens3();
        lens.setAssetPrice(address(weth), 2000e18, 18);
        lens.setAssetPrice(address(kbtc), 100_000e18, 8);
        lens.setAssetPrice(address(usdg), 1e18, 6);
        lens.setAssetPrice(address(wspyx), 600e18, 18);

        router = new MockRouter3(lens);
        registry = new MockRegistry3(address(router));
        socketBay = new MockSocketBay3();
        treasury = new MockTreasury3(yuzu);
        cartridge = new MockCartridge3();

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
            address(mainframe),
            address(socketBay),
            address(treasury),
            address(lens),
            address(pyth),
            address(weth),
            address(yuzu),
            7 days
        );

        seeder = new YuzuSeeder(
            address(mainframe),
            address(socketBay),
            address(treasury),
            address(distributor),
            address(lens),
            address(registry),
            address(pyth),
            address(weth),
            address(yuzu),
            address(kbtc),
            address(usdg),
            address(wspyx)
        );

        mainframe.configureCore(address(seeder), address(treasury), address(cartridge), address(0));
        yuzu.mint(address(seeder), 150_100_000e18);

        // Commission #0000 at deployment
        bytes[] memory emptyPyth;
        vm.deal(founder, 10 ether);
        // CHANGE (2026-11-18): #0000 may only be commissioned by the Seeder's deployer (this test contract).
        // The wiring is done and #0000 is not minted yet, which is the front-run window: an outsider is refused.
        vm.deal(address(0xBAD), 1 ether);
        vm.prank(address(0xBAD));
        vm.expectRevert(YuzuSeeder.OnlyDeployer.selector);
        seeder.commissionFounderUnitZero{value: 0.15 ether}(address(0xBAD), address(0x10), address(0x20), emptyPyth);
        seeder.commissionFounderUnitZero{value: 0.15 ether}(founder, address(0x10), address(0x20), emptyPyth);
    }

    function test_Commissioning_4WaySplit_AndOracleCheckedSeed() public {
        bytes[] memory emptyPyth;
        vm.deal(user1, 1 ether);
        vm.prank(user1);
        seeder.commissionMainframe{value: 0.15 ether}(1, SeedMode.US_BASKET, guardian1, recovery1, emptyPyth);

        assertEq(mainframe.ownerOf(1), user1);
        assertEq(mainframe.commissionedCount(), 2);
        assertEq(socketBay.ramTier(1), 1);

        // Check 4-way ETH split across #0000 and #0001 (2 units):
        // - Distributor: 2 * 0.0075 = 0.0150 WETH (2026-12-12)
        // - Treasury LP: 2 * 0.0225 = 0.0450 WETH
        // - Treasury Funds: 2 * 0.0450 = 0.0900 WETH (50/30/15/5, 2026-12-12)
        assertEq(weth.balanceOf(address(distributor)), 0.0150 ether);
        assertEq(treasury.lpWethReceived(), 0.0450 ether);
        assertEq(treasury.treasuryWethReceived(), 0.0900 ether);

        // Check Unit #1 US_BASKET seed: 0.0300 WETH + kBTC + USDG
        assertEq(vault1.seedUnits(address(weth)), 0.0300 ether);
        assertGt(vault1.seedUnits(address(kbtc)), 0);
        assertGt(vault1.seedUnits(address(usdg)), 0);
    }

    function test_CommitReveal_2BlockUnsealing_AndMissedWindowFallback() public {
        bytes[] memory emptyPyth;
        vm.deal(user1, 1 ether);
        vm.prank(user1);
        seeder.commissionMainframe{value: 0.40 ether}(2, SeedMode.NON_US_XSTOCK, guardian1, recovery1, emptyPyth);

        // Unit #1 commits at block 100 -> target block is 102
        vm.prank(user1);
        mainframe.commitUnseal(1);
        assertEq(mainframe.unsealCommitBlock(1), 102);

        // Cannot bolt or transfer while unseal commit is pending
        vm.prank(address(vault1));
        vm.expectRevert(Yuzu98v2.PendingUnsealCommit.selector);
        mainframe.boltForSaleFromVault(1);

        // Reveal at block 103 (earliest valid block > 102)
        vm.roll(103);
        mainframe.revealUnseal(1);
        assertGt(mainframe.grade(1), 0);

        // Unit #2 commits and misses the 256-block window -> resolves to Grade 1 (PRODUCTION)
        vm.prank(user1);
        mainframe.commitUnseal(2);
        vm.roll(500); // > 256 blocks later, blockhash == 0
        mainframe.revealUnseal(2);
        assertEq(mainframe.grade(2), mainframe.GRADE_PRODUCTION());
    }

    function test_ListingBolt_24hCooldowns_NoUnitInVault_AndRecoveryTransfer() public {
        bytes[] memory emptyPyth;
        vm.deal(user1, 1 ether);
        vm.prank(user1);
        seeder.commissionMainframe{value: 0.15 ether}(1, SeedMode.US_BASKET, guardian1, recovery1, emptyPyth);

        // Unbolted transfer reverts
        vm.prank(user1);
        vm.expectRevert(Yuzu98v2.TransferRequiresBoltedState.selector);
        mainframe.transferFrom(user1, user2, 1);

        // Open Slot-2 calls block bolting for sale
        cartridge.setOpenCalls(1, true);
        vm.prank(address(vault1));
        vm.expectRevert(Yuzu98v2.OpenSlot2CallsExist.selector);
        mainframe.boltForSaleFromVault(1);

        // However, guardianRecoveryTransfer works EVEN when unbolted AND with open Slot-2 calls!
        mainframe.guardianRecoveryTransfer(1, recovery1, block.timestamp + 1 hours, hex"1234");
        assertEq(mainframe.ownerOf(1), recovery1);
        assertEq(vault1.resetCount(), 1);
        assertEq(cartridge.policyClearedCount(1), 1);

        // Clear open calls, bolt from recovery1, and test that transferring into a YUZU-98 vault reverts
        cartridge.setOpenCalls(1, false);
        vm.prank(address(vault1));
        mainframe.boltForSaleFromVault(1);

        vm.prank(recovery1);
        vm.expectRevert(Yuzu98v2.NoUnitInVault.selector);
        mainframe.transferFrom(recovery1, address(vault0), 1);

        // Force-unbolt starts 24h re-bolt cooldown
        vm.prank(address(vault1));
        mainframe.guardianForceUnbolt(1);
        assertEq(uint8(mainframe.boltState(1)), uint8(BoltState.UNBOLTED));

        vm.prank(address(vault1));
        vm.expectRevert();
        mainframe.boltForSaleFromVault(1);

        vm.warp(block.timestamp + 24 hours + 1);
        vm.prank(address(vault1));
        mainframe.boltForSaleFromVault(1);
        assertEq(uint8(mainframe.boltState(1)), uint8(BoltState.BOLTED));
    }

    function test_Distributor_EpochCheckpoints_OutflowRatchet_And26WeekFarmCredit() public {
        bytes[] memory emptyPyth;
        vm.warp(1_760_572_800); // 2026-11-27: the first public mint lands on a 7-day boundary, so Epoch 1 opens exactly 7 days later and is a farm epoch
        vm.deal(user1, 1 ether);
        vm.prank(user1);
        seeder.commissionMainframe{value: 0.15 ether}(1, SeedMode.US_BASKET, guardian1, recovery1, emptyPyth);

        // Unseal Unit #1
        vm.prank(user1);
        mainframe.commitUnseal(1);
        vm.roll(105);
        mainframe.revealUnseal(1);

        // Set Liquid NAV of Unit #1 to $8,000
        lens.setVaultNav(address(vault1), 8000e18);

        // Warp to Epoch 1 opening boundary
        distributor.syncEpoch1Start();
        uint256 ep1Start = distributor.epoch1Start();
        vm.warp(ep1Start + 10 minutes);
        assertEq(distributor.currentEpoch(), 1);

        // Opening checkpoint for Unit #1 in Epoch 1
        distributor.checkpoint(1);
        assertEq(distributor.qualifyingNav(1, 1), 8000e18);

        // Mid-epoch Priced ERC-20 withdrawal reduces NAV to $5,000 -> noteOutflow ratchets qualifyingNav down to $5,000
        vm.warp(ep1Start + 3 days);
        vm.prank(address(vault1));
        distributor.noteOutflow(1, 5000e18);
        assertEq(distributor.qualifyingNav(1, 1), 5000e18);

        // Deposit back to $9,000 before Epoch 1 closes -> qualifyingNav stays at the minimum ($5,000)!
        lens.setVaultNav(address(vault1), 9000e18);

        // Warp to Epoch 2 opening boundary (closes Epoch 1)
        uint256 ep2Start = ep1Start + 7 days;
        vm.warp(ep2Start + 10 minutes);
        assertEq(distributor.currentEpoch(), 2);

        // What if an outflow happens inside the 6h boundary window BEFORE checkpoint(1) is called?
        // Our v4.9 fix updates the unclosed Epoch 1 record!
        vm.prank(address(vault1));
        distributor.noteOutflow(1, 4000e18);
        assertEq(distributor.qualifyingNav(1, 1), 4000e18);

        lens.setVaultNav(address(vault1), 4000e18);
        distributor.checkpoint(1);
        assertTrue(distributor.isClosed(1, 1));
        assertGt(distributor.unitWeight(1, 1), 0);

        // Warp past the 6h checkpoint window and claim Epoch 1 rewards
        vm.warp(ep2Start + 6 hours + 1);
        distributor.claim(1, 1, emptyPyth);

        // Vault1 received WETH reward and auto-compound hook `onRewardPaid` was called
        assertGt(vault1.lastRewardPaid(), 0);
        // Unit #1 earned 1,000,000 $YUZU of 26-week locked farm credit
        assertEq(distributor.farmCredit(1, 1), 1_000_000e18);

        // Cannot unlock farm credit before 26 epochs
        vm.expectRevert(YuzuDistributor.NothingToClaim.selector);
        distributor.releaseCredit(1);

        // Warp 26 epochs forward (Epoch 27) and unlock farm credit to vault1
        vm.warp(ep1Start + 26 * 7 days + 1);
        uint256 unlocked = distributor.releaseCredit(1);
        assertEq(unlocked, 1_000_000e18);
        assertEq(yuzu.balanceOf(address(vault1)), 1_000_000e18);
    }

    // ADDED 2026-11-27 (handoff Change 2): Eco Farm countdown.
    function test_EcoFarmCountdown_NoFarmWeightBeforeStart_RewardPoolWeightFromEpoch1() public {
        bytes[] memory emptyPyth;
        // First public mint 3 days after a 7-day boundary: Epoch 1 opens 4 days later, before the farm start.
        uint256 boundary = 1_760_572_800;
        vm.warp(boundary + 3 days);
        vm.deal(user1, 1 ether);
        vm.prank(user1);
        seeder.commissionMainframe{value: 0.15 ether}(1, SeedMode.US_BASKET, guardian1, recovery1, emptyPyth);
        vm.prank(user1);
        mainframe.commitUnseal(1);
        vm.roll(105);
        mainframe.revealUnseal(1);
        lens.setVaultNav(address(vault1), 8000e18);

        distributor.syncEpoch1Start();
        uint256 ep1Start = distributor.epoch1Start();
        assertEq(ep1Start, boundary + 7 days, "Epoch 1 opens on the next 7-day boundary");
        assertEq(distributor.ecoFarmStartTime(), boundary + 3 days + 7 days, "farm opens 7 days after the first public mint");
        assertFalse(distributor.isFarmEpoch(1), "Epoch 1 opens before the farm start");
        assertTrue(distributor.isFarmEpoch(2), "Epoch 2 opens after the farm start");

        vm.warp(ep1Start + 10 minutes);
        distributor.checkpoint(1);
        vm.warp(ep1Start + 7 days + 10 minutes);
        distributor.checkpoint(1); // closes Epoch 1, opens Epoch 2
        assertGt(distributor.unitWeight(1, 1), 0, "reward-pool weight from Epoch 1");
        assertEq(distributor.unitFarmWeight(1, 1), 0, "no farm weight in Epoch 1");

        vm.warp(ep1Start + 7 days + 6 hours + 1);
        distributor.claim(1, 1, emptyPyth);
        assertGt(vault1.lastRewardPaid(), 0, "WETH reward paid for Epoch 1");
        assertEq(distributor.farmCredit(1, 1), 0, "no farm credit for Epoch 1");

        vm.warp(ep1Start + 14 days + 10 minutes);
        distributor.checkpoint(1); // closes Epoch 2
        assertGt(distributor.unitFarmWeight(2, 1), 0, "farm weight in Epoch 2");
        vm.warp(ep1Start + 14 days + 6 hours + 1);
        distributor.claim(2, 1, emptyPyth);
        assertEq(distributor.farmCredit(2, 1), 1_000_000e18, "farm credit for Epoch 2");

        // #0000 never earns farm weight
        assertEq(distributor.foundingSerialMultiplierBps(0), 0);
    }

    function test_EcoFarmCountdown_ConstructorAcceptsOnly7To14Days() public {
        vm.expectRevert(YuzuDistributor.InvalidEcoFarmCountdown.selector);
        new YuzuDistributor(
            address(mainframe), address(socketBay), address(treasury), address(lens), address(pyth), address(weth), address(yuzu), 7 days - 1
        );
        vm.expectRevert(YuzuDistributor.InvalidEcoFarmCountdown.selector);
        new YuzuDistributor(
            address(mainframe), address(socketBay), address(treasury), address(lens), address(pyth), address(weth), address(yuzu), 14 days + 1
        );
        YuzuDistributor ok = new YuzuDistributor(
            address(mainframe), address(socketBay), address(treasury), address(lens), address(pyth), address(weth), address(yuzu), 14 days
        );
        assertEq(ok.ecoFarmCountdown(), 14 days);
    }

    // ADDED 2026-11-27 (handoff section 1.2): refurbishment costs 0.090 ETH = 0.075 seed + 0.0075 reward pool
    // + 0.0075 Treasury funds, plus 150,000 $YUZU from the caller's wallet. Nothing goes to the LP reserve.
    function test_Refurbishment_0090Eth_SeedPoolTreasury() public {
        bytes[] memory emptyPyth;
        vm.deal(user1, 1 ether);
        vm.prank(user1);
        seeder.commissionMainframe{value: 0.15 ether}(1, SeedMode.US_BASKET, guardian1, recovery1, emptyPyth);

        vm.prank(address(vault1));
        mainframe.setGuttedFromVault(1);
        assertTrue(mainframe.isGutted(1));

        yuzu.mint(user1, 150_000e18);
        vm.prank(user1);
        yuzu.approve(address(seeder), 150_000e18);

        uint256 distBefore = weth.balanceOf(address(distributor));
        uint256 treasBefore = treasury.treasuryWethReceived();
        uint256 lpBefore = treasury.lpWethReceived();
        uint256 vaultWethBefore = weth.balanceOf(address(vault1));
        uint256 bayYuzuBefore = yuzu.balanceOf(address(socketBay));

        // Anything under the 0.090 ETH price is refused
        vm.prank(user1);
        vm.expectRevert(YuzuSeeder.InsufficientEthSent.selector);
        seeder.recommissionMainframe{value: 0.089 ether}(1, SeedMode.US_BASKET, emptyPyth);

        uint256 userEthBefore = user1.balance;
        vm.prank(user1);
        seeder.recommissionMainframe{value: 0.2 ether}(1, SeedMode.US_BASKET, emptyPyth);

        assertEq(userEthBefore - user1.balance, 0.090 ether, "charged exactly 0.090 ETH, excess refunded");
        assertEq(weth.balanceOf(address(distributor)) - distBefore, 0.0075 ether, "0.0075 to the reward pool");
        assertEq(treasury.treasuryWethReceived() - treasBefore, 0.0075 ether, "0.0075 to Treasury funds");
        assertEq(treasury.lpWethReceived(), lpBefore, "nothing to the LP reserve");
        assertEq(weth.balanceOf(address(vault1)) - vaultWethBefore, 0.030 ether, "WETH leg of the 0.075 seed");
        assertEq(yuzu.balanceOf(address(socketBay)) - bayYuzuBefore, 150_000e18, "replacement blade from the wallet");
        assertFalse(mainframe.isGutted(1), "unit restored");
        assertEq(address(seeder).balance, 0, "seeder keeps no ETH");
    }

    // ADDED (Final Freeze Patch 2026-11-27): the RAM-scaled qualifying NAV cap table.
    function test_Distributor_NavCapByRamTier_Table() public view {
        assertEq(distributor.navCapUsdForTier(0), 0);
        assertEq(distributor.navCapUsdForTier(1), 2_500e18);
        assertEq(distributor.navCapUsdForTier(2), 5_000e18);
        assertEq(distributor.navCapUsdForTier(3), 10_000e18);
        assertEq(distributor.navCapUsdForTier(4), 15_000e18);
        assertEq(distributor.navCapUsdForTier(5), 20_000e18);
        assertEq(distributor.navCapUsdForTier(6), 20_000e18);
    }

    // ADDED 2026-11-27 (pre-audit freeze gate step 2): end-to-end epoch run of the RAM-tier NAV cap.
    // Unit #1 sits at RAM Tier 1 with $8,000 Liquid NAV, unit #2 at Tier 5 with $50,000. Both go through a real
    // opening checkpoint, a closing checkpoint, finalizeEpoch and claim. Their closed weights must equal the
    // weight of exactly $2,500 and exactly $20,000, and the reward split must follow those weights.
    function test_Distributor_NavCap_EndToEnd_T1Clamps2500_T5Clamps20000() public {
        bytes[] memory emptyPyth;
        vm.warp(1_760_572_800);
        vm.deal(user1, 1 ether);
        vm.deal(user2, 1 ether);
        vm.prank(user1);
        seeder.commissionMainframe{value: 0.15 ether}(1, SeedMode.US_BASKET, guardian1, recovery1, emptyPyth);
        vm.prank(user2);
        seeder.commissionMainframe{value: 0.15 ether}(1, SeedMode.US_BASKET, guardian1, recovery1, emptyPyth); // quantity 1, becomes unit #2

        vm.prank(user1);
        mainframe.commitUnseal(1);
        vm.prank(user2);
        mainframe.commitUnseal(2);
        vm.roll(105);
        mainframe.revealUnseal(1);
        mainframe.revealUnseal(2);

        socketBay.setRamTier(1, 1);
        socketBay.setRamTier(2, 5);
        lens.setVaultNav(address(vault1), 8_000e18);
        lens.setVaultNav(address(vault2), 50_000e18);

        distributor.syncEpoch1Start();
        uint256 ep1Start = distributor.epoch1Start();
        vm.warp(ep1Start + 10 minutes);
        distributor.checkpoint(1);
        distributor.checkpoint(2);
        assertEq(distributor.openingRamTier(1, 1), 1);
        assertEq(distributor.openingRamTier(1, 2), 5);
        // the opening record keeps the full NAV; the cap applies when the epoch closes
        assertEq(distributor.qualifyingNav(1, 1), 8_000e18);
        assertEq(distributor.qualifyingNav(1, 2), 50_000e18);

        // a tier change mid-epoch must not lift the cap for this epoch
        vm.warp(ep1Start + 3 days);
        socketBay.setRamTier(1, 5);

        uint256 ep2Start = ep1Start + 7 days;
        vm.warp(ep2Start + 10 minutes);
        distributor.checkpoint(1);
        distributor.checkpoint(2);

        uint256 g1 = mainframe.gradeMultiplierBps(1);
        uint256 g2 = mainframe.gradeMultiplierBps(2);
        uint256 expected1 = (uint256(2_500e18) * g1 * 10000) / 1e8; // Tier 1 RAM multiplier 1.00x
        uint256 expected2 = (uint256(20_000e18) * g2 * 20000) / 1e8; // Tier 5 RAM multiplier 2.00x
        assertGt(g1, 0);
        assertGt(g2, 0);
        assertEq(distributor.unitWeight(1, 1), expected1, "T1 weight = $2,500 cap");
        assertEq(distributor.unitWeight(1, 2), expected2, "T5 weight = $20,000 cap");
        // uncapped NAV would have given more weight in both cases
        assertLt(expected1, (uint256(8_000e18) * g1 * 10000) / 1e8);
        assertLt(expected2, (uint256(50_000e18) * g2 * 20000) / 1e8);
        (, uint256 totalWeight,,,,,,,,) = distributor.epochPools(1);
        assertEq(totalWeight, expected1 + expected2, "epoch total weight");

        // finalize and claim: WETH paid to each vault follows the capped weights
        vm.warp(ep2Start + 6 hours + 1);
        uint256 w1Before = weth.balanceOf(address(vault1));
        uint256 w2Before = weth.balanceOf(address(vault2));
        distributor.claim(1, 1, emptyPyth);
        distributor.claim(1, 2, emptyPyth);
        uint256 paid1 = weth.balanceOf(address(vault1)) - w1Before;
        uint256 paid2 = weth.balanceOf(address(vault2)) - w2Before;
        assertGt(paid1, 0);
        assertGt(paid2, 0);
        // paid1 / paid2 == expected1 / expected2, up to rounding of 1 wei per claim
        assertApproxEqAbs(paid1 * expected2, paid2 * expected1, expected1 + expected2);
    }
}
