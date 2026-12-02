# External NFT reward claim relay, 2026-11-26 (founder request 03:50Z)

Nothing was broadcast to Ink mainnet. Fork runs are local copies of Ink.
This pass edits two frozen core contracts at the founder's explicit request: src/YuzuRegistry.sol and src/YuzuAccount.sol
(plus one interface in src/interfaces/IYuzuPhase4Interfaces.sol). No other src file, and not the deploy script.

## 1. What was added

### YuzuRegistry.sol
- `mapping(address target => mapping(bytes4 selector => bool allowed)) public isAllowedClaimRelay;`
- `setClaimRelay(address target, bytes4 selector, bool allowed) external onlyAdmin`
  - reverts `InvalidClaimRelay` on a zero target or a zero selector.
  - adding needs a 48h queued operation with hash `keccak256(abi.encode("SET_CLAIM_RELAY", target, selector, true))`.
  - removing is instant, like every other pause / removal in the registry.
  - event `ClaimRelaySet(target, selector, allowed)`.
- NOT IN THE REQUEST, added by me, awaiting founder review: adding also reverts when the target is a registered
  priced asset, or when the selector is a standard token transfer / approval selector (transfer, transferFrom,
  approve, increaseAllowance, setApprovalForAll, safeTransferFrom and the rest of the list in
  `_isAssetMovingSelector`). So those can never be whitelisted, even by the multisig.

### YuzuAccount.sol
- `claimExternalNftReward(address target, bytes calldata data, address[] calldata guardedNfts) external nonReentrant`
  - caller: Owner or the Slot-3 AI session key (`_onlyOwnerOrAi`).
  - `_whenLive()`: blocked when panic-frozen, bolted or gutted.
  - reverts `ClaimRelayNotAllowed` when data is shorter than 4 bytes, when target is the vault itself, or when
    (target, first 4 bytes) is not whitelisted in the registry.
  - snapshots the vault's ETH balance and its balanceOf on every guardedNfts entry, calls target with value 0,
    bubbles the target's revert data unchanged.
  - wraps exactly the ETH delta into WETH.
  - reverts `GuardedNftMoved(collection)` if any guarded balance went down, then `_requireSeedReserve()`.
  - does not read Liquid NAV or any price feed.
  - event `ExternalRewardClaimed(caller, target, selector, ethWrapped)`.
- The validation stayed in YuzuAccount. Nothing was moved to YuzuAccountCompanion: it fits.

## 2. Sizes (read from the build artifacts)
| contract | runtime | limit | initcode |
|---|---|---|---|
| YuzuAccount | 24,097 (was 23,771) | 24,576, 479 bytes spare | 25,078 |
| YuzuRegistry | 9,427 (was 8,696) | 24,576 | 12,056 bare; 46,648 with 14 assets + 48 routes (was 45,917), limit 49,152, 2,504 spare |
| YuzuAccountCompanion | 10,616 (unchanged) | 24,576 | 11,319 |
Only these three were read from the build artifacts at the end of this pass. No other contract's source changed
(the only other src edit is one added interface), so the other sizes are the ones in the table in
PREBROADCAST_PASS_2026-11-23.md, all under 24,576. A full `forge build --sizes` table was not saved for this pass.
Registry deploy with 14 assets + 48 routes: 16,919,925 execution gas, about 17,366,629 for the whole transaction
(limit 30,000,000), fork block 62,168,733.
YuzuAccount has 479 bytes left. The next vault change will most likely need the companion.

## 3. Tests

### Local: 85 of 85
- New test/YuzuClaimRelay.t.sol, 12 of 12 (real registry, real vault, real companion, Phase 4 mocks for the rest):
  - registry: 48h timelock, zero target / zero selector revert, instant removal.
  - registry never whitelists transfer / approval selectors or a priced asset as target.
  - WETH claim by Owner and by the AI key.
  - USDG claim through the Quotrons-shaped function, Owner and AI key.
  - native ETH claim wraps exactly the delta, Owner and AI key.
  - claim works while price feeds are down.
  - reverts: unwhitelisted target, unwhitelisted selector (transferFrom, approve, setApprovalForAll), data under
    4 bytes, target = vault, wrong caller.
  - the target's own revert is bubbled.
  - a whitelisted malicious target that takes a guarded NFT reverts.
  - a whitelisted malicious target that touches the seed reserve reverts.
  - blocked when frozen, bolted or gutted.
  - `test_Claim_GuardListIsCallerSupplied_AnUnlistedCollectionIsNotProtected`: documents the limit in section 5.
