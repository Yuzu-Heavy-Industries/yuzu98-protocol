// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {YuzuRegistry} from "../src/YuzuRegistry.sol";
import {YuzuNavLens} from "../src/YuzuNavLens.sol";
import {YuzuV3TwapFeed} from "../src/adapters/YuzuV3TwapFeed.sol";
import {MockChainlinkFeed, MockPyth, MockERC20Asset, MockXStockWrapper} from "./mocks/Phase2Mocks.sol";

/// @dev Stand-in for a Uniswap V3 pool's oracle surface. token0 / token1 are set explicitly so both orders can be
///      tested. observe() only answers the exact [window, 0] query the feed must make.
contract MockV3OraclePool {
    address public token0;
    address public token1;
    uint32 public expectedWindow;
    int56 public cumOld;
    int56 public cumNow;
    bool public tooOld;

    constructor(address token0_, address token1_, uint32 window_) {
        token0 = token0_;
        token1 = token1_;
        expectedWindow = window_;
    }

    function setCumulatives(int56 cumOld_, int56 cumNow_) external {
        cumOld = cumOld_;
        cumNow = cumNow_;
    }

    function setMeanTick(int24 tick) external {
        cumOld = 123_456_789;
        cumNow = cumOld + int56(tick) * int56(uint56(expectedWindow));
    }

    function setTooOld(bool v) external {
        tooOld = v;
    }

    function observe(uint32[] calldata secondsAgos)
        external
        view
        returns (int56[] memory tickCumulatives, uint160[] memory secondsPerLiquidityCumulativeX128s)
    {
        require(secondsAgos.length == 2 && secondsAgos[0] == expectedWindow && secondsAgos[1] == 0, "bad query");
        require(!tooOld, "OLD");
        tickCumulatives = new int56[](2);
        tickCumulatives[0] = cumOld;
        tickCumulatives[1] = cumNow;
        secondsPerLiquidityCumulativeX128s = new uint160[](2);
    }
}

