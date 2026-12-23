// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {ChassisRenderData} from "../interfaces/IYuzuPhase6Interfaces.sol";
import {YuzuSvgPaletteLib as P} from "./YuzuSvgPaletteLib.sol";

/// @title YuzuSvgDeckLib — swivel neck, C-BUS bridge and lower PC-9801 CPU deck shell (YUZU-98 v4.9 Section 10.1)
/// @notice Port of the neck + chassis hardware + sheen overlays of `buildWorkstationSVG` (web-sepolia/app.html).
library YuzuSvgDeckLib {
    using Strings for uint256;

    function renderDeck(ChassisRenderData memory d) external pure returns (string memory) {
        string memory u = d.tokenId.toString();
        P.Pal memory p = P.pal(d.grade, d.isGutted, u);
        return string(abi.encodePacked(
            _neck(d, p),
            '<rect x="24" y="226" width="312" height="106" fill="', p.bodyFill, '" stroke="', p.frame, '" stroke-width="2"/>',
            '<rect x="30" y="232" width="300" height="94" fill="', p.faceFill, '" stroke="', d.grade == 5 ? "#D4AF37" : "#475569", '" stroke-width="1"/>',
            _hardware(d, p),
            _grade(d, u)
        ));
    }

    function _neck(ChassisRenderData memory d, P.Pal memory p) internal pure returns (string memory) {
        bool g = d.isGutted;
        bytes memory leds;
        if (!g) {
            for (uint256 i = 0; i < 8; i++) {
                uint256 cs = i * 25;
                leds = abi.encodePacked(
                    leds,
                    '<rect x="', (118 + i * 16).toString(), '" y="211" width="10" height="4" fill="', p.phos,
                    '"><animate attributeName="opacity" values="1;0.18;1" dur="2.4s" begin="', (cs / 100).toString(), '.', (cs % 100 < 10 ? "0" : ""), (cs % 100).toString(), 's" repeatCount="indefinite"/></rect>'
                );
            }
        }
        return string(abi.encodePacked(
            '<polygon points="94,210 266,210 282,226 78,226" fill="', p.bodyFill, '" stroke="', p.frame, '" stroke-width="1.5"/>',
            '<rect x="112" y="210" width="136" height="7" fill="#1E293B" stroke="#0F172A" stroke-width="1"/>',
            leds,
            '<rect x="86" y="217" width="188" height="9" fill="#0F141C" stroke="', p.frame, '" stroke-width="1"/>',
            '<rect x="90" y="219" width="4" height="5" fill="', p.rivet, '"/><rect x="266" y="219" width="4" height="5" fill="', p.rivet, '"/>',
            '<text x="98" y="223.5" fill="#94A3B8" font-family="monospace" font-weight="bold" font-size="5.5">C-BUS</text>',
            '<rect x="122" y="219" width="116" height="5" fill="#05070B" stroke="#1E293B" stroke-width="0.8"/>',
            _cbus(g, p.phos),
            '<text x="262" y="223.5" fill="#94A3B8" font-family="monospace" font-weight="bold" font-size="5.5" text-anchor="end">98MHz</text>'
        ));
    }

    function _cbus(bool g, string memory phos) internal pure returns (string memory) {
        if (g) return '<rect x="124" y="220" width="8" height="3" fill="#2D3748"/>';
        return string(abi.encodePacked(
            '<rect x="124" y="220" width="112" height="3" fill="', phos,
            '"><animate attributeName="x" values="124;196;140;124" dur="18s" repeatCount="indefinite"/><animate attributeName="width" values="112;40;96;112" dur="18s" repeatCount="indefinite"/></rect>'
        ));
    }

    function _hardware(ChassisRenderData memory d, P.Pal memory p) internal pure returns (string memory) {
        string memory led = d.isGutted ? "#2D3748" : "#28FF68";
        return string(abi.encodePacked(
            '<rect x="45" y="21" width="270" height="2" fill="', p.bevelLight, '" fill-opacity="0.85"/>',
            '<rect x="45" y="21" width="2" height="188" fill="', p.bevelLight, '" fill-opacity="0.65"/>',
            '<rect x="45" y="207" width="270" height="2" fill="', p.bevelDark, '"/><rect x="313" y="21" width="2" height="188" fill="', p.bevelDark, '"/>',
            _corners(p.frame),
            _rivets(p.rivet),
            '<rect x="64" y="193" width="42" height="10" fill="#0F141C" stroke="', p.bevelDark, '" stroke-width="1"/>',
            '<rect x="67" y="196" width="4" height="4" fill="', led, '"/><rect x="74" y="196" width="4" height="4" fill="', d.isGutted ? "#2D3748" : "#FFB000", '"/>',
            '<rect x="81" y="196" width="8" height="4" fill="', p.frame, '"/><rect x="92" y="196" width="10" height="4" fill="#475569"/>',
            '<line x1="112" y1="198" x2="246" y2="198" stroke="', p.bevelDark, '" stroke-width="2"/><line x1="112" y1="200" x2="246" y2="200" stroke="', p.bevelLight, '" stroke-opacity="0.45" stroke-width="1"/>',
            _slots(p),
            '<rect x="286" y="194" width="12" height="7" fill="', d.isGutted ? "#2D3748" : "#D92B1E", '" stroke="#111" stroke-width="1"/>'
        ));
    }

    function _corners(string memory f) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<g fill="', f, '"><polygon points="44,20 60,20 60,24 48,24 48,36 44,36"/><polygon points="316,20 300,20 300,24 312,24 312,36 316,36"/>',
            '<polygon points="44,210 60,210 60,206 48,206 48,194 44,194"/><polygon points="316,210 300,210 300,206 312,206 312,194 316,194"/>',
            '<polygon points="24,226 40,226 40,230 28,230 28,242 24,242"/><polygon points="336,226 320,226 320,230 332,230 332,242 336,242"/>',
            '<polygon points="24,332 40,332 40,328 28,328 28,316 24,316"/><polygon points="336,332 320,332 320,328 332,328 332,316 336,316"/></g>'
        ));
    }

    function _rivets(string memory r) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<g fill="', r, '"><rect x="49" y="25" width="3" height="3"/><rect x="308" y="25" width="3" height="3"/><rect x="49" y="201" width="3" height="3"/><rect x="308" y="201" width="3" height="3"/></g>',
            '<g fill="#111"><rect x="50" y="26" width="1" height="1"/><rect x="309" y="26" width="1" height="1"/><rect x="50" y="202" width="1" height="1"/><rect x="309" y="202" width="1" height="1"/></g>'
        ));
    }

    function _slots(P.Pal memory p) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<rect x="254" y="194" width="12" height="7" fill="#1E293B" stroke="', p.frame, '" stroke-width="1"/>',
            '<rect x="257" y="195" width="2" height="5" fill="', p.bevelLight, '"/><rect x="261" y="195" width="2" height="5" fill="', p.bevelLight, '"/>',
            '<rect x="270" y="194" width="12" height="7" fill="#1E293B" stroke="', p.frame, '" stroke-width="1"/>',
            '<rect x="273" y="195" width="2" height="5" fill="', p.bevelLight, '"/><rect x="277" y="195" width="2" height="5" fill="', p.bevelLight, '"/>'
        ));
    }

    function _grade(ChassisRenderData memory d, string memory u) internal pure returns (string memory) {
        if (d.grade == 5) return _founder(u);
        if (d.grade == 4) return _proto(u);
        if (d.grade == 3) {
            return '<rect x="148" y="193" width="64" height="10" fill="#0B1F26" stroke="#8CE8FF" stroke-width="1"/><text x="180" y="200.5" fill="#33FF77" font-family="monospace" font-weight="bold" font-size="6.5" text-anchor="middle">CLEANROOM LAB</text>';
        }
        return "";
    }

    function _founder(string memory u) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<rect x="56" y="12" width="248" height="3" fill="#FFE066"/><rect x="60" y="37" width="240" height="2" fill="#D4AF37"/><rect x="60" y="187" width="240" height="2" fill="#D4AF37"/>',
            '<rect x="30" y="231" width="300" height="2" fill="#FFE066"/><rect x="30" y="325" width="300" height="2" fill="#D4AF37"/>',
            '<rect x="152" y="193" width="56" height="10" fill="#0D1017" stroke="#D4AF37" stroke-width="1"/>',
            unicode'<text x="180" y="200.5" fill="#FFE066" font-family="monospace" font-weight="bold" font-size="6.8" text-anchor="middle">★ FOUNDER #0000 ★</text>',
            '<g fill="#FFF3A8"><rect x="51" y="14" width="7" height="2"><animate attributeName="opacity" values="1;0.25;1" dur="2.1s" repeatCount="indefinite"/></rect><rect x="53.5" y="11.5" width="2" height="7"><animate attributeName="opacity" values="1;0.25;1" dur="2.1s" repeatCount="indefinite"/></rect>',
            '<rect x="302" y="14" width="7" height="2"><animate attributeName="opacity" values="0.3;1;0.3" dur="2.6s" repeatCount="indefinite"/></rect><rect x="304.5" y="11.5" width="2" height="7"><animate attributeName="opacity" values="0.3;1;0.3" dur="2.6s" repeatCount="indefinite"/></rect>',
            '<rect x="31" y="229" width="7" height="2"><animate attributeName="opacity" values="1;0.2;1" dur="2.4s" repeatCount="indefinite"/></rect><rect x="322" y="229" width="7" height="2"><animate attributeName="opacity" values="0.25;1;0.25" dur="2.8s" repeatCount="indefinite"/></rect></g>',
            '<g clip-path="url(#cc_', u, ')"><polygon points="-150,0 -80,0 45,360 -25,360" fill="url(#fs_', u, ')"><animateTransform attributeName="transform" type="translate" values="0,0; 530,0; 530,0" keyTimes="0; 0.48; 1" dur="4.5s" repeatCount="indefinite"/></polygon></g>'
        ));
    }

    function _proto(string memory u) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<g fill="#FFFFFF"><rect x="52" y="14" width="6" height="2"/><rect x="54" y="12" width="2" height="6"/><rect x="302" y="14" width="6" height="2"/><rect x="304" y="12" width="2" height="6"/><rect x="32" y="229" width="6" height="2"/><rect x="34" y="227" width="2" height="6"/></g>',
            '<g clip-path="url(#cc_', u, ')"><polygon points="-140,0 -85,0 35,360 -20,360" fill="url(#sh_', u, ')"><animateTransform attributeName="transform" type="translate" values="0,0; 520,0; 520,0" keyTimes="0; 0.45; 1" dur="4.5s" repeatCount="indefinite"/></polygon></g>'
        ));
    }
}
