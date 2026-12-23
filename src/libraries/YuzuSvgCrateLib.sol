// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {YuzuSvgPaletteLib as P} from "./YuzuSvgPaletteLib.sol";

/// @title YuzuSvgCrateLib — State 0 Sealed Cargo Crate (YUZU-98 v4.9 Sections 3.1, 10.1)
/// @notice Port of `buildCrateSVG` from web-sepolia/app.html: hazard stripes, wood slats, X-braces, corner brackets,
///         rivets, manifest plate, crypto-lock bar (factory-sealed / commit-locked / bolted), barcode, hanko.
library YuzuSvgCrateLib {
    using Strings for uint256;

    /// @param nonUsSeed true when the vault seed mode is NON_US_XSTOCK
    function renderSealedCrate(uint256 tokenId, bool isBolted, bool committed, bool nonUsSeed)
        external
        pure
        returns (string memory)
    {
        string memory sn = P.serial(tokenId);
        return string(abi.encodePacked(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 360" width="100%" height="100%" shape-rendering="crispEdges">',
            _shell(),
            _braces(),
            _label(sn),
            _panel(isBolted, committed, nonUsSeed),
            _barcode(sn)
        ));
    }

    function _shell() internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<rect width="360" height="360" fill="#06080E"/><rect x="18" y="334" width="324" height="12" fill="#020305"/>',
            '<rect x="36" y="332" width="54" height="10" fill="#1E293B" stroke="#475569" stroke-width="1.5"/><rect x="153" y="332" width="54" height="10" fill="#1E293B" stroke="#475569" stroke-width="1.5"/><rect x="270" y="332" width="54" height="10" fill="#1E293B" stroke="#475569" stroke-width="1.5"/>',
            '<polygon points="36,14 324,14 336,26 24,26" fill="#6E4D30"/><rect x="24" y="26" width="312" height="308" fill="#28313E" stroke="#64748B" stroke-width="2"/>',
            '<rect x="36" y="38" width="288" height="284" fill="#1B222C" stroke="#0F172A" stroke-width="2"/>',
            '<rect x="36" y="40" width="288" height="10" fill="#FFB000"/><rect x="36" y="310" width="288" height="10" fill="#FFB000"/>',
            _hazard(),
            '<rect x="44" y="52" width="272" height="256" fill="#4A331F" stroke="#1E130A" stroke-width="2"/>',
            _slats()
        ));
    }

    function _hazard() internal pure returns (string memory) {
        bytes memory a;
        for (uint256 x = 36; x < 316; x += 16) {
            a = abi.encodePacked(
                a,
                '<polygon points="', x.toString(), ',40 ', (x + 8).toString(), ',40 ', (x + 4).toString(), ',50 ', (x - 4).toString(), ',50" fill="#111315"/>',
                '<polygon points="', x.toString(), ',310 ', (x + 8).toString(), ',310 ', (x + 4).toString(), ',320 ', (x - 4).toString(), ',320" fill="#111315"/>'
            );
        }
        return string(a);
    }

    function _slats() internal pure returns (string memory) {
        bytes memory a;
        for (uint256 y = 76; y <= 284; y += 26) {
            a = abi.encodePacked(
                a,
                '<rect x="44" y="', y.toString(), '" width="272" height="3" fill="#24150B"/><rect x="44" y="', (y + 3).toString(), '" width="272" height="1" fill="#785436"/>'
            );
        }
        return string(a);
    }

    function _braces() internal pure returns (string memory) {
        bytes memory r;
        for (uint256 x = 44; x <= 316; x += 20) {
            r = abi.encodePacked(
                r,
                '<rect x="', x.toString(), '" y="30" width="4" height="4" fill="#94A3B8"/><rect x="', x.toString(), '" y="326" width="4" height="4" fill="#94A3B8"/>'
            );
        }
        return string(abi.encodePacked(
            '<polygon points="46,54 68,54 314,288 314,306 292,306 46,72" fill="#5C4028" stroke="#23160C" stroke-width="1.5"/>',
            '<polygon points="314,54 292,54 46,288 46,306 68,306 314,72" fill="#5C4028" stroke="#23160C" stroke-width="1.5"/>',
            '<g fill="#334155" stroke="#94A3B8" stroke-width="1.5"><polygon points="24,26 78,26 78,42 42,42 42,78 24,78"/><polygon points="336,26 282,26 282,42 318,42 318,78 336,78"/>',
            '<polygon points="24,334 78,334 78,318 42,318 42,282 24,282"/><polygon points="336,334 282,334 282,318 318,318 318,282 336,282"/></g>',
            r
        ));
    }

    function _label(string memory sn) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<rect x="58" y="60" width="244" height="44" fill="#11161F" stroke="#94A3B8" stroke-width="2"/>',
            '<rect x="78.5" y="64" width="2" height="5" fill="#28FF68"/><rect x="82" y="64" width="4" height="4" fill="#28FF68"/>',
            '<circle cx="80" cy="83" r="11.5" fill="#FFB000" stroke="#D92B1E" stroke-width="2.5"/>',
            unicode'<text x="102" y="75" fill="#FFB000" font-family="monospace" font-weight="bold" font-size="8.8">YUZU HEAVY INDUSTRIES // 柚子重工</text>',
            '<text x="102" y="87" fill="#FFFFFF" font-family="monospace" font-weight="bold" font-size="9.5">SEALED CARGO CRATE #', sn, '</text>',
            unicode'<text x="102" y="98" fill="#00E5FF" font-family="monospace" font-weight="bold" font-size="7.5">FRAGILE // ERC-6551 MAINFRAME • CHAIN 57073</text>'
        ));
    }

    function _panel(bool bolted, bool committed, bool nonUs) internal pure returns (string memory) {
        string memory lock = committed
            ? "COMMIT LOCKED (BLK N+2) // FROZEN"
            : (bolted ? unicode"BOLTED FOR SALE // 未開封" : unicode"CRYPTO-LOCK ARMED // 未開封");
        string memory lockCol = committed ? "#FFB000" : (bolted ? "#00E5FF" : "#FF5555");
        return string(abi.encodePacked(
            '<rect x="58" y="138" width="244" height="112" fill="#0B0F17" stroke="#64748B" stroke-width="2"/>',
            '<rect x="68" y="146" width="224" height="16" fill="#2A0A10" stroke="', lockCol, '" stroke-width="1"/>',
            '<rect x="74" y="151" width="6" height="6" fill="', lockCol, '"><animate attributeName="opacity" values="1;0.15;1" dur="2.2s" repeatCount="indefinite"/></rect>',
            '<rect x="280" y="151" width="6" height="6" fill="#FFB000"><animate attributeName="opacity" values="0.15;1;0.15" dur="2.8s" repeatCount="indefinite"/></rect>',
            '<text x="180" y="157" fill="', lockCol, '" font-family="monospace" font-weight="bold" font-size="8.5" text-anchor="middle">', lock, '</text>',
            '<text x="72" y="176" fill="#28FF68" font-family="monospace" font-weight="bold" font-size="8">',
            nonUs ? "SEEDED VAULT : 0.075 ETH in wSPYx (97.5% minOut)" : "SEEDED VAULT : 40% WETH / 40% kBTC / 20% USDG", '</text>',
            '<text x="72" y="190" fill="#00E5FF" font-family="monospace" font-weight="bold" font-size="8">STARTER RAM  : TIER-1 (150,000 $YUZU PERMANENT)</text>',
            '<text x="72" y="204" fill="#FFB000" font-family="monospace" font-weight="bold" font-size="8">UNISWAP V4   : 0.0225 WETH + 150K $YUZU (0x2880)</text>',
            '<rect x="68" y="214" width="224" height="26" fill="#05080C" stroke="#1E293B" stroke-width="1"/>',
            unicode'<text x="180" y="225" fill="#E2E8F0" font-family="monospace" font-weight="bold" font-size="7.5" text-anchor="middle">ONE-SHOT UNSEAL (NO msg.sender • mod 999):</text>',
            '<text x="180" y="235" fill="#FFB000" font-family="monospace" font-weight="bold" font-size="7.5" text-anchor="middle">1. commitUnseal() -&gt; 2. revealUnseal() (AFTER BLK N+2)</text>'
        ));
    }

    function _barcode(string memory sn) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<rect x="58" y="258" width="172" height="42" fill="#F8FAFC" stroke="#111315" stroke-width="2"/>',
            '<g fill="#111315"><rect x="66" y="264" width="4" height="22"/><rect x="74" y="264" width="6" height="22"/><rect x="84" y="264" width="2" height="22"/><rect x="90" y="264" width="6" height="22"/><rect x="100" y="264" width="8" height="22"/><rect x="112" y="264" width="3" height="22"/>',
            '<rect x="120" y="264" width="6" height="22"/><rect x="130" y="264" width="4" height="22"/><rect x="138" y="264" width="8" height="22"/><rect x="150" y="264" width="3" height="22"/><rect x="158" y="264" width="6" height="22"/><rect x="168" y="264" width="8" height="22"/>',
            '<rect x="180" y="264" width="4" height="22"/><rect x="188" y="264" width="6" height="22"/><rect x="198" y="264" width="3" height="22"/><rect x="206" y="264" width="6" height="22"/><rect x="216" y="264" width="4" height="22"/></g>',
            '<rect x="62" y="264" width="164" height="2.5" fill="#FF1E1E"><animate attributeName="y" values="264;284;264" dur="3.5s" repeatCount="indefinite"/></rect>',
            '<text x="144" y="295" fill="#111315" font-family="monospace" font-weight="bold" font-size="7.5" text-anchor="middle">YZ98-CRATE-', sn, '</text>',
            unicode'<g transform="translate(238,254)"><rect width="64" height="46" fill="#FAF6EE" stroke="#D92B1E" stroke-width="2.5"/><text x="32" y="22" fill="#D92B1E" font-family="monospace" font-weight="bold" font-size="14" text-anchor="middle">未開封</text><text x="32" y="37" fill="#111315" font-family="monospace" font-weight="bold" font-size="7.5" text-anchor="middle">柚子重工</text></g></svg>'
        ));
    }
}
