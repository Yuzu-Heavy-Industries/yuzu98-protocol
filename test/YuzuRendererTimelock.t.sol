// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {YuzuRenderer} from "../src/YuzuRenderer.sol";
import {Yuzu98v2} from "../src/Yuzu98v2.sol";
import {YuzuRegistry} from "../src/YuzuRegistry.sol";
import {SeedMode, BoltState, IYuzuNavLensView} from "../src/interfaces/IYuzuPhase6Interfaces.sol";
import {MockMainframeR, MockBayR, MockLensR, MockVaultR, MockNftR, MockRegistryR} from "./YuzuRendererStates.t.sol";

// ---------------------------------------------------------------------------------------------------------------
// Hostile / odd NFT collections for the count-first CRT readout (Commit 2)
// ---------------------------------------------------------------------------------------------------------------

contract NftRevert {
    function balanceOf(address) external pure returns (uint256) {
        revert("nope");
    }
}

contract NftBurner {
    function balanceOf(address) external pure returns (uint256) {
        assembly {
            for {} 1 {} {}
        }
    }
}

/// @dev returns no data at all for any call
contract NftShort {
    fallback() external {}
}

contract NftHuge {
    function balanceOf(address) external pure returns (uint256) {
        return type(uint256).max;
    }
}

/// @dev ERC-1155-only: claims 1155 and not 721, and (wrongly for a 1155) answers balanceOf(address) = 5.
contract Nft1155Only {
    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0xd9b67a26 || id == 0x01ffc9a7;
    }

    function balanceOf(address) external pure returns (uint256) {
        return 5;
    }
}

/// @dev claims both 721 and 1155: must still be counted.
contract NftHybrid {
    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0xd9b67a26 || id == 0x80ac58cd || id == 0x01ffc9a7;
    }

    function balanceOf(address) external pure returns (uint256) {
        return 2;
    }
}

/// @dev supportsInterface reverts: treated as ERC-721, so its balanceOf is counted.
contract NftSupportsReverts {
    function supportsInterface(bytes4) external pure returns (bool) {
        revert();
    }

    function balanceOf(address) external pure returns (uint256) {
        return 4;
    }
}

contract RegRevert {
    function getNftCollections() external pure returns (address[] memory) {
        revert("down");
    }
}

contract BareLens is IYuzuNavLensView {
    function tryGetNav(address) external pure returns (uint256, uint256, bool) {
        return (1000e18, 1000e18, false);
    }
}

abstract contract SvgHelpers is Test {
    function _after(string memory s, string memory p) internal pure returns (string memory) {
        bytes memory b = bytes(s);
        uint256 n = bytes(p).length;
        require(keccak256(_slice(b, 0, n)) == keccak256(bytes(p)), "prefix");
        return string(_slice(b, n, b.length - n));
    }

    function _between(string memory s, string memory a, string memory z) internal pure returns (string memory) {
        bytes memory b = bytes(s);
        int256 i = _find(b, bytes(a), 0);
        require(i >= 0, "start");
        uint256 st = uint256(i) + bytes(a).length;
        int256 j = _find(b, bytes(z), st);
        require(j >= 0, "end");
        return string(_slice(b, st, uint256(j) - st));
    }

    function _slice(bytes memory b, uint256 from, uint256 len) internal pure returns (bytes memory o) {
        o = new bytes(len);
        for (uint256 i; i < len; i++) o[i] = b[from + i];
    }

    function _find(bytes memory h, bytes memory n, uint256 from) internal pure returns (int256) {
        if (n.length == 0 || h.length < n.length) return -1;
        for (uint256 i = from; i + n.length <= h.length; i++) {
            bool ok = true;
            for (uint256 k; k < n.length; k++) {
                if (h[i + k] != n[k]) {
                    ok = false;
                    break;
                }
            }
            if (ok) return int256(i);
        }
        return -1;
    }

    function _has(string memory h, string memory n) internal pure returns (bool) {
        return _find(bytes(h), bytes(n), 0) >= 0;
    }

    function _count(string memory h, string memory n) internal pure returns (uint256 c) {
        bytes memory hb = bytes(h);
        bytes memory nb = bytes(n);
        int256 i = _find(hb, nb, 0);
        while (i >= 0) {
            c++;
            i = _find(hb, nb, uint256(i) + nb.length);
        }
    }

    function _b64dec(string memory s) internal pure returns (bytes memory out) {
        bytes memory d = bytes(s);
        uint256 len = d.length;
        uint256 pad = len > 0 && d[len - 1] == "=" ? (len > 1 && d[len - 2] == "=" ? 2 : 1) : 0;
        out = new bytes((len / 4) * 3 - pad);
        uint256 o;
        for (uint256 i; i < len; i += 4) {
            uint256 v = (_v(d[i]) << 18) | (_v(d[i + 1]) << 12) | (_v(d[i + 2]) << 6) | _v(d[i + 3]);
            if (o < out.length) out[o++] = bytes1(uint8(v >> 16));
            if (o < out.length) out[o++] = bytes1(uint8(v >> 8));
            if (o < out.length) out[o++] = bytes1(uint8(v));
        }
    }

    function _v(bytes1 c) internal pure returns (uint256) {
        uint8 x = uint8(c);
        if (x >= 65 && x <= 90) return x - 65;
        if (x >= 97 && x <= 122) return x - 71;
        if (x >= 48 && x <= 57) return x + 4;
        if (x == 43) return 62;
        if (x == 47) return 63;
        return 0;
    }

    function _svgOf(YuzuRenderer r, uint256 id) internal view returns (string memory svg, string memory json) {
        string memory uri = r.tokenURI(id);
        json = string(_b64dec(_after(uri, "data:application/json;base64,")));
        string memory img = _between(json, '"image":"data:image/svg+xml;base64,', '"');
        svg = string(_b64dec(img));
    }
}