- Regression, all passing: YuzuPhase1-6 28, YuzuIntegration 10, YuzuAuditFixes 7, YuzuAccountAuditFixes 4,
  YuzuAdapters 2, YuzuV3TwapFeed 15, YuzuFull17Integration 7.
- Every compile printed "Compiler run successful!" with no warning lines.

### Ink fork (https://rpc-gel.inkonchain.com, real oracles and pools, no liquidity added)
- test/YuzuInkForkDeployV4.t.sol: 5 of 5 (latest block 62,168,733 and market-hours block 61,700,000).
- test/YuzuInkFork.t.sol: 2 of 2.
- test/YuzuInkForkDeploy.t.sol: 3 of 3.
- NEW test/YuzuInkForkClaimRelay.t.sol: 2 of 2 at block 62,172,762 (details in section 4).
- test/YuzuInkForkLiveOracles.t.sol: see the last section of this file.
- These fork tests log outcomes; a pass does not mean every trade inside them filled.
- The 1,000-vault run was not part of this pass. The largest run of this version is still 3 vaults.

## 4. Live Ink targets for the first 48h timelock queue (read 2026-11-26, Ink head about 62,172,000)

### WIRED
- Collection (the claim target): 0x7c701C0148E0e965065AA05E008AC9341E6eFC6c
  - ERC-1967 proxy, implementation 0x0e0f70ac6Eb67772b7C340721dECb3AC378abE69 (ChimeraCollectionOwnership404, verified).
- Claim function: `claimRewards(uint256 id)`, selector 0x0962ef79. Pays WETH (0x4200...0006) to the caller.
- Rewards contract behind it: 0xB1Af7b828F3E00a4C5855720Ec60e643f6E36540 (its `claimFor` only accepts the collection).
- Queue hash: keccak256(abi.encode("SET_CLAIM_RELAY", 0x7c70...FC6c, 0x0962ef79, true)); value in the last section.
- Fork result: NFT 12017 moved into a vault (by pranking its holder), pending 419,180,622,944,493 wei
  (about 0.00042 WETH), the vault received exactly that, the NFT stayed in the vault, pending went to 0.
  A transferFrom call on the same contract through the relay reverted ClaimRelayNotAllowed.
- NOT the target: 0x88431DF47c892DeE09168D9B13463738124A2129 ("WIRED NFT", 4,789 supply) is a SeaDrop clone with no
  rewards function. Several other collections on Ink use the WIRED name.

### QUOTRONS
- Collection (the claim target): 0x69b56842c64bBEAa58A7B7659761059E34147Be1
  - ERC-1967 proxy, implementation 0xf75f1947F97683f92Ea1546a1A9424Da09aE07A9 (QuotronInkTerminalsV2, verified).
- Claim function: `claimAndWithdraw(uint256[] ids, address[] tokens)`, selector 0xab05a250. It calls the ledger's
  claimMany(ids), then empties each terminal's wallet of the listed tokens to the caller. It re-checks that the caller
  owns each terminal before every withdrawal.
- Rewards ledger: 0xc1e440629f9Ac7A6fBdEB82011E2e1195bf747E7 (proxy, implementation
  0x9bdC457Fa3062E876eD6b9d1d35Ec142a78BD028, QuotronRewardsLedger, verified). claimsPaused() was false.
  The ledger's own claim(uint256) 0x379607f5, claimMany(uint256[]) 0x925489a8 and claimToken(uint256,address)
  0xc49662c5 pay the terminal's wallet, not the caller, so they are not enough on their own.
- Second function on the collection, not queued here: `withdrawFromWallets(uint256[],address[])`, 0xec3d5d66
  (empties the wallets without claiming).
- Fork result: terminals 1, 2, 4, 6, 7, 8 moved into a vault, one relay call paid six tokens, all six terminals
  stayed in the vault. Raw 18-decimal units received:
  - 0x7d87fD6A379714194a797c0bBB8B40c30D250856: 13233006597649354
  - 0x30987adF0B11dc698438a99BA04ec3a1AB2c7EaB: 129138917211864842
  - 0x459D3ae62B86cC6125e06260DddFd3AFED24A877: 291759656238316958
  - 0xa8ddb5Cd96b5222AFe198316E9A57CAA642850D5 (wNVDAx): 96309790666159453
  - 0x8e2eeD8b8B5E13Ea7BF38e50d7821d2C57309072 (wSPCXx): 4602842083062608
  - 0xE7E553Cd128F0011777323A0b44a7b96EA1CB540 (wSPYx): 10307535577579014
  An earlier run this pass (block 62,168,893, a different set of terminals, test file since rewritten) logged ten
  reward tokens: wNVDAx, wAAPLx, wTSLAx, wGMEx, wSPCXx, wSPYx, wPLTRx, wNFLXx, wRDDTx, wMSTRx.
