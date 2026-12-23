// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {YuzuRenderer} from "../src/YuzuRenderer.sol";
import {
    SeedMode,
    BoltState,
    IYuzu98v2View,
    IYuzuSocketBayView,
    IYuzuNavLensView,
    IYuzuAccountView
} from "../src/interfaces/IYuzuPhase6Interfaces.sol";

/// @dev Mainframe mock that also exposes unsealCommitBlock (State 0 commit-locked art).
contract MockMainframeR is IYuzu98v2View {
    mapping(uint256 => uint8) public override grade;
    mapping(uint256 => bool) public override isGutted;
    mapping(uint256 => BoltState) public override boltState;
    mapping(uint256 => uint256) public override boltEpoch;
    mapping(uint256 => address) public override getVaultAddress;
    mapping(uint256 => uint256) public unsealCommitBlock;

    function setUnit(uint256 id, uint8 g, bool gut, BoltState b, uint256 ep, address v, uint256 commitBlk) external {
        grade[id] = g;
        isGutted[id] = gut;
        boltState[id] = b;
        boltEpoch[id] = ep;
        getVaultAddress[id] = v;
        unsealCommitBlock[id] = commitBlk;
    }
}

contract MockBayR is IYuzuSocketBayView {
    mapping(uint256 => uint8) public override ramTier;
    mapping(uint256 => uint256) public override ramLocked;
    mapping(uint256 => uint256) public override romBond;

    function set(uint256 id, uint8 t, uint256 ram, uint256 bond) external {
        ramTier[id] = t;
        ramLocked[id] = ram;
        romBond[id] = bond;
    }
}

/// @dev Commit 2: minimal ERC-721 balance holder + registry NFT list for the count-first NFT BAY readout.
contract MockNftR {
    mapping(address => uint256) public balanceOf;

    function set(address v, uint256 n) external {
        balanceOf[v] = n;
    }
}

contract MockRegistryR {
    address[] public cols;

    function add(address c) external {
        cols.push(c);
    }

    function getNftCollections() external view returns (address[] memory) {
        return cols;
    }
}

contract MockLensR is IYuzuNavLensView {
    mapping(address => uint256[3]) public nav;
    address public registry; // the renderer reads the NFT list through lens.registry()

    function setRegistry(address r) external {
        registry = r;
    }

    function set(address v, uint256 l, uint256 d, bool s) external {
        nav[v] = [l, d, s ? 1 : 0];
    }

    function tryGetNav(address v) external view override returns (uint256, uint256, bool) {
        return (nav[v][0], nav[v][1], nav[v][2] == 1);
    }
}

contract MockVaultR is IYuzuAccountView {
    address public override coldGuardian;
    bool public override guardianFrozen;
    SeedMode public override seedMode;
    address public override aiSessionKey;
    uint256 public override aiSessionExpiry;

    function set(bool guardian, bool frozen, SeedMode m, bool ai) external {
        coldGuardian = guardian ? address(0xBEEF) : address(0);
        guardianFrozen = frozen;
        seedMode = m;
        aiSessionKey = ai ? address(0xA1A1) : address(0);
        aiSessionExpiry = block.timestamp + 1 days;
    }
}