/// @notice Commit 2 part 1: count-first NFT BAY readout, and tokenURI() can never be bricked by a collection.
contract YuzuRendererCountTest is SvgHelpers {
    YuzuRenderer renderer;
    MockMainframeR mf;
    MockBayR bay;
    MockLensR lens;
    MockRegistryR reg;
    address vault;
    address frozenVault;

    uint256 constant ID = 7;

    function setUp() public {
        vm.warp(1_760_000_000);
        mf = new MockMainframeR();
        bay = new MockBayR();
        lens = new MockLensR();
        reg = new MockRegistryR();
        lens.setRegistry(address(reg));
        renderer = new YuzuRenderer(address(mf), address(bay), address(lens));

        MockVaultR v = new MockVaultR();
        v.set(true, false, SeedMode.US_BASKET, true);
        vault = address(v);
        MockVaultR fv = new MockVaultR();
        fv.set(true, true, SeedMode.US_BASKET, true);
        frozenVault = address(fv);

        mf.setUnit(ID, 3, false, BoltState.UNBOLTED, 0, vault, 0);
        bay.set(ID, 2, 175_000e18, 0);
        lens.set(vault, 3000e18, 3000e18, false);
    }

    function _bay(uint256 id) internal view returns (string memory svg) {
        (svg,) = _svgOf(renderer, id);
    }

    function _addNft(uint256 n) internal returns (MockNftR c) {
        c = new MockNftR();
        c.set(vault, n);
        reg.add(address(c));
    }

    // ---- readout ---------------------------------------------------------------------------------------------

    function test_Count_Zero() public view {
        string memory svg = _bay(ID);
        assertTrue(_has(svg, ">0 NFTS<"));
        assertFalse(_has(svg, "NFTS $"));
        assertFalse(_has(svg, "DISPLAY"));
    }

    function test_Count_One_Singular() public {
        _addNft(1);
        string memory svg = _bay(ID);
        assertTrue(_has(svg, ">1 NFT<"));
        assertFalse(_has(svg, "1 NFTS"));
    }

    function test_Count_MultiAcrossCollections() public {
        _addNft(2);
        _addNft(1);
        _addNft(0);
        assertTrue(_has(_bay(ID), ">3 NFTS<"));
    }

    function test_Unpriced_NoFloor_ShowsBareCount() public {
        _addNft(3);
        // displayNav == liquidNav: no collection has a floor feed (or it is stale) -> no USD suffix
        string memory svg = _bay(ID);
        assertTrue(_has(svg, ">3 NFTS<"));
        assertFalse(_has(svg, "NFTS $"));
    }

    function test_Priced_ShowsCountThenFloor() public {
        _addNft(3);
        lens.set(vault, 3000e18, 5864e18, false); // floor adds $2,864
        assertTrue(_has(_bay(ID), ">3 NFTS $2,864<"));
    }

    function test_FloorFormats_FitTheFrame() public {
        _addNft(12);
        lens.set(vault, 0, 25_000e18, false);
        assertTrue(_has(_bay(ID), ">12 NFTS $25K<"));
        lens.set(vault, 0, 3_000_000e18, false);
        assertTrue(_has(_bay(ID), ">12 NFTS $3M<"));
        lens.set(vault, 0, 5_000_000_000e18, false);
        assertTrue(_has(_bay(ID), ">12 NFTS $1B+<"));
        lens.set(vault, 0, 9_999e18, false);
        assertTrue(_has(_bay(ID), ">12 NFTS $9,999<"));
    }

    function test_Count_Clamps_To_99Plus() public {
        reg.add(address(new NftHuge()));
        string memory svg = _bay(ID);
        assertTrue(_has(svg, ">99+ NFTS<"));
    }

    function test_ScanCap_32Collections() public {
        for (uint256 i; i < 40; i++) _addNft(1);
        assertTrue(_has(_bay(ID), ">32 NFTS<"), "only the first 32 collections are scanned");
    }

    // ---- tokenURI can never be bricked ------------------------------------------------------------------------

    function test_Hostile_Collections_NeverBrickTokenUri() public {
        reg.add(address(new NftRevert())); // balanceOf reverts
        reg.add(address(new NftBurner())); // balanceOf burns all gas (capped at 30k)
        reg.add(address(new NftShort())); // returns nothing
        reg.add(address(new Nft1155Only())); // skipped even though balanceOf answers 5
        reg.add(address(new NftHybrid())); // counted: 2
        reg.add(address(new NftSupportsReverts())); // treated as 721: counted 4
        reg.add(address(0xDEAD)); // no code: skipped
        _addNft(1); // plain 721: 1
        string memory uri = renderer.tokenURI(ID); // must not revert
        assertGt(bytes(uri).length, 0);
        assertTrue(_has(_bay(ID), ">7 NFTS<"), "2 hybrid + 4 supportsInterface-reverts + 1 plain");
    }

    function test_Hostile_GasBurner_IsGasBounded() public {
        uint256 g0 = gasleft();
        renderer.tokenURI(ID);
        uint256 base = g0 - gasleft();

        for (uint256 i; i < 32; i++) reg.add(address(new NftBurner()));
        uint256 g1 = gasleft();
        renderer.tokenURI(ID); // must not revert
        uint256 withBurners = g1 - gasleft();

        // 32 burners x (30k cap on supportsInterface + 30k cap on balanceOf) = 1.92M worst case, never unbounded
        assertLt(withBurners - base, 2_100_000, "burners are capped per call, tokenURI stays bounded");
    }

    function test_Registry_Reverting_Shows_Zero() public {
        lens.setRegistry(address(new RegRevert()));
        assertTrue(_has(_bay(ID), ">0 NFTS<"));
    }

    function test_Registry_NoCode_Or_Zero_Shows_Zero() public {
        lens.setRegistry(address(0xBEEF));
        assertTrue(_has(_bay(ID), ">0 NFTS<"));
        lens.setRegistry(address(0));
        assertTrue(_has(_bay(ID), ">0 NFTS<"));
    }

    function test_Lens_WithoutRegistryGetter_Shows_Zero() public {
        YuzuRenderer r2 = new YuzuRenderer(address(mf), address(bay), address(new BareLens()));
        (string memory svg,) = _svgOf(r2, ID);
        assertTrue(_has(svg, ">0 NFTS<"));
    }

    function test_RegistrySelector_Constant_Is_Right() public pure {
        // YuzuNavLens exposes `YuzuRegistry public immutable registry` -> registry()
        assertEq(bytes4(keccak256("registry()")), bytes4(0x7b103999));
    }

    // ---- SVG stays valid XML / base64 across every chassis state ---------------------------------------------

    function _checkValid(uint256 id) internal view {
        (string memory svg, string memory json) = _svgOf(renderer, id);
        assertEq(_count(svg, "<svg "), _count(svg, "</svg>"), "svg");
        assertEq(_count(svg, "<defs>"), _count(svg, "</defs>"), "defs");
        assertEq(_count(svg, "<g"), _count(svg, "</g>"), "g");
        assertEq(_count(svg, "<text "), _count(svg, "</text>"), "text");
        assertEq(_count(svg, "http"), 1, "only the xmlns URL");
        assertEq(_count(svg, "href"), 0);
        assertEq(_count(svg, "@import"), 0);
        assertTrue(_has(json, '{"name":"YUZU-98 #'));
        assertTrue(_has(json, '}]}'));
    }

    function test_AllChassisStates_ValidXml_0_1_3_Nfts() public {
        // sealed crate, committed crate, bolted crate, grades 1-5, gutted, bolted, frozen
        mf.setUnit(100, 0, false, BoltState.UNBOLTED, 0, vault, 0);
        mf.setUnit(101, 0, false, BoltState.UNBOLTED, 0, vault, block.number + 2);
        mf.setUnit(102, 0, false, BoltState.BOLTED, 1, vault, 0);
        for (uint8 g = 1; g <= 5; g++) mf.setUnit(100 + g + 2, g, false, BoltState.UNBOLTED, 0, vault, 0);
        mf.setUnit(110, 3, true, BoltState.UNBOLTED, 0, vault, 0);
        mf.setUnit(111, 4, false, BoltState.BOLTED, 1, vault, 0);
        mf.setUnit(112, 2, false, BoltState.UNBOLTED, 0, frozenVault, 0);
        lens.set(frozenVault, 3180e18, 3180e18, false);

        uint256[3] memory counts = [uint256(0), 1, 3];
        MockNftR a = new MockNftR();
        reg.add(address(a));
        for (uint256 c; c < counts.length; c++) {
            a.set(vault, counts[c]);
            a.set(frozenVault, counts[c]);
            for (uint256 id = 100; id <= 112; id++) _checkValid(id);
        }
    }

    function test_Gutted_Shows_Count_In_Red_Frame() public {
        _addNft(2);
        mf.setUnit(110, 3, true, BoltState.UNBOLTED, 0, vault, 0);
        (string memory svg,) = _svgOf(renderer, 110);
        assertTrue(_has(svg, ">2 NFTS<"));
        assertTrue(_has(svg, "#FF2A2A"));
    }
}

