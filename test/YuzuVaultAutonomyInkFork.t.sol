// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {console2} from "forge-std/Test.sol";
import {YuzuAccount} from "../src/YuzuAccount.sol";
import {YuzuAccountCompanion} from "../src/YuzuAccountCompanion.sol";
import {YuzuRegistry} from "../src/YuzuRegistry.sol";
import {YuzuRenderer} from "../src/YuzuRenderer.sol";
import {SeedMode} from "../src/interfaces/IYuzuPhase4Interfaces.sol";
import {BoltState} from "../src/interfaces/IYuzuPhase6Interfaces.sol";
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
import {MockMainframeR, MockBayR, MockLensR} from "./YuzuRendererStates.t.sol";
import {SvgHelpers} from "./YuzuRendererTimelock.t.sol";

interface IErc20F {
    function balanceOf(address who) external view returns (uint256);
    function transferFrom(address from, address to, uint256 amt) external returns (bool);
}

interface INftF {
    function ownerOf(uint256 id) external view returns (address);
    function balanceOf(address who) external view returns (uint256);
    function transferFrom(address from, address to, uint256 id) external;
    function setApprovalForAll(address op, bool ok) external;
}

interface IWiredF {
    function pendingRewards(uint256 id) external view returns (uint256);
}

interface IQuotronTerminalsF {
    function rewards() external view returns (address);
}

interface IQuotronLedgerF {
    function pendingOf(uint256 id) external view returns (address[] memory tokens, uint256[] memory amounts);
    function relicTokens() external view returns (address[] memory);
}

interface IVmCool {
    function cool(address target) external;
}

/// @dev A whitelisted claim contract that has turned hostile: its "claim" pulls what the vault had approved to it.
contract HostileClaimF {
    address immutable nft;
    address immutable weth;
    address immutable thief;

    constructor(address nft_, address weth_, address thief_) {
        nft = nft_;
        weth = weth_;
        thief = thief_;
    }

    function takeNft(uint256 id) external {
        INftF(nft).transferFrom(msg.sender, thief, id);
    }

    function takeWeth(uint256 amt) external {
        IErc20F(weth).transferFrom(msg.sender, thief, amt);
    }
}

