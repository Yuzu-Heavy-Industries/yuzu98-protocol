// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {YuzuAccount} from "../src/YuzuAccount.sol";
import {YuzuAccountCompanion} from "../src/YuzuAccountCompanion.sol";
import {YuzuCartridge} from "../src/YuzuCartridge.sol";
import {YuzuTreasury} from "../src/YuzuTreasury.sol";
import {PoolKey} from "../src/interfaces/IYuzuV4Interfaces.sol";
import {SeedMode, BoltState} from "../src/interfaces/IYuzuPhase4Interfaces.sol";
import {
    MockERC20_4,
    MockWETH4,
    MockPyth4,
    MockMainframe4,
    MockRouter4,
    MockDistributor4,
    MockHook4
} from "./mocks/Phase4Mocks.sol";
import {MockERC20_5, MockHypercallAdapter, MockTydroLendingAdapter} from "./mocks/Phase5Mocks.sol";
import {MockLensI, MockRegistryI, MockSocketBayI, MockStrategyI} from "./mocks/IntegrationMocks.sol";

/// @notice Runs the REAL YuzuAccount, YuzuAccountCompanion, YuzuCartridge and YuzuTreasury against each other.
///         The per-phase suites test each of these against a stand-in for the others, which is how the missing
///         Slot-2 wiring and the missing Treasury escrows went unnoticed. Mainframe, lens, registry, router,
///         socket bay, distributor, hook, Pyth and the two venue adapters are still mocks.
contract YuzuVaultAutonomyCashLegTest is Test {
    YuzuAccount vault;
    YuzuAccountCompanion companion;
    YuzuCartridge cartridge;
    YuzuTreasury treasury;

    MockWETH4 weth;
    MockERC20_4 yuzu;
    MockERC20_4 usdg;
    MockERC20_4 wspyx;
    MockERC20_5 tUsdg;

    MockPyth4 pyth;
    MockMainframe4 mainframe;
    MockLensI lens;
    MockRouter4 router;
    MockRegistryI registry;
    MockSocketBayI socketBay;
    MockDistributor4 distributor;
    MockHook4 hook;
    MockHypercallAdapter hypercall;
    MockTydroLendingAdapter tydro;

    uint256 guardianPk = 0xBEEF;
    address guardian;
    address owner = address(0x1111);
    address aiAgent = address(0xA1A1);
    address recovery = address(0x9999);
    address seeder = address(0x5EED);
    address multisig = address(0xA11CE);
    address keeper = address(0xCEE9);
    address stranger = address(0xBAD);

    function setUp() public {
        vm.warp(1_760_000_000);
        guardian = vm.addr(guardianPk);

        weth = new MockWETH4();
        yuzu = new MockERC20_4("Yuzu", "YUZU", 18);
        usdg = new MockERC20_4("Global Dollar", "USDG", 6);
        wspyx = new MockERC20_4("Wrapped SPYx", "wSPYx", 18);
        tUsdg = new MockERC20_5("Tydro USDG", "tUSDG", 6);

        pyth = new MockPyth4();
        mainframe = new MockMainframe4();
        lens = new MockLensI(address(pyth));
        lens.addAsset(address(weth), 2000e18, 18);
        lens.addAsset(address(usdg), 1e18, 6);
        lens.addAsset(address(wspyx), 500e18, 18);
        lens.addAsset(address(tUsdg), 1e18, 6);

        router = new MockRouter4(lens);
        registry = new MockRegistryI(address(router));
        registry.setAsset(address(weth), true, true);
        registry.setAsset(address(usdg), true, true);
        registry.setAsset(address(wspyx), true, false); // xStock: not a crypto leg
        registry.setAsset(address(tUsdg), true, false); // lending receipt token: priced, not a crypto leg

        socketBay = new MockSocketBayI(yuzu, weth);
        distributor = new MockDistributor4();
        hook = new MockHook4();
        hypercall = new MockHypercallAdapter();
        tydro = new MockTydroLendingAdapter(tUsdg);
        registry.setVenue(address(hypercall), true, false, false, address(0));
        registry.setVenue(address(tydro), true, false, true, address(tUsdg));

        treasury = new YuzuTreasury(address(0x9001), address(yuzu), address(weth), multisig, address(0xB0B), 2 ** 96);
        PoolKey memory key = PoolKey({
            currency0: address(yuzu) < address(weth) ? address(yuzu) : address(weth),
            currency1: address(yuzu) < address(weth) ? address(weth) : address(yuzu),
            fee: 10000,
            tickSpacing: 200,
            hooks: address(hook)
        });
        treasury.configureCore(
            address(hook),
            address(socketBay),
            address(mainframe),
            seeder,
            address(distributor),
            address(lens),
            address(registry),
            key
        );

        cartridge = new YuzuCartridge(
            address(mainframe), address(socketBay), address(lens), address(registry), address(treasury), address(weth)
        );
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

        // Unit #1: 0.1 WETH seed + 0.9 WETH + 1,000 USDG of trading capital -> Liquid NAV $3,000, RAM Tier 2
        vault = _newVault(1, address(weth), 0.1 ether, SeedMode.US_BASKET);
        weth.mint(address(vault), 0.9 ether);
        usdg.mint(address(vault), 1000e6);
        socketBay.setTier(1, 2);
    }

    function _newVault(uint256 id, address seedAsset, uint256 seedAmount, SeedMode mode)
        internal
        returns (YuzuAccount v)
    {
        v = new YuzuAccount(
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
            address(cartridge),
            address(0xDEF0),
            address(companion)
        );
        mainframe.setUnit(id, owner, address(v));
        vm.startPrank(seeder);
        v.initializeFromSeeder(id, guardian, recovery);
        MockERC20_4(seedAsset).mint(address(v), seedAmount);
        v.recordSeed(seedAsset, seedAmount, mode);
        vm.stopPrank();
    }

    function _sign(
        YuzuAccount v,
        uint8 actionType,
        address target,
        address asset,
        uint256 amount,
        bytes32 extraData,
        uint256 deadline
    ) internal view returns (bytes memory) {
        bytes32 digest = companion.hashGuardianAuth(
            address(v), actionType, target, asset, amount, extraData, v.guardianNonce(), v.guardianEpoch(), deadline
        );
        (uint8 sv, bytes32 r, bytes32 s) = vm.sign(guardianPk, digest);
        return abi.encodePacked(r, s, sv);
    }

    function _wethPolicy() internal view returns (address[] memory allowed) {
        allowed = new address[](1);
        allowed[0] = address(weth);
    }

    function _loosenWithGuardian() internal {
        address[] memory allowed = _wethPolicy();
        uint8 act = companion.ACTION_LOOSEN_DESK_POLICY();
        uint256 deadline = block.timestamp + 1 hours;
        bytes32 polHash = companion.deskPolicyHash(allowed, 10300, 100, uint32(5 days), 5000);
        bytes memory sig = _sign(vault, act, address(cartridge), address(0), 0, polHash, deadline);
        vm.prank(owner);
        vault.loosenDeskPolicy(allowed, 10300, 100, uint32(5 days), 5000, deadline, sig);
    }

    // ---------------------------------------------------------------------------------------------------------
    // Slot 2: desk policy set through the vault's Tier 3, covered call pulls collateral from the real vault
    // ---------------------------------------------------------------------------------------------------------

    // =====================================================================================================
    // Vault Autonomy 2026-12-21: the live Slot-3 AI key on the cash leg (supplyToCashLeg / withdrawFromCashLeg)
    // =====================================================================================================

    function _aiOn() internal {
        vm.prank(owner);
        vault.setAiSessionKey(aiAgent, block.timestamp + 30 days);
    }

    function test_Ai_CashLeg_SupplyAndWithdraw_HappyPath_NothingReachesTheKey() public {
        _aiOn();
        vm.prank(aiAgent);
        uint256 shares = cartridge.supplyToCashLeg(1, address(tydro), address(usdg), 500e6);
        assertEq(shares, 500e6);
        assertEq(tUsdg.balanceOf(address(vault)), 500e6);
        assertEq(usdg.balanceOf(address(vault)), 500e6);

        vm.prank(aiAgent);
        (uint256 netToVault, uint256 skim) = cartridge.withdrawFromCashLeg(1, address(tydro), address(usdg), 500e6);
        assertEq(skim, 2.5e6);
        assertEq(netToVault, 522.5e6);
        assertEq(usdg.balanceOf(address(vault)), 1022.5e6);
        assertEq(tUsdg.balanceOf(address(vault)), 0);
        assertEq(treasury.feeEscrow(address(usdg)), 2.5e6);
        assertEq(usdg.balanceOf(aiAgent), 0);
        assertEq(tUsdg.balanceOf(aiAgent), 0);
        assertEq(usdg.balanceOf(address(cartridge)), 0);
        assertEq(tUsdg.balanceOf(address(cartridge)), 0);
    }

    function test_Ai_CashLeg_Reverts_WhenBolted() public {
        _aiOn();
        vm.prank(owner);
        cartridge.supplyToCashLeg(1, address(tydro), address(usdg), 500e6);
        mainframe.boltForSaleFromVault(1);

        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.VaultNotLive.selector);
        cartridge.supplyToCashLeg(1, address(tydro), address(usdg), 100e6);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.VaultNotLive.selector);
        cartridge.withdrawFromCashLeg(1, address(tydro), address(usdg), 100e6);
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.VaultNotLive.selector);
        cartridge.withdrawFromCashLeg(1, address(tydro), address(usdg), 100e6);

        mainframe.guardianForceUnbolt(1);
        vm.prank(aiAgent);
        cartridge.withdrawFromCashLeg(1, address(tydro), address(usdg), 500e6);
        assertEq(tUsdg.balanceOf(address(vault)), 0);
    }

    function test_Ai_CashLeg_Reverts_WhenFrozen() public {
        _aiOn();
        vm.prank(aiAgent);
        cartridge.supplyToCashLeg(1, address(tydro), address(usdg), 500e6);
        vm.prank(guardian);
        vault.guardianPanicFreeze();
        assertEq(vault.aiSessionKey(), address(0));

        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.VaultNotLive.selector);
        cartridge.supplyToCashLeg(1, address(tydro), address(usdg), 100e6);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.VaultNotLive.selector);
        cartridge.withdrawFromCashLeg(1, address(tydro), address(usdg), 100e6);
        assertEq(tUsdg.balanceOf(address(vault)), 500e6);
    }

    function test_Ai_CashLeg_Reverts_ExpiredRevokedStrangerOrGuardian() public {
        _aiOn();
        vm.prank(owner);
        cartridge.supplyToCashLeg(1, address(tydro), address(usdg), 500e6);

        address[3] memory bad = [stranger, guardian, multisig];
        for (uint256 i = 0; i < 3; i++) {
            vm.prank(bad[i]);
            vm.expectRevert(YuzuCartridge.OnlyOwnerOrAi.selector);
            cartridge.supplyToCashLeg(1, address(tydro), address(usdg), 100e6);
            vm.prank(bad[i]);
            vm.expectRevert(YuzuCartridge.OnlyOwnerOrAi.selector);
            cartridge.withdrawFromCashLeg(1, address(tydro), address(usdg), 100e6);
        }

        vm.warp(block.timestamp + 31 days);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.OnlyOwnerOrAi.selector);
        cartridge.supplyToCashLeg(1, address(tydro), address(usdg), 100e6);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.OnlyOwnerOrAi.selector);
        cartridge.withdrawFromCashLeg(1, address(tydro), address(usdg), 100e6);

        _aiOn();
        vm.prank(owner);
        vault.revokeAiSessionKey();
        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.OnlyOwnerOrAi.selector);
        cartridge.supplyToCashLeg(1, address(tydro), address(usdg), 100e6);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.OnlyOwnerOrAi.selector);
        cartridge.withdrawFromCashLeg(1, address(tydro), address(usdg), 100e6);

        assertEq(tUsdg.balanceOf(address(vault)), 500e6);
    }

    function test_Ai_CashLeg_Supply_Reverts_IntoSeedReserve() public {
        _aiOn();
        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.SeedReserveBreached.selector);
        cartridge.supplyToCashLeg(1, address(tydro), address(weth), 0.95 ether);

        vm.prank(aiAgent);
        cartridge.supplyToCashLeg(1, address(tydro), address(weth), 0.9 ether);
        assertEq(weth.balanceOf(address(vault)), 0.1 ether);
        assertEq(vault.seedUnits(address(weth)), 0.1 ether);

        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.SeedReserveBreached.selector);
        cartridge.supplyToCashLeg(1, address(tydro), address(weth), 1);
    }

    function test_Ai_CashLeg_Supply_Reverts_UnlistedNonLendingOrPausedVenue() public {
        _aiOn();
        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.VenueNotApproved.selector);
        cartridge.supplyToCashLeg(1, address(0xDEAD), address(usdg), 100e6);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.VenueNotApproved.selector);
        cartridge.supplyToCashLeg(1, address(hypercall), address(usdg), 100e6);
        registry.setVenue(address(tydro), true, true, true, address(tUsdg));
        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.VenueNotApproved.selector);
        cartridge.supplyToCashLeg(1, address(tydro), address(usdg), 100e6);
        assertEq(usdg.balanceOf(address(vault)), 1000e6);
    }

    function test_CashLeg_PausedVenueExit_Both_GuttedExit_OwnerOnly() public {
        _aiOn();
        vm.prank(aiAgent);
        cartridge.supplyToCashLeg(1, address(tydro), address(usdg), 500e6);

        registry.setVenue(address(tydro), true, true, true, address(tUsdg));
        vm.prank(aiAgent);
        cartridge.withdrawFromCashLeg(1, address(tydro), address(usdg), 200e6);
        assertEq(tUsdg.balanceOf(address(vault)), 300e6);

        mainframe.setGuttedFromVault(1);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuCartridge.VaultNotLive.selector);
        cartridge.withdrawFromCashLeg(1, address(tydro), address(usdg), 100e6);
        vm.prank(owner);
        cartridge.withdrawFromCashLeg(1, address(tydro), address(usdg), 300e6);
        assertEq(tUsdg.balanceOf(address(vault)), 0);
        assertGt(usdg.balanceOf(address(vault)), 1000e6);
    }
}
