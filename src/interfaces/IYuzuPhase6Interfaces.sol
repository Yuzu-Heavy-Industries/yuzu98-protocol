// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Shared structs and interfaces for YUZU-98 Phase 6 (`YuzuSvgCrateLib`, `YuzuSvgChassisLib`, `YuzuRenderer`, v4.9).

enum SeedMode {
    US_BASKET,
    NON_US_XSTOCK
}

enum BoltState {
    UNBOLTED,
    BOLTED,
    UNBOLTING
}

struct ChassisRenderData {
    uint256 tokenId;
    uint8 grade;
    uint8 ramTier;
    uint256 ramLockedYuzu;
    uint256 romBondYuzu;
    uint256 liquidNavUsd18;
    uint256 displayNavUsd18;
    bool anyStale;
    bool isGutted;
    bool isFrozen;
    BoltState boltState;
    bool hasGuardian;
    uint256 boltEpoch;
    bool aiActive;
    SeedMode seedMode;
    bool committed; // State 0 only: commitUnseal() was called and the reveal is pending
    uint256 nftCount; // Commit 2 (2026-12-21): vaulted ERC-721s across registry.getNftCollections(), display only
}

interface IYuzu98v2View {
    function grade(uint256 tokenId) external view returns (uint8);
    function isGutted(uint256 tokenId) external view returns (bool);
    function boltState(uint256 tokenId) external view returns (BoltState);
    function boltEpoch(uint256 tokenId) external view returns (uint256);
    function getVaultAddress(uint256 tokenId) external view returns (address);
}

/// @dev Optional view, read through try/catch so a mainframe/mock without it still renders (committed = false).
interface IYuzu98v2CommitView {
    function unsealCommitBlock(uint256 tokenId) external view returns (uint256);
}

interface IYuzuSocketBayView {
    function ramTier(uint256 tokenId) external view returns (uint8);
    function ramLocked(uint256 tokenId) external view returns (uint256);
    function romBond(uint256 tokenId) external view returns (uint256);
}

/// @dev Commit 2: optional views the renderer reads through gas-capped low-level calls / try-catch (display only).
///      YuzuNavLens already exposes `registry()`; YuzuRegistry already exposes `getNftCollections()`.
interface IYuzuNftListView {
    function getNftCollections() external view returns (address[] memory);
}

interface IYuzuNavLensView {
    function tryGetNav(address vault) external view returns (uint256 liquidNav, uint256 displayNav, bool anyStale);
}

interface IYuzuAccountView {
    function coldGuardian() external view returns (address);
    function guardianFrozen() external view returns (bool);
    function seedMode() external view returns (SeedMode);
    function aiSessionKey() external view returns (address);
    function aiSessionExpiry() external view returns (uint256);
}
