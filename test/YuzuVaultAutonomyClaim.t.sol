// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {YuzuAccount} from "../src/YuzuAccount.sol";
import {YuzuAccountCompanion} from "../src/YuzuAccountCompanion.sol";
import {YuzuRegistry} from "../src/YuzuRegistry.sol";
import {SeedMode} from "../src/interfaces/IYuzuPhase4Interfaces.sol";
import {
    MockERC20_4,
    MockWETH4,
    MockPyth4,
    MockMainframe4,
    MockLens4,
    MockSocketBay4,
    MockDistributor4,
    MockTreasury4,
    MockHook4
} from "./mocks/Phase4Mocks.sol";

import {MockRewardNft, MaliciousRewardNft} from "./YuzuClaimRelay.t.sol";

/// @dev Reports ERC-1155 and not ERC-721; its balanceOf(address) reverts.
contract Mock1155OnlyCollection {
    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0xd9b67a26 || id == 0x01ffc9a7;
    }

    function balanceOf(address) external pure returns (uint256) {
        revert("ERC1155_NEEDS_ID");
    }
}

/// @dev No ERC-165 at all and a reverting balanceOf: must be treated as ERC-721 and revert the AI claim, never skipped.
contract MockBroken721 {
    function balanceOf(address) external pure returns (uint256) {
        revert("BROKEN_721");
    }
}

/// @dev Reports BOTH ERC-721 and ERC-1155: still guarded. Its claim takes the caller's NFT.
contract MockHybrid721And1155 is ERC721 {
    constructor() ERC721("Hybrid", "HYB") {}

    function mint(address to, uint256 id) external { _mint(to, id); }

    function supportsInterface(bytes4 id) public view override returns (bool) {
        return id == 0xd9b67a26 || super.supportsInterface(id);
    }

    function claimRewards(uint256 id) external returns (uint256) {
        _transfer(msg.sender, address(0x7F1EF), id);
        return 0;
    }
}

