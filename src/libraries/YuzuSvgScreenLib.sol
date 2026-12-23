// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {ChassisRenderData, BoltState, SeedMode} from "../interfaces/IYuzuPhase6Interfaces.sol";
import {YuzuSvgPaletteLib as P} from "./YuzuSvgPaletteLib.sol";

/// @title YuzuSvgScreenLib — phosphor CRT screen (YUZU-98 v4.9 Section 10.1)
/// @notice Port of the screen block of `buildWorkstationSVG` (web-sepolia/app.html): title bar, LIQUID NAV / SEED /
///         NFT BAY / GUARD readouts, oscilloscope + 8 animated bars, scrolling ticker, status bar, DOS prompt, scanlines.
library YuzuSvgScreenLib {
    using Strings for uint256;

    function renderScreen(ChassisRenderData memory d) external pure returns (string memory) {
        string memory u = d.tokenId.toString();
        P.Pal memory p = P.pal(d.grade, d.isGutted, u);
        return string(abi.encodePacked(
            '<g clip-path="url(#sc_', u, ')">',
            _head(d, p),
            _readouts(d, p),
            _scope(d, p),
            _ticker(d, p),
            _status(d),
            '<rect x="66" y="44" width="228" height="136" fill="url(#sl_', u, ')"/></g>'
        ));
    }

    function _head(ChassisRenderData memory d, P.Pal memory p) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<rect x="66" y="42" width="228" height="140" fill="', d.isGutted ? "#090203" : p.scr, '"/>',
            '<rect x="72" y="46" width="216" height="13" fill="', p.phos, '"/>',
            '<text x="180" y="55.5" fill="#04080E" font-family="monospace" font-weight="bold" font-size="8.1" text-anchor="middle">YUZU-98 #',
            P.serial(d.tokenId), ' // ', p.kanji, ' (', d.isGutted ? "0.00" : P.fix2(P.gradeMultH(d.grade)), 'x)</text>'
        ));
    }

    function _readouts(ChassisRenderData memory d, P.Pal memory p) internal pure returns (string memory) {
        bool g = d.isGutted;
        string memory stale = d.anyStale ? " [STALE]" : "";
        uint256 nft = d.displayNavUsd18 > d.liquidNavUsd18 ? (d.displayNavUsd18 - d.liquidNavUsd18) / 1e18 : 0;
        return string(abi.encodePacked(
            '<text x="73" y="69" fill="#FFFFFF" font-family="monospace" font-weight="bold" font-size="8.2">LIQUID NAV', stale, '</text>',
            '<line x1="73" y1="72" x2="184" y2="72" stroke="', p.phos, '" stroke-opacity="0.6"/>',
            _row(83, "LIQUID : ", p.phos, string(abi.encodePacked("$", P.comma(d.liquidNavUsd18 / 1e18), " USD")), g ? "#FF2A2A" : "#33FF77"),
            _row(93, "SEED   : ", p.phos, g ? unicode"RAIDED (空)" : (d.seedMode == SeedMode.US_BASKET ? "US_BASKET" : "NON_US_XSTOCK"), g ? "#FF2A2A" : "#E2F1FF"),
            _row(103, "NFT BAY: ", p.phos, _bayText(d.nftCount, nft), g ? "#FF2A2A" : "#FFB000"),
            _row(113, "GUARD  : ", p.phos, d.hasGuardian ? "BOUND" : "UNBOUND", g ? "#FF2A2A" : "#FF6B6B")
        ));
    }

    /// @dev Commit 2 count-first NFT BAY value. At most 14 chars (same width as the old "$1,444 DISPLAY"), which
    ///      keeps the text clear of the oscilloscope box that starts at x=190: "0 NFTS", "1 NFT", "3 NFTS $1,444",
    ///      "12 NFTS $25K", "99+ NFTS $1B+". The USD floor is appended only when it is above zero.
    function _bayText(uint256 count, uint256 usd) internal pure returns (string memory s) {
        s = string(abi.encodePacked(count > 99 ? "99+" : count.toString(), count == 1 ? " NFT" : " NFTS"));
        if (usd == 0) return s;
        string memory f;
        if (usd >= 1_000_000_000) f = "1B+";
        else if (usd >= 1_000_000) f = string(abi.encodePacked((usd / 1_000_000).toString(), "M"));
        else if (usd >= 10_000) f = string(abi.encodePacked((usd / 1_000).toString(), "K"));
        else f = P.comma(usd);
        return string(abi.encodePacked(s, " $", f));
    }

    function _row(uint256 y, string memory label, string memory lc, string memory val, string memory vc)
        internal
        pure
        returns (string memory)
    {
        return string(abi.encodePacked(
            '<text x="73" y="', y.toString(), '" fill="', lc, '" font-family="monospace" font-weight="bold" font-size="7.8">', label, '</text>',
            '<text x="122" y="', y.toString(), '" fill="', vc, '" font-family="monospace" font-weight="bold" font-size="7.7">', val, '</text>'
        ));
    }

    function _scope(ChassisRenderData memory d, P.Pal memory p) internal pure returns (string memory) {
        string memory s = string(abi.encodePacked(
            '<rect x="190" y="63" width="98" height="50" fill="#02080C" stroke="', p.phos, '" stroke-width="1"/>'
        ));
        if (d.isGutted) {
            return string(abi.encodePacked(s, '<polyline fill="none" stroke="#FF2A2A" stroke-width="2" points="192,94 286,94"/>'));
        }
        return string(abi.encodePacked(
            s, _bars(p.wave),
            '<polyline fill="none" stroke="#FFFFFF" stroke-width="2" points="192,94 202,94 208,70 216,108 224,67 233,104 242,84 252,92 264,86 276,78 286,75">',
            '<animate attributeName="points" dur="3.2s" repeatCount="indefinite" values="192,94 202,94 208,70 216,108 224,67 233,104 242,84 252,92 264,86 276,78 286,75;192,94 202,86 208,104 216,68 224,106 233,72 242,96 252,80 264,94 276,84 286,72;192,94 202,94 208,70 216,108 224,67 233,104 242,84 252,92 264,86 276,78 286,75"/></polyline>'
        ));
    }

    function _bars(string memory wave) internal pure returns (string memory out) {
        uint8[8] memory hs = [12, 24, 16, 28, 18, 25, 14, 22];
        for (uint256 i = 0; i < 8; i++) {
            uint256 h1 = hs[i];
            uint256 h2 = (i % 2 == 0) ? 8 : 26;
            uint256 dur10 = 20 + i * 2;
            string memory dur = string(abi.encodePacked((dur10 / 10).toString(), ".", (dur10 % 10).toString(), "0s"));
            out = string(abi.encodePacked(
                out,
                '<rect x="', (193 + i * 11).toString(), '" y="', (112 - h1).toString(), '" width="8" height="', h1.toString(),
                '" fill="', wave, '" fill-opacity="0.38"><animate attributeName="y" values="', (112 - h1).toString(), ';', (112 - h2).toString(), ';', (112 - h1).toString(),
                '" dur="', dur, '" repeatCount="indefinite"/><animate attributeName="height" values="', h1.toString(), ';', h2.toString(), ';', h1.toString(),
                '" dur="', dur, '" repeatCount="indefinite"/></rect>'
            ));
        }
    }

    function _ticker(ChassisRenderData memory d, P.Pal memory p) internal pure returns (string memory) {
        bool g = d.isGutted;
        string memory l1 = g
            ? "SYSTEM HALTED // SEED &amp; PERMANENT RAM FORFEITED TO POOL (0.00x)"
            : unicode"SECURITY-CLEARED CORE (9 ASSETS / 28 ROUTES) :: WETH • kBTC • USDG • wSPYx • wNVDAx • wSPCXx • wPLTRx • wTSLAx • wAAPLx";
        string memory l2 = string(abi.encodePacked(
            "SLOT-3 AI :: ", d.aiActive && !g ? "ACTIVE" : "OFF",
            unicode" • ROM BOND ", P.comma(d.romBondYuzu), unicode" $YUZU • BOLT EPOCH ", d.boltEpoch.toString()
        ));
        return string(abi.encodePacked(
            '<rect x="72" y="127" width="216" height="25" fill="#02090D" stroke="', p.phos, '" stroke-width="1"/>',
            '<svg x="73" y="128" width="214" height="24" viewBox="0 0 214 24" overflow="hidden">',
            '<text x="216" y="9" fill="', g ? "#FF2A2A" : "#28FF68", '" font-family="monospace" font-weight="bold" font-size="7.5">', l1,
            '<animate attributeName="x" values="216;-800" dur="24s" repeatCount="indefinite"/></text>',
            '<text x="216" y="20" fill="', g ? "#FF2A2A" : "#FFB000", '" font-family="monospace" font-weight="bold" font-size="7.5">', l2,
            '<animate attributeName="x" values="216;-420" dur="19s" repeatCount="indefinite"/></text></svg>'
        ));
    }

    function _status(ChassisRenderData memory d) internal pure returns (string memory) {
        string memory txt;
        string memory col = "#33FF77";
        if (d.boltState == BoltState.BOLTED) {
            txt = string(abi.encodePacked("BOLTED (EPOCH ", d.boltEpoch.toString(), ") // FROZEN FOR SALE"));
            col = "#FFB000";
        } else if (d.boltState == BoltState.UNBOLTING) {
            txt = "UNBOLTING (24H DELAY) // VAULT FROZEN";
            col = "#FFB000";
        } else if (d.isGutted) {
            txt = unicode"POWER OFF // SEED &amp; RAM FORFEITED [空 0.00x]";
        } else if (d.isFrozen) {
            txt = "FROZEN // COLD GUARDIAN PANIC LOCK";
            col = "#FF2A2A";
        } else {
            txt = string(abi.encodePacked("ONLINE // WEIGHT: ", P.fix2(P.gradeMultH(d.grade) * P.ramMultH(d.ramTier) / 100), unicode"x • RAM T", uint256(d.ramTier).toString()));
        }
        if (d.isGutted) col = "#FF2A2A";
        return string(abi.encodePacked(
            '<rect x="72" y="155" width="216" height="11" fill="#07222C"/>',
            '<text x="180" y="163" fill="', col, '" font-family="monospace" font-weight="bold" font-size="7.3" text-anchor="middle">', txt, '</text>',
            '<text x="73" y="176" fill="', d.isGutted ? "#FF2A2A" : "#33FF77", '" font-family="monospace" font-weight="bold" font-size="7.4">A:\\YUZU_HI&gt; ',
            d.isGutted ? unicode"ERR_SEED_GUTTED // POWER_OFF (空)" : "OMNI_VAULT_OS v5.0 READY", '</text>'
        ));
    }
}
