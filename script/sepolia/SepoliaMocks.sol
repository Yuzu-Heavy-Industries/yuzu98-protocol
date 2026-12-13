// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {IAggregatorV3} from "../../src/interfaces/IYuzuPhase2Interfaces.sol";

/// @title Ink Sepolia testnet mocks for YUZU-98. TESTNET ONLY: nothing here may ever be deployed on Ink mainnet.
/// @dev The MockV4PoolManager, MockPyth and MockWETH used by the Sepolia deploy script are reused from
///      test/mocks (they are the proven mocks of the 21 local test files). Everything else is in this file.

/// @notice Mock ERC-20 with open faucet minting and a set of authorised minters (the mock router, the reward dripper).
contract SepoliaMockToken is ERC20 {
    uint8 private immutable _dec;
    address public owner;
    uint256 public faucetAmount;
    mapping(address => bool) public isMinter;

    error NotOwner();
    error NotMinter();

    constructor(string memory name_, string memory symbol_, uint8 dec_, uint256 faucetAmount_) ERC20(name_, symbol_) {
        _dec = dec_;
        owner = msg.sender;
        faucetAmount = faucetAmount_;
        isMinter[msg.sender] = true;
    }

    function decimals() public view override returns (uint8) {
        return _dec;
    }

    function setMinter(address who, bool ok) external {
        if (msg.sender != owner) revert NotOwner();
        isMinter[who] = ok;
    }

    function setFaucetAmount(uint256 amount) external {
        if (msg.sender != owner) revert NotOwner();
        faucetAmount = amount;
    }

    function mint(address to, uint256 amount) external {
        if (!isMinter[msg.sender]) revert NotMinter();
        _mint(to, amount);
    }

    /// @notice Open faucet: anyone gets `faucetAmount` mock tokens.
    function faucet() external {
        _mint(msg.sender, faucetAmount);
    }

    /// @notice Open faucet to another address (a vault, a friend). Same amount.
    function faucetTo(address to) external {
        _mint(to, faucetAmount);
    }
}

/// @notice Chainlink-style feed with an owner-set answer that always reports updatedAt = block.timestamp, so
///         Fence F4 never sees a stale feed during multi-day testing.
contract SepoliaMockFeed is IAggregatorV3 {
    uint8 public override decimals = 8;
    int256 public answer;
    address public owner;
    string public description;

    error NotOwner();

    constructor(string memory description_, int256 answer_) {
        description = description_;
        answer = answer_;
        owner = msg.sender;
    }

    function setAnswer(int256 newAnswer) external {
        if (msg.sender != owner) revert NotOwner();
        answer = newAnswer;
    }

    function latestRoundData() external view override returns (uint80, int256, uint256, uint256, uint80) {
        return (1, answer, block.timestamp, block.timestamp, 1);
    }
}

/// @notice Stand-in for the swap router behind every registry route (IYuzuSwapRouter.swapExactIn). It prices from the
///         same mock feeds the lens reads, takes feeBps (default 10 bps), then applies a constant-product style price
///         impact against `depthUsd` (default $100,000 per side): out = fair * (1 - fee) * depth / (depth + amountInUsd).
///         A seed leg of $22 to $110 loses about 0.1% to 0.2% (passes the Seeder checks); a Tier-1 swap of $1,000 or more
///         loses about 1.1% and reverts on the Fence F8 minOut check (needs a vault NAV of $5,000+ to get past the 20% exposure cap F3). The path argument is ignored.
///         Tokens flagged mintable are minted to the recipient; anything else (WETH) is paid from this contract's balance.
contract SepoliaMockRouter {
    struct AssetInfo {
        IAggregatorV3 feed;
        uint8 decimals;
        bool mintable;
        bool set;
    }

    address public owner;
    uint256 public feeBps = 10;
    uint256 public depthUsd = 100_000e18;
    mapping(address => AssetInfo) public assets;

    error NotOwner();

    constructor() {
        owner = msg.sender;
    }

    function setAsset(address token, address feed, uint8 decimals_, bool mintable) external {
        if (msg.sender != owner) revert NotOwner();
        assets[token] = AssetInfo(IAggregatorV3(feed), decimals_, mintable, true);
    }

    function setFeeBps(uint256 bps) external {
        if (msg.sender != owner) revert NotOwner();
        feeBps = bps;
    }

    function setDepthUsd(uint256 depthUsd18) external {
        if (msg.sender != owner) revert NotOwner();
        depthUsd = depthUsd18;
    }

    function _price18(IAggregatorV3 feed) internal view returns (uint256) {
        (, int256 a,,,) = feed.latestRoundData();
        return (uint256(a) * 1e18) / (10 ** uint256(feed.decimals()));
    }

    function quoteOut(address tokenIn, address tokenOut, uint256 amountIn) public view returns (uint256 out) {
        AssetInfo memory a = assets[tokenIn];
        AssetInfo memory b = assets[tokenOut];
        require(a.set && b.set, "MOCK_ROUTER_ASSET");
        uint256 inUsd = (amountIn * _price18(a.feed)) / (10 ** uint256(a.decimals));
        uint256 fairOut = (inUsd * (10 ** uint256(b.decimals))) / _price18(b.feed);
        out = (fairOut * (10_000 - feeBps)) / 10_000;
        out = (out * depthUsd) / (depthUsd + inUsd);
    }

    function swapExactIn(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut,
        address recipient,
        bytes calldata
    ) external returns (uint256 amountOut) {
        IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
        amountOut = quoteOut(tokenIn, tokenOut, amountIn);
        require(amountOut >= minAmountOut, "MOCK_ROUTER_MIN_OUT");
        if (assets[tokenOut].mintable) {
            SepoliaMockToken(tokenOut).mint(recipient, amountOut);
        } else {
            IERC20(tokenOut).transfer(recipient, amountOut);
        }
    }
}

