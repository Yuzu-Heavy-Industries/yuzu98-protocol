// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {YuzuAccount} from "../src/YuzuAccount.sol";
import {YuzuAccountCompanion} from "../src/YuzuAccountCompanion.sol";
import {SeedMode} from "../src/interfaces/IYuzuPhase4Interfaces.sol";
import {
    MockERC20_4,

    MockWETH4,
    MockPyth4,
    MockMainframe4,
    MockRegistry4,
    MockLens4,
    MockRouter4,
    MockSocketBay4,
    MockDistributor4,
    MockTreasury4,
    MockHook4
} from "./mocks/Phase4Mocks.sol";

/// @notice Regression tests for the final YuzuAccount.sol audit fixes:
/// 1. Guardian rotation cannot bypass the 7-day delay via the 48h Tier-3 queue.
/// 2. guardianPanicFreeze() clears pendingGuardian. The owner's 7-day rotation stays available while frozen
///    (lost-Guardian-key escape hatch, founder decision 2026-11-20), and needs the full 7 days from the re-queue.
/// 3. _updatePyth() enforces msg.value >= fee and refunds excess ETH to msg.sender.
/// 4. setAiSessionKey() requires live vault; recoveryAddress cannot be self or guardian.
contract YuzuAccountAuditFixesTest is Test {
    YuzuAccount vault;
    YuzuAccountCompanion companion;
    MockWETH4 weth;
    MockERC20_4 yuzu;
    MockERC20_4 usdg;
    MockERC20_4 wspyx;
    MockPyth4 pyth;
    MockMainframe4 mainframe;
    MockLens4 lens;
    MockRouter4 router;
    MockRegistry4 registry;
    MockSocketBay4 socketBay;
    MockDistributor4 distributor;
    MockTreasury4 treasury;
    MockHook4 hook;

    uint256 guardianPk = 0xBEEF;
    address guardian;
    address owner = address(0x1111);
    address aiAgent = address(0xA1A1);
    address recovery = address(0x9999);
    address seeder = address(0x5EED);
    address attacker = address(0xBAD);
    address newGuardian = address(0xCAFE);

    function setUp() public {
        vm.warp(1_760_000_000);
        guardian = vm.addr(guardianPk);

        weth = new MockWETH4();
        yuzu = new MockERC20_4("Yuzu", "YUZU", 18);
        usdg = new MockERC20_4("Global Dollar", "USDG", 6);
        wspyx = new MockERC20_4("Wrapped SPYx", "wSPYx", 18);
        pyth = new MockPyth4();
        mainframe = new MockMainframe4();

        lens = new MockLens4();
        lens.addAsset(address(weth), 2000e18, 18);
        lens.addAsset(address(usdg), 1e18, 6);
        lens.addAsset(address(wspyx), 500e18, 18);

        router = new MockRouter4(lens);
        registry = new MockRegistry4(address(router));
        registry.setAsset(address(weth), true, true);
        registry.setAsset(address(usdg), true, true);
        registry.setAsset(address(wspyx), true, false);

        socketBay = new MockSocketBay4(yuzu, weth);
        distributor = new MockDistributor4();
        treasury = new MockTreasury4(weth, address(distributor));
        hook = new MockHook4();

        companion = new YuzuAccountCompanion(
            address(mainframe),
            address(lens),
            address(registry),
            address(socketBay),
            address(distributor),
            address(treasury),
            address(weth),
            address(yuzu)
        );
        vault = new YuzuAccount(
            address(mainframe),
            address(lens),
            address(registry),
            address(socketBay),

            address(distributor),
            address(treasury),
            address(hook),
            address(pyth),
            address(weth),
            address(yuzu),
            seeder,
            address(0xCA77),
            address(0xDEF0),
            address(companion)
        );

        mainframe.setUnit(1, owner, address(vault));
        vm.startPrank(seeder);
        vault.initializeFromSeeder(1, guardian, recovery);
        weth.mint(address(vault), 0.1 ether);
        vault.recordSeed(address(weth), 0.1 ether, SeedMode.US_BASKET);
        vm.stopPrank();

        // Add non-seed capital
        weth.mint(address(vault), 0.9 ether);
    }

    function _signGuardian(
        uint8 actionType,
        address target,
        address asset,
        uint256 amount,
        bytes32 extraData,
        uint256 deadline
    ) internal view returns (bytes memory) {
        bytes32 digest = companion.hashGuardianAuth(
            address(vault),
            actionType,
            target,
            asset,
            amount,
            extraData,
            vault.guardianNonce(),
            vault.guardianEpoch(),
            deadline
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(guardianPk, digest);

        return abi.encodePacked(r, s, v);
    }

    function test_GuardianRotation_CannotBypass7DayDelayVia48hQueue_ButSignedInstantWorks() public {
        uint8 actRotate = companion.ACTION_ROTATE_GUARDIAN();

        // 1. Attempting to queue ACTION_ROTATE_GUARDIAN on the 48h Tier-3 timelock MUST revert
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.InvalidLimits.selector);
        vault.queueTier3Action(actRotate, attacker, address(0), 0, bytes32(0));

        // 2. Signed rotation with the current Cold Guardian works immediately and clears any pending rotation
        vm.prank(owner);
        vault.queueGuardianChange(attacker);
        assertEq(vault.pendingGuardian(), attacker);

        uint256 deadline = block.timestamp + 1 hours;
        bytes memory sig = _signGuardian(actRotate, newGuardian, address(0), 0, bytes32(0), deadline);

        vm.prank(owner);
        vault.executeTier3Action(actRotate, newGuardian, address(0), 0, bytes32(0), deadline, sig);

        assertEq(vault.coldGuardian(), newGuardian);
        assertEq(vault.pendingGuardian(), address(0));
        assertEq(vault.guardianRotationReadyAt(), 0);
    }

    /// @dev CHANGED (bankr 2026-11-20, founder decision): was
    ///      test_PanicFreeze_ClearsPendingGuardianRotation_AndBlocksQueueAndExecute. Queue and execute are no longer
    ///      blocked while frozen. Times are absolute (setUp warps to T0) so no block.timestamp read is reused
    ///      across a warp.
    function test_PanicFreeze_ClearsPendingGuardianRotation_AndFrozenRotationNeedsFull7Days() public {
        uint256 T0 = 1_760_000_000;

        // Owner queues a 7-day guardian change
        vm.prank(owner);
        vault.queueGuardianChange(attacker);
        assertEq(vault.pendingGuardian(), attacker);
        assertEq(vault.guardianRotationReadyAt(), T0 + 7 days);

        // Cold Guardian triggers panic freeze -> pending rotation is wiped immediately
        vm.prank(guardian);
        vault.guardianPanicFreeze();
        assertTrue(vault.guardianFrozen());
        assertEq(vault.pendingGuardian(), address(0));
        assertEq(vault.guardianRotationReadyAt(), 0);

        // The wiped rotation can never execute, even after its original 7 days have passed
        vm.warp(T0 + 8 days);
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.OpNotQueued.selector);
        vault.executeQueuedGuardianChange();
        assertEq(vault.coldGuardian(), guardian);

        // Escape hatch: while still frozen, the owner can queue a new rotation, with a fresh 7-day clock
        vm.prank(owner);
        vault.queueGuardianChange(newGuardian);
        assertTrue(vault.guardianFrozen());
        assertEq(vault.pendingGuardian(), newGuardian);
        assertEq(vault.guardianRotationReadyAt(), T0 + 15 days);

        // A Guardian whose key is NOT lost can still veto a rotation queued while frozen
        vm.prank(guardian);
        vault.vetoGuardianRotation();
        assertEq(vault.pendingGuardian(), address(0));
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.OpNotQueued.selector);
        vault.executeQueuedGuardianChange();

        // Lost-key case: no veto comes. Owner re-queues, still frozen
        vm.prank(owner);
        vault.queueGuardianChange(newGuardian);
        assertEq(vault.guardianRotationReadyAt(), T0 + 15 days);

        // One second short of the full 7 days: not ready, and the pending Guardian cannot unfreeze yet
        vm.warp(T0 + 15 days - 1);
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.OpNotReady.selector);
        vault.executeQueuedGuardianChange();
        vm.prank(newGuardian);
        vm.expectRevert(YuzuAccount.OnlyGuardian.selector);
        vault.guardianUnfreeze();

        // Full 7 days: still blocked while BOLTED
        vm.warp(T0 + 15 days);
        mainframe.boltForSaleFromVault(1);
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.VaultNotLive.selector);
        vault.executeQueuedGuardianChange();

        // Unbolt -> execution succeeds while frozen. The rotation alone does not unfreeze
        mainframe.guardianForceUnbolt(1);
        vm.prank(owner);
        vault.executeQueuedGuardianChange();
        assertEq(vault.coldGuardian(), newGuardian);
        assertEq(vault.pendingGuardian(), address(0));
        assertTrue(vault.guardianFrozen());

        // The old Guardian is out; only the new Guardian can unfreeze
        vm.prank(guardian);
        vm.expectRevert(YuzuAccount.OnlyGuardian.selector);
        vault.guardianUnfreeze();
        vm.prank(newGuardian);
        vault.guardianUnfreeze();
        assertFalse(vault.guardianFrozen());
    }

    function test_UpdatePyth_RequiresMsgValue_AndRefundsExcessEth() public {
        // Fund vault with stray native ETH (e.g., someone sent ETH to vault)
        vm.deal(address(vault), 1 ether);
        vm.prank(owner);
        vault.setAiSessionKey(aiAgent, block.timestamp + 1 days);

        bytes[] memory onePythUpdate = new bytes[](1);
        onePythUpdate[0] = hex"1234"; // MockPyth4 fee = 1 wei per element

        // 1. AI key sends msg.value = 0 with non-empty Pyth update -> MUST revert (cannot spend vault's native ETH)
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.InsufficientEthSent.selector);
        vault.executeTier1Swap(address(weth), address(wspyx), 0.05 ether, onePythUpdate);
        assertEq(address(vault).balance, 1 ether, "vault native ETH untouched");

        // 2. Owner sends 0.5 ether with 1-wei Pyth update -> 1 wei paid to Pyth, rest refunded to owner
        vm.deal(owner, 1 ether);
        vm.prank(owner);
        vault.executeTier1Swap{value: 0.5 ether}(address(weth), address(wspyx), 0.05 ether, onePythUpdate);
        assertEq(owner.balance, 1 ether - 1, "excess ETH refunded to caller");
        assertEq(address(vault).balance, 1 ether, "vault native ETH still untouched");

        // 3. Owner sends 0.25 ether with empty Pyth update -> 100% refunded to owner
        bytes[] memory emptyPyth = new bytes[](0);
        uint256 ownerBefore = owner.balance;
        vm.prank(owner);
        vault.executeTier1Swap{value: 0.25 ether}(address(weth), address(wspyx), 0.05 ether, emptyPyth);
        assertEq(owner.balance, ownerBefore, "full ETH refunded when pythUpdateData is empty");
    }

    function test_SetAiSessionKey_RequiresLive_AndRecoveryCannotBeSelfOrGuardian() public {
        // 1. Cannot set recoveryAddress to vault itself
        uint8 actSetRec = companion.ACTION_SET_RECOVERY();
        uint256 deadline = block.timestamp + 1 hours;
        bytes memory sigSelf = _signGuardian(actSetRec, address(vault), address(0), 0, bytes32(0), deadline);

        vm.prank(owner);
        vm.expectRevert(YuzuAccount.InvalidRecoveryAddress.selector);
        vault.executeTier3Action(actSetRec, address(vault), address(0), 0, bytes32(0), deadline, sigSelf);

        // 2. Cannot queue guardian equal to current recoveryAddress
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.InvalidRecoveryAddress.selector);
        vault.queueGuardianChange(recovery);

        // 3. setAiSessionKey blocked while frozen
        vm.prank(guardian);
        vault.guardianPanicFreeze();
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.VaultIsFrozen.selector);
        vault.setAiSessionKey(aiAgent, block.timestamp + 1 days);

        // 4. setAiSessionKey blocked while bolted
        vm.prank(guardian);
        vault.guardianUnfreeze();
        mainframe.boltForSaleFromVault(1);
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.VaultNotLive.selector);
        vault.setAiSessionKey(aiAgent, block.timestamp + 1 days);
    }
}
