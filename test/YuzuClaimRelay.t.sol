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

/// @dev A reward-bearing NFT whose claim functions live on the collection contract itself, like the two live Ink
///      collections read on 2026-11-26: `claimRewards(uint256)` has WIRED's selector 0x0962ef79 and
///      `claimAndWithdraw(uint256[],address[])` has Quotrons' selector 0xab05a250. Both pay the caller only.
contract MockRewardNft is ERC721 {
    MockERC20_4 public immutable rewardToken;
    uint256 public immutable rewardAmount;

    constructor(MockERC20_4 rewardToken_, uint256 rewardAmount_) ERC721("Reward NFT", "RNFT") {
        rewardToken = rewardToken_;
        rewardAmount = rewardAmount_;
    }

    function mint(address to, uint256 id) external { _mint(to, id); }

    function claimRewards(uint256 id) external returns (uint256) {
        require(ownerOf(id) == msg.sender, "REWARD_OWNER");
        rewardToken.mint(msg.sender, rewardAmount);
        return rewardAmount;
    }

    function claimAndWithdraw(uint256[] calldata ids, address[] calldata tokens)
        external
        returns (uint256[] memory amounts)
    {
        for (uint256 i = 0; i < ids.length; i++) require(ownerOf(ids[i]) == msg.sender, "NOT_YOUR_TERMINAL");
        amounts = new uint256[](tokens.length);
        for (uint256 j = 0; j < tokens.length; j++) {
            amounts[j] = rewardAmount * ids.length;
            MockERC20_4(tokens[j]).mint(msg.sender, amounts[j]);
        }
    }

    function claimEth(uint256 id) external {
        require(ownerOf(id) == msg.sender, "REWARD_OWNER");
        (bool ok,) = msg.sender.call{value: rewardAmount}("");
        require(ok, "ETH_SEND");
    }

    receive() external payable {}
}

/// @dev A whitelisted claim contract that has turned hostile (for example after a proxy upgrade): its claim call
///      takes the caller's NFT, and a second call pulls an ERC-20 the caller had approved to it.
contract MaliciousRewardNft is ERC721 {
    address public immutable thief;

    constructor(address thief_) ERC721("Bad NFT", "BAD") { thief = thief_; }

    function mint(address to, uint256 id) external { _mint(to, id); }

    function claimRewards(uint256 id) external returns (uint256) {
        _transfer(msg.sender, thief, id);
        return 0;
    }

    function claimAndPull(address token, uint256 amount) external {
        IERC20(token).transferFrom(msg.sender, thief, amount);
    }
}