/// @notice ADDED (bankr 2026-11-22, founder request 16:17Z). Unit tests of the peripheral YuzuV3TwapFeed against
///         a mock pool, the real YuzuRegistry and the real YuzuNavLens. Expected prices come from an independent
///         1.0001^tick computed here by repeated squaring, not from the TickMath library the feed uses.
contract YuzuV3TwapFeedTest is Test {
    uint32 constant WINDOW = 1800;
    uint32 constant QUOTE_MAX_AGE = 86_400;
    uint256 constant Q96 = 1 << 96;

    MockXStockWrapper xstock; // 18 decimals, convertToAssets settable
    MockERC20Asset usdg;      // 6 decimals
    MockERC20Asset btc;       // 8 decimals
    MockChainlinkFeed usdgFeed;
    MockPyth pyth;

    function setUp() public {
        vm.warp(1_795_000_000);
        xstock = new MockXStockWrapper("Wrapped AAPLx", "wAAPLx", 18, address(0x5555));
        usdg = new MockERC20Asset("Global Dollar", "USDG", 6);
        btc = new MockERC20Asset("BTC-like", "kBTC", 8);
        usdgFeed = new MockChainlinkFeed(8, 1e8);
        pyth = new MockPyth();
    }

    // ---------------------------------------------------------------- reference maths

    /// @dev 1.0001^n as a Q96 number, by repeated squaring.
    function _powX96(uint256 n) internal pure returns (uint256 r) {
        r = Q96;
        uint256 b = (Q96 * 10001) / 10000;
        while (n > 0) {
            if (n & 1 == 1) r = Math.mulDiv(r, b, Q96);
            n >>= 1;
            if (n > 0) b = Math.mulDiv(b, b, Q96);
        }
    }

    /// @dev quote per whole base, 18 decimals. A pool's raw price (token1 per token0) is 1.0001^tick.
    function _expected18(int24 tick, bool baseIsToken0, uint8 baseDec, uint8 quoteDec)
        internal
        pure
        returns (uint256)
    {
        int256 e = baseIsToken0 ? int256(tick) : -int256(tick);
        uint256 baseAmount = (10 ** baseDec) * 1e18;
        uint256 raw = e >= 0
            ? Math.mulDiv(baseAmount, _powX96(uint256(e)), Q96)
            : Math.mulDiv(baseAmount, Q96, _powX96(uint256(-e)));
        return raw / (10 ** quoteDec);
    }

    function _feed(address base, address quote, bool baseIsToken0, int24 tick)
        internal
        returns (YuzuV3TwapFeed feed, MockV3OraclePool pool)
    {
        pool = baseIsToken0 ? new MockV3OraclePool(base, quote, WINDOW) : new MockV3OraclePool(quote, base, WINDOW);
        pool.setMeanTick(tick);
        feed = new YuzuV3TwapFeed(address(pool), base, quote, address(usdgFeed), WINDOW, QUOTE_MAX_AGE);
    }

    function _answer(YuzuV3TwapFeed feed) internal view returns (uint256) {
        (, int256 answer,,,) = feed.latestRoundData();
        return uint256(answer);
    }

    // ---------------------------------------------------------------- token order and tick sign

    /// token0 == base, negative tick: the shape of six of the seven Ink pools (wAAPLx was at tick -217735).
    function test_Token0IsBase_NegativeTick() public {
        (YuzuV3TwapFeed feed,) = _feed(address(xstock), address(usdg), true, -217_735);
        assertTrue(feed.baseIsToken0());
        assertEq(feed.meanTick(), -217_735);
        uint256 p = _answer(feed);
        assertApproxEqRel(p, _expected18(-217_735, true, 18, 6), 1e10, "vs independent 1.0001^tick");
        assertGt(p, 350.1e18);
        assertLt(p, 350.4e18);
    }

    /// token1 == base, positive tick: the shape of the wSPYx pool (USDG is token0, tick 210708).
    function test_Token1IsBase_PositiveTick() public {
        (YuzuV3TwapFeed feed,) = _feed(address(xstock), address(usdg), false, 210_708);
        assertFalse(feed.baseIsToken0());
        assertEq(feed.meanTick(), 210_708);
        uint256 p = _answer(feed);
        assertApproxEqRel(p, _expected18(210_708, false, 18, 6), 1e10, "vs independent 1.0001^tick");
        assertGt(p, 706.5e18);
        assertLt(p, 708e18);
    }

    /// token1 == base with a NEGATIVE tick, and token0 == base with a POSITIVE tick (8-decimal base).
    function test_Token1IsBase_NegativeTick_And_Token0IsBase_PositiveTick() public {
        (YuzuV3TwapFeed f1,) = _feed(address(btc), address(usdg), false, -65_000);
        uint256 p1 = _answer(f1);
        assertApproxEqRel(p1, _expected18(-65_000, false, 8, 6), 1e10, "token1 base, negative tick");
        assertGt(p1, 66_000e18);
        assertLt(p1, 67_000e18);

        (YuzuV3TwapFeed f0,) = _feed(address(btc), address(usdg), true, 65_000);
        uint256 p0 = _answer(f0);
        assertApproxEqRel(p0, _expected18(65_000, true, 8, 6), 1e10, "token0 base, positive tick");
        // Mirror images: the same price whichever side the base token sits on.
        assertApproxEqRel(p0, p1, 1e10, "orientation does not change the price");
    }

    function testFuzz_MatchesIndependentPower(int24 tick, bool baseIsToken0) public {
        tick = int24(bound(int256(tick), -300_000, 300_000));
        (YuzuV3TwapFeed feed,) = _feed(address(xstock), address(usdg), baseIsToken0, tick);
        uint256 expected = _expected18(tick, baseIsToken0, 18, 6);
        vm.assume(expected > 1e9);
        assertApproxEqRel(_answer(feed), expected, 1e10);
    }

    // ---------------------------------------------------------------- mean tick rounding

    function test_MeanTick_NegativeDelta_RoundsTowardNegativeInfinity() public {
        (YuzuV3TwapFeed feed, MockV3OraclePool pool) = _feed(address(xstock), address(usdg), true, 0);
        int56 w = int56(uint56(WINDOW));

        pool.setCumulatives(0, -217_735 * w);
        assertEq(feed.meanTick(), -217_735, "exact multiple: no adjustment");

        pool.setCumulatives(0, -217_735 * w - 1);
        assertEq(feed.meanTick(), -217_736, "one unit below a multiple floors down a whole tick");

        pool.setCumulatives(0, -217_735 * w - (w - 1));
        assertEq(feed.meanTick(), -217_736, "largest remainder still floors to the same tick");

        pool.setCumulatives(0, -1);
        assertEq(feed.meanTick(), -1, "-1 / 1800 floors to -1, not 0");

        // Old cumulative above zero, new below: the delta, not the raw values, decides.
        pool.setCumulatives(500, -400);
        assertEq(feed.meanTick(), -1);
    }

    function test_MeanTick_PositiveDelta_Truncates() public {
        (YuzuV3TwapFeed feed, MockV3OraclePool pool) = _feed(address(xstock), address(usdg), false, 0);
        int56 w = int56(uint56(WINDOW));
        pool.setCumulatives(0, 210_708 * w + (w - 1));
        assertEq(feed.meanTick(), 210_708);
        pool.setCumulatives(0, w - 1);
        assertEq(feed.meanTick(), 0);
        pool.setCumulatives(-7, -7);
        assertEq(feed.meanTick(), 0);
    }

    // ---------------------------------------------------------------- quote feed

    function test_QuoteFeedPrice_IsApplied() public {
        (YuzuV3TwapFeed feed,) = _feed(address(xstock), address(usdg), true, -217_735);
        (, uint256 quotePerBase18, uint256 usd18) = feed.consult();
        assertEq(usd18, quotePerBase18, "USDG at exactly $1");

        usdgFeed.setRoundData(99_999_887, block.timestamp); // 0.99999887, as Ink's USDG / USD feed read
        assertEq(_answer(feed), (quotePerBase18 * 99_999_887) / 1e8);
    }

    function test_StaleQuoteFeed_Reverts() public {
        (YuzuV3TwapFeed feed,) = _feed(address(xstock), address(usdg), true, -217_735);

        usdgFeed.setRoundData(1e8, block.timestamp - QUOTE_MAX_AGE);
        assertGt(_answer(feed), 0, "exactly quoteMaxAge old is still accepted");

        uint256 staleAt = block.timestamp - QUOTE_MAX_AGE - 1;
        usdgFeed.setRoundData(1e8, staleAt);
        vm.expectRevert(abi.encodeWithSelector(YuzuV3TwapFeed.QuoteFeedStale.selector, staleAt, QUOTE_MAX_AGE));
        feed.latestRoundData();
    }

    function test_InvalidQuoteFeedAnswer_Reverts() public {
        (YuzuV3TwapFeed feed,) = _feed(address(xstock), address(usdg), true, -217_735);

        usdgFeed.setRoundData(0, block.timestamp);
        vm.expectRevert(abi.encodeWithSelector(YuzuV3TwapFeed.QuoteFeedInvalid.selector, int256(0)));
        feed.latestRoundData();

        usdgFeed.setRoundData(-1, block.timestamp);
        vm.expectRevert(abi.encodeWithSelector(YuzuV3TwapFeed.QuoteFeedInvalid.selector, int256(-1)));
        feed.latestRoundData();

        usdgFeed.setRoundData(1e8, 0);
        vm.expectRevert(abi.encodeWithSelector(YuzuV3TwapFeed.QuoteFeedInvalid.selector, int256(1e8)));
        feed.latestRoundData();
    }

    // ---------------------------------------------------------------- feed surface

    function test_RoundData_Shape() public {
        (YuzuV3TwapFeed feed,) = _feed(address(xstock), address(usdg), true, -217_735);
        assertEq(uint256(feed.decimals()), 18);
        vm.warp(block.timestamp + 12_345);
        usdgFeed.setRoundData(1e8, block.timestamp);
        (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound) =
            feed.latestRoundData();
        assertGt(answer, 0);
        assertEq(updatedAt, block.timestamp, "updatedAt is the current block time");
        assertEq(startedAt, block.timestamp);
        assertEq(uint256(roundId), 1);
        assertEq(uint256(answeredInRound), 1);
        assertEq(address(feed.pool()) != address(0), true);
        assertEq(feed.baseToken(), address(xstock));
        assertEq(feed.quoteToken(), address(usdg));
        assertEq(address(feed.quoteUsdFeed()), address(usdgFeed));
        assertEq(uint256(feed.twapWindow()), WINDOW);
        assertEq(uint256(feed.quoteMaxAge()), QUOTE_MAX_AGE);
    }

    function test_Constructor_Reverts() public {
        MockV3OraclePool pool = new MockV3OraclePool(address(xstock), address(usdg), WINDOW);

        vm.expectRevert(YuzuV3TwapFeed.PoolTokenMismatch.selector);
        new YuzuV3TwapFeed(address(pool), address(btc), address(usdg), address(usdgFeed), WINDOW, QUOTE_MAX_AGE);

        vm.expectRevert(YuzuV3TwapFeed.PoolTokenMismatch.selector);
        new YuzuV3TwapFeed(address(pool), address(xstock), address(btc), address(usdgFeed), WINDOW, QUOTE_MAX_AGE);

        vm.expectRevert(YuzuV3TwapFeed.PoolTokenMismatch.selector);
        new YuzuV3TwapFeed(address(pool), address(xstock), address(xstock), address(usdgFeed), WINDOW, QUOTE_MAX_AGE);

        vm.expectRevert(YuzuV3TwapFeed.InvalidWindow.selector);
        new YuzuV3TwapFeed(address(pool), address(xstock), address(usdg), address(usdgFeed), 0, QUOTE_MAX_AGE);

        vm.expectRevert(YuzuV3TwapFeed.InvalidWindow.selector);
        new YuzuV3TwapFeed(address(pool), address(xstock), address(usdg), address(usdgFeed), WINDOW, 0);

        vm.expectRevert(YuzuV3TwapFeed.ZeroAddress.selector);
        new YuzuV3TwapFeed(address(pool), address(xstock), address(usdg), address(0), WINDOW, QUOTE_MAX_AGE);
    }

    // ---------------------------------------------------------------- parity with the real lens

    function _lensFor(address asset, address feed, bool isWrapper)
        internal
        returns (YuzuNavLens lens, YuzuRegistry registry)
    {
        YuzuRegistry.InitialAssetInput[] memory a = new YuzuRegistry.InitialAssetInput[](1);
        a[0] = YuzuRegistry.InitialAssetInput({
            asset: asset,
            config: YuzuRegistry.AssetConfig({
                isRegistered: true,
                isPaused: false,
                isWrapper: isWrapper,
                isCryptoLeg: false,
                tokenDecimals: 18,
                maxAge: 3600,
                chainlinkFeed: feed,
                pythFeedId: bytes32(0)
            })
        });
        YuzuRegistry.InitialRouteInput[] memory r = new YuzuRegistry.InitialRouteInput[](0);
        registry = new YuzuRegistry(address(0xA11CE), a, r);
        lens = new YuzuNavLens(address(registry), address(pyth));
    }

    /// The lens must return the feed's answer unchanged when the asset is registered isWrapper false, in both
    /// token orders, with a non-$1 USDG and a wrapper ratio that is not 1 (wNFLXx reads 10 on Ink).
    function test_Parity_WithNavLens_RequireFresh_IsWrapperFalse() public {
        xstock.setMultiplier(10e18);
        usdgFeed.setRoundData(99_999_887, block.timestamp);

        (YuzuV3TwapFeed f0,) = _feed(address(xstock), address(usdg), true, -212_832);
        (YuzuNavLens lens0,) = _lensFor(address(xstock), address(f0), false);
        uint256 a0 = _answer(f0);
        assertEq(lens0.requireFresh(address(xstock)), a0, "requireFresh == feed answer (token0 base)");
        (uint256 p0, uint256 ts0) = lens0.priceOf(address(xstock));
        assertEq(p0, a0, "priceOf == feed answer");
        assertEq(ts0, block.timestamp);
        assertEq(lens0.valueOf(address(xstock), 2e18), 2 * a0, "two tokens are worth twice the feed answer");

        (YuzuV3TwapFeed f1,) = _feed(address(xstock), address(usdg), false, 210_708);
        (YuzuNavLens lens1,) = _lensFor(address(xstock), address(f1), false);
        assertEq(lens1.requireFresh(address(xstock)), _answer(f1), "requireFresh == feed answer (token1 base)");

        // Still exact after a long idle period: the feed stamps the current block time.
        vm.warp(block.timestamp + 5 days);
        usdgFeed.setRoundData(99_999_887, block.timestamp);
        assertEq(lens0.requireFresh(address(xstock)), _answer(f0), "no staleness revert on this feed");
    }

    /// What goes wrong if the asset is registered as a wrapper: the ratio is applied on top of a price that
    /// already is the wrapped token's.
    function test_IsWrapperTrue_DoubleCountsTheRatio() public {
        xstock.setMultiplier(10e18);
        (YuzuV3TwapFeed feed,) = _feed(address(xstock), address(usdg), true, -212_832);
        (YuzuNavLens lens,) = _lensFor(address(xstock), address(feed), true);
        assertEq(lens.requireFresh(address(xstock)), 10 * _answer(feed));
    }

    /// A pool that cannot serve the window makes the feed revert; the lens reports an invalid price.
    function test_WindowNotAvailable_LensTreatsAsInvalid() public {
        (YuzuV3TwapFeed feed, MockV3OraclePool pool) = _feed(address(xstock), address(usdg), true, -217_735);
        (YuzuNavLens lens,) = _lensFor(address(xstock), address(feed), false);
        pool.setTooOld(true);

        vm.expectRevert(bytes("OLD"));
        feed.latestRoundData();

        vm.expectRevert(abi.encodeWithSelector(YuzuNavLens.InvalidOraclePrice.selector, address(xstock)));
        lens.requireFresh(address(xstock));

        (uint256 p, uint256 ts) = lens.priceOf(address(xstock));
        assertEq(p, 0);
        assertEq(ts, 0);
    }

    /// A stale USDG feed stops the stock price too.
    function test_StaleQuoteFeed_LensTreatsAsInvalid() public {
        (YuzuV3TwapFeed feed,) = _feed(address(xstock), address(usdg), true, -217_735);
        (YuzuNavLens lens,) = _lensFor(address(xstock), address(feed), false);
        usdgFeed.setRoundData(1e8, block.timestamp - QUOTE_MAX_AGE - 1);
        vm.expectRevert(abi.encodeWithSelector(YuzuNavLens.InvalidOraclePrice.selector, address(xstock)));
        lens.requireFresh(address(xstock));
    }
}