- Not the target: 0x44efcED24c226ef9938Dd7d01907C38a199A7BBf and 0x7598fbdcA49022156CA1e0cCa0F61f57f8Fe5D64
  ("INK QUOTRONS") are SeaDrop clones with no rewards function.

## 5. Findings, for the founder
1. Quotrons does not pay WETH, USDG or ETH. It pays wrapped xStocks. The ones registered as priced assets enter
   Liquid NAV; wGMEx and wRDDTx are not in the day-0 registry, so they would sit in the vault uncounted until
   registered.
2. One unenrolled terminal reverts the whole Quotrons batch. At block 62,172,590 a batch with terminals 3 and 5
   reverted NotEnrolled() (0xc950bf92) inside the ledger and the vault bubbled it up. The caller must pass only
   enrolled terminals (pendingOf(id) returns a non-empty token list).
3. Both collections and the Quotrons ledger are upgradeable proxies with the same owner,
   0x7171E64E979265aeD6588577D1c6b60A701d7866. That address holds 23 bytes of code, the size of an EIP-7702
   delegation, and it did not answer a Safe getThreshold() call. I take it to be a single key, not a multisig; what
   it delegates to was not read. The owner can replace what `claimRewards` / `claimAndWithdraw` do after they are
   whitelisted. What the vault still enforces then: value 0, no reentry, guarded NFT balances, the seed reserve.
   What it does not enforce: section 5.4.
4. The guard list is supplied by the caller. An NFT collection the caller leaves out of guardedNfts is not
   protected, and neither are the vault's non-seed ERC-20 balances beyond the seed reserve. A whitelisted target
   can only move what the vault has approved to it or what the target contract itself controls (a collection can
   move its own NFTs). This is as specified; a test documents it.
5. The AI session key can call the relay, as specified. It chooses the data and the guard list.
6. The registry's extra refusals (priced asset as target, transfer / approval selectors) are mine, not in the
   request. Say so if they should come out.
7. Claims work with price feeds down (tested locally with the lens reverting), so nights and weekends are fine.

## 6. Sandbox notes
- The sandbox is not reliably persistent between calls. Every call must re-copy the repo from the mount and
  re-fetch forge-std 1.9.6 into lib/.
- A file written only inside the sandbox is lost if the session is cut before the save-back. The first version of
  test/YuzuInkForkClaimRelay.t.sol was lost that way after passing 2 of 2 and was rewritten.
- forge / cast wrappers return exit code 0 on failure. Read the log, not the exit code.

## 7. YuzuInkForkLiveOracles.t.sol and the queue hashes
Queue hashes for `registry.queueOperation(opHash, label)`, computed with viem as
keccak256(abi.encode(string "SET_CLAIM_RELAY", address target, bytes4 selector, bool true)), the same encoding the
local and fork tests use:
- WIRED (0x7c701C0148E0e965065AA05E008AC9341E6eFC6c, 0x0962ef79):
  0x9a005cb5aac5e12fa9c7c6768f10e7e518b6a7204aa9ac39ef5064ca64630ba2
- QUOTRONS (0x69b56842c64bBEAa58A7B7659761059E34147Be1, 0xab05a250):
  0xdd2663c89165fb09c59f47e2bdf2f5bdbfbaa576e35173916c3f9a5359123e5d
Then, 48h later, `registry.setClaimRelay(target, selector, true)` from the multisig.

test/YuzuInkForkLiveOracles.t.sol: NOT RE-RUN. Three attempts on 2026-11-26, none produced a result: the sandbox
stopped reporting during the first, the second hit a 270-second timeout while still compiling, the third was cut by
the session time limit. No pass or fail exists for this file on the claim relay code. It is the one fork file
missing from the regression. Its tests only log outcomes (Chainlink deploy with wSPYx as wrapper / not wrapper,
Quotrons hop at four sizes) and it does not touch the claim relay.

Not done in this pass: the 1,000-vault run (largest run of this version is 3 vaults). PREBROADCAST_PASS_2026-11-23.md
section 5 still says the dry run was not done, and no run log from 2026-11-24 is saved, so the ETH figures given
in chat on 2026-11-24 have no saved run behind them. YuzuAccount initcode is now 25,078 bytes (was 24,850), so any
per-vault figure has to be measured again anyway.