/// @notice Exercises every visual state of the ported PC-98 / Sealed Crate renderer through the REAL YuzuRenderer,
///         and dumps the real tokenURI strings to preview-out/ for the side-by-side gallery.
contract YuzuRendererStatesTest is Test {
    YuzuRenderer renderer;
    MockMainframeR mf;
    MockBayR bay;
    MockLensR lens;
    MockRegistryR nftReg;
    MockNftR nftA;

    uint256 constant ID_CRATE = 88;
    uint256 constant ID_CRATE_COMMIT = 89;
    uint256 constant ID_CRATE_BOLT = 90;
    uint256 constant ID_G1 = 788;
    uint256 constant ID_G2 = 215;
    uint256 constant ID_G3 = 42;
    uint256 constant ID_G4 = 188;
    uint256 constant ID_G5 = 0;
    uint256 constant ID_GUT = 43;
    uint256 constant ID_BOLT = 189;
    uint256 constant ID_FROZEN = 216;

    function setUp() public {
        vm.warp(1_760_000_000);
        mf = new MockMainframeR();
        bay = new MockBayR();
        lens = new MockLensR();
        nftReg = new MockRegistryR();
        nftA = new MockNftR();
        nftReg.add(address(nftA));
        lens.setRegistry(address(nftReg));
        renderer = new YuzuRenderer(address(mf), address(bay), address(lens));
        _seed();
    }

    function _vault(bool guardian, bool frozen, SeedMode m, bool ai) internal returns (address) {
        MockVaultR v = new MockVaultR();
        v.set(guardian, frozen, m, ai);
        return address(v);
    }

    function _seed() internal {
        mf.setUnit(ID_CRATE, 0, false, BoltState.UNBOLTED, 0, _vault(false, false, SeedMode.US_BASKET, false), 0);
        mf.setUnit(ID_CRATE_COMMIT, 0, false, BoltState.UNBOLTED, 0, _vault(false, false, SeedMode.NON_US_XSTOCK, false), block.number + 2);
        mf.setUnit(ID_CRATE_BOLT, 0, false, BoltState.BOLTED, 1, _vault(false, false, SeedMode.US_BASKET, false), 0);
        _g(ID_G1, 1, false, BoltState.UNBOLTED, 0, 1, 150_000, 1850, 1850, false, false);
        _g(ID_G2, 2, false, BoltState.UNBOLTED, 0, 2, 175_000, 3180, 3180, true, false);
        _g(ID_G3, 3, false, BoltState.UNBOLTED, 0, 3, 200_000, 3476, 4920, true, false);
        _g(ID_G4, 4, false, BoltState.UNBOLTED, 0, 4, 225_000, 3978, 6842, true, false);
        _g(ID_G5, 5, false, BoltState.UNBOLTED, 0, 5, 250_000, 139986, 142850, true, false);
        _g(ID_GUT, 3, true, BoltState.UNBOLTED, 0, 3, 200_000, 0, 0, true, false);
        _g(ID_BOLT, 4, false, BoltState.BOLTED, 1, 4, 225_000, 3978, 6842, true, false);
        _g(ID_FROZEN, 2, false, BoltState.UNBOLTED, 0, 2, 175_000, 3180, 3180, true, true);
        // Commit 2: vaulted NFT counts. G3 holds 1, G4 holds 3, everything else 0.
        nftA.set(mf.getVaultAddress(ID_G3), 1);
        nftA.set(mf.getVaultAddress(ID_G4), 3);
    }

    function _g(uint256 id, uint8 g, bool gut, BoltState b, uint256 ep, uint8 tier, uint256 ramK, uint256 liq, uint256 disp, bool guardian, bool frozen) internal {
        address v = _vault(guardian, frozen, SeedMode.US_BASKET, true);
        mf.setUnit(id, g, gut, b, ep, v, 0);
        bay.set(id, tier, ramK * 1e18, 0);
        lens.set(v, liq * 1e18, disp * 1e18, false);
    }

    function _svg(uint256 id) internal view returns (string memory svg, string memory json, uint256 uriLen) {
        string memory uri = renderer.tokenURI(id);
        uriLen = bytes(uri).length;
        json = string(_b64dec(_after(uri, "data:application/json;base64,")));
        string memory img = _between(json, '"image":"data:image/svg+xml;base64,', '"');
        svg = string(_b64dec(img));
    }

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

    function _selfContained(string memory svg) internal pure {
        assertEq(_count(svg, "http"), 1, "only the xmlns URL");
        assertEq(_count(svg, "href"), 0, "no external refs");
        assertEq(_count(svg, "@import"), 0, "no imports");
        assertEq(_count(svg, "<svg "), _count(svg, "</svg>"), "svg tags balanced");
        assertEq(_count(svg, "<defs>"), _count(svg, "</defs>"), "defs balanced");
        assertEq(_count(svg, "<g"), _count(svg, "</g>"), "g balanced");
    }

    function test_State0_FactorySealed() public view {
        (string memory svg,, uint256 n) = _svg(ID_CRATE);
        _selfContained(svg);
        assertTrue(_has(svg, "SEALED CARGO CRATE #0088"));
        assertTrue(_has(svg, "CRYPTO-LOCK ARMED"));
        assertTrue(_has(svg, "40% WETH / 40% kBTC / 20% USDG"));
        assertFalse(_has(svg, "COMMIT LOCKED"));
        assertGt(bytes(svg).length, 8000);
        assertGt(n, bytes(svg).length);
    }

    function test_State0_CommitLocked() public view {
        (string memory svg,,) = _svg(ID_CRATE_COMMIT);
        _selfContained(svg);
        assertTrue(_has(svg, "COMMIT LOCKED (BLK N+2) // FROZEN"));
        assertFalse(_has(svg, "CRYPTO-LOCK ARMED"));
        assertTrue(_has(svg, "0.075 ETH in wSPYx"));
    }

    function test_State0_Bolted() public view {
        (string memory svg,,) = _svg(ID_CRATE_BOLT);
        _selfContained(svg);
        assertTrue(_has(svg, "BOLTED FOR SALE"));
    }

    function test_Grade1_Production_NecBeige() public view {
        (string memory svg, string memory json,) = _svg(ID_G1);
        _selfContained(svg);
        assertTrue(_has(svg, "YUZU-98 #0788"));
        assertTrue(_has(svg, unicode"量産型"));
        assertTrue(_has(svg, "#EAE4D0"));
        assertTrue(_has(svg, "SLOT-1 RAM [T1: 150k $YUZU"));
        assertTrue(_has(svg, "$1,850 USD"));
        assertTrue(_has(svg, ">0 NFTS<"), "count-first, no floor -> bare count");
        assertFalse(_has(svg, "DISPLAY"));
        assertTrue(_has(svg, "ONLINE // WEIGHT: 1.00x"));
        assertTrue(_has(json, "PRODUCTION"));
    }

    function test_Grade2_Commercial_Gunmetal() public view {
        (string memory svg,,) = _svg(ID_G2);
        _selfContained(svg);
        assertTrue(_has(svg, unicode"業務用"));
        assertTrue(_has(svg, "#464C56"));
        assertTrue(_has(svg, "SLOT-1 RAM [T2: 175k $YUZU"));
        assertTrue(_has(svg, "ONLINE // WEIGHT: 1.56x"));
    }

    function test_Grade3_Laboratory_Teal() public view {
        (string memory svg,,) = _svg(ID_G3);
        _selfContained(svg);
        assertTrue(_has(svg, unicode"研究所"));
        assertTrue(_has(svg, "CLEANROOM LAB"));
        assertTrue(_has(svg, "#2B5B6C"));
        assertTrue(_has(svg, ">1 NFT $1,444<"), "1 NFT + floor USD");
        assertFalse(_has(svg, "DISPLAY"));
    }

    function test_Grade4_Prototype_Titanium() public view {
        (string memory svg,,) = _svg(ID_G4);
        _selfContained(svg);
        assertTrue(_has(svg, unicode"試作機"));
        assertTrue(_has(svg, "pb_188"));
        assertTrue(_has(svg, "sh_188"));
        assertTrue(_has(svg, "SLOT-1 RAM [T4: 225k $YUZU"));
        assertTrue(_has(svg, ">3 NFTS $2,864<"), "3 NFTS + floor USD");
    }

    function test_Grade5_HqMainframe_Gold() public view {
        (string memory svg, string memory json,) = _svg(ID_G5);
        _selfContained(svg);
        assertTrue(_has(svg, unicode"本社本機"));
        assertTrue(_has(svg, unicode"★ FOUNDER #0000 ★"));
        assertTrue(_has(svg, "fb_0"));
        assertTrue(_has(svg, "$139,986 USD"));
        assertTrue(_has(svg, "SLOT-1 RAM [T5: 250k $YUZU"));
        assertTrue(_has(svg, "ONLINE // WEIGHT: 5.00x"));
        assertTrue(_has(json, "HQ_MAINFRAME"));
    }

    function test_Gutted() public view {
        (string memory svg,,) = _svg(ID_GUT);
        _selfContained(svg);
        assertTrue(_has(svg, unicode"廃棄"));
        assertTrue(_has(svg, "PWR OFF"));
        assertTrue(_has(svg, "RAIDED"));
        assertTrue(_has(svg, "#FF2A2A"));
        assertFalse(_has(svg, "PWR ON"));
        assertTrue(_has(svg, "0.00x"));
    }

    function test_Bolted() public view {
        (string memory svg,,) = _svg(ID_BOLT);
        _selfContained(svg);
        assertTrue(_has(svg, "BOLTED (EPOCH 1) // FROZEN FOR SALE"));
    }

    function test_Frozen_And_Stale() public {
        (string memory svg,,) = _svg(ID_FROZEN);
        assertTrue(_has(svg, "FROZEN // COLD GUARDIAN PANIC LOCK"));
        address v = mf.getVaultAddress(ID_G1);
        lens.set(v, 1850e18, 1850e18, true);
        (string memory svg2,,) = _svg(ID_G1);
        assertTrue(_has(svg2, "LIQUID NAV [STALE]"));
    }

    function test_UniqueIdsPerToken() public view {
        (string memory a,,) = _svg(ID_G3);
        (string memory b,,) = _svg(ID_G5);
        assertTrue(_has(a, 'id="sc_42"'));
        assertTrue(_has(b, 'id="sc_0"'));
    }

    function test_SizesWithinSaneBounds() public view {
        uint256[11] memory ids = [ID_CRATE, ID_CRATE_COMMIT, ID_CRATE_BOLT, ID_G1, ID_G2, ID_G3, ID_G4, ID_G5, ID_GUT, ID_BOLT, ID_FROZEN];
        for (uint256 i; i < ids.length; i++) {
            (string memory svg,, uint256 n) = _svg(ids[i]);
            assertLt(bytes(svg).length, 40_000, "svg < 40 KB");
            assertLt(n, 100_000, "tokenURI < 100 KB");
        }
    }

    /// @dev Writes the REAL on-chain tokenURI strings (base64 JSON) to preview-out/ for the gallery builder.
    function test_DumpPreviewTokenUris() public {
        // Guarded: default `forge test` skips the filesystem write. Run with DUMP_PREVIEW=true (and fs_permissions for ./preview-out) to regenerate the gallery inputs.
        if (!vm.envOr("DUMP_PREVIEW", false)) return;
        string[11] memory names = ["crate_sealed", "crate_commit", "crate_bolted", "g1_production", "g2_commercial", "g3_laboratory", "g4_prototype", "g5_hq", "gutted", "bolted", "frozen"];
        uint256[11] memory ids = [ID_CRATE, ID_CRATE_COMMIT, ID_CRATE_BOLT, ID_G1, ID_G2, ID_G3, ID_G4, ID_G5, ID_GUT, ID_BOLT, ID_FROZEN];
        for (uint256 i; i < ids.length; i++) {
            vm.writeFile(string.concat("preview-out/", names[i], ".uri"), renderer.tokenURI(ids[i]));
        }
    }
}
