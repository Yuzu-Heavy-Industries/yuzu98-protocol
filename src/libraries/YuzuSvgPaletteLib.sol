// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

/// @title YuzuSvgPaletteLib — internal-only helpers (inlined into the other SVG libs, never deployed on its own)
/// @notice Grade palettes and number formatting ported 1:1 from `SPECIMENS` / `buildWorkstationSVG` in web-sepolia/app.html.
library YuzuSvgPaletteLib {
    using Strings for uint256;

    struct Pal {
        string roof;
        string body;
        string face;
        string bezel;
        string hdr;
        string hdrTxt;
        string scr;
        string phos;
        string wave;
        string stamp;
        string kanji;
        string frame;
        string bevelLight;
        string bevelDark;
        string rivet;
        string ventFill;
        string ventHi;
        string bodyFill;
        string faceFill;
    }

    function s(bool c, string memory a, string memory b) internal pure returns (string memory) {
        return c ? a : b;
    }

    function pal(uint8 grade, bool gutted, string memory uid) internal pure returns (Pal memory p) {
        if (grade < 1) grade = 1;
        if (grade > 5) grade = 5;
        if (grade == 1) {
            p.roof = "#EAE4D0"; p.body = "#D6CFC0"; p.face = "#E0D9C8"; p.bezel = "#5C564B";
            p.hdr = "#C7BFA8"; p.hdrTxt = "#1A1712"; p.scr = "#120C04"; p.phos = "#FFB000"; p.wave = "#33FF77";
            p.stamp = unicode"産"; p.kanji = unicode"量産型";
        } else if (grade == 2) {
            p.roof = "#464C56"; p.body = "#2A2E35"; p.face = "#343942"; p.bezel = "#17191C";
            p.hdr = "#1E2228"; p.hdrTxt = "#FFF0C2"; p.scr = "#0A0A08"; p.phos = "#FFF0C2"; p.wave = "#FFB000";
            p.stamp = unicode"業"; p.kanji = unicode"業務用";
        } else if (grade == 3) {
            p.roof = "#2B5B6C"; p.body = "#1E4250"; p.face = "#265162"; p.bezel = "#122932";
            p.hdr = "#102830"; p.hdrTxt = "#33FF77"; p.scr = "#04120B"; p.phos = "#33FF77"; p.wave = "#00F0FF";
            p.stamp = unicode"研"; p.kanji = unicode"研究所";
        } else if (grade == 4) {
            p.roof = "#E6F0FA"; p.body = "#C4D2E0"; p.face = "#D4E0EC"; p.bezel = "#3A4656";
            p.hdr = "#161E2B"; p.hdrTxt = "#00E5FF"; p.scr = "#041016"; p.phos = "#00E5FF"; p.wave = "#33FF77";
            p.stamp = unicode"試"; p.kanji = unicode"試作機";
        } else {
            p.roof = "#262B36"; p.body = "#15181F"; p.face = "#1C2029"; p.bezel = "#0B0D12";
            p.hdr = "#0D1017"; p.hdrTxt = "#FFE066"; p.scr = "#080705"; p.phos = "#D4AF37"; p.wave = "#33FF77";
            p.stamp = unicode"本"; p.kanji = unicode"本社本機";
        }
        if (gutted) {
            p.phos = "#FF2A2A";
            p.wave = "#FF2A2A";
            p.stamp = unicode"空";
            p.kanji = unicode"廃棄";
        }
        bool hq = grade == 5;
        bool pr = grade == 4;
        bool lab = grade == 3;
        p.frame = s(hq, "#D4AF37", s(pr, "#FFFFFF", s(lab, "#8CE8FF", "#334155")));
        p.bevelLight = s(hq, "#FFE066", s(pr, "#FFFFFF", s(lab, "#8CE8FF", "#94A3B8")));
        p.bevelDark = s(hq, "#8A6D1B", s(pr, "#64748B", s(lab, "#0E2229", "#0F172A")));
        p.rivet = s(hq, "#FFE066", s(pr, "#F8FAFC", s(lab, "#8CE8FF", "#64748B")));
        p.ventFill = s(hq, "#D4AF37", s(pr, "#64748B", s(lab, "#102830", "#1E293B")));
        p.ventHi = s(hq, "#FFE066", s(pr, "#FFFFFF", s(lab, "#5CE1E6", "#475569")));
        p.bodyFill = hq
            ? string(abi.encodePacked("url(#fb_", uid, ")"))
            : (pr ? string(abi.encodePacked("url(#pb_", uid, ")")) : p.body);
        p.faceFill = hq
            ? string(abi.encodePacked("url(#ff_", uid, ")"))
            : (pr ? string(abi.encodePacked("url(#pf_", uid, ")")) : p.face);
    }

    /// @dev Grade weight in hundredths (1.00x = 100).
    function gradeMultH(uint8 g) internal pure returns (uint256) {
        if (g == 1) return 100;
        if (g == 2) return 125;
        if (g == 3) return 160;
        if (g == 4 || g == 5) return 250;
        return 0;
    }

    /// @dev RAM tier weight in hundredths: T1 1.00x .. T5 2.00x.
    function ramMultH(uint8 t) internal pure returns (uint256) {
        if (t == 0) return 0;
        if (t > 5) t = 5;
        return 75 + uint256(t) * 25;
    }

    function fix2(uint256 h) internal pure returns (string memory) {
        uint256 f = h % 100;
        return string(abi.encodePacked((h / 100).toString(), ".", f < 10 ? "0" : "", f.toString()));
    }

    function serial(uint256 id) internal pure returns (string memory) {
        string memory t = id.toString();
        if (id < 10) return string(abi.encodePacked("000", t));
        if (id < 100) return string(abi.encodePacked("00", t));
        if (id < 1000) return string(abi.encodePacked("0", t));
        return t;
    }

    function comma(uint256 v) internal pure returns (string memory) {
        bytes memory b = bytes(v.toString());
        uint256 n = b.length;
        if (n <= 3) return string(b);
        uint256 commas = (n - 1) / 3;
        bytes memory o = new bytes(n + commas);
        uint256 j = o.length;
        uint256 c;
        for (uint256 i = n; i > 0; i--) {
            if (c == 3) {
                o[--j] = ",";
                c = 0;
            }
            o[--j] = b[i - 1];
            c++;
        }
        return string(o);
    }
}