/// @notice Mock reward-paying NFT collection. Only minters (the faucet helper) can mint.
contract SepoliaRewardNFT is ERC721 {
    address public owner;
    uint256 public nextId = 1;
    mapping(address => bool) public isMinter;

    error NotOwner();
    error NotMinter();

    constructor() ERC721("Mock Yuzu Reward NFT", "MYRN") {
        owner = msg.sender;
        isMinter[msg.sender] = true;
    }

    function setMinter(address who, bool ok) external {
        if (msg.sender != owner) revert NotOwner();
        isMinter[who] = ok;
    }

    function mint(address to) external returns (uint256 id) {
        if (!isMinter[msg.sender]) revert NotMinter();
        id = nextId++;
        _mint(to, id);
    }
}

interface ISepoliaBalanceOf {
    function balanceOf(address who) external view returns (uint256);
}

/// @notice Mock claim target for the 0%-fee Claim Relay. claimRewards() mints `perNft` of the reward token (mock wSPYx)
///         straight to msg.sender for every reward NFT msg.sender holds, once per hour per caller. Called from a vault
///         through YuzuAccount.claimExternalNftReward, msg.sender is the vault. The target + the claimRewards()
///         selector must be whitelisted in YuzuRegistry first (48h timelock).
contract SepoliaRewardDripper {
    address public immutable nft;
    SepoliaMockToken public immutable rewardToken;
    uint256 public immutable perNft;
    uint256 public constant COOLDOWN = 1 hours;
    mapping(address => uint256) public lastClaim;

    event RewardClaimed(address indexed claimer, uint256 nfts, uint256 paid);

    constructor(address nft_, address rewardToken_, uint256 perNft_) {
        nft = nft_;
        rewardToken = SepoliaMockToken(rewardToken_);
        perNft = perNft_;
    }

    function claimRewards() external returns (uint256 paid) {
        uint256 n = ISepoliaBalanceOf(nft).balanceOf(msg.sender);
        require(n > 0, "NO_REWARD_NFT");
        require(block.timestamp >= lastClaim[msg.sender] + COOLDOWN, "COOLDOWN");
        lastClaim[msg.sender] = block.timestamp;
        paid = n * perNft;
        rewardToken.mint(msg.sender, paid);
        emit RewardClaimed(msg.sender, n, paid);
    }
}

/// @notice One call gives the caller (or any address) every mock token's faucet amount plus one mock reward NFT
///         (at most 5 NFTs per address).
contract SepoliaFaucetHelper {
    address[] public tokens;
    SepoliaRewardNFT public immutable nft;
    uint256 public constant MAX_NFTS_PER_ADDRESS = 5;
    mapping(address => uint256) public nftsGiven;

    event FaucetUsed(address indexed to, uint256 nftId);

    constructor(address[] memory tokens_, address nft_) {
        tokens = tokens_;
        nft = SepoliaRewardNFT(nft_);
    }

    function tokenCount() external view returns (uint256) {
        return tokens.length;
    }

    function faucetAll(address to) public returns (uint256 nftId) {
        for (uint256 i = 0; i < tokens.length; i++) {
            SepoliaMockToken(tokens[i]).faucetTo(to);
        }
        if (nftsGiven[to] < MAX_NFTS_PER_ADDRESS) {
            nftsGiven[to] += 1;
            nftId = nft.mint(to);
        }
        emit FaucetUsed(to, nftId);
    }

    function faucetSelf() external returns (uint256) {
        return faucetAll(msg.sender);
    }
}
