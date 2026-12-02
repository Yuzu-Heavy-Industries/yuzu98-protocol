// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IAggregatorV3, IERC20MetadataMinimal} from "../interfaces/IYuzuPhase2Interfaces.sol";
import {TickMath} from "../libraries/v4/TickMath.sol";

interface IUniswapV3PoolOracle {
    function token0() external view returns (address);
    function token1() external view returns (address);
    function observe(uint32[] calldata secondsAgos)
        external
        view
        returns (int56[] memory tickCumulatives, uint160[] memory secondsPerLiquidityCumulativeX128s);
}

/// @title YuzuV3TwapFeed — peripheral price adapter (NOT one of the 17 core contracts)
/// @notice ADDED (bankr 2026-11-22, founder request 16:17Z). Presents the time-weighted average price of one
///         Uniswap V3 pool as a Chainlink-style feed (`IAggregatorV3`, 18 decimals), so `YuzuRegistry` can list it
///         as an asset's `chainlinkFeed` and `YuzuNavLens` can read it without any change to either contract.
///         answer = (quoteToken per 1 whole baseToken at the pool's mean tick over `twapWindow`)
///                  x (USD per quoteToken from `quoteUsdFeed`), in 18-decimal USD.
/// @dev Immutable, no owner, no setters, no upgrade path. Replacing it means a new asset config through the
///      registry's 48h timelock.
///      WHAT THIS IS NOT: an independent price. It is the pool's own average price.
///      - `updatedAt` is always `block.timestamp`, so the lens's `maxAge` check and its 96-hour ceiling never
///        trip for an asset on this feed. If nobody trades the pool, the last pool price is reported as fresh.
///      - Whoever can hold the pool's price away from the market for `twapWindow` moves this feed by the same
///        amount. The cost of that is set by the pool's depth, nothing else.
///      - The price is of the pool's `baseToken` as it trades (a wrapped xStock), so the asset must be
///        registered with `isWrapper == false`; `true` would apply `convertToAssets` a second time.
///      - `observe` reverts ("OLD") when the pool's stored observations do not reach back `twapWindow` seconds.
///        `latestRoundData` then reverts, which the lens treats as an invalid price.
contract YuzuV3TwapFeed is IAggregatorV3 {
    IUniswapV3PoolOracle public immutable pool;
    address public immutable baseToken;
    address public immutable quoteToken;
    IAggregatorV3 public immutable quoteUsdFeed;
    uint32 public immutable twapWindow;
    uint32 public immutable quoteMaxAge;

    bool public immutable baseIsToken0;
    uint256 public immutable baseUnit;       // 10 ** baseToken.decimals()
    uint256 public immutable quoteUnit;      // 10 ** quoteToken.decimals()
    uint256 public immutable quoteFeedUnit;  // 10 ** quoteUsdFeed.decimals()

    error ZeroAddress();
    error InvalidWindow();
    error PoolTokenMismatch();
    error UnsupportedDecimals();
    error QuoteFeedInvalid(int256 answer);
    error QuoteFeedStale(uint256 updatedAt, uint256 maxAge);
    error ZeroPrice();

    constructor(
        address pool_,
        address baseToken_,
        address quoteToken_,
        address quoteUsdFeed_,
        uint32 twapWindow_,
        uint32 quoteMaxAge_
    ) {
        if (
            pool_ == address(0) || baseToken_ == address(0) || quoteToken_ == address(0)
                || quoteUsdFeed_ == address(0)
        ) revert ZeroAddress();
        if (twapWindow_ == 0 || quoteMaxAge_ == 0) revert InvalidWindow();

        address t0 = IUniswapV3PoolOracle(pool_).token0();
        address t1 = IUniswapV3PoolOracle(pool_).token1();
        bool base0 = t0 == baseToken_ && t1 == quoteToken_;
        bool base1 = t1 == baseToken_ && t0 == quoteToken_;
        if (baseToken_ == quoteToken_ || !(base0 || base1)) revert PoolTokenMismatch();

        uint8 baseDec = IERC20MetadataMinimal(baseToken_).decimals();
        uint8 quoteDec = IERC20MetadataMinimal(quoteToken_).decimals();
        uint8 feedDec = IAggregatorV3(quoteUsdFeed_).decimals();
        if (baseDec > 18 || quoteDec > 18 || feedDec > 18) revert UnsupportedDecimals();

        pool = IUniswapV3PoolOracle(pool_);
        baseToken = baseToken_;
        quoteToken = quoteToken_;
        quoteUsdFeed = IAggregatorV3(quoteUsdFeed_);
        twapWindow = twapWindow_;
        quoteMaxAge = quoteMaxAge_;
        baseIsToken0 = base0;
        baseUnit = 10 ** baseDec;
        quoteUnit = 10 ** quoteDec;
        quoteFeedUnit = 10 ** feedDec;
    }

    function decimals() external pure override returns (uint8) {
        return 18;
    }

    /// @notice The pool's arithmetic mean tick over the last `twapWindow` seconds, rounded toward negative
    ///         infinity (the same rounding as Uniswap's OracleLibrary.consult).
    function meanTick() public view returns (int24 tick) {
        uint32[] memory secondsAgos = new uint32[](2);
        secondsAgos[0] = twapWindow;
        secondsAgos[1] = 0;
        (int56[] memory tickCumulatives,) = pool.observe(secondsAgos);
        int56 delta = tickCumulatives[1] - tickCumulatives[0];
        int56 window = int56(uint56(twapWindow));
        tick = int24(delta / window);
        // Solidity division truncates toward zero; a negative delta with a remainder must round down.
        if (delta < 0 && (delta % window != 0)) tick--;
    }

    /// @notice quoteToken per 1 whole baseToken at `tick`, as an 18-decimal number.
    function quotePerBase18AtTick(int24 tick) public view returns (uint256) {
        uint160 sqrtPriceX96 = TickMath.getSqrtPriceAtTick(tick);
        // One whole base token, carried with 18 extra decimals so the quote-unit division keeps precision.
        uint256 baseAmount = baseUnit * 1e18;
        uint256 quoteRawE18;
        if (sqrtPriceX96 <= type(uint128).max) {
            uint256 ratioX192 = uint256(sqrtPriceX96) * uint256(sqrtPriceX96);
            quoteRawE18 = baseIsToken0
                ? Math.mulDiv(ratioX192, baseAmount, 1 << 192)
                : Math.mulDiv(1 << 192, baseAmount, ratioX192);
        } else {
            uint256 ratioX128 = Math.mulDiv(uint256(sqrtPriceX96), uint256(sqrtPriceX96), 1 << 64);
            quoteRawE18 = baseIsToken0
                ? Math.mulDiv(ratioX128, baseAmount, 1 << 128)
                : Math.mulDiv(1 << 128, baseAmount, ratioX128);
        }
        return quoteRawE18 / quoteUnit;
    }

    /// @notice The feed value and its two inputs: mean tick, quoteToken per baseToken (18 decimals) and the USD
    ///         price of the baseToken (18 decimals). Reverts exactly where `latestRoundData` reverts.
    function consult() public view returns (int24 tick, uint256 quotePerBase18, uint256 usdPerBase18) {
        tick = meanTick();
        quotePerBase18 = quotePerBase18AtTick(tick);

        (, int256 quoteAnswer,, uint256 quoteUpdatedAt,) = quoteUsdFeed.latestRoundData();
        if (quoteAnswer <= 0 || quoteUpdatedAt == 0) revert QuoteFeedInvalid(quoteAnswer);
        if (block.timestamp > quoteUpdatedAt && block.timestamp - quoteUpdatedAt > quoteMaxAge) {
            revert QuoteFeedStale(quoteUpdatedAt, quoteMaxAge);
        }

        usdPerBase18 = Math.mulDiv(quotePerBase18, uint256(quoteAnswer), quoteFeedUnit);
        if (usdPerBase18 == 0 || usdPerBase18 > uint256(type(int256).max)) revert ZeroPrice();
    }

    function latestRoundData()
        external
        view
        override
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound)
    {
        (,, uint256 usdPerBase18) = consult();
        return (1, int256(usdPerBase18), block.timestamp, block.timestamp, 1);
    }
}
