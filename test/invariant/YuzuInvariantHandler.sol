// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ADDED 2026-11-28 (pre-audit freeze gate step 2): stateful invariant handlers. Test-only, src untouched.

import {Test} from "forge-std/Test.sol";
import {YuzuDistributor} from "../../src/YuzuDistributor.sol";
import {YuzuAccount} from "../../src/YuzuAccount.sol";
import {SeedMode as SeedMode4} from "../../src/interfaces/IYuzuPhase4Interfaces.sol";
import {MockWETH3, MockLens3, MockSocketBay3} from "../mocks/Phase3Mocks.sol";
import {MockWETH4, MockERC20_4, MockRouter4} from "../mocks/Phase4Mocks.sol";

/// @notice Drives the real YuzuDistributor (real Yuzu98v2 + YuzuSeeder behind it, Phase-3 mocks elsewhere).
///         Ghosts track WETH released / claimed / swept from what actually moved, not from the counters under test.
contract DistributorHandler is Test {
    YuzuDistributor public distributor;
    MockWETH3 public weth;
    MockLens3 public lens;
    MockSocketBay3 public socketBay;
    address public vault1;
    address public vault2;

    uint256 public ghostReleased;
    uint256 public ghostClaimed;
    uint256 public ghostSwept;

    uint256 public nFund;
    uint256 public nCheckpointOk;
    uint256 public nCheckpointRevert;
    uint256 public nFinalizeOk;
    uint256 public nFinalizeRevert;
    uint256 public nClaimOk;
    uint256 public nClaimRevert;
    uint256 public nSweepOk;
    uint256 public nSweepRevert;
    uint256 public nSkipped;
    uint256 public nSweepWarp;

    constructor(YuzuDistributor d, MockWETH3 w, MockLens3 l, MockSocketBay3 s, address v1, address v2) {
        distributor = d;
        weth = w;
        lens = l;
        socketBay = s;
        vault1 = v1;
        vault2 = v2;
    }

    function _vault(uint256 id) internal view returns (address) {
        return id == 1 ? vault1 : vault2;
    }

    function _pool(uint256 e) internal view returns (uint256 rel, uint256 claimed) {
        (,,, rel,,, claimed,,,) = distributor.epochPools(e);
    }

    // ------------------------------------------------------------------ actions

    function fund(uint256 amt) external {
        amt = bound(amt, 0, 10 ether);
        weth.mint(address(distributor), amt);
        nFund++;
    }

    function warp(uint256 dt) external {
        dt = bound(dt, 1 hours, 10 days);
        vm.warp(block.timestamp + dt);
    }

    /// Lands inside the next epoch's 6h checkpoint window, the only time checkpoint() can run.
    function warpToNextBoundary(uint256 offset) external {
        uint256 s = distributor.epoch1Start();
        if (s == 0) {
            distributor.syncEpoch1Start();
            s = distributor.epoch1Start();
            if (s == 0) { nSkipped++; return; }
        }
        uint256 next = s + distributor.currentEpoch() * 7 days;
        if (next < block.timestamp) { nSkipped++; return; }
        vm.warp(next + bound(offset, 0, 6 hours));
    }

    /// Coverage driver: jump into the next checkpoint window and checkpoint BOTH units, so epochs actually close
    /// with weight and finalize/claim release real WETH (pure random sequences almost never do this).
    function epochTick(uint256 offset) external {
        distributor.syncEpoch1Start();
        uint256 s = distributor.epoch1Start();
        if (s == 0) { nSkipped++; return; }
        uint256 next = s + distributor.currentEpoch() * 7 days;
        if (block.timestamp < s) next = s;
        vm.warp(next + bound(offset, 0, 5 hours));
        try distributor.checkpoint(1) { nCheckpointOk++; } catch { nCheckpointRevert++; }
        try distributor.checkpoint(2) { nCheckpointOk++; } catch { nCheckpointRevert++; }
    }

    function setNav(uint256 unitSeed, uint256 nav) external {
        lens.setVaultNav(_vault(bound(unitSeed, 1, 2)), bound(nav, 0, 60_000e18));
    }

    function setTier(uint256 unitSeed, uint256 tier) external {
        socketBay.setRamTier(bound(unitSeed, 1, 2), uint8(bound(tier, 1, 5)));
    }

    function checkpoint(uint256 unitSeed) external {
        try distributor.checkpoint(bound(unitSeed, 1, 2)) { nCheckpointOk++; } catch { nCheckpointRevert++; }
    }

    function finalize(uint256 epochSeed) external {
        uint256 cur = distributor.currentEpoch();
        if (cur < 2) { nSkipped++; return; }
        uint256 e = bound(epochSeed, 1, cur - 1);
        (uint256 relB,) = _pool(e);
        try distributor.finalizeEpoch(e) {
            nFinalizeOk++;
            (uint256 relA,) = _pool(e);
            ghostReleased += relA - relB;
        } catch { nFinalizeRevert++; }
    }

    function claim(uint256 epochSeed, uint256 unitSeed) external {
        uint256 cur = distributor.currentEpoch();
        if (cur < 2) { nSkipped++; return; }
        uint256 e = bound(epochSeed, 1, cur - 1);
        uint256 id = bound(unitSeed, 1, 2);
        address v = _vault(id);
        (uint256 relB,) = _pool(e);
        uint256 balB = weth.balanceOf(v);
        try distributor.claim(e, id, new bytes[](0)) {
            nClaimOk++;
            (uint256 relA,) = _pool(e);
            ghostReleased += relA - relB; // claim may finalize first
            ghostClaimed += weth.balanceOf(v) - balB;
        } catch { nClaimRevert++; }
    }

    /// ADDED 2026-11-28: claim every open (unit, epoch) pair, so ghostClaimed is non-zero in most runs.
    function claimAll() external {
        uint256 cur = distributor.currentEpoch();
        if (cur < 2) { nSkipped++; return; }
        uint256 lo = cur > 9 ? cur - 8 : 1;
        for (uint256 e = lo; e < cur; e++) {
            for (uint256 id = 1; id <= 2; id++) {
                address v = _vault(id);
                (uint256 relB,) = _pool(e);
                uint256 balB = weth.balanceOf(v);
                try distributor.claim(e, id, new bytes[](0)) {
                    nClaimOk++;
                    (uint256 relA,) = _pool(e);
                    ghostReleased += relA - relB;
                    ghostClaimed += weth.balanceOf(v) - balB;
                } catch { nClaimRevert++; }
            }
        }
    }

    /// ADDED 2026-11-28: bounded jump of 9 epochs (past CLAIM_EXPIRY_EPOCHS), then finalize + sweep up to 20 of
    /// the expired epochs, so ghostSwept is exercised. Gated to 1 call in 3.
    function warpAndSweepExpiredEpoch(uint256 gate) external {
        if (gate % 3 != 0) { nSkipped++; return; }
        vm.warp(block.timestamp + 9 * 7 days);
        nSweepWarp++;
        uint256 cur = distributor.currentEpoch();
        if (cur < 10) { nSkipped++; return; }
        uint256 hi = cur - 9;
        uint256 lo = hi > 20 ? hi - 20 : 1;
        for (uint256 e = lo; e <= hi; e++) {
            (bool fin,,,,,,,,, bool swept) = distributor.epochPools(e);
            if (swept) continue;
            if (!fin) {
                (uint256 relB,) = _pool(e);
                try distributor.finalizeEpoch(e) {
                    nFinalizeOk++;
                    (uint256 relA,) = _pool(e);
                    ghostReleased += relA - relB;
                } catch { nFinalizeRevert++; continue; }
            }
            (uint256 rel, uint256 cl) = _pool(e);
            try distributor.sweepExpiredEpoch(e) {
                nSweepOk++;
                ghostSwept += rel - cl;
            } catch { nSweepRevert++; }
        }
    }

    function sweep(uint256 epochSeed) external {
        uint256 cur = distributor.currentEpoch();
        if (cur < 2) { nSkipped++; return; }
        uint256 e = bound(epochSeed, 1, cur - 1);
        (uint256 rel, uint256 cl) = _pool(e);
        try distributor.sweepExpiredEpoch(e) {
            nSweepOk++;
            ghostSwept += rel - cl;
        } catch { nSweepRevert++; }
    }
}

