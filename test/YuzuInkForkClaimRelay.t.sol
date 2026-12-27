// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, console2} from "forge-std/Test.sol";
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

interface IErc20Min {
    function balanceOf(address who) external view returns (uint256);
}

interface INftMin {
    function ownerOf(uint256 id) external view returns (address);
    function transferFrom(address from, address to, uint256 id) external;
}

interface IWiredMin {
    function pendingRewards(uint256 id) external view returns (uint256);
}

interface IQuotronTerminalsMin {
    function rewards() external view returns (address);
}

interface IQuotronLedgerMin {
    function pendingOf(uint256 id) external view returns (address[] memory tokens, uint256[] memory amounts);
    function relicTokens() external view returns (address[] memory);
}

/// @notice Claim relay against the REAL reward-bearing NFT collections on Ink mainnet (fork, nothing broadcast).
///         Needs INK_RPC_URL; without it both tests return without doing anything.
///         The vault and the registry are the real contracts. Mainframe, lens, socket bay, distributor, treasury
///         and hook are the Phase 4 mocks, as in test/YuzuClaimRelay.t.sol. WETH is Ink's real WETH.
///         The NFTs are moved into the vault by pranking their current holders.
///         Rewritten 2026-11-26: the first version passed 2 of 2 at fork block 62,168,893 but its file was lost
///         when the sandbox session was cut before saving.
///
///         Live targets read 2026-11-26:
///         WIRED    collection 0x7c701C0148E0e965065AA05E008AC9341E6eFC6c, claimRewards(uint256) = 0x0962ef79, pays WETH.
///         QUOTRONS collection 0x69b56842c64bBEAa58A7B7659761059E34147Be1, claimAndWithdraw(uint256[],address[]) =
///                  0xab05a250, pays wrapped xStocks out of each terminal's wallet.
contract YuzuInkForkClaimRelayTest is Test {
    address constant WETH = 0x4200000000000000000000000000000000000006;
    address constant WIRED = 0x7c701C0148E0e965065AA05E008AC9341E6eFC6c;
    address constant QUOTRONS = 0x69b56842c64bBEAa58A7B7659761059E34147Be1;
    bytes4 constant SEL_WIRED = 0x0962ef79;
    bytes4 constant SEL_QUOTRONS = 0xab05a250;
    uint256 constant WIRED_ID = 66;
    uint256 constant FORK_BLOCK = 64_839_339;

    bool forked;
    uint256 clock;

    YuzuRegistry registry;
    YuzuAccount vault;

    address guardian;
    address owner = address(0x1111);
    address recovery = address(0x9999);
    address seeder = address(0x5EED);
    address multisig = address(0x5AFE);
    address thief = address(0x7F1EF);

    function setUp() public {
        string memory rpc = vm.envOr("INK_RPC_URL", string(""));
        if (bytes(rpc).length == 0) return;
        vm.createSelectFork(rpc, FORK_BLOCK);
        forked = true;
        clock = block.timestamp;
        guardian = vm.addr(0xBEEF);

        MockWETH4 wethT = MockWETH4(payable(WETH));
        MockERC20_4 yuzu = new MockERC20_4("Yuzu", "YUZU", 18);
        MockPyth4 pyth = new MockPyth4();
        MockMainframe4 mainframe = new MockMainframe4();
        MockLens4 lens = new MockLens4();
        lens.addAsset(WETH, 2000e18, 18);

        YuzuRegistry.InitialAssetInput[] memory assets = new YuzuRegistry.InitialAssetInput[](1);
        assets[0] = YuzuRegistry.InitialAssetInput({
            asset: WETH,
            config: YuzuRegistry.AssetConfig({
                isRegistered: true, isPaused: false, isWrapper: false, isCryptoLeg: true, tokenDecimals: 18,
                maxAge: 86400, chainlinkFeed: address(0xFEED1), pythFeedId: bytes32(0)
            })
        });
        registry = new YuzuRegistry(multisig, assets, new YuzuRegistry.InitialRouteInput[](0));

        MockSocketBay4 socketBay = new MockSocketBay4(yuzu, wethT);
        MockDistributor4 distributor = new MockDistributor4();
        MockTreasury4 treasury = new MockTreasury4(wethT, address(distributor));
        MockHook4 hook = new MockHook4();

        YuzuAccountCompanion companion = new YuzuAccountCompanion(
            address(mainframe), address(lens), address(registry), address(socketBay), address(distributor),
            address(treasury), WETH, address(yuzu)
        );
        vault = new YuzuAccount(
            address(mainframe), address(lens), address(registry), address(socketBay), address(distributor),
            address(treasury), address(hook), address(pyth), WETH, address(yuzu), seeder,
            address(0xCA77), address(0xDEF0), address(companion)
        );

        mainframe.setUnit(1, owner, address(vault));
        deal(WETH, address(vault), 1 ether);
        vm.startPrank(seeder);
        vault.initializeFromSeeder(1, guardian, recovery);
        vault.recordSeed(WETH, 0.1 ether, SeedMode.US_BASKET);
        vm.stopPrank();
    }

    function _allow(address target, bytes4 sel) internal {
        bytes32 op = keccak256(abi.encode("SET_CLAIM_RELAY", target, sel, true));
        vm.prank(multisig);
        registry.queueOperation(op, "claim relay");
        clock += 48 hours;
        vm.warp(clock);
        vm.prank(multisig);
        registry.setClaimRelay(target, sel, true);
    }

    function _guard(address a) internal pure returns (address[] memory g) {
        g = new address[](1);
        g[0] = a;
    }

    function _addUnique(address[] memory arr, uint256 len, address x) internal pure returns (uint256) {
        if (x == address(0)) return len;
        for (uint256 i = 0; i < len; i++) {
            if (arr[i] == x) return len;
        }
        if (len < arr.length) {
            arr[len] = x;
            return len + 1;
        }
        return len;
    }

    function _enrolled(IQuotronLedgerMin ledger, uint256 id) internal view returns (bool) {
        try ledger.pendingOf(id) returns (address[] memory a, uint256[] memory) {
            return a.length != 0;
        } catch {
            return false;
        }
    }

    function test_ForkRelay_Wired_ClaimRewards() public {
        if (!forked) return;
        console2.log("fork block", block.number);
        _allow(WIRED, SEL_WIRED);

        address holder = INftMin(WIRED).ownerOf(WIRED_ID);
        console2.log("WIRED: id used", WIRED_ID);
        console2.log("WIRED: pending WETH (wei) while with its real holder", IWiredMin(WIRED).pendingRewards(WIRED_ID));
        vm.prank(holder);
        INftMin(WIRED).transferFrom(holder, address(vault), WIRED_ID);
        assertEq(INftMin(WIRED).ownerOf(WIRED_ID), address(vault), "vault holds the WIRED NFT");

        uint256 pending = IWiredMin(WIRED).pendingRewards(WIRED_ID);
        console2.log("WIRED: pending WETH (wei) once the vault holds it", pending);
        assertGt(pending, 0, "something to claim");

        // a transfer selector on the same real contract is refused by the vault
        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vm.prank(owner);
        vault.claimExternalNftReward(
            WIRED, abi.encodeWithSelector(bytes4(0x23b872dd), address(vault), thief, WIRED_ID), _guard(WIRED)
        );

        uint256 wethBefore = IErc20Min(WETH).balanceOf(address(vault));
        vm.prank(owner);
        vault.claimExternalNftReward(WIRED, abi.encodeWithSelector(SEL_WIRED, WIRED_ID), _guard(WIRED));
        uint256 got = IErc20Min(WETH).balanceOf(address(vault)) - wethBefore;
        console2.log("WIRED: WETH (wei) the vault received from claimRewards", got);

        assertEq(got, pending, "vault received exactly the pending WETH");
        assertEq(INftMin(WIRED).ownerOf(WIRED_ID), address(vault), "NFT still in the vault");
        assertEq(IWiredMin(WIRED).pendingRewards(WIRED_ID), 0, "nothing left pending");
    }

    function test_ForkRelay_Quotrons_ClaimAndWithdraw() public {
        if (!forked) return;
        console2.log("fork block", block.number);
        _allow(QUOTRONS, SEL_QUOTRONS);
        IQuotronLedgerMin ledger = IQuotronLedgerMin(IQuotronTerminalsMin(QUOTRONS).rewards());
        console2.log("QUOTRONS: rewards ledger", address(ledger));

        // move up to 6 real terminals into the vault. Only terminals the rewards ledger has enrolled: at fork block
        // 62,172,590 a batch that included unenrolled terminals 3 and 5 reverted NotEnrolled() (0xc950bf92) inside
        // the ledger, and the vault bubbled that revert up unchanged.
        uint256[] memory picked = new uint256[](6);
        uint256 n;
        for (uint256 id = 1; id <= 200 && n < 6; id++) {
            address holder;
            try INftMin(QUOTRONS).ownerOf(id) returns (address h) {
                holder = h;
            } catch {
                continue;
            }
            if (holder == address(0) || !_enrolled(ledger, id)) continue;
            vm.prank(holder);
            try INftMin(QUOTRONS).transferFrom(holder, address(vault), id) {
                if (INftMin(QUOTRONS).ownerOf(id) == address(vault)) picked[n++] = id;
            } catch {}
        }
        console2.log("QUOTRONS: terminals moved into the vault", n);
        for (uint256 i = 0; i < n; i++) console2.log("QUOTRONS: terminal id", picked[i]);
        assertGt(n, 0, "at least one terminal moved");

        // reward tokens: whatever the ledger reports as pending for those terminals
        address[] memory found = new address[](64);
        uint256 t;
        for (uint256 i = 0; i < n; i++) {
            try ledger.pendingOf(picked[i]) returns (address[] memory a, uint256[] memory) {
                for (uint256 j = 0; j < a.length; j++) t = _addUnique(found, t, a[j]);
            } catch {}
        }
        if (t == 0) {
            address[] memory r = ledger.relicTokens();
            for (uint256 j = 0; j < r.length; j++) t = _addUnique(found, t, r[j]);
        }
        console2.log("QUOTRONS: reward tokens asked for", t);
        assertGt(t, 0, "at least one reward token");

        uint256[] memory ids = new uint256[](n);
        for (uint256 i = 0; i < n; i++) ids[i] = picked[i];
        address[] memory toks = new address[](t);
        uint256[] memory before = new uint256[](t);
        for (uint256 j = 0; j < t; j++) {
            toks[j] = found[j];
            before[j] = IErc20Min(toks[j]).balanceOf(address(vault));
        }

        vm.prank(owner);
        vault.claimExternalNftReward(QUOTRONS, abi.encodeWithSelector(SEL_QUOTRONS, ids, toks), _guard(QUOTRONS));

        uint256 nonZero;
        for (uint256 j = 0; j < t; j++) {
            uint256 got = IErc20Min(toks[j]).balanceOf(address(vault)) - before[j];
            if (got != 0) {
                nonZero++;
                console2.log("QUOTRONS: received (token, raw units)", toks[j], got);
            }
        }
        console2.log("QUOTRONS: reward tokens with a non-zero payout", nonZero);
        assertGt(nonZero, 0, "the vault received at least one reward token");
        for (uint256 i = 0; i < n; i++) {
            assertEq(INftMin(QUOTRONS).ownerOf(ids[i]), address(vault), "terminal still in the vault");
        }
    }
}
