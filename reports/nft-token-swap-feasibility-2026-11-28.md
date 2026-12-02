# In-vault NFT <-> Token swap: feasibility, 2026-11-28 (read-only, nothing in src/ touched, nothing broadcast)

Reads: Ink RPC at block 62,309,270 + Blockscout verified source. Byte figures are ESTIMATES (nothing compiled).

## 1. Live recon
### THINKERS_ / THINK
- NFT 0xf0Eb...7300 = EIP-1167 clone of LaunchpadCollectionERC721 (ERC721A), supply 3,295 / 3,333, holderRewards off.
- ERC-20 THINK 0xc227...30C3 = CollectionToken clone, supply 1,012e18, owner = Locker 0x0006741672715b36f5107e7e2c40d1A76e8d3e9c (proxy, impl 0xC159...2FC4, verified as Locker; owner 0xB8A7...A973, not paused). Locker holds 1,012 THINK NFTs = 1:1 backing.
- NOT classic NFTX V4 vault API. Locker functions:
  - deposit(address,uint256[]) / deposit(address,uint256[],address): pullBatch NFTs from msg.sender (needs ERC-721 approval), mints 1e18 per NFT, depositValidator 0x58F3...3666 + launchGate 0xD8F7...7d75 run first.
  - redeem(address,uint256[]) / redeem(address,uint256[],address recipient): burnFrom(msg.sender, n*1e18) -> needs ERC-20 allowance to the Locker; pushes chosen ids to recipient; listed ids refused.
  - swap(address,uint256,uint256), swapBatch: NFT for NFT, needs approval.
  - No ETH fee in deposit/redeem/swap source (only createCollection is payable). Pool fees sit in the v4 hook, not here.
- Pool 0xddc3... not resolved (address truncated in the request).

### QUOTRON
- 0xfe85...2012 = QuotronInkToken, custom ERC-404 (not DN404). No setSkipNFT; opt-out is setSelfExempt(bool) (only while holding no dark terminal; back in only below 1 unit) and owner setExempt (pre-launch only). launched, transfers open, venue enforcement on, 1 canonical pool.
- Any non-exempt holder, contracts included (no code-size check), gets dark terminals on receive (_syncUp, RANDOM id draw) and loses them LIFO on send (_syncDown pops last).
- Token -> NFT: hardwire(uint256) 0xb63c28b2 burns 1 QUOTRON, dark terminal becomes hardwired NFT in 0x69b5 (terminals, UUPS). NO un-hardwire function exists: NFT -> Token only by selling the NFT.
- Pool-manager transfers are checked against canonical-pool flow: a Tier B route not through the canonical hook pool reverts VenueNotAllowed.

### WIRED
- 0xc7d2...006c (given as "pool") is actually the ERC-20 ChimeraToken404 (TransparentProxy), unit 1e18, supply 174e18, poolManager = Ink PoolManager 0x360E...FB32.
- 0x7c70...6c = ChimeraCollectionOwnership404 (TransparentProxy, owner 0x7171...7866), core = 0xc7d2, rewardToken WETH, permanent 825 / 999.
- skipNFT defaults FALSE for every address except poolManager and the initial recipient. A vault receiving whole WIRED gets dark NFTs minted (collection.mint uses _mint, no onERC721Received), up to MAX_SYNC 64 per sync, else SYNC_LIMIT revert.
- activate(uint256) 0xb260c42a: burns 1 unit, dark NFT becomes permanent (earning). claimRewards(uint256) 0x0962ef79 pays WETH to permanent ids.
- redeem(uint256) 0xdb006a75: burns permanent NFT, mints 1 unit back, which re-materializes a NEW dark NFT -> NFT balance unchanged.
- setSkipNFT(true) / burn(uint256) dissolve dark NFTs (LIFO).
- Every NFT ownership change goes through a transfer validator.

## 2. Zero-edit baseline (claimExternalNftReward, Owner only, registry 48h whitelist per target+selector)
- WIRED Token -> NFT: buy via Tier B (dark NFTs appear automatically), then whitelist (0xc7d2, activate 0xb260c42a). value 0, target not priced, selector not transfer/approval, NFT balance unchanged. WORKS. Caveat: permanent cap 999 (174 left).
- QUOTRON Token -> NFT: whitelist (0xfe85, hardwire 0xb63c28b2). Same checks pass. WORKS. Needs Tier B route on the canonical pool.
- THINK: BLOCKED both ways. redeem needs ERC-20 approve to the Locker, deposit/swap need ERC-721 approval; registry refuses approval selectors, and executeTierBSwap delivers tokenOut only to the vault.
- Any NFT -> Token: blocked (no vault path moves an ERC-721 out; Tier B is buy-only; QUOTRON has no un-hardwire).
- GUARD GAP: WIRED redeem passes the balance guard (permanent burned, dark minted, count unchanged). Never whitelist redeem, burn or setSkipNFT.

## 3. Byte estimates (YuzuAccount 24,097, 479 spare)
- (a) Token -> NFT: 0 YuzuAccount bytes. 404s need nothing; THINK would need a cartridge-only path (buy THINK into cartridge, approve Locker, redeem(collection, ids, vault)); vault onERC721Received is view. Cartridge est +0.8-1.5 KB of 6.1 KB.
- (b) Two-way: vault must release an ERC-721 to the cartridge. Est +200-320 B with a cartridge-only caller and a one-shot Tier-3 flag set elsewhere; +600-900 B with EIP-712 checked inside the vault (over budget). Leaves about 160-280 B at best, and breaks the founder rule that YuzuAccount stays 24,097.

## 4. Verdict
HALF-GO on zero src change: whitelist WIRED activate + QUOTRON hardwire via the registry timelock post-deploy. THINK and all NFT -> Token: V2.