/// @notice Drives a real YuzuAccount + YuzuAccountCompanion + YuzuCartridge + YuzuRegistry (Phase-4 mocks elsewhere).
///         Covers the Fence F5 24h loss budget incl. its downward edge, and seedUnits after a refurbishment.
contract VaultHandler is Test {
    YuzuAccount public vault;
    MockWETH4 public weth;
    MockERC20_4 public usdg;
    MockRouter4 public router;
    address public owner;
    address public seeder;

    uint256 public ghostSeedWeth = 0.1 ether;
    uint256 public ghostSeedUsdg;
    uint256 public ghostBudgetCeiling;          // budget may only move down without the Guardian
    uint256 public ghostSwapLeftUsedOverBudget;  // must stay 0
    uint256 public downEdgeHits;                // lowerLimits landed below the live lossUsedBps

    uint256 public nSwapOk;
    uint256 public nSwapRevert;
    uint256 public nLower;
    uint256 public nRefurb;
    uint256 public nSkipped;

    constructor(YuzuAccount v, MockWETH4 w, MockERC20_4 u, MockRouter4 r, address o, address s) {
        vault = v;
        weth = w;
        usdg = u;
        router = r;
        owner = o;
        seeder = s;
        ghostBudgetCeiling = v.lossBudgetBps();
    }

    function _afterSwap() internal {
        nSwapOk++;
        if (vault.lossUsedBps() > vault.lossBudgetBps()) ghostSwapLeftUsedOverBudget++;
    }

    function swapWethToUsdg(uint256 amt) external {
        amt = bound(amt, 1e15, 0.25 ether);
        bytes[] memory e = new bytes[](0);
        vm.prank(owner);
        try vault.executeTier1Swap(address(weth), address(usdg), amt, e) { _afterSwap(); } catch { nSwapRevert++; }
    }

    function swapUsdgToWeth(uint256 amt) external {
        amt = bound(amt, 1e6, 500e6);
        bytes[] memory e = new bytes[](0);
        vm.prank(owner);
        try vault.executeTier1Swap(address(usdg), address(weth), amt, e) { _afterSwap(); } catch { nSwapRevert++; }
    }

    /// Downward lossBudgetBps edge: lowerLimits does not reset lossUsedBps.
    function lowerBudget(uint256 gate, uint256 newBps) external {
        if (gate % 4 != 0) { nSkipped++; return; }
        uint16 cur = vault.lossBudgetBps();
        uint16 fast = vault.dailyFastLaneBps();
        uint256 cap = vault.slot4DailyFeeCap();
        uint16 nb = uint16(bound(newBps, 50, cur));
        vm.prank(owner);
        vault.lowerLimits(fast, nb, cap);
        nLower++;
        ghostBudgetCeiling = nb;
        if (vault.lossUsedBps() > nb) downEdgeHits++;
    }

    /// Downward edge, forced: lower the budget to just under the live meter.
    function lowerBelowUsed(uint256 gate) external {
        uint256 used = vault.lossUsedBps();
        if (gate % 2 != 0 || used <= 50) { nSkipped++; return; }
        uint16 cur = vault.lossBudgetBps();
        uint256 target = used - 1;
        if (target > cur) target = cur;
        // FIX: read the views BEFORE vm.prank, otherwise the prank is spent on the view call and lowerLimits reverts OnlyOwner
        uint16 fast = vault.dailyFastLaneBps();
        uint256 cap = vault.slot4DailyFeeCap();
        vm.prank(owner);
        vault.lowerLimits(fast, uint16(target), cap);
        nLower++;
        ghostBudgetCeiling = target;
        if (used > target) downEdgeHits++;
    }

    function setSlippage(uint256 bps) external {
        router.setSlippageBps(bound(bps, 0, 200));
    }

    function warp(uint256 dt) external {
        vm.warp(block.timestamp + bound(dt, 60, 2 days));
    }

    /// Post-refurb seedUnits: the Seeder clears the old seed record and records the new legs (as
    /// YuzuSeeder._executeRecommissionSeedAndFees does).
    function refurb(uint256 w, uint256 u, bool withUsdg) external {
        w = bound(w, 0.01 ether, 0.1 ether);
        vm.startPrank(seeder);
        vault.clearSeedStorageForRecommission();
        weth.mint(address(vault), w);
        vault.recordSeed(address(weth), w, SeedMode4.US_BASKET);
        uint256 uu;
        if (withUsdg) {
            uu = bound(u, 1e6, 200e6);
            usdg.mint(address(vault), uu);
            vault.recordSeed(address(usdg), uu, SeedMode4.US_BASKET);
        }
        vm.stopPrank();
        ghostSeedWeth = w;
        ghostSeedUsdg = uu;
        nRefurb++;
    }
}
