// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {ChassisRenderData, BoltState} from "../interfaces/IYuzuPhase6Interfaces.sol";
import {YuzuSvgPaletteLib as P} from "./YuzuSvgPaletteLib.sol";

/// @title YuzuSvgBayLib — CPU deck bays: nameplate, AI matrix, floppies, 5-slot RAM bank, hanko, power rocker (YUZU-98 v4.9 Section 10.1)
/// @notice Port of the lower-deck bay section of `buildWorkstationSVG` (web-sepolia/app.html). Closes the </svg>.
library YuzuSvgBayLib {
    using Strings for uint256;

    function renderBay(ChassisRenderData memory d) external pure returns (string memory) {
        P.Pal memory p = P.pal(d.grade, d.isGutted, d.tokenId.toString());
        return string(abi.encodePacked(
            _nameplate(d, p),
            _ai(d),
            _floppies(d, p),
            _ram(d, p),
            _hanko(p),
            _power(d.isGutted),
            '</svg>'
        ));
    }

    function _nameplate(ChassisRenderData memory d, P.Pal memory p) internal pure returns (string memory) {
        bool g = d.isGutted;
        bool hq = d.grade == 5;
        return string(abi.encodePacked(
            '<rect x="36" y="237" width="142" height="32" fill="#0B0F17" stroke="', p.frame, '" stroke-width="1.5"/>',
            '<rect x="49.2" y="240.5" width="1.6" height="3.5" fill="', g ? "#2D3748" : "#28FF68", '"/><rect x="52" y="240.5" width="3" height="3" fill="', g ? "#2D3748" : "#28FF68", '"/>',
            '<circle cx="50" cy="254" r="7.8" fill="', g ? "#2D3748" : "#FFB000", '" stroke="', g ? "#1E293B" : "#D92B1E", '" stroke-width="2"/>',
            '<text x="62" y="249" fill="', hq ? "#FFE066" : "#FFB000", '" font-family="monospace" font-weight="bold" font-size="7.2">YUZU HEAVY IND</text>',
            '<text x="62" y="261" fill="#FFFFFF" font-family="monospace" font-weight="bold" font-size="8.6">', unicode"柚子 // ", p.kanji, '</text>',
            _turbo(g, hq, p)
        ));
    }

    function _turbo(bool g, bool hq, P.Pal memory p) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<rect x="144" y="240" width="30" height="26" fill="#05080C" stroke="', p.bevelDark, '" stroke-width="1"/>',
            '<circle cx="151" cy="247" r="4" fill="', hq ? "#FFE066" : "#94A3B8", '" stroke="#111" stroke-width="1"/><rect x="150" y="245" width="2" height="4" fill="#111315"/>',
            '<rect x="146" y="255" width="8" height="7" fill="', hq ? "#D4AF37" : "#334155", '" stroke="#111" stroke-width="1"/><rect x="148" y="257" width="4" height="3" fill="', g ? "#2D3748" : "#28FF68", '"/>',
            '<rect x="157" y="242" width="15" height="20" fill="#020406" stroke="#1E293B" stroke-width="1"/>',
            '<text x="164.5" y="252" fill="', g ? "#64748B" : p.phos, '" font-family="monospace" font-weight="bold" font-size="7.8" text-anchor="middle">', g ? "--" : "98", '</text>',
            '<text x="164.5" y="260" fill="', g ? "#475569" : "#FFB000", '" font-family="monospace" font-weight="bold" font-size="5" text-anchor="middle">MHz</text>'
        ));
    }

    function _ai(ChassisRenderData memory d) internal pure returns (string memory) {
        bool lit = d.aiActive && !d.isGutted && d.boltState == BoltState.UNBOLTED && !d.isFrozen;
        bool on = d.aiActive && !d.isGutted;
        bytes memory grid;
        for (uint256 r = 0; r < 3; r++) {
            for (uint256 c = 0; c < 4; c++) {
                uint256 d100 = 180 + ((r * 4 + c) % 5) * 35;
                grid = abi.encodePacked(
                    grid,
                    '<rect x="', (189 + c * 9).toString(), '" y="', (248 + r * 6).toString(), '" width="6" height="4" fill="', lit ? _aiCol((r + c) % 4) : "#1E293B", '"'
                );
                grid = lit
                    ? abi.encodePacked(grid, '><animate attributeName="opacity" values="1;0.15;1" dur="', (d100 / 100).toString(), '.', (d100 % 100 < 10 ? "0" : ""), (d100 % 100).toString(), 's" repeatCount="indefinite"/></rect>')
                    : abi.encodePacked(grid, '/>');
            }
        }
        return string(abi.encodePacked(
            '<rect x="184" y="237" width="46" height="32" fill="#060B10" stroke="', d.grade == 5 ? "#D4AF37" : "#475569", '" stroke-width="1.5"/>',
            '<text x="207" y="245" fill="', on ? "#00E5FF" : "#475569", '" font-family="monospace" font-weight="bold" font-size="6.3" text-anchor="middle">', lit ? "AI:ON" : "AI:OFF", '</text>',
            grid
        ));
    }

    function _aiCol(uint256 i) internal pure returns (string memory) {
        if (i == 1) return "#00E5FF";
        if (i == 2) return "#FFB000";
        return "#28FF68";
    }

    function _floppies(ChassisRenderData memory d, P.Pal memory p) internal pure returns (string memory) {
        bool g = d.isGutted;
        string memory k = d.grade == 5 ? "#D4AF37" : "#64748B";
        string memory ledA = g ? "" : '<animate attributeName="opacity" values="1;0.15;1;0.8;0.2;1" dur="2.1s" repeatCount="indefinite"/>';
        string memory ledB = g ? "" : '<animate attributeName="opacity" values="0.2;1;0.15;0.9;0.2" dur="2.7s" repeatCount="indefinite"/>';
        return string(abi.encodePacked(
            '<rect x="234" y="237" width="90" height="32" fill="#334155" stroke="', p.frame, '" stroke-width="1.5"/>',
            _drive(239, "A:", "#FFB000", k, g ? "#1E293B" : "#28FF68", ledA),
            _drive(254, "B:", "#00E5FF", k, g ? "#1E293B" : "#FF3B3B", ledB)
        ));
    }

    function _drive(uint256 y, string memory lbl, string memory shutter, string memory k, string memory led, string memory anim)
        internal
        pure
        returns (string memory)
    {
        return string(abi.encodePacked(
            '<rect x="237" y="', y.toString(), '" width="84" height="12" fill="#1E293B" stroke="#0F172A" stroke-width="1"/>',
            '<text x="240" y="', (y + 8).toString(), '" fill="#94A3B8" font-family="monospace" font-weight="bold" font-size="5.5">', lbl, '</text>',
            '<rect x="249" y="', (y + 2).toString(), '" width="52" height="5" fill="#05080C" stroke="#0F172A" stroke-width="0.8"/><rect x="253" y="', (y + 3).toString(), '" width="24" height="3" fill="#0F172A"/>',
            '<rect x="278" y="', (y + 2).toString(), '" width="12" height="5" fill="', shutter, '"/><rect x="282" y="', (y + 3).toString(), '" width="3" height="3" fill="#111315"/>',
            '<rect x="303" y="', (y + 2).toString(), '" width="9" height="5" fill="', k, '" stroke="#0F172A" stroke-width="0.8"/>',
            _led(y, led, anim)
        ));
    }

    function _led(uint256 y, string memory led, string memory anim) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<rect x="314" y="', (y + 3).toString(), '" width="4" height="3" fill="', led, '">', anim, '</rect>'
        ));
    }

    function _ram(ChassisRenderData memory d, P.Pal memory p) internal pure returns (string memory) {
        bool g = d.isGutted;
        bytes memory sticks;
        for (uint256 i = 0; i < 5; i++) {
            sticks = abi.encodePacked(sticks, _stick(i * 23, (i < d.ramTier) && !g, g, p.phos, p.wave, i));
        }
        return string(abi.encodePacked(_ramLabel(d), '<g transform="translate(42,286)">', sticks, '</g>', _busFrame(), _bus(g, p.phos)));
    }

    function _ramLabel(ChassisRenderData memory d) internal pure returns (string memory) {
        bool g = d.isGutted;
        string memory head = string(abi.encodePacked(
            '<rect x="36" y="274" width="194" height="46" fill="#141A24" stroke="#334155" stroke-width="1.5"/>',
            '<text x="42" y="283" fill="#E2E8F0" font-family="monospace" font-weight="bold" font-size="6.9">SLOT-1 RAM [T', uint256(d.ramTier).toString(), ': '
        ));
        return string(abi.encodePacked(head, (g ? 0 : d.ramLockedYuzu / 1000).toString(), unicode"k $YUZU • ", g ? "0.00" : P.fix2(P.ramMultH(d.ramTier)), 'x]</text>'));
    }

    function _busFrame() internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<text x="42" y="313" fill="#94A3B8" font-family="monospace" font-weight="bold" font-size="6.5">BUS IO</text>',
            '<rect x="72" y="307" width="150" height="7" fill="#070A0F" stroke="#1E293B" stroke-width="1"/>'
        ));
    }

    function _stick(uint256 rx, bool act, bool g, string memory phos, string memory wave, uint256 i)
        internal
        pure
        returns (string memory)
    {
        return string(abi.encodePacked(_stickBody(rx, act, phos), _stickPins(rx, g), act ? _stickLed(rx, wave, i) : ""));
    }

    function _stickBody(uint256 rx, bool act, string memory phos) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<rect x="', rx.toString(), '" width="19" height="15" fill="#0B0F17" stroke="#334155" stroke-width="1"/>',
            '<rect x="', (rx + 2).toString(), '" y="2" width="15" height="9" fill="', act ? phos : "#1E293B", '" fill-opacity="', act ? "0.9" : "0.25", '"/>'
        ));
    }

    function _stickPins(uint256 rx, bool g) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<g fill="', g ? "#2D3748" : "#FFB000", '"><rect x="', (rx + 3).toString(), '" y="13" width="3" height="3"/><rect x="', (rx + 8).toString(), '" y="13" width="3" height="3"/><rect x="', (rx + 13).toString(), '" y="13" width="3" height="3"/></g>'
        ));
    }

    function _stickLed(uint256 rx, string memory wave, uint256 i) internal pure returns (string memory) {
        uint256 ms = 1800 + (i * 5 % 10) * 100;
        return string(abi.encodePacked(
            '<rect x="', (rx + 6).toString(), '" y="3" width="6" height="3" fill="#FFFFFF"><animate attributeName="fill" values="#FFFFFF;', wave, ';#111315;#FFFFFF" dur="', ms.toString(), 'ms" repeatCount="indefinite"/></rect>'
        ));
    }

    function _bus(bool g, string memory phos) internal pure returns (string memory) {
        if (g) return '<rect x="74" y="309" width="6" height="3" fill="#2D3748"/>';
        return string(abi.encodePacked(
            '<rect x="74" y="309" width="146" height="3" fill="', phos, '"><animate attributeName="width" values="14;146;42;128;14" dur="32s" repeatCount="indefinite"/></rect>'
        ));
    }

    function _hanko(P.Pal memory p) internal pure returns (string memory) {
        return string(abi.encodePacked(
            '<g transform="translate(235,274)"><rect width="38" height="46" fill="#FAF5EA" stroke="#D92B1E" stroke-width="2"/>',
            '<text x="19" y="25" fill="#D92B1E" font-family="monospace" font-weight="bold" font-size="18" text-anchor="middle">', p.stamp, '</text>',
            unicode'<text x="19" y="39" fill="#111315" font-family="monospace" font-weight="bold" font-size="6.8" text-anchor="middle">検印済</text></g>'
        ));
    }

    function _power(bool g) internal pure returns (string memory) {
        if (g) {
            return '<g transform="translate(278,274)"><title>Mainframe Power OFF</title><rect width="46" height="46" fill="#12161C" stroke="#090B0E" stroke-width="1.5"/><rect x="6" y="4" width="34" height="3" fill="#080A0D"/><rect x="6" y="7" width="34" height="23" fill="#1C2026" stroke="#2D3748" stroke-width="1"/><circle cx="23" cy="18.5" r="5.5" fill="none" stroke="#525866" stroke-width="2"/><rect x="19" y="34" width="8" height="5" fill="#2D3748" stroke="#0F1318" stroke-width="0.8"/><text x="23" y="44" fill="#64748B" font-family="monospace" font-weight="bold" font-size="6.2" text-anchor="middle">PWR OFF</text></g>';
        }
        return '<g transform="translate(278,274)"><title>Mainframe Power ON</title><rect width="46" height="46" fill="#1E293B" stroke="#0F172A" stroke-width="1.5"/><rect x="6" y="6" width="34" height="24" fill="#D92B1E" stroke="#FCA5A5" stroke-width="1"/><rect x="8" y="8" width="30" height="8" fill="#FF3B30" fill-opacity="0.45"/><line x1="23" y1="10" x2="23" y2="24" stroke="#FFFFFF" stroke-width="2.2"/><rect x="19" y="34" width="8" height="5" fill="#28FF68"><animate attributeName="opacity" values="1;0.3;1" dur="2.6s" repeatCount="indefinite"/></rect><text x="23" y="44" fill="#CBD5E1" font-family="monospace" font-weight="bold" font-size="6.2" text-anchor="middle">PWR ON</text></g>';
    }
}