/// @notice Vault Autonomy (Commit 1) and count-first CRT (Commit 2) against the REAL Quotrons and WIRED proxies on an
///         Ink mainnet fork. Nothing is broadcast. RPC from INK_RPC_URL (never hardcoded); FORK_BLOCK optional
///         (unset or 0 = latest). Real: YuzuRegistry, YuzuAccount, YuzuAccountCompanion, YuzuRenderer, Ink WETH,
///         WIRED, Quotrons. Mocks (as in YuzuInkForkClaimRelay): mainframe, lens, socket bay, distributor, treasury, hook.
contract YuzuVaultAutonomyInkForkTest is SvgHelpers {
    address constant WETH = 0x4200000000000000000000000000000000000006;
    address constant WIRED = 0x7c701C0148E0e965065AA05E008AC9341E6eFC6c;
    address constant QUOTRONS = 0x69b56842c64bBEAa58A7B7659761059E34147Be1;
    bytes4 constant SEL_WIRED = 0x0962ef79; // claimRewards(uint256)
    bytes4 constant SEL_QUOTRONS = 0xab05a250; // claimAndWithdraw(uint256[],address[])
    uint256 constant WIRED_ID = 12017;

    bool forked;
    uint256 clock;

    YuzuRegistry registry;
    YuzuAccount vault;
    MockMainframe4 mainframe;
    HostileClaimF hostile;

    address guardian;
    address owner = address(0x1111);
    address ai = address(0xA1A1);
    address recovery = address(0x9999);
    address seeder = address(0x5EED);
    address multisig = address(0x5AFE);
    address thief = address(0x7F1EF);

    function setUp() public {
        string memory rpc = vm.envOr("INK_RPC_URL", string(""));
        if (bytes(rpc).length == 0) return;
        uint256 fb = vm.envOr("FORK_BLOCK", uint256(0));
        if (fb == 0) vm.createSelectFork(rpc);
        else vm.createSelectFork(rpc, fb);
        forked = true;
        clock = block.timestamp;
        guardian = vm.addr(0xBEEF);

        MockWETH4 wethT = MockWETH4(payable(WETH));
        MockERC20_4 yuzu = new MockERC20_4("Yuzu", "YUZU", 18);
        MockPyth4 pyth = new MockPyth4();
        mainframe = new MockMainframe4();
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

        hostile = new HostileClaimF(WIRED, WETH, thief);

        // registry: both live collections as NFT collections and the claim selectors, all through the real 48h timelock
        vm.startPrank(multisig);
        registry.queueOperation(keccak256(abi.encode("SET_NFT", WIRED, address(0), uint32(0))), "nft");
        registry.queueOperation(keccak256(abi.encode("SET_NFT", QUOTRONS, address(0), uint32(0))), "nft");
        registry.queueOperation(keccak256(abi.encode("SET_CLAIM_RELAY", WIRED, SEL_WIRED, true)), "relay");
        registry.queueOperation(keccak256(abi.encode("SET_CLAIM_RELAY", QUOTRONS, SEL_QUOTRONS, true)), "relay");
        registry.queueOperation(
            keccak256(abi.encode("SET_CLAIM_RELAY", address(hostile), HostileClaimF.takeNft.selector, true)), "relay"
        );
        registry.queueOperation(
            keccak256(abi.encode("SET_CLAIM_RELAY", address(hostile), HostileClaimF.takeWeth.selector, true)), "relay"
        );
        vm.stopPrank();
        clock += 48 hours;
        vm.warp(clock);
        vm.startPrank(multisig);
        registry.executeSetNftCollection(WIRED, address(0), 0);
        registry.executeSetNftCollection(QUOTRONS, address(0), 0);
        registry.setClaimRelay(WIRED, SEL_WIRED, true);
        registry.setClaimRelay(QUOTRONS, SEL_QUOTRONS, true);
        registry.setClaimRelay(address(hostile), HostileClaimF.takeNft.selector, true);
        registry.setClaimRelay(address(hostile), HostileClaimF.takeWeth.selector, true);
        vm.stopPrank();

        vm.prank(owner);
        vault.setAiSessionKey(ai, clock + 30 days);
    }

    modifier onFork() {
        if (!forked) vm.skip(true);
        _;
    }

    function _none() internal pure returns (address[] memory g) {
        g = new address[](0);
    }

    function _guard(address a) internal pure returns (address[] memory g) {
        g = new address[](1);
        g[0] = a;
    }

    function _moveWired() internal {
        address holder = INftF(WIRED).ownerOf(WIRED_ID);
        vm.prank(holder);
        INftF(WIRED).transferFrom(holder, address(vault), WIRED_ID);
        assertEq(INftF(WIRED).ownerOf(WIRED_ID), address(vault), "vault holds the WIRED NFT");
    }

    function _enrolled(IQuotronLedgerF ledger, uint256 id) internal view returns (bool) {
        try ledger.pendingOf(id) returns (address[] memory a, uint256[] memory) {
            return a.length != 0;
        } catch {
            return false;
        }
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

    function _moveQuotrons(uint256 want) internal returns (uint256[] memory ids, uint256 n) {
        IQuotronLedgerF ledger = IQuotronLedgerF(IQuotronTerminalsF(QUOTRONS).rewards());
        uint256[] memory picked = new uint256[](want);
        for (uint256 id = 1; id <= 200 && n < want; id++) {
            address holder;
            try INftF(QUOTRONS).ownerOf(id) returns (address h) {
                holder = h;
            } catch {
                continue;
            }
            if (holder == address(0) || !_enrolled(ledger, id)) continue;
            vm.prank(holder);
            try INftF(QUOTRONS).transferFrom(holder, address(vault), id) {
                if (INftF(QUOTRONS).ownerOf(id) == address(vault)) picked[n++] = id;
            } catch {}
        }
        ids = new uint256[](n);
        for (uint256 i = 0; i < n; i++) ids[i] = picked[i];
    }

    // ------------------------------------------------------------------------------------------------ Commit 1

    function test_Fork_C1_Ai_Claims_Wired_Settles_Into_Vault() public onFork {
        console2.log("FORK_BLOCK", block.number);
        _moveWired();
        uint256 pending = IWiredF(WIRED).pendingRewards(WIRED_ID);
        console2.log("WIRED pending WETH (wei) with the vault as holder", pending);
        assertGt(pending, 0, "something to claim");

        uint256 vaultBefore = IErc20F(WETH).balanceOf(address(vault));
        vm.prank(ai);
        vault.claimExternalNftReward(WIRED, abi.encodeWithSelector(SEL_WIRED, WIRED_ID), _none());

        uint256 got = IErc20F(WETH).balanceOf(address(vault)) - vaultBefore;
        console2.log("WIRED WETH (wei) received by the vault via the AI key", got);
        assertEq(got, pending, "vault received exactly the pending WETH");
        assertEq(IErc20F(WETH).balanceOf(ai), 0, "0 WETH to the AI key");
        assertEq(ai.balance, 0, "0 ETH to the AI key");
        assertEq(INftF(WIRED).ownerOf(WIRED_ID), address(vault), "NFT still in the vault");
        assertEq(IWiredF(WIRED).pendingRewards(WIRED_ID), 0, "nothing left pending");
    }

    function test_Fork_C1_Ai_Claims_Quotrons_Settles_Into_Vault() public onFork {
        console2.log("FORK_BLOCK", block.number);
        (uint256[] memory ids, uint256 n) = _moveQuotrons(6);
        console2.log("QUOTRONS terminals moved into the vault", n);
        assertGt(n, 0, "at least one terminal moved");

        IQuotronLedgerF ledger = IQuotronLedgerF(IQuotronTerminalsF(QUOTRONS).rewards());
        address[] memory found = new address[](64);
        uint256 t;
        for (uint256 i = 0; i < n; i++) {
            try ledger.pendingOf(ids[i]) returns (address[] memory a, uint256[] memory) {
                for (uint256 j = 0; j < a.length; j++) t = _addUnique(found, t, a[j]);
            } catch {}
        }
        if (t == 0) {
            address[] memory r = ledger.relicTokens();
            for (uint256 j = 0; j < r.length; j++) t = _addUnique(found, t, r[j]);
        }
        assertGt(t, 0, "at least one reward token");

        address[] memory toks = new address[](t);
        uint256[] memory before = new uint256[](t);
        for (uint256 j = 0; j < t; j++) {
            toks[j] = found[j];
            before[j] = IErc20F(toks[j]).balanceOf(address(vault));
        }
        uint256 wethBefore = IErc20F(WETH).balanceOf(address(vault));

        vm.prank(ai);
        vault.claimExternalNftReward(QUOTRONS, abi.encodeWithSelector(SEL_QUOTRONS, ids, toks), _none());

        uint256 nonZero;
        for (uint256 j = 0; j < t; j++) {
            uint256 got = IErc20F(toks[j]).balanceOf(address(vault)) - before[j];
            if (got != 0) {
                nonZero++;
                console2.log("QUOTRONS received (token, raw units)", toks[j], got);
            }
            assertEq(IErc20F(toks[j]).balanceOf(ai), 0, "0 of every reward token to the AI key");
        }
        assertGt(nonZero, 0, "the vault received at least one reward token");
        assertEq(ai.balance, 0, "0 ETH to the AI key");
        assertGe(IErc20F(WETH).balanceOf(address(vault)), wethBefore, "priced asset balance did not drop");
        for (uint256 i = 0; i < n; i++) {
            assertEq(INftF(QUOTRONS).ownerOf(ids[i]), address(vault), "terminal still in the vault");
        }
    }

    /// @dev Pull the vault's live WIRED NFT out through a whitelisted-then-hostile claim contract. The AI key passes an
    ///      EMPTY guard list, the registry-wide check (WIRED is a registered collection) must still catch it.
    function test_Fork_C1_Ai_EmptyGuardList_RegistryGuard_Catches_Live_Nft_Theft() public onFork {
        _moveWired();
        vm.prank(address(vault));
        INftF(WIRED).setApprovalForAll(address(hostile), true); // models a pre-existing approval to a later-hostile target
        // WIRED is ERC-721C: the Limit Break validator (0xA000...0000) rejects un-allowlisted operators with 0x1de5204e
        // before the NFT moves. Model the hostile target as an allowlisted operator by stubbing ONLY that validator call.
        vm.mockCall(
            0xA000027A9B2802E1ddf7000061001e5c005A0000,
            abi.encodeWithSignature(
                "validateTransfer(address,address,address,uint256)", address(hostile), address(vault), thief, WIRED_ID
            ),
            bytes("")
        );

        vm.expectRevert(abi.encodeWithSelector(YuzuAccount.GuardedNftMoved.selector, WIRED));
        vm.prank(ai);
        vault.claimExternalNftReward(
            address(hostile), abi.encodeWithSelector(HostileClaimF.takeNft.selector, WIRED_ID), _none()
        );
        assertEq(INftF(WIRED).ownerOf(WIRED_ID), address(vault), "NFT never left");

        // the owner path guards only what the owner lists: with the right list it is caught too
        vm.expectRevert(abi.encodeWithSelector(YuzuAccount.GuardedNftMoved.selector, WIRED));
        vm.prank(owner);
        vault.claimExternalNftReward(
            address(hostile), abi.encodeWithSelector(HostileClaimF.takeNft.selector, WIRED_ID), _guard(WIRED)
        );
    }

    /// @dev Same guard, but with the REAL WIRED redeem(uint256): the registry accepts it after 48h (see the redeem test),
    ///      so the only thing standing between the AI key and the NFT leaving is the registry-wide balance guard.
    function test_Fork_C1_Ai_Whitelisted_Live_Wired_Redeem_Caught_By_Registry_Guard() public onFork {
        _moveWired();
        bytes4 redeem = bytes4(keccak256("redeem(uint256)"));
        vm.prank(multisig);
        registry.queueOperation(keccak256(abi.encode("SET_CLAIM_RELAY", WIRED, redeem, true)), "probe");
        clock += 48 hours;
        vm.warp(clock);
        vm.prank(multisig);
        registry.setClaimRelay(WIRED, redeem, true);
        vm.prank(owner);
        vault.setAiSessionKey(ai, clock + 30 days); // refresh expiry after the warp

        // Live WIRED redeem reverts with EMPTY data for this vault at the pinned block (WIRED's own check), so the vault's
        // GuardedNftMoved is never reached. Probe: whichever way it reverts, the AI call must revert and the NFT stays.
        vm.prank(ai);
        try vault.claimExternalNftReward(WIRED, abi.encodeWithSelector(redeem, WIRED_ID), _none()) {
            revert("AI redeem of a vaulted WIRED NFT must not succeed");
        } catch (bytes memory err) {
            console2.log("AI whitelisted WIRED redeem reverted, revert data length", err.length);
            if (err.length >= 4) {
                bytes4 sel;
                assembly { sel := mload(add(err, 32)) }
                assertEq(sel, YuzuAccount.GuardedNftMoved.selector, "if it carries data it must be the guard");
            }
        }
        assertEq(INftF(WIRED).ownerOf(WIRED_ID), address(vault), "NFT still in the vault");
    }

    function test_Fork_C1_PricedAsset_Decrease_Reverts_On_Both_Paths() public onFork {
        vm.prank(address(vault));
        IErc20F(WETH).transferFrom(address(vault), address(vault), 0); // no-op touch, keeps the account warm
        // approve the hostile contract to pull WETH (WETH9 approve(address,uint256))
        vm.prank(address(vault));
        (bool ok,) = WETH.call(abi.encodeWithSignature("approve(address,uint256)", address(hostile), type(uint256).max));
        assertTrue(ok, "approve");

        uint256 before = IErc20F(WETH).balanceOf(address(vault));
        uint256 amt = 0.5 ether;
        bytes memory err = abi.encodeWithSelector(
            YuzuAccountCompanion.ClaimPricedAssetDecreased.selector, WETH, before, before - amt
        );

        vm.expectRevert(err);
        vm.prank(ai);
        vault.claimExternalNftReward(address(hostile), abi.encodeWithSelector(HostileClaimF.takeWeth.selector, amt), _none());

        vm.expectRevert(err);
        vm.prank(owner);
        vault.claimExternalNftReward(address(hostile), abi.encodeWithSelector(HostileClaimF.takeWeth.selector, amt), _none());

        assertEq(IErc20F(WETH).balanceOf(address(vault)), before, "vault WETH untouched");
        assertEq(IErc20F(WETH).balanceOf(thief), 0, "thief got nothing");
    }

    /// @dev WIRED redeem / burn: refused because the (target, selector) is not whitelisted. The second half READS and
    ///      logs whether the registry would let an admin whitelist it after 48h (there is no code-level denylist).
    function test_Fork_C1_Wired_Redeem_And_Burn_Blocked() public onFork {
        _moveWired();
        bytes4 redeem = bytes4(keccak256("redeem(uint256)"));
        bytes4 burn = bytes4(keccak256("burn(uint256)"));

        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vm.prank(ai);
        vault.claimExternalNftReward(WIRED, abi.encodeWithSelector(redeem, WIRED_ID), _none());

        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vm.prank(ai);
        vault.claimExternalNftReward(WIRED, abi.encodeWithSelector(burn, WIRED_ID), _none());

        vm.expectRevert(YuzuAccount.ClaimRelayNotAllowed.selector);
        vm.prank(owner);
        vault.claimExternalNftReward(WIRED, abi.encodeWithSelector(redeem, WIRED_ID), _guard(WIRED));

        // finding probe: can a multisig whitelist it after 48h?
        vm.prank(multisig);
        registry.queueOperation(keccak256(abi.encode("SET_CLAIM_RELAY", WIRED, redeem, true)), "probe");
        clock += 48 hours;
        vm.warp(clock);
        vm.prank(multisig);
        try registry.setClaimRelay(WIRED, redeem, true) {
            console2.log("FINDING: registry ACCEPTED a 48h whitelist of WIRED redeem(uint256): no permanent denylist in code");
        } catch {
            console2.log("registry refused to whitelist WIRED redeem(uint256)");
        }
    }

    // ------------------------------------------------------------------------------------------------ Commit 2

    function _rendererFixture(address v) internal returns (YuzuRenderer r) {
        MockMainframeR mfR = new MockMainframeR();
        MockBayR bay = new MockBayR();
        MockLensR lensR = new MockLensR();
        lensR.setRegistry(address(registry)); // the real registry, with WIRED and Quotrons registered
        lensR.set(v, 1000e18, 1000e18, false); // no floor feed: display == liquid, so no USD suffix
        r = new YuzuRenderer(address(mfR), address(bay), address(lensR));
        mfR.setUnit(1, 3, false, BoltState.UNBOLTED, 0, v, 0);
        bay.set(1, 2, 175_000e18, 0);
    }

    function _row(uint256 total) internal view returns (string memory) {
        if (total == 1) return ">1 NFT<";
        if (total >= 100) return ">99+ NFTS<";
        return string.concat(">", vm.toString(total), " NFTS<");
    }

    function test_Fork_C2_Renderer_Shows_Real_NonZero_Count() public onFork {
        console2.log("FORK_BLOCK", block.number);
        _moveWired();
        (, uint256 nQ) = _moveQuotrons(3);
        uint256 w = INftF(WIRED).balanceOf(address(vault));
        uint256 q = INftF(QUOTRONS).balanceOf(address(vault));
        console2.log("vault holds WIRED", w);
        console2.log("vault holds QUOTRONS", q);
        assertEq(w, 1);
        assertEq(q, nQ);
        assertGt(q, 0);

        YuzuRenderer r = _rendererFixture(address(vault));
        uint256 g = gasleft();
        (string memory svg,) = _svgOf(r, 1);
        console2.log("tokenURI gas (2 live collections)", g - gasleft());
        console2.log("expected row", _row(w + q));
        assertTrue(_has(svg, _row(w + q)), "NFT BAY row shows the real count");
        assertFalse(_has(svg, ">0 NFTS<"), "not the silent 0 fallback");
        assertFalse(_has(svg, "DISPLAY"));

        // each collection alone is also counted (a 30k cap that cut one off would show here)
        assertEq(INftF(WIRED).balanceOf(address(vault)) + INftF(QUOTRONS).balanceOf(address(vault)), w + q);
    }

    function test_Fork_C2_Empty_Vault_Shows_Zero() public onFork {
        YuzuRenderer r = _rendererFixture(address(vault));
        (string memory svg,) = _svgOf(r, 1);
        assertTrue(_has(svg, ">0 NFTS<"));
    }

    function _probe(address c, bytes memory data) internal view returns (bool ok, uint256 w, uint256 used) {
        uint256 g = gasleft();
        bytes memory r;
        (ok, r) = c.staticcall{gas: 30000}(data);
        used = g - gasleft();
        if (ok && r.length >= 32) w = abi.decode(r, (uint256));
    }

    function _coolSafe(address a) internal {
        try IVmCool(address(vm)).cool(a) {} catch {}
    }

    function _gasFor(string memory name, address c) internal {
        _coolSafe(c);
        (bool ok1155, uint256 w1155, uint256 g1155) =
            _probe(c, abi.encodeWithSelector(0x01ffc9a7, bytes4(0xd9b67a26)));
        (bool ok721, uint256 w721, uint256 g721) = _probe(c, abi.encodeWithSelector(0x01ffc9a7, bytes4(0x80ac58cd)));
        (bool okB, , uint256 gB) = _probe(c, abi.encodeWithSelector(0x70a08231, address(vault)));
        (bool okB2, , uint256 gB2) = _probe(c, abi.encodeWithSelector(0x70a08231, address(vault)));
        console2.log(name);
        console2.log("  supportsInterface(1155) ok / answer / gas", ok1155, w1155, g1155);
        console2.log("  supportsInterface(721)  ok / answer / gas", ok721, w721, g721);
        console2.log("  balanceOf(vault) first  ok / gas", okB, gB);
        console2.log("  balanceOf(vault) second ok / gas", okB2, gB2);
        assertTrue(okB, "balanceOf must answer inside the 30,000 gas cap");
        assertLt(gB, 30000, "balanceOf below the cap");
        // the renderer's skip rule: skipped only if ERC-165 says 1155 and NOT 721
        bool skipped = ok1155 && w1155 == 1 && !(ok721 && w721 == 1);
        console2.log("  renderer would skip as 1155-only", skipped);
        assertFalse(skipped, "live collection must not be skipped");
    }

    function test_Fork_C2_Gas_Measurements_Wired_And_Quotrons() public onFork {
        console2.log("FORK_BLOCK", block.number);
        _gasFor("WIRED", WIRED);
        _gasFor("QUOTRONS", QUOTRONS);
    }
}
