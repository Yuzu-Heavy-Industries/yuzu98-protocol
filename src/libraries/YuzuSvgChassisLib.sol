// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {ChassisRenderData} from "../interfaces/IYuzuPhase6Interfaces.sol";
import {YuzuSvgPaletteLib as P} from "./YuzuSvgPaletteLib.sol";

/// @title YuzuSvgChassisLib — PC-9801 upper monitor frame (YUZU-98 v4.9 Sections 4.1, 10.1)
/// @notice Port of the upper-monitor half of `buildWorkstationSVG` from web-sepolia/app.html: opening <svg>, gradient defs,
///         grade palettes, beveled housing, header strip, side vents and CRT bezel.
library YuzuSvgChassisLib {
    using Strings for uint256;

    function gradeName(uint8 grade) public pure returns (string memory) {
        if (grade == 5) return "HQ_MAINFRAME";
        if (grade == 4) return "PROTOTYPE";
        if (grade == 3) return "LABORATORY";
        if (grade == 2) return "COMMERCIAL";
        if (grade == 1) return "PRODUCTION";
        return "SEALED";
    }

    function phosphorColor(uint8 grade) public pure returns (string memory) {
        if (grade == 5) return "#D4AF37";
        if (grade == 4) return "#00E5FF";
        if (grade == 3) return "#33FF77";
        if (grade == 2) return "#FFF0C2";
        return "#FFB000";
    }

    function renderFrame(ChassisRenderData memory d) external pure returns (string memory) {
        string memory u = d.tokenId.toString();
        P.Pal memory p = P.pal(d.grade, d.isGutted, u);
        return string(abi.encodePacked(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 360" width="100%" height="100%" shape-rendering="crispEdges">',
            _defs(d.grade, u, p),
            _monitor(d, p),
            '<rect x="60" y="38" width="240" height="150" fill="', p.bezel, '" stroke="', d.grade == 5 ? "#D4AF37" : "#0F172A", '" stroke-width="2"/>',
            '<rect x="64" y="40" width="232" height="144" fill="#03060A"/>'
        ));
    }

    function _defs(uint8 g, string memory u, P.Pal memory p) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<defs><clipPath id="sc_', u, '"><rect x="66" y="42" width="228" height="140"/></clipPath>',
            '<clipPath id="cc_', u, '"><rect x="44" y="20" width="272" height="190"/><rect x="24" y="226" width="312" height="106"/></clipPath>',
            '<pattern id="vt_', u, '" x="42" y="42" width="276" height="6" patternUnits="userSpaceOnUse">',
            _ventTile(p),
            '</pattern>',
            '<pattern id="sl_', u, '" x="66" y="44" width="228" height="4" patternUnits="userSpaceOnUse"><rect width="228" height="1" fill="#000000" fill-opacity="0.28"/></pattern>',
            g == 4 ? _protoDefs(u) : (g == 5 ? _founderDefs(u) : ""),
            '</defs>'
        ));
    }

    function _ventTile(P.Pal memory p) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<rect x="5" width="8" height="2" fill="', p.ventFill, '"/><rect x="5" y="2" width="4" height="1" fill="', p.ventHi, '"/>',
            '<rect x="263" width="8" height="2" fill="', p.ventFill, '"/><rect x="267" y="2" width="4" height="1" fill="', p.ventHi, '"/>',
            '<rect width="2" height="3" fill="', p.bevelDark, '"/><rect x="274" width="2" height="3" fill="', p.bevelDark, '"/>'
        ));
    }

    function _protoDefs(string memory u) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<linearGradient id="pb_', u, '" x1="0%" y1="0%" x2="100%" y2="100%"><stop offset="0%" stop-color="#F1F5F9"/><stop offset="30%" stop-color="#CBD5E1"/><stop offset="52%" stop-color="#FFFFFF"/><stop offset="75%" stop-color="#94A3B8"/><stop offset="100%" stop-color="#E2E8F0"/></linearGradient>',
            '<linearGradient id="pf_', u, '" x1="0%" y1="100%" x2="100%" y2="0%"><stop offset="0%" stop-color="#CBD5E1"/><stop offset="45%" stop-color="#F8FAFC"/><stop offset="60%" stop-color="#94A3B8"/><stop offset="100%" stop-color="#E2E8F0"/></linearGradient>',
            '<linearGradient id="sh_', u, '" x1="0%" y1="0%" x2="100%" y2="0%"><stop offset="0%" stop-color="#FFFFFF" stop-opacity="0"/><stop offset="50%" stop-color="#FFFFFF" stop-opacity="0.32"/><stop offset="100%" stop-color="#00E5FF" stop-opacity="0"/></linearGradient>'
        ));
    }

    function _founderDefs(string memory u) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<linearGradient id="fb_', u, '" x1="0%" y1="0%" x2="100%" y2="100%"><stop offset="0%" stop-color="#1E222D"/><stop offset="28%" stop-color="#15181F"/><stop offset="52%" stop-color="#38301E"/><stop offset="76%" stop-color="#15181F"/><stop offset="100%" stop-color="#292419"/></linearGradient>',
            '<linearGradient id="ff_', u, '" x1="0%" y1="100%" x2="100%" y2="0%"><stop offset="0%" stop-color="#1C2029"/><stop offset="48%" stop-color="#2E291B"/><stop offset="65%" stop-color="#15181F"/><stop offset="100%" stop-color="#262218"/></linearGradient>',
            '<linearGradient id="fs_', u, '" x1="0%" y1="0%" x2="100%" y2="0%"><stop offset="0%" stop-color="#D4AF37" stop-opacity="0"/><stop offset="35%" stop-color="#D4AF37" stop-opacity="0.24"/><stop offset="52%" stop-color="#FFF3A8" stop-opacity="0.46"/><stop offset="70%" stop-color="#FFB000" stop-opacity="0.24"/><stop offset="100%" stop-color="#D4AF37" stop-opacity="0"/></linearGradient>'
        ));
    }

    function _monitor(ChassisRenderData memory d, P.Pal memory p) internal pure returns (string memory) {
        string memory led = d.isGutted ? "#2D3748" : "#28FF68";
        return string(abi.encodePacked(
            '<rect width="360" height="360" fill="#06080E"/><rect x="16" y="332" width="328" height="12" fill="#020306"/>',
            '<polygon points="56,10 304,10 316,20 44,20" fill="', p.roof, '" stroke="', p.frame, '" stroke-width="1"/>',
            '<rect x="44" y="20" width="272" height="190" fill="', p.bodyFill, '" stroke="', p.frame, '" stroke-width="2"/>',
            '<rect x="58" y="24" width="244" height="13" fill="', p.hdr, '" stroke="', p.frame, '" stroke-width="1"/>',
            '<rect x="65.9" y="25.2" width="1.1" height="1.8" fill="', led, '"/><rect x="67.7" y="25.2" width="1.6" height="1.6" fill="', led, '"/>',
            _header(d, p)
        ));
    }

    function _header(ChassisRenderData memory d, P.Pal memory p) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<circle cx="66.5" cy="31" r="3" fill="', d.isGutted ? "#2D3748" : "#FFB000", '" stroke="', d.isGutted ? "#1E293B" : "#D92B1E", '" stroke-width="1.1"/>',
            '<text x="74" y="33" fill="', p.hdrTxt, '" font-family="monospace" font-weight="bold" font-size="7.5">', unicode"YUZU HEAVY IND // 柚子重工", '</text>',
            '<text x="298" y="33" fill="', p.hdrTxt, '" font-family="monospace" font-weight="bold" font-size="7.5" text-anchor="end">TOKYO-1998</text>',
            '<rect x="42" y="42" width="276" height="144" fill="url(#vt_', d.tokenId.toString(), ')"/>'
        ));
    }
}
