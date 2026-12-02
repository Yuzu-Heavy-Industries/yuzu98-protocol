// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {console} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IWETH} from "../src/interfaces/IYuzuV4Interfaces.sol";
import {YuzuRegistry} from "../src/YuzuRegistry.sol";
import {YuzuSwapRouterAdapter} from "../src/adapters/YuzuSwapRouterAdapter.sol";
import {DeployYuzu98V50} from "../script/DeployYuzu98V50.s.sol";
import {YuzuInkForkDeployV4Test} from "./YuzuInkForkDeployV4.t.sol";

interface IAggLive {
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80);
}

/// @notice ADDED (bankr 2026-11-19 22:15Z). Two things on a fork of Ink as it is, nothing sent:
///         1. The full deploy with the LIVE native Chainlink feeds on Ink (ETH/USD, BTC/USD, USDG/USD and the
///            calculated wSPYx-USD feed), no Pyth ids, all-v4 routes. Run twice: wSPYx registered as a wrapper
///            (what buildV4RegistryInputs does today) and not as a wrapper.
///         2. The Quotrons USDG -> wSPYx hop on its own at four sizes, each from untouched pool state, so the
///            smallest size shows the fee and the growth with size shows the price impact.
///         These tests log outcomes. A pass does not mean a seed works: read the logs.
/// @dev Feed addresses are from Chainlink's reference data directory (feeds-ethereum-mainnet-ink-1.json), each
///      read on Ink at 22:00Z. Needs INK_RPC_URL; skipped without it.
contract YuzuInkForkLiveOraclesTest is YuzuInkForkDeployV4Test {
    function _feeds() internal view returns (address[4] memory f) {
        f[0] = vm.parseAddress("0x963d5d3aD2Dfd3fe759d376fF62A0963176DBdF5"); // ETH / USD
        f[1] = vm.parseAddress("0x671A7714C8366F7E8732A230bfEFB69B2ab6f016"); // BTC / USD
        f[2] = vm.parseAddress("0xdb3B1fa77CF2c9597f9d4871Bed1Df03D096fdf3"); // USDG / USD
        f[3] = vm.parseAddress("0x713e7F6f38779DC38a64B26862f2CfF1C10cADbf"); // wSPYx-USD (Calculated)
    }

    function _logFeed(string memory label, address feed) internal view {
        (, int256 answer,, uint256 updatedAt,) = IAggLive(feed).latestRoundData();
        console.log(label, uint256(answer));
        console.log("  age, seconds", block.timestamp - updatedAt);
    }

    function _clInputs(bool wspyxAsWrapper)
        internal
        view
        returns (YuzuRegistry.InitialAssetInput[] memory a, YuzuRegistry.InitialRouteInput[] memory r)
    {
        address[4] memory f = _feeds();
        DeployYuzu98V50.V4PoolSpec memory spec =
            DeployYuzu98V50.V4PoolSpec({fee: V4_FEE, tickSpacing: V4_TICK_SPACING, hooks: inkHook});
        (a, r) = deployerScript.buildV4RegistryInputs(
            weth, kbtc, usdc, usdg, wspyx,
            f[0], f[1], f[2], f[3],
            bytes32(0), bytes32(0), bytes32(0), bytes32(0),
            address(0), spec, spec, spec
        );
        a[3].config.isWrapper = wspyxAsWrapper;
    }

    function _liveDeploy(bool wspyxAsWrapper) internal {
        if (!forked) {
            vm.skip(true);
            return;
        }
        _logPrices();
        address[4] memory f = _feeds();
        _logFeed("Chainlink ETH/USD (8 dp)", f[0]);
        _logFeed("Chainlink BTC/USD (8 dp)", f[1]);
        _logFeed("Chainlink USDG/USD (8 dp)", f[2]);
        _logFeed("Chainlink wSPYx-USD calculated (8 dp)", f[3]);
        DeployYuzu98V50.DeployParams memory p = _params(3, false);
        (p.initialAssets, p.initialRoutes) = _clInputs(wspyxAsWrapper);
        try deployerScript.deployAndWireAll17(p) returns (DeployYuzu98V50.DeployedContracts memory d) {
            console.log("CHAINLINK-ORACLE DEPLOY: completed");
            _afterDeploy(d);
        } catch (bytes memory err) {
            console.log("CHAINLINK-ORACLE DEPLOY: REVERTED, error data:");
            console.logBytes(err);
        }
    }

    function test_Live_Chainlink_Deploy_WspyxAsWrapper() public {
        _liveDeploy(true);
    }

    function test_Live_Chainlink_Deploy_WspyxNotWrapper() public {
        _liveDeploy(false);
    }

    function _quotronAtSize(uint256 usdgIn) internal {
        if (!forked) {
            vm.skip(true);
            return;
        }
        _logPrices();
        YuzuSwapRouterAdapter adapter = new YuzuSwapRouterAdapter(pm, universalRouter);
        (, YuzuRegistry.InitialRouteInput[] memory r) = _inputs(address(adapter), false);
        vm.deal(address(this), 10 ether);
        IWETH(weth).deposit{value: 0.5 ether}();
        IERC20(weth).approve(address(adapter), 0.5 ether);
        // Funding only: goes through the WETH/USDC and USDC/USDG pools, not the Quotrons pool.
        adapter.swapExactIn(weth, usdg, 0.5 ether, 1, address(this), r[1].route.path);
        uint256 have = IERC20(usdg).balanceOf(address(this));
        console.log("USDG in hand from 0.5 WETH", have);
        uint256 amt = usdgIn > have ? have : usdgIn;
        _leg(adapter, "Quotrons USDG -> wSPYx, single hop", usdg, wspyx, amt, r[3].route.path);
    }

    function test_Quotron_Hop_Size_001_USDG() public {
        _quotronAtSize(1e6);
    }

    function test_Quotron_Hop_Size_013_USDG() public {
        _quotronAtSize(13e6);
    }

    function test_Quotron_Hop_Size_130_USDG() public {
        _quotronAtSize(130e6);
    }

    function test_Quotron_Hop_Size_500_USDG() public {
        _quotronAtSize(500e6);
    }
}
