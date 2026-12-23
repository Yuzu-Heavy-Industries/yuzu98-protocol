// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {
    SeedMode,
    BoltState,
    ChassisRenderData,
    IYuzu98v2View,
    IYuzu98v2CommitView,
    IYuzuSocketBayView,
    IYuzuNavLensView,
    IYuzuAccountView,
    IYuzuNftListView
} from "./interfaces/IYuzuPhase6Interfaces.sol";
import {YuzuSvgCrateLib} from "./libraries/YuzuSvgCrateLib.sol";
import {YuzuSvgChassisLib} from "./libraries/YuzuSvgChassisLib.sol";
import {YuzuSvgScreenLib} from "./libraries/YuzuSvgScreenLib.sol";
import {YuzuSvgDeckLib} from "./libraries/YuzuSvgDeckLib.sol";
import {YuzuSvgBayLib} from "./libraries/YuzuSvgBayLib.sol";

/// @title YuzuRenderer — Contract 10 of 17 (YUZU-98 Master Specification v4.9, Sections 10.1, 10.2)
/// @notice On-chain SVG + Base64 JSON assembler. The art is a port of `buildCrateSVG` / `buildWorkstationSVG` from
///         web-sepolia/app.html, split across five external SVG libraries so every contract stays under 24,576 B runtime.
///         External ABI unchanged: constructor(mainframe, socketBay, lens), `tokenURI(uint256)`, three immutable getters.
contract YuzuRenderer {
    using Strings for uint256;

    IYuzu98v2View public immutable mainframe;
    IYuzuSocketBayView public immutable socketBay;
    IYuzuNavLensView public immutable lens;

    // Commit 2 (2026-12-21): count-first NFT BAY readout. Display only: nothing here touches NAV, fences or custody.
    uint256 private constant NFT_SCAN_MAX = 32; // collections read per render
    uint256 private constant NFT_CALL_GAS = 30_000; // gas cap on every external NFT read, so no collection can stall tokenURI()
    uint256 private constant NFT_COUNT_CLAMP = 1_000_000; // per-collection clamp, a hostile balanceOf can never overflow the sum
    bytes4 private constant SEL_BALANCE_OF = 0x70a08231; // balanceOf(address)
    bytes4 private constant SEL_SUPPORTS = 0x01ffc9a7; // supportsInterface(bytes4)
    bytes4 private constant ID_ERC721 = 0x80ac58cd;
    bytes4 private constant ID_ERC1155 = 0xd9b67a26;
    bytes4 private constant SEL_REGISTRY = 0x7b103999; // registry()

    error ZeroAddress();

    constructor(address mainframe_, address socketBay_, address lens_) {
        if (mainframe_ == address(0) || socketBay_ == address(0) || lens_ == address(0)) revert ZeroAddress();
        mainframe = IYuzu98v2View(mainframe_);
        socketBay = IYuzuSocketBayView(socketBay_);
        lens = IYuzuNavLensView(lens_);
    }

    function tokenURI(uint256 tokenId) external view returns (string memory) {
        ChassisRenderData memory d = _collectRenderData(tokenId);

        string memory svg;
        if (d.grade == 0) {
            svg = YuzuSvgCrateLib.renderSealedCrate(
                tokenId, d.boltState == BoltState.BOLTED, d.committed, d.seedMode == SeedMode.NON_US_XSTOCK
            );
        } else {
            svg = string(
                abi.encodePacked(
                    YuzuSvgChassisLib.renderFrame(d),
                    YuzuSvgScreenLib.renderScreen(d),
                    YuzuSvgDeckLib.renderDeck(d),
                    YuzuSvgBayLib.renderBay(d)
                )
            );
        }

        string memory imageUri = string(abi.encodePacked("data:image/svg+xml;base64,", Base64.encode(bytes(svg))));
        string memory json = _buildMetadataJson(d, imageUri);

        return string(abi.encodePacked("data:application/json;base64,", Base64.encode(bytes(json))));
    }

    function _collectRenderData(uint256 tokenId) internal view returns (ChassisRenderData memory d) {
        d.tokenId = tokenId;
        d.grade = mainframe.grade(tokenId);
        d.isGutted = mainframe.isGutted(tokenId);
        d.boltState = mainframe.boltState(tokenId);
        d.boltEpoch = mainframe.boltEpoch(tokenId);
        d.ramTier = socketBay.ramTier(tokenId);
        d.ramLockedYuzu = socketBay.ramLocked(tokenId) / 1e18;
        d.romBondYuzu = socketBay.romBond(tokenId) / 1e18;

        if (d.grade == 0) {
            try IYuzu98v2CommitView(address(mainframe)).unsealCommitBlock(tokenId) returns (uint256 cb) {
                d.committed = cb != 0;
            } catch {}
        }

        address vault = mainframe.getVaultAddress(tokenId);
        if (vault != address(0)) {
            (d.liquidNavUsd18, d.displayNavUsd18, d.anyStale) = lens.tryGetNav(vault);
            d.nftCount = _countVaultedNfts(vault);
            if (vault.code.length > 0) {
                IYuzuAccountView acc = IYuzuAccountView(vault);
                try acc.coldGuardian() returns (address g) {
                    d.hasGuardian = (g != address(0));
                } catch {}
                try acc.guardianFrozen() returns (bool f) {
                    d.isFrozen = f;
                } catch {}
                try acc.seedMode() returns (SeedMode m) {
                    d.seedMode = m;
                } catch {}
                try acc.aiSessionKey() returns (address ai) {
                    if (ai != address(0)) {
                        try acc.aiSessionExpiry() returns (uint256 exp) {
                            d.aiActive = (block.timestamp <= exp);
                        } catch {}
                    }
                } catch {}
            }
        }
    }

    /// @dev Sums `balanceOf(vault)` over the registry's NFT collections (paused ones included, they are still held).
    ///      Never reverts: every external read is a gas-capped low-level staticcall whose failure or short return just
    ///      skips that collection. ERC-1155-only collections (ERC-165 says 1155 and not 721) are skipped.
    ///      The registry is reached through `lens.registry()`, so the constructor and external ABI are unchanged; a lens
    ///      without it (a mock) simply shows 0.
    function _countVaultedNfts(address vault) internal view returns (uint256 total) {
        (bool ok, uint256 word) = _word(address(lens), abi.encodeWithSelector(SEL_REGISTRY));
        if (!ok || word == 0 || word > type(uint160).max) return 0;
        address reg = address(uint160(word));
        if (reg.code.length == 0) return 0;

        address[] memory cols;
        try IYuzuNftListView(reg).getNftCollections() returns (address[] memory c) {
            cols = c;
        } catch {
            return 0;
        }

        uint256 n = cols.length > NFT_SCAN_MAX ? NFT_SCAN_MAX : cols.length;
        for (uint256 i; i < n; i++) {
            address col = cols[i];
            if (col.code.length == 0 || _is1155Only(col)) continue;
            (bool balOk, uint256 c) = _word(col, abi.encodeWithSelector(SEL_BALANCE_OF, vault));
            if (!balOk) continue;
            total += c > NFT_COUNT_CLAMP ? NFT_COUNT_CLAMP : c;
        }
    }

    function _is1155Only(address col) internal view returns (bool) {
        (bool ok, uint256 w) = _word(col, abi.encodeWithSelector(SEL_SUPPORTS, ID_ERC1155));
        if (!ok || w != 1) return false;
        (bool ok721, uint256 w721) = _word(col, abi.encodeWithSelector(SEL_SUPPORTS, ID_ERC721));
        return !(ok721 && w721 == 1);
    }

    /// @dev Gas-capped staticcall returning the first 32-byte word; (false, 0) on revert, out-of-gas or a short return.
    ///      Only 32 bytes are ever copied back, so a return-data bomb from a hostile collection costs nothing extra.
    ///      The literal 30000 below is NFT_CALL_GAS (constants are not readable from inline assembly).
    function _word(address target, bytes memory data) private view returns (bool ok, uint256 w) {
        assembly ("memory-safe") {
            let p := mload(0x40)
            ok := staticcall(30000, target, add(data, 32), mload(data), p, 32)
            if lt(returndatasize(), 32) { ok := 0 }
            if ok { w := mload(p) }
        }
    }

    function _buildMetadataJson(ChassisRenderData memory d, string memory imageUri)
        internal
        pure
        returns (string memory)
    {
        string memory gName = YuzuSvgChassisLib.gradeName(d.grade);
        string memory modeStr = d.seedMode == SeedMode.US_BASKET ? "US_BASKET" : "NON_US_XSTOCK";
        string memory secState = _securityStateString(d);
        string memory guardStr = d.hasGuardian ? "BOUND" : "UNBOUND";
        string memory aiStr = d.aiActive ? "ACTIVE" : "INACTIVE";
        uint256 navDollars = d.liquidNavUsd18 / 1e18;

        return string(
            abi.encodePacked(
                '{"name":"YUZU-98 #',
                d.tokenId.toString(),
                " // ",
                gName,
                '","description":"Yuzu Heavy Industries (A Division of Yuzu Corp) - ERC-6551 Sovereign Multi-Asset Mainframe on Ink L2.","image":"',
                imageUri,
                '","animation_url":"',
                imageUri,
                '","attributes":[',
                '{"trait_type":"Chassis Grade","value":"',
                gName,
                '"},{"trait_type":"Seed Mode","value":"',
                modeStr,
                '"},{"trait_type":"RAM Bank Tier","value":"Tier ',
                uint256(d.ramTier).toString(),
                '"},{"trait_type":"RAM Locked ($YUZU)","display_type":"number","value":',
                d.ramLockedYuzu.toString(),
                '},{"trait_type":"ROM Bond ($YUZU)","display_type":"number","value":',
                d.romBondYuzu.toString(),
                '},{"trait_type":"Vault NAV (USD)","display_type":"number","value":',
                navDollars.toString(),
                '},{"trait_type":"Security State","value":"',
                secState,
                '"},{"trait_type":"Guardian","value":"',
                guardStr,
                '"},{"trait_type":"Bolt Epoch","display_type":"number","value":',
                d.boltEpoch.toString(),
                '},{"trait_type":"AI Co-Processor","value":"',
                aiStr,
                '"}]}'
            )
        );
    }

    function _securityStateString(ChassisRenderData memory d) internal pure returns (string memory) {
        if (d.isGutted) return "GUTTED";
        if (d.isFrozen) return "FROZEN";
        if (d.boltState == BoltState.BOLTED) return "BOLTED";
        if (d.boltState == BoltState.UNBOLTING) return "UNBOLTING";
        return "UNBOLTED";
    }
}