contract MockRenderA {
    string public tag;

    constructor(string memory t) {
        tag = t;
    }

    function tokenURI(uint256) external view returns (string memory) {
        return tag;
    }
}

contract MockCartridgeReg {
    address public registry;

    constructor(address r) {
        registry = r;
    }

    function clearPolicyOnTransfer(uint256) external {}
}

/// @notice Commit 2 part 2: 48h-timelocked renderer swap on Yuzu98v2, gated by the registry admin.
contract YuzuRendererTimelockTest is SvgHelpers {
    Yuzu98v2 mf;
    YuzuRegistry registry;
    MockRenderA rA;
    MockRenderA rB;
    address admin;
    address seeder;
    address unitOwner;

    uint256 constant DELAY = 172_800;
    uint256 constant EXPIRY = 604_800;

    function setUp() public {
        vm.warp(1_760_000_000);
        admin = makeAddr("admin");
        seeder = makeAddr("seeder");
        unitOwner = makeAddr("unitOwner");
        registry = new YuzuRegistry(
            admin, new YuzuRegistry.InitialAssetInput[](0), new YuzuRegistry.InitialRouteInput[](0)
        );
        MockCartridgeReg cart = new MockCartridgeReg(address(registry));
        mf = new Yuzu98v2();
        rA = new MockRenderA("A");
        rB = new MockRenderA("B");
        mf.configureCore(seeder, makeAddr("treasury"), address(cart), address(rA));
        vm.prank(seeder);
        mf.mintFromSeeder(1, unitOwner, makeAddr("vault1"));
    }

    function _queueB() internal returns (uint256 readyAt) {
        vm.prank(admin);
        readyAt = mf.queueSetRenderer(address(rB));
    }

    // ---- authority ------------------------------------------------------------------------------------------

    function test_Unauthorized_Callers_Revert() public {
        address[4] memory bad = [makeAddr("stranger"), unitOwner, address(this), seeder];
        for (uint256 i; i < bad.length; i++) {
            vm.startPrank(bad[i]);
            vm.expectRevert(Yuzu98v2.OnlyRegistryAdmin.selector);
            mf.queueSetRenderer(address(rB));
            vm.expectRevert(Yuzu98v2.OnlyRegistryAdmin.selector);
            mf.executeSetRenderer();
            vm.expectRevert(Yuzu98v2.OnlyRegistryAdmin.selector);
            mf.cancelSetRenderer();
            vm.stopPrank();
        }
    }

    function test_Unauthorized_CannotExecute_AQueuedOp() public {
        uint256 readyAt = _queueB();
        vm.warp(readyAt);
        vm.prank(unitOwner);
        vm.expectRevert(Yuzu98v2.OnlyRegistryAdmin.selector);
        mf.executeSetRenderer();
        assertEq(mf.renderer(), address(rA));
    }

    function test_NoCartridge_Means_NoAdmin() public {
        Yuzu98v2 bare = new Yuzu98v2();
        bare.configureCore(seeder, makeAddr("treasury"), address(0), address(rA));
        vm.prank(admin);
        vm.expectRevert(Yuzu98v2.OnlyRegistryAdmin.selector);
        bare.queueSetRenderer(address(rB));
    }

    function test_AdminRotation_In_Registry_Carries_Over() public {
        address newAdmin = makeAddr("newAdmin");
        vm.prank(admin);
        registry.queueAdminRotation(newAdmin);
        vm.warp(block.timestamp + 30 days);
        vm.prank(newAdmin);
        registry.executeAdminRotation();
        assertEq(registry.admin(), newAdmin);

        vm.prank(admin);
        vm.expectRevert(Yuzu98v2.OnlyRegistryAdmin.selector);
        mf.queueSetRenderer(address(rB));
        vm.prank(newAdmin);
        mf.queueSetRenderer(address(rB));
    }

    // ---- queue validation -----------------------------------------------------------------------------------

    function test_Queue_Zero_And_Eoa_Revert() public {
        vm.startPrank(admin);
        vm.expectRevert(Yuzu98v2.InvalidRenderer.selector);
        mf.queueSetRenderer(address(0));
        vm.expectRevert(Yuzu98v2.InvalidRenderer.selector);
        mf.queueSetRenderer(makeAddr("eoa"));
        vm.stopPrank();
        assertEq(mf.pendingRendererReadyAt(), 0);
    }

    function test_Queue_Emits_And_Stores() public {
        vm.expectEmit(true, false, false, true, address(mf));
        emit Yuzu98v2.RendererQueued(address(rB), block.timestamp + DELAY);
        uint256 readyAt = _queueB();
        assertEq(readyAt, block.timestamp + DELAY);
        assertEq(mf.pendingRenderer(), address(rB));
        assertEq(mf.pendingRendererReadyAt(), readyAt);
        assertEq(mf.renderer(), address(rA), "nothing changes at queue time");
        assertEq(mf.tokenURI(1), "A");
    }

    function test_Queue_Twice_Reverts_Until_Cancelled() public {
        _queueB();
        vm.prank(admin);
        vm.expectRevert(Yuzu98v2.RendererOpPending.selector);
        mf.queueSetRenderer(address(rB));
    }

    // ---- delay / expiry -------------------------------------------------------------------------------------

    function test_Execute_Without_Queue_Reverts() public {
        vm.prank(admin);
        vm.expectRevert(Yuzu98v2.NoRendererOp.selector);
        mf.executeSetRenderer();
    }

    function test_Execute_Before_48h_Reverts() public {
        uint256 readyAt = _queueB();
        vm.startPrank(admin);
        vm.expectRevert(Yuzu98v2.RendererOpNotReady.selector);
        mf.executeSetRenderer();
        vm.warp(readyAt - 1);
        vm.expectRevert(Yuzu98v2.RendererOpNotReady.selector);
        mf.executeSetRenderer();
        vm.stopPrank();
        assertEq(mf.renderer(), address(rA));
    }

    function test_Execute_After_7d_Expiry_Reverts_Then_Cancel_Requeue() public {
        uint256 readyAt = _queueB();
        vm.warp(readyAt + EXPIRY + 1);
        vm.startPrank(admin);
        vm.expectRevert(Yuzu98v2.RendererOpExpired.selector);
        mf.executeSetRenderer();
        // an expired op still blocks a new queue until it is cancelled
        vm.expectRevert(Yuzu98v2.RendererOpPending.selector);
        mf.queueSetRenderer(address(rB));
        mf.cancelSetRenderer();
        mf.queueSetRenderer(address(rB));
        vm.stopPrank();
        assertEq(mf.renderer(), address(rA));
    }

    function test_Execute_At_Exact_Window_Edges_Works() public {
        uint256 readyAt = _queueB();
        vm.warp(readyAt + EXPIRY); // last valid second
        vm.prank(admin);
        mf.executeSetRenderer();
        assertEq(mf.renderer(), address(rB));
    }

    // ---- cancel ---------------------------------------------------------------------------------------------

    function test_Cancel_Clears_Pending_And_Blocks_Execute() public {
        uint256 readyAt = _queueB();
        vm.expectEmit(true, false, false, true, address(mf));
        emit Yuzu98v2.RendererCancelled(address(rB));
        vm.prank(admin);
        mf.cancelSetRenderer();
        assertEq(mf.pendingRenderer(), address(0));
        assertEq(mf.pendingRendererReadyAt(), 0);

        vm.warp(readyAt);
        vm.prank(admin);
        vm.expectRevert(Yuzu98v2.NoRendererOp.selector);
        mf.executeSetRenderer();
        assertEq(mf.tokenURI(1), "A");

        vm.prank(admin);
        vm.expectRevert(Yuzu98v2.NoRendererOp.selector);
        mf.cancelSetRenderer();
    }

    // ---- execute --------------------------------------------------------------------------------------------

    function test_Execute_After_48h_Switches_TokenUri_And_Emits() public {
        uint256 readyAt = _queueB();
        vm.warp(readyAt);
        vm.expectEmit(true, true, false, false, address(mf));
        emit Yuzu98v2.RendererUpdated(address(rA), address(rB));
        vm.expectEmit(false, false, false, true, address(mf));
        emit Yuzu98v2.BatchMetadataUpdate(0, type(uint256).max);
        vm.prank(admin);
        mf.executeSetRenderer();

        assertEq(mf.renderer(), address(rB));
        assertEq(mf.pendingRenderer(), address(0));
        assertEq(mf.pendingRendererReadyAt(), 0);
        assertEq(mf.tokenURI(1), "B");

        // a second swap needs a fresh 48h
        vm.prank(admin);
        mf.queueSetRenderer(address(rA));
        vm.prank(admin);
        vm.expectRevert(Yuzu98v2.RendererOpNotReady.selector);
        mf.executeSetRenderer();
    }

    function test_Execute_Rechecks_Code_At_Execution() public {
        uint256 readyAt = _queueB();
        vm.etch(address(rB), "");
        vm.warp(readyAt);
        vm.prank(admin);
        vm.expectRevert(Yuzu98v2.InvalidRenderer.selector);
        mf.executeSetRenderer();
        assertEq(mf.renderer(), address(rA));
    }

    // ---- zero custody authority -----------------------------------------------------------------------------

    function test_Renderer_Swap_Touches_Nothing_Else() public {
        address vault1 = mf.getVaultAddress(1);
        address ownerBefore = mf.ownerOf(1);
        uint8 gradeBefore = mf.grade(1);
        uint8 boltBefore = uint8(mf.boltState(1)); // Yuzu98v2 uses the Phase3 BoltState enum, so compare as uint8
        address seederBefore = mf.seeder();
        address treasuryBefore = mf.treasury();
        address cartBefore = mf.cartridge();
        uint256 supplyBefore = mf.commissionedCount();

        uint256 readyAt = _queueB();
        vm.warp(readyAt);
        vm.prank(admin);
        mf.executeSetRenderer();

        assertEq(mf.ownerOf(1), ownerBefore);
        assertEq(mf.getVaultAddress(1), vault1);
        assertTrue(mf.isYuzuVault(vault1));
        assertEq(mf.grade(1), gradeBefore);
        assertEq(uint8(mf.boltState(1)), boltBefore);
        assertEq(mf.seeder(), seederBefore);
        assertEq(mf.treasury(), treasuryBefore);
        assertEq(mf.cartridge(), cartBefore);
        assertEq(mf.commissionedCount(), supplyBefore);
        assertTrue(mf.coreConfigured());
    }

    function test_No_Other_Renderer_Setter_Exists() public {
        (bool ok,) = address(mf).call(abi.encodeWithSignature("setRenderer(address)", address(rB)));
        assertFalse(ok);
        (ok,) = address(mf).call(abi.encodeWithSignature("configureCore(address,address,address,address)", seeder, seeder, seeder, address(rB)));
        assertFalse(ok, "configureCore stays one-shot");
        assertEq(mf.renderer(), address(rA));
    }

    function test_SupportsInterface_4906_And_Existing() public view {
        assertTrue(mf.supportsInterface(0x80ac58cd), "ERC-721");
        assertTrue(mf.supportsInterface(0x5b5e139f), "ERC-721Metadata");
        assertTrue(mf.supportsInterface(0x01ffc9a7), "ERC-165");
        assertTrue(mf.supportsInterface(0x2a55205a), "ERC-2981");
        assertTrue(mf.supportsInterface(0x49064906), "ERC-4906");
        assertFalse(mf.supportsInterface(0xffffffff), "0xffffffff must be false");
    }
}