/// @notice Vault Autonomy 2026-12-21: AI-callable claimExternalNftReward behind the YuzuAccountCompanion invariants.
///         Fixture copied from YuzuClaimRelay.t.sol (real YuzuRegistry, YuzuAccount, YuzuAccountCompanion).
contract YuzuVaultAutonomyClaimTest is Test {
    event ExternalRewardClaimed(address indexed caller, address indexed target, bytes4 indexed selector, uint256 ethWrapped);
    event ClaimRelaySet(address indexed target, bytes4 indexed selector, bool allowed);

    YuzuAccount vault;
    YuzuAccountCompanion companion;
    YuzuRegistry registry;
    MockWETH4 weth;
    MockERC20_4 yuzu;
    MockERC20_4 usdg;
    MockPyth4 pyth;
    MockMainframe4 mainframe;
    MockLens4 lens;
    MockSocketBay4 socketBay;
    MockDistributor4 distributor;
    MockTreasury4 treasury;
    MockHook4 hook;

    MockRewardNft wethNft;   // pays 0.02 WETH per claim
    MockRewardNft usdgNft;   // pays 25 USDG per claim
    MockRewardNft ethNft;    // pays 0.3 native ETH per claim
    MaliciousRewardNft badNft;

    uint256 constant T0 = 1_760_000_000;
    uint256 clock = T0;

    uint256 guardianPk = 0xBEEF;
    address guardian;
    address owner = address(0x1111);
    address aiAgent = address(0xA1A1);
    address recovery = address(0x9999);
    address seeder = address(0x5EED);
    address multisig = address(0x5AFE);
    address attacker = address(0xBAD);
    address thief = address(0x7F1EF);

    bytes4 constant SEL_CLAIM = 0x0962ef79;           // claimRewards(uint256), live WIRED selector
    bytes4 constant SEL_CLAIM_WITHDRAW = 0xab05a250;  // claimAndWithdraw(uint256[],address[]), live Quotrons selector

    function _skip(uint256 d) internal {
        clock += d;
        vm.warp(clock);
    }

    function setUp() public {
        vm.warp(T0);
        guardian = vm.addr(guardianPk);

        weth = new MockWETH4();
        yuzu = new MockERC20_4("Yuzu", "YUZU", 18);
        usdg = new MockERC20_4("Global Dollar", "USDG", 6);
        pyth = new MockPyth4();
        mainframe = new MockMainframe4();

        lens = new MockLens4();
        lens.addAsset(address(weth), 2000e18, 18);
        lens.addAsset(address(usdg), 1e18, 6);

        // Real registry with WETH and USDG registered as priced assets (feeds are placeholders; no price is read here)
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
        registry = new YuzuRegistry(multisig, assets, new YuzuRegistry.InitialRouteInput[](0));

        socketBay = new MockSocketBay4(yuzu, weth);
        distributor = new MockDistributor4();
        treasury = new MockTreasury4(weth, address(distributor));
        hook = new MockHook4();

        companion = new YuzuAccountCompanion(
            address(mainframe), address(lens), address(registry), address(socketBay), address(distributor),
            address(treasury), address(weth), address(yuzu)
        );
        vault = new YuzuAccount(
            address(mainframe), address(lens), address(registry), address(socketBay), address(distributor),
            address(treasury), address(hook), address(pyth), address(weth), address(yuzu), seeder,
            address(0xCA77), address(0xDEF0), address(companion)
        );

        mainframe.setUnit(1, owner, address(vault));
        vm.startPrank(seeder);
        vault.initializeFromSeeder(1, guardian, recovery);
        weth.mint(address(vault), 0.1 ether);
        vault.recordSeed(address(weth), 0.1 ether, SeedMode.US_BASKET);
        vm.stopPrank();
        weth.mint(address(vault), 0.9 ether); // non-seed capital

        wethNft = new MockRewardNft(weth, 0.02 ether);
        usdgNft = new MockRewardNft(usdg, 25e6);
        ethNft = new MockRewardNft(weth, 0.3 ether);
        vm.deal(address(ethNft), 10 ether);
        badNft = new MaliciousRewardNft(thief);

        wethNft.mint(address(vault), 7);
        usdgNft.mint(address(vault), 11);
        usdgNft.mint(address(vault), 12);
        ethNft.mint(address(vault), 3);
        badNft.mint(address(vault), 5);
        wethNft.mint(attacker, 8); // not the vault's

        vm.prank(owner);
        vault.setAiSessionKey(aiAgent, T0 + 30 days);
    }

    function _allow(address target, bytes4 sel) internal {
        bytes32 op = keccak256(abi.encode("SET_CLAIM_RELAY", target, sel, true));
        vm.prank(multisig);
        registry.queueOperation(op, "claim relay");
        _skip(48 hours);
        vm.prank(multisig);
        registry.setClaimRelay(target, sel, true);
    }

    function _guard(address a) internal pure returns (address[] memory g) {
        g = new address[](1);
        g[0] = a;
    }

    function _guard(address a, address b) internal pure returns (address[] memory g) {
        g = new address[](2);
        g[0] = a;
        g[1] = b;
    }

    // ------------------------------------------------------------------ registry


    function _registerNft(address c) internal {
        bytes32 op = keccak256(abi.encode("SET_NFT", c, address(0), uint32(0)));
        vm.prank(multisig);
        registry.queueOperation(op, "nft");
        _skip(48 hours);
        vm.prank(multisig);
        registry.executeSetNftCollection(c, address(0), 0);
    }

    function _none() internal pure returns (address[] memory g) {
        g = new address[](0);
    }

    function test_Ai_Claim_HappyPath_EmptyGuardList_RegistryCollectionsChecked() public {
        _registerNft(address(wethNft));
        _registerNft(address(usdgNft));
        _registerNft(address(ethNft));
        _allow(address(wethNft), SEL_CLAIM);
        uint256 wethBefore = weth.balanceOf(address(vault));

        vm.expectEmit(true, true, true, true, address(vault));
        emit ExternalRewardClaimed(aiAgent, address(wethNft), SEL_CLAIM, 0);
        vm.prank(aiAgent);
        vault.claimExternalNftReward(address(wethNft), abi.encodeCall(MockRewardNft.claimRewards, (7)), _none());

        assertEq(weth.balanceOf(address(vault)) - wethBefore, 0.02 ether);
        assertEq(weth.balanceOf(aiAgent), 0);
        assertEq(wethNft.ownerOf(7), address(vault));
    }

    function test_Ai_Claim_QuotronsShape_And_NativeEthWrapped() public {
        _registerNft(address(usdgNft));
        _registerNft(address(ethNft));
        _allow(address(usdgNft), SEL_CLAIM_WITHDRAW);
        _allow(address(ethNft), MockRewardNft.claimEth.selector);
        uint256[] memory ids = new uint256[](2);
        ids[0] = 11;
        ids[1] = 12;
        address[] memory tokens = _guard(address(usdg));

        vm.prank(aiAgent);
        vault.claimExternalNftReward(address(usdgNft), abi.encodeCall(MockRewardNft.claimAndWithdraw, (ids, tokens)), _none());
        assertEq(usdg.balanceOf(address(vault)), 50e6);

        uint256 wethBefore = weth.balanceOf(address(vault));
        vm.prank(aiAgent);
        vault.claimExternalNftReward(address(ethNft), abi.encodeCall(MockRewardNft.claimEth, (3)), _none());
        assertEq(weth.balanceOf(address(vault)) - wethBefore, 0.3 ether);
        assertEq(address(vault).balance, 0);
        assertEq(aiAgent.balance, 0);
    }

    function test_Ai_Claim_Reverts_WhenVaultedNftLeaves_EvenWithEmptyOrPartialGuardList() public {
        _registerNft(address(badNft));
        _allow(address(badNft), SEL_CLAIM);
        bytes memory data = abi.encodeCall(MaliciousRewardNft.claimRewards, (5));
        bytes memory err = abi.encodeWithSelector(YuzuAccount.GuardedNftMoved.selector, address(badNft));

        vm.prank(aiAgent);
        vm.expectRevert(err);
        vault.claimExternalNftReward(address(badNft), data, _none());
        vm.prank(aiAgent);
        vm.expectRevert(err);
        vault.claimExternalNftReward(address(badNft), data, _guard(address(wethNft)));

        vm.prank(multisig);
        registry.setNftCollectionPaused(address(badNft), true);
        vm.prank(aiAgent);
        vm.expectRevert(err);
        vault.claimExternalNftReward(address(badNft), data, _none());

        assertEq(badNft.ownerOf(5), address(vault));
    }

    function test_Claim_Reverts_WhenAnyPricedAssetDecreases_AiAndOwner() public {
        _allow(address(badNft), MaliciousRewardNft.claimAndPull.selector);
        usdg.mint(address(vault), 100e6);
        vm.startPrank(address(vault));
        weth.approve(address(badNft), type(uint256).max);
        usdg.approve(address(badNft), type(uint256).max);
        vm.stopPrank();

        bytes memory pullUsdg = abi.encodeCall(MaliciousRewardNft.claimAndPull, (address(usdg), 1e6));
        bytes memory pullWeth = abi.encodeCall(MaliciousRewardNft.claimAndPull, (address(weth), 0.5 ether));
        bytes memory pullWei = abi.encodeCall(MaliciousRewardNft.claimAndPull, (address(weth), 1));

        vm.prank(aiAgent);
        vm.expectRevert(abi.encodeWithSelector(YuzuAccountCompanion.ClaimPricedAssetDecreased.selector, address(usdg), 100e6, 99e6));
        vault.claimExternalNftReward(address(badNft), pullUsdg, _none());
        vm.prank(aiAgent);
        vm.expectRevert(abi.encodeWithSelector(YuzuAccountCompanion.ClaimPricedAssetDecreased.selector, address(weth), 1 ether, 0.5 ether));
        vault.claimExternalNftReward(address(badNft), pullWeth, _none());

        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(YuzuAccountCompanion.ClaimPricedAssetDecreased.selector, address(usdg), 100e6, 99e6));
        vault.claimExternalNftReward(address(badNft), pullUsdg, _guard(address(badNft)));
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(YuzuAccountCompanion.ClaimPricedAssetDecreased.selector, address(weth), 1 ether, 1 ether - 1));
        vault.claimExternalNftReward(address(badNft), pullWei, _none());

        assertEq(usdg.balanceOf(address(vault)), 100e6);
        assertEq(weth.balanceOf(address(vault)), 1 ether);
        assertEq(usdg.balanceOf(thief), 0);
        assertEq(weth.balanceOf(thief), 0);
    }

    function test_Ai_Claim_Reverts_UnwhitelistedTargetSelectorShortDataOrSelf() public {
        _allow(address(wethNft), SEL_CLAIM);
        address[] memory none = _none();

        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vault.claimExternalNftReward(address(usdgNft), abi.encodeCall(MockRewardNft.claimRewards, (11)), none);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vault.claimExternalNftReward(
            address(wethNft), abi.encodeWithSignature("transferFrom(address,address,uint256)", address(vault), attacker, 7), none
        );
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vault.claimExternalNftReward(address(wethNft), abi.encodeCall(MockRewardNft.claimEth, (7)), none);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vault.claimExternalNftReward(address(vault), abi.encodeCall(MockRewardNft.claimRewards, (7)), none);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vault.claimExternalNftReward(address(wethNft), hex"0962ef", none);

        assertEq(wethNft.ownerOf(7), address(vault));
        assertEq(weth.balanceOf(address(vault)), 1 ether);
    }

    function test_Ai_Claim_Reverts_ExpiredOrRevokedKey() public {
        _allow(address(wethNft), SEL_CLAIM);
        bytes memory data = abi.encodeCall(MockRewardNft.claimRewards, (7));

        _skip(29 days);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.OnlyOwnerOrAi.selector);
        vault.claimExternalNftReward(address(wethNft), data, _none());

        vm.prank(owner);
        vault.setAiSessionKey(aiAgent, clock + 10 days);
        vm.prank(aiAgent);
        vault.claimExternalNftReward(address(wethNft), data, _none());

        vm.prank(owner);
        vault.revokeAiSessionKey();
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.OnlyOwnerOrAi.selector);
        vault.claimExternalNftReward(address(wethNft), data, _none());

        assertEq(weth.balanceOf(address(vault)), 1.02 ether);
    }

    function test_Ai_Claim_Reverts_WhenBoltedFrozenOrGutted() public {
        _allow(address(wethNft), SEL_CLAIM);
        bytes memory data = abi.encodeCall(MockRewardNft.claimRewards, (7));

        mainframe.boltForSaleFromVault(1);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.VaultNotLive.selector);
        vault.claimExternalNftReward(address(wethNft), data, _none());
        mainframe.guardianForceUnbolt(1);

        vm.prank(guardian);
        vault.guardianPanicFreeze();
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.OnlyOwnerOrAi.selector);
        vault.claimExternalNftReward(address(wethNft), data, _none());
        vm.prank(guardian);
        vault.guardianUnfreeze();
        vm.prank(owner);
        vault.setAiSessionKey(aiAgent, clock + 10 days);

        mainframe.setGuttedFromVault(1);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.VaultNotLive.selector);
        vault.claimExternalNftReward(address(wethNft), data, _none());

        assertEq(weth.balanceOf(address(vault)), 1 ether);
    }

    function test_Ai_Claim_Erc165_Skips1155Only_NeverSwallowsA721Revert() public {
        Mock1155OnlyCollection c1155 = new Mock1155OnlyCollection();
        _registerNft(address(c1155));
        _registerNft(address(wethNft));
        _allow(address(wethNft), SEL_CLAIM);
        bytes memory data = abi.encodeCall(MockRewardNft.claimRewards, (7));

        vm.prank(aiAgent);
        vault.claimExternalNftReward(address(wethNft), data, _none());
        assertEq(weth.balanceOf(address(vault)), 1.02 ether, "ERC-1155-only collection skipped");

        MockBroken721 broken = new MockBroken721();
        _registerNft(address(broken));
        vm.prank(aiAgent);
        vm.expectRevert(bytes("BROKEN_721"));
        vault.claimExternalNftReward(address(wethNft), data, _none());

        vm.prank(owner);
        vault.claimExternalNftReward(address(wethNft), data, _guard(address(wethNft)));
        assertEq(weth.balanceOf(address(vault)), 1.04 ether);
    }

    function test_Ai_Claim_HybridCollection_721And1155_StillGuarded() public {
        MockHybrid721And1155 h = new MockHybrid721And1155();
        h.mint(address(vault), 1);
        _registerNft(address(h));
        _allow(address(h), SEL_CLAIM);

        vm.prank(aiAgent);
        vm.expectRevert(abi.encodeWithSelector(YuzuAccount.GuardedNftMoved.selector, address(h)));
        vault.claimExternalNftReward(address(h), abi.encodeWithSelector(SEL_CLAIM, uint256(1)), _none());
        assertEq(h.ownerOf(1), address(vault));
    }

    function test_Ai_Claim_WorksWhilePriceFeedsAreDown() public {
        _registerNft(address(wethNft));
        _allow(address(wethNft), SEL_CLAIM);
        vm.mockCallRevert(address(lens), abi.encodeWithSelector(lens.getLiquidNavUsd.selector), "STALE");
        vm.mockCallRevert(address(lens), abi.encodeWithSelector(lens.requireFresh.selector), "STALE");
        vm.mockCallRevert(address(lens), abi.encodeWithSelector(lens.valueOf.selector), "STALE");
        vm.mockCallRevert(address(lens), abi.encodeWithSelector(lens.quote.selector), "STALE");

        vm.prank(aiAgent);
        vault.claimExternalNftReward(address(wethNft), abi.encodeCall(MockRewardNft.claimRewards, (7)), _none());
        assertEq(weth.balanceOf(address(vault)), 1.02 ether);
    }
}