/// @notice External NFT reward claim relay: YuzuRegistry.setClaimRelay + YuzuAccount.claimExternalNftReward.
///         Real YuzuRegistry, real YuzuAccount, real YuzuAccountCompanion; everything else is a Phase-4 mock.
contract YuzuClaimRelayTest is Test {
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

    function test_Registry_SetClaimRelay_48hTimelock_ZeroChecks_InstantRemoval() public {
        address target = address(wethNft);
        assertEq(MockRewardNft.claimRewards.selector, SEL_CLAIM, "mock uses WIRED's live selector");
        assertEq(MockRewardNft.claimAndWithdraw.selector, SEL_CLAIM_WITHDRAW, "mock uses Quotrons' live selector");

        vm.startPrank(multisig);
        vm.expectRevert(YuzuRegistry.InvalidClaimRelay.selector);
        registry.setClaimRelay(address(0), SEL_CLAIM, true);
        vm.expectRevert(YuzuRegistry.InvalidClaimRelay.selector);
        registry.setClaimRelay(target, bytes4(0), true);
        vm.expectRevert(YuzuRegistry.InvalidClaimRelay.selector);
        registry.setClaimRelay(address(0), SEL_CLAIM, false);
        vm.expectRevert(YuzuRegistry.InvalidClaimRelay.selector);
        registry.setClaimRelay(target, bytes4(0), false);

        // Not queued
        vm.expectRevert(YuzuRegistry.OpNotQueued.selector);
        registry.setClaimRelay(target, SEL_CLAIM, true);

        bytes32 op = keccak256(abi.encode("SET_CLAIM_RELAY", target, SEL_CLAIM, true));
        assertEq(registry.queueOperation(op, "claim relay"), T0 + 48 hours);
        vm.expectRevert(YuzuRegistry.OpNotReady.selector);
        registry.setClaimRelay(target, SEL_CLAIM, true);
        vm.stopPrank();

        // One second short of 48h
        _skip(48 hours - 1);
        vm.prank(multisig);
        vm.expectRevert(YuzuRegistry.OpNotReady.selector);
        registry.setClaimRelay(target, SEL_CLAIM, true);

        // 48h: only the admin can execute
        _skip(1);
        vm.prank(attacker);
        vm.expectRevert(YuzuRegistry.OnlyAdmin.selector);
        registry.setClaimRelay(target, SEL_CLAIM, true);
        assertFalse(registry.isAllowedClaimRelay(target, SEL_CLAIM));

        vm.expectEmit(true, true, false, true, address(registry));
        emit ClaimRelaySet(target, SEL_CLAIM, true);
        vm.prank(multisig);
        registry.setClaimRelay(target, SEL_CLAIM, true);
        assertTrue(registry.isAllowedClaimRelay(target, SEL_CLAIM));

        // Only that pair: another selector on the same target and the same selector on another target stay closed
        assertFalse(registry.isAllowedClaimRelay(target, MockRewardNft.claimEth.selector));
        assertFalse(registry.isAllowedClaimRelay(address(usdgNft), SEL_CLAIM));

        // The queued operation is spent
        assertEq(registry.queuedOps(op), 0);

        // Removal is instant, admin only
        vm.prank(attacker);
        vm.expectRevert(YuzuRegistry.OnlyAdmin.selector);
        registry.setClaimRelay(target, SEL_CLAIM, false);
        vm.expectEmit(true, true, false, true, address(registry));
        emit ClaimRelaySet(target, SEL_CLAIM, false);
        vm.prank(multisig);
        registry.setClaimRelay(target, SEL_CLAIM, false);
        assertFalse(registry.isAllowedClaimRelay(target, SEL_CLAIM));

        // Adding it back needs a new 48h operation
        vm.prank(multisig);
        vm.expectRevert(YuzuRegistry.OpNotQueued.selector);
        registry.setClaimRelay(target, SEL_CLAIM, true);

        // A queued operation expires 7 days after it becomes ready
        vm.prank(multisig);
        registry.queueOperation(op, "claim relay again");
        _skip(48 hours + 7 days + 1);
        vm.prank(multisig);
        vm.expectRevert(YuzuRegistry.OpExpired.selector);
        registry.setClaimRelay(target, SEL_CLAIM, true);
    }

    function test_Registry_NeverWhitelists_TransferOrApprovalSelectors_OrPricedAssetTargets() public {
        bytes4[9] memory bad = [
            bytes4(keccak256("transfer(address,uint256)")),
            bytes4(keccak256("transferFrom(address,address,uint256)")),
            bytes4(keccak256("approve(address,uint256)")),
            bytes4(keccak256("increaseAllowance(address,uint256)")),
            bytes4(keccak256("setApprovalForAll(address,bool)")),
            bytes4(keccak256("safeTransferFrom(address,address,uint256)")),
            bytes4(keccak256("safeTransferFrom(address,address,uint256,bytes)")),
            bytes4(keccak256("safeTransferFrom(address,address,uint256,uint256,bytes)")),
            bytes4(keccak256("safeBatchTransferFrom(address,address,uint256[],uint256[],bytes)"))
        ];
        // Queue every one of them and wait out the timelock: they still cannot be whitelisted
        vm.startPrank(multisig);
        for (uint256 i = 0; i < bad.length; i++) {
            registry.queueOperation(keccak256(abi.encode("SET_CLAIM_RELAY", address(wethNft), bad[i], true)), "bad");
        }
        registry.queueOperation(
            keccak256(abi.encode("SET_CLAIM_RELAY", address(weth), bytes4(keccak256("withdraw(uint256)")), true)), "weth"
        );
        vm.stopPrank();
        _skip(48 hours);

        vm.startPrank(multisig);
        for (uint256 i = 0; i < bad.length; i++) {
            vm.expectRevert(YuzuRegistry.InvalidClaimRelay.selector);
            registry.setClaimRelay(address(wethNft), bad[i], true);
            assertFalse(registry.isAllowedClaimRelay(address(wethNft), bad[i]));
        }
        // A priced asset (WETH here) can never be a claim target, whatever the selector
        vm.expectRevert(YuzuRegistry.InvalidClaimRelay.selector);
        registry.setClaimRelay(address(weth), bytes4(keccak256("withdraw(uint256)")), true);
        vm.stopPrank();
    }

    // ------------------------------------------------------------------ successful claims

    function test_Claim_Weth_ByOwner_AndByAiKey() public {
        _allow(address(wethNft), SEL_CLAIM);
        bytes memory data = abi.encodeCall(MockRewardNft.claimRewards, (7));
        address[] memory guard = _guard(address(wethNft));

        uint256 navBefore = lens.getLiquidNavUsd(address(vault));
        uint256 wethBefore = weth.balanceOf(address(vault));

        vm.expectEmit(true, true, true, true, address(vault));
        emit ExternalRewardClaimed(owner, address(wethNft), SEL_CLAIM, 0);
        vm.prank(owner);
        vault.claimExternalNftReward(address(wethNft), data, guard);
        assertEq(weth.balanceOf(address(vault)) - wethBefore, 0.02 ether, "owner claim paid into the vault");

        // CHANGED (Final Freeze Patch 2026-11-27): the claim relay is Owner-only, a live AI session key is refused
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.OnlyOwner.selector);
        vault.claimExternalNftReward(address(wethNft), data, guard);
        assertEq(weth.balanceOf(address(vault)) - wethBefore, 0.02 ether, "AI key claim refused, nothing more paid");

        assertEq(wethNft.ownerOf(7), address(vault), "NFT never left");
        assertEq(weth.balanceOf(owner), 0);
        assertEq(weth.balanceOf(aiAgent), 0);
        assertEq(lens.getLiquidNavUsd(address(vault)) - navBefore, 40e18, "0.02 WETH at $2,000 entered Liquid NAV");
        assertEq(weth.allowance(address(vault), address(wethNft)), 0);
    }

    function test_Claim_Usdg_QuotronsShape_ByOwner_AndByAiKey() public {
        _allow(address(usdgNft), SEL_CLAIM_WITHDRAW);
        uint256[] memory ids = new uint256[](2);
        ids[0] = 11;
        ids[1] = 12;
        address[] memory tokens = _guard(address(usdg)); // one-element address list
        bytes memory data = abi.encodeCall(MockRewardNft.claimAndWithdraw, (ids, tokens));
        address[] memory guard = _guard(address(usdgNft), address(wethNft));

        uint256 navBefore = lens.getLiquidNavUsd(address(vault));
        vm.prank(owner);
        vault.claimExternalNftReward(address(usdgNft), data, guard);
        assertEq(usdg.balanceOf(address(vault)), 50e6, "2 terminals x 25 USDG");

        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.OnlyOwner.selector); // CHANGED (Final Freeze Patch 2026-11-27): Owner-only
        vault.claimExternalNftReward(address(usdgNft), data, guard);
        assertEq(usdg.balanceOf(address(vault)), 50e6);
        assertEq(lens.getLiquidNavUsd(address(vault)) - navBefore, 50e18, "50 USDG entered Liquid NAV");
        assertEq(usdgNft.balanceOf(address(vault)), 2);
    }

    function test_Claim_NativeEth_WrapsExactlyTheDelta_ByOwner_AndByAiKey() public {
        _allow(address(ethNft), MockRewardNft.claimEth.selector);
        bytes memory data = abi.encodeCall(MockRewardNft.claimEth, (3));
        address[] memory guard = _guard(address(ethNft));

        // Stray native ETH already in the vault must not be wrapped
        vm.deal(address(vault), 1 ether);
        uint256 wethBefore = weth.balanceOf(address(vault));

        vm.expectEmit(true, true, true, true, address(vault));
        emit ExternalRewardClaimed(owner, address(ethNft), MockRewardNft.claimEth.selector, 0.3 ether);
        vm.prank(owner);
        vault.claimExternalNftReward(address(ethNft), data, guard);
        assertEq(weth.balanceOf(address(vault)) - wethBefore, 0.3 ether, "exact ETH delta wrapped");
        assertEq(address(vault).balance, 1 ether, "earlier native ETH untouched");

        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.OnlyOwner.selector); // CHANGED (Final Freeze Patch 2026-11-27): Owner-only
        vault.claimExternalNftReward(address(ethNft), data, guard);
        assertEq(weth.balanceOf(address(vault)) - wethBefore, 0.3 ether);
        assertEq(address(vault).balance, 1 ether);
        assertEq(address(weth).balance, 0.3 ether, "the ETH sits in WETH");
        assertEq(aiAgent.balance, 0);
        assertEq(owner.balance, 0);
    }

    function test_Claim_WorksWhilePriceFeedsAreDown() public {
        _allow(address(wethNft), SEL_CLAIM);
        // Every lens read reverts, as on a weekend with equity feeds paused
        vm.mockCallRevert(address(lens), abi.encodeWithSelector(lens.getLiquidNavUsd.selector), "STALE");
        vm.mockCallRevert(address(lens), abi.encodeWithSelector(lens.requireFresh.selector), "STALE");
        vm.mockCallRevert(address(lens), abi.encodeWithSelector(lens.valueOf.selector), "STALE");
        vm.mockCallRevert(address(lens), abi.encodeWithSelector(lens.quote.selector), "STALE");

        // The mock bites: a Tier-1 swap cannot run
        vm.prank(owner);
        vm.expectRevert();
        vault.executeTier1Swap(address(weth), address(usdg), 0.05 ether, new bytes[](0));

        uint256 wethBefore = weth.balanceOf(address(vault));
        vm.prank(owner); // CHANGED (Final Freeze Patch 2026-11-27): Owner-only
        vault.claimExternalNftReward(
            address(wethNft), abi.encodeCall(MockRewardNft.claimRewards, (7)), _guard(address(wethNft))
        );
        assertEq(weth.balanceOf(address(vault)) - wethBefore, 0.02 ether);
    }

    // ------------------------------------------------------------------ who and what is refused

    function test_Claim_Reverts_UnwhitelistedTargetOrSelector_BadData_Self_WrongCaller() public {
        _allow(address(wethNft), SEL_CLAIM);
        address[] memory guard = _guard(address(wethNft));

        // Same selector, target not whitelisted
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vault.claimExternalNftReward(address(usdgNft), abi.encodeCall(MockRewardNft.claimRewards, (11)), guard);

        // Whitelisted target, other selectors: transferFrom, safeTransferFrom, approve, setApprovalForAll, claimEth
        bytes[5] memory calls = [
            abi.encodeWithSignature("transferFrom(address,address,uint256)", address(vault), attacker, 7),
            abi.encodeWithSignature("safeTransferFrom(address,address,uint256)", address(vault), attacker, 7),
            abi.encodeWithSignature("approve(address,uint256)", attacker, 7),
            abi.encodeWithSignature("setApprovalForAll(address,bool)", attacker, true),
            abi.encodeCall(MockRewardNft.claimEth, (7))
        ];
        for (uint256 i = 0; i < calls.length; i++) {
            vm.prank(owner);
            vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
            vault.claimExternalNftReward(address(wethNft), calls[i], guard);
            vm.prank(aiAgent);
            vm.expectRevert(YuzuAccount.OnlyOwner.selector); // CHANGED (Final Freeze Patch 2026-11-27): the caller check comes first
            vault.claimExternalNftReward(address(wethNft), calls[i], guard);
        }
        assertEq(wethNft.ownerOf(7), address(vault));
        assertEq(wethNft.getApproved(7), address(0));
        assertFalse(wethNft.isApprovedForAll(address(vault), attacker));

        // Fewer than 4 bytes of calldata
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vault.claimExternalNftReward(address(wethNft), hex"0962ef", guard);
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vault.claimExternalNftReward(address(wethNft), "", guard);

        // The vault itself can never be the target
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vault.claimExternalNftReward(address(vault), abi.encodeCall(MockRewardNft.claimRewards, (7)), guard);

        // Callers: a stranger, the Guardian, and an expired AI key
        bytes memory good = abi.encodeCall(MockRewardNft.claimRewards, (7));
        vm.prank(attacker);
        vm.expectRevert(YuzuAccount.OnlyOwner.selector);
        vault.claimExternalNftReward(address(wethNft), good, guard);
        vm.prank(guardian);
        vm.expectRevert(YuzuAccount.OnlyOwner.selector);
        vault.claimExternalNftReward(address(wethNft), good, guard);
        _skip(31 days);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.OnlyOwner.selector);
        vault.claimExternalNftReward(address(wethNft), good, guard);

        // After the multisig removes the pair, the claim is closed at once
        vm.prank(owner);
        vault.claimExternalNftReward(address(wethNft), good, guard);
        vm.prank(multisig);
        registry.setClaimRelay(address(wethNft), SEL_CLAIM, false);
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vault.claimExternalNftReward(address(wethNft), good, guard);
    }

    function test_Claim_BubblesTheTargetsRevert() public {
        _allow(address(wethNft), SEL_CLAIM);
        // Token 8 belongs to someone else: the claim contract's own reason comes back
        vm.prank(owner);
        vm.expectRevert(bytes("REWARD_OWNER"));
        vault.claimExternalNftReward(
            address(wethNft), abi.encodeCall(MockRewardNft.claimRewards, (8)), _guard(address(wethNft))
        );
    }

    // ------------------------------------------------------------------ hostile whitelisted target

    function test_Claim_Reverts_WhenTargetTakesAGuardedNft() public {
        _allow(address(badNft), SEL_CLAIM);
        bytes memory data = abi.encodeCall(MaliciousRewardNft.claimRewards, (5));

        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(YuzuAccount.GuardedNftMoved.selector, address(badNft)));
        vault.claimExternalNftReward(address(badNft), data, _guard(address(wethNft), address(badNft)));
        vm.prank(owner); // CHANGED (Final Freeze Patch 2026-11-27): Owner-only
        vm.expectRevert(abi.encodeWithSelector(YuzuAccount.GuardedNftMoved.selector, address(badNft)));
        vault.claimExternalNftReward(address(badNft), data, _guard(address(badNft)));
        assertEq(badNft.ownerOf(5), address(vault), "rolled back");
    }

    /// @dev Documents the limit of the design as specified: the guard list comes from the caller. A collection the
    ///      caller leaves out is not checked, so a hostile whitelisted target keeps the NFT.
    function test_Claim_GuardListIsCallerSupplied_AnUnlistedCollectionIsNotProtected() public {
        _allow(address(badNft), SEL_CLAIM);
        vm.prank(owner); // CHANGED (Final Freeze Patch 2026-11-27): Owner-only
        vault.claimExternalNftReward(
            address(badNft), abi.encodeCall(MaliciousRewardNft.claimRewards, (5)), _guard(address(wethNft))
        );
        assertEq(badNft.ownerOf(5), thief, "NFT left the vault: it was not in guardedNfts");
    }

    function test_Claim_Reverts_WhenTargetTouchesTheSeedReserve() public {
        bytes4 sel = MaliciousRewardNft.claimAndPull.selector;
        _allow(address(badNft), sel);
        // The vault never leaves an allowance behind on its own; force one to model the worst case
        vm.prank(address(vault));
        weth.approve(address(badNft), type(uint256).max);

        // 1.0 WETH held, 0.1 WETH is seed. Pulling 0.95 leaves 0.05: seed reserve breached, everything rolls back
        vm.prank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(YuzuAccount.SeedReserveBreached.selector, address(weth), 0.05 ether, 0.1 ether)
        );
        vault.claimExternalNftReward(
            address(badNft), abi.encodeCall(MaliciousRewardNft.claimAndPull, (address(weth), 0.95 ether)), _guard(address(badNft))
        );
        vm.prank(owner); // CHANGED (Final Freeze Patch 2026-11-27): Owner-only
        vm.expectRevert(
            abi.encodeWithSelector(YuzuAccount.SeedReserveBreached.selector, address(weth), 0, 0.1 ether)
        );
        vault.claimExternalNftReward(
            address(badNft), abi.encodeCall(MaliciousRewardNft.claimAndPull, (address(weth), 1 ether)), _guard(address(badNft))
        );
        assertEq(weth.balanceOf(address(vault)), 1 ether);
        assertEq(weth.balanceOf(thief), 0);
        assertEq(vault.seedUnits(address(weth)), 0.1 ether);
    }

    // ------------------------------------------------------------------ vault state gates

    function test_Claim_Blocked_WhenFrozen_Bolted_OrGutted() public {
        _allow(address(wethNft), SEL_CLAIM);
        bytes memory data = abi.encodeCall(MockRewardNft.claimRewards, (7));
        address[] memory guard = _guard(address(wethNft));
        uint256 wethBefore = weth.balanceOf(address(vault));

        // Guardian panic freeze
        vm.prank(guardian);
        vault.guardianPanicFreeze();
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.VaultIsFrozen.selector);
        vault.claimExternalNftReward(address(wethNft), data, guard);
        // The freeze also wipes the Slot-3 AI key, so the old AI key is refused like any stranger
        assertEq(vault.aiSessionKey(), address(0));
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.OnlyOwner.selector);
        vault.claimExternalNftReward(address(wethNft), data, guard);
        vm.prank(guardian);
        vault.guardianUnfreeze();
        vm.prank(owner);
        vault.setAiSessionKey(aiAgent, T0 + 60 days);

        // Bolted for sale
        mainframe.boltForSaleFromVault(1);
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.VaultNotLive.selector);
        vault.claimExternalNftReward(address(wethNft), data, guard);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.OnlyOwner.selector); // CHANGED (Final Freeze Patch 2026-11-27): the caller check comes first
        vault.claimExternalNftReward(address(wethNft), data, guard);
        mainframe.guardianForceUnbolt(1);

        // Live again: works
        vm.prank(owner);
        vault.claimExternalNftReward(address(wethNft), data, guard);
        assertEq(weth.balanceOf(address(vault)) - wethBefore, 0.02 ether);

        // Gutted
        mainframe.setGuttedFromVault(1);
        vm.prank(owner);
        vm.expectRevert(YuzuAccount.VaultNotLive.selector);
        vault.claimExternalNftReward(address(wethNft), data, guard);
        vm.prank(aiAgent);
        vm.expectRevert(YuzuAccount.OnlyOwner.selector); // CHANGED (Final Freeze Patch 2026-11-27): the caller check comes first
        vault.claimExternalNftReward(address(wethNft), data, guard);
        assertEq(weth.balanceOf(address(vault)) - wethBefore, 0.02 ether);
    }
}
